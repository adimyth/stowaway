import AVFoundation
import SwiftUI
import UIKit
import UserNotifications

struct DisplayLine: Identifiable {
    let id: Int
    let text: String
    let isNote: Bool
}

/// The app's state: owns capture, recognition and the session's files, and mirrors them for the UI.
@MainActor
final class Recorder: ObservableObject {
    enum Status: Equatable {
        case idle
        case starting
        case recording
        /// Recording is wanted but not happening (a call, another app has the microphone).
        case paused(String)
        case stopping
    }

    @Published private(set) var status: Status = .idle
    @Published private(set) var lines: [DisplayLine] = []
    @Published private(set) var partial = ""
    @Published private(set) var level: Float = 0
    @Published private(set) var startedAt: Date?
    @Published private(set) var sessions: [SessionInfo] = []
    @Published var errorMessage: String?
    /// The languages listened for, all at once. Never empty.
    @Published var languages: Set<LanguageChoice> {
        didSet {
            if languages.isEmpty || languages.count > LanguageChoice.most { languages = oldValue }
            UserDefaults.standard.set(languages.map(\.rawValue).sorted(), forKey: "languages")
        }
    }
    @Published var liveWords: Bool {
        didSet {
            UserDefaults.standard.set(liveWords, forKey: "liveWords")
            engine?.setLiveWords(liveWords && isForeground) // takes effect at once, also mid-recording
            if !liveWords { partial = "" }
        }
    }
    @Published var saver: SaverMode {
        didSet { UserDefaults.standard.set(saver.rawValue, forKey: "saver") }
    }
    /// Battery saver is on for this recording: it is being saved, not transcribed.
    @Published private(set) var isSaving = false

    enum SaverMode: String, CaseIterable, Identifiable {
        case automatic, always, off
        var id: String { rawValue }
        var title: String {
            switch self {
            case .automatic: return "Automatic"
            case .always: return "Always"
            case .off: return "Off"
            }
        }
    }

    /// Set by the UI from the scene phase: with the screen off, nothing that only feeds the display is published
    /// or computed. Word-by-word decoding is for watching, so it stops too and sentences take over.
    var isForeground = true {
        didSet {
            guard isForeground != oldValue else { return }
            if !isForeground { level = 0 }
            engine?.setLiveWords(liveWords && isForeground)
        }
    }

    /// The chosen languages in a fixed order, as codes.
    var languageCodes: [String] { LanguageChoice.allCases.filter(languages.contains).map(\.rawValue) }
    var languageSummary: String { LanguageChoice.allCases.filter(languages.contains).map(\.shortTitle).joined(separator: " · ") }

    /// Automatic battery saver: iOS's Low Power Mode is on, or the battery is under 20% and not charging.
    private var batteryIsLow: Bool {
        if ProcessInfo.processInfo.isLowPowerModeEnabled { return true }
        UIDevice.current.isBatteryMonitoringEnabled = true
        let level = UIDevice.current.batteryLevel
        return level >= 0 && level < 0.2 && UIDevice.current.batteryState == .unplugged
    }

    var isActive: Bool { status == .recording || isPaused }
    var isPaused: Bool { if case .paused = status { return true } else { return false } }

    private var capture: AudioCapture?
    private var engine: TranscriptionEngine?
    private var transcript: TranscriptWriter?
    private var audioWriter: AudioSegmentWriter?
    private var debug: DebugLog?
    private var nextLineID = 0
    private var lastLevelPublish = Date.distantPast
    private var lastDiskCheck = Date()
    private var terminationObserver: NSObjectProtocol?
    private var powerObserver: NSObjectProtocol?

    private static let maxDisplayLines = 400
    private static let minFreeBytes: Int64 = 300 * 1024 * 1024

    init() {
        let defaults = UserDefaults.standard
        let saved = Set((defaults.stringArray(forKey: "languages") ?? []).compactMap(LanguageChoice.init(rawValue:)))
        languages = saved.isEmpty ? Set(LanguageChoice.standard) : saved
        liveWords = defaults.bool(forKey: "liveWords")
        saver = SaverMode(rawValue: defaults.string(forKey: "saver") ?? "") ?? .automatic
        sessions = SessionFiles.list()
        terminationObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.finishForTermination() }
        }
        powerObserver = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkSaver() }
        }
    }

    // MARK: - Start

    func start() {
        guard status == .idle else { return }
        status = .starting
        AVAudioSession.sharedInstance().requestRecordPermission { granted in
            Task { @MainActor in
                guard granted else {
                    self.fail("Microphone access is off. Turn it on in Settings › Privacy & Security › Microphone › \(AppInfo.name).")
                    return
                }
                self.begin()
            }
        }
        // (not in an unattended test run, where nobody can answer the question)
        if !ProcessInfo.processInfo.arguments.contains("-autostart") {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
    }

    private func begin() {
        guard let modelsDir = Bundle.main.resourceURL?.appendingPathComponent("Models"),
              FileManager.default.fileExists(atPath: modelsDir.appendingPathComponent("silero_vad.onnx").path) else {
            fail("The speech models are missing from the app bundle.")
            return
        }
        if SessionFiles.freeDiskBytes() < Self.minFreeBytes {
            fail("Less than 300 MB of storage is free. Free some space first.")
            return
        }
        let now = Date()
        let folder = DateFormatter()
        folder.locale = Locale(identifier: "en_US_POSIX")
        folder.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let directory = SessionFiles.root.appendingPathComponent(folder.string(from: now), isDirectory: true)

        let transcript: TranscriptWriter
        do {
            transcript = try TranscriptWriter(directory: directory, start: now, languageTitle: languageSummary)
        } catch {
            fail("Could not create the session folder: \(error)")
            return
        }
        let audioWriter = AudioSegmentWriter(directory: directory)
        let debug = DebugLog(directory: directory)
        self.debug = debug
        let saving = saver == .always || (saver == .automatic && batteryIsLow)
        debug.log("start: languages \(languageCodes), wordByWord \(liveWords), batterySaver \(saving), \(UIDevice.current.model) iOS \(UIDevice.current.systemVersion)")
        let engine = TranscriptionEngine(
            config: .init(modelsDir: modelsDir, languages: languageCodes, liveWords: liveWords && isForeground), sessionStart: now)
        let showLanguage = languages.count > 1

        engine.onLine = { [weak self] line in
            let text = transcript.append(line, showLanguage: showLanguage)
            debug.log("line (\(line.lang)) \(line.text.count) chars")
            Task { @MainActor in self?.show(text, isNote: false) }
        }
        engine.onPartial = { [weak self] text in
            Task { @MainActor in
                guard let self, self.isForeground, self.partial != text else { return }
                self.partial = text
            }
        }
        engine.onNotice = { [weak self] date, message in
            let text = transcript.note(message, at: date)
            debug.log("notice: \(message)")
            Task { @MainActor in self?.show(text, isNote: true) }
        }
        audioWriter.onError = { [weak self] message in
            let text = transcript.note(message, at: Date())
            Task { @MainActor in
                self?.show(text, isNote: true)
                Alerts.send(id: "audiofile", title: "\(AppInfo.name): audio is not being saved", body: message, after: 1)
            }
        }

        self.transcript = transcript
        self.audioWriter = audioWriter
        self.engine = engine
        lines = []
        partial = ""
        isSaving = false

        if saving {
            // record only: the models are not even loaded
            enterSaver(at: now)
            startCapture(at: now)
            return
        }
        engine.prepare { [weak self] error in
            Task { @MainActor in
                guard let self else { return }
                if let error {
                    self.cleanup()
                    self.fail("\(error)")
                    return
                }
                self.startCapture(at: now)
            }
        }
    }

    private func startCapture(at start: Date) {
        guard let engine, let audioWriter, let debug, let directory = transcript?.directory else { return }
        let capture = AudioCapture()
        capture.onInfo = { debug.log($0) }
        capture.rawSampleURL = directory.appendingPathComponent("debug_raw.caf")
        // every 5 s on the tap's thread: how much audio arrived, how loud, how far behind the recognizer is
        var statSamples = 0, statBuffers = 0, statReports = 0
        var statPeak: Float = 0, statEnergy: Float = 0
        capture.onBuffer = { [weak self] buffer, date in
            audioWriter.write(buffer, at: date)
            guard let data = buffer.floatChannelData?[0] else { return }
            let samples = Array(UnsafeBufferPointer(start: data, count: Int(buffer.frameLength)))
            engine.push(samples, at: date)
            statBuffers += 1
            statSamples += samples.count
            for v in samples {
                statEnergy += v * v
                statPeak = max(statPeak, abs(v))
            }
            if statSamples >= 5 * 16000 {
                let rms = 10 * log10(max(statEnergy / Float(statSamples), 1e-10))
                debug.log(String(format: "audio: %d buffers, %d samples, rms %.1f dBFS, peak %.3f, backlog %.1f s",
                                 statBuffers, statSamples, rms, statPeak, engine.backlogSeconds))
                // every 5 minutes: how the battery and the phone's temperature are doing
                if statReports % 60 == 0 {
                    DispatchQueue.main.async {
                        UIDevice.current.isBatteryMonitoringEnabled = true
                        let info = ProcessInfo.processInfo
                        debug.log(String(format: "battery: %.0f%%, charging state %d, low power mode %@, thermal state %d",
                                         UIDevice.current.batteryLevel * 100, UIDevice.current.batteryState.rawValue,
                                         info.isLowPowerModeEnabled ? "on" : "off", info.thermalState.rawValue))
                        MainActor.assumeIsolated { self?.checkSaver() }
                    }
                }
                statReports += 1
                statSamples = 0; statBuffers = 0; statPeak = 0; statEnergy = 0
            }
        }
        capture.onLevel = { [weak self] rms in
            Task { @MainActor in self?.publishLevel(rms) }
        }
        capture.onEvent = { [weak self] event in
            debug.log("capture event: \(event)")
            Task { @MainActor in self?.handle(event) }
        }
        self.capture = capture
        capture.start { [weak self] error in
            Task { @MainActor in
                guard let self else { return }
                if let error {
                    self.cleanup()
                    self.fail("Could not start recording: \(error.localizedDescription)")
                    return
                }
                self.startedAt = start
                self.status = .recording
                self.sessions = SessionFiles.list()
            }
        }
    }

    // MARK: - Stop

    func stop() {
        guard isActive, let capture, let engine, let audioWriter, let transcript else { return }
        status = .stopping
        Alerts.cancel(ids: ["interrupted", "failing"])
        capture.stop {
            audioWriter.closeSegment(wait: true)
            engine.flush {
                let text = transcript.note("recording stopped", at: Date())
                Untranscribed.close(at: Date(), in: transcript.directory)
                Task { @MainActor in
                    self.show(text, isNote: true)
                    self.cleanup()
                    self.status = .idle
                    self.sessions = SessionFiles.list()
                }
            }
        }
    }

    /// The app is being terminated (swiped away, shut down): close the audio file so it stays playable.
    private func finishForTermination() {
        guard capture != nil else { return }
        capture?.stopNow()
        audioWriter?.closeSegment(wait: true)
        let done = DispatchSemaphore(value: 0)
        engine?.flush { done.signal() }
        _ = done.wait(timeout: .now() + 3)
        transcript?.note("app closed, recording stopped", at: Date())
        if let directory = transcript?.directory { Untranscribed.close(at: Date(), in: directory) }
    }

    // MARK: - Battery saver

    /// From here on this recording is saved without being transcribed.
    private func enterSaver(at date: Date) {
        guard let engine, let transcript, !isSaving else { return }
        isSaving = true
        engine.setEnabled(false)
        Untranscribed.open(at: date, in: transcript.directory)
        debug?.log("battery saver on")
        show(transcript.note("battery saver on: recording only, transcribed when it ends", at: date), isNote: true)
    }

    /// While recording: the battery ran low, or Low Power Mode was switched on.
    private func checkSaver() {
        guard status == .recording, saver == .automatic, !isSaving, batteryIsLow else { return }
        enterSaver(at: Date())
    }

    private func cleanup() {
        capture = nil
        engine = nil
        transcript = nil
        audioWriter = nil
        debug = nil
        partial = ""
        level = 0
        startedAt = nil
        isSaving = false
    }

    private func fail(_ message: String) {
        status = .idle
        errorMessage = message
    }

    // MARK: - While recording

    private func handle(_ event: AudioCapture.Event) {
        guard isActive || status == .starting, let transcript else { return }
        switch event {
        case .started:
            break
        case .interrupted(let reason):
            // finish the open sentence and the audio segment: what follows starts a new timeline
            pause(note: reason)
            status = .paused("Interrupted. Resumes by itself when the microphone is free.")
            let time = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .short)
            Alerts.send(id: "interrupted", title: "\(AppInfo.name) is not recording",
                        body: "Interrupted at \(time) and not back yet. Open the app to resume.", after: 180)
        case .resumed:
            show(transcript.note("recording resumed", at: Date()), isNote: true)
            status = .recording
            Alerts.cancel(ids: ["interrupted", "failing"])
        case .failing(let message):
            // While already paused (an interruption that has not ended, or an earlier failure) an alert is pending
            // and the transcript has its note: nothing to add on each retry.
            guard !isPaused else { return }
            pause(note: message)
            status = .paused("Not recording. Retrying every few seconds; keep the app open.")
            Alerts.send(id: "failing", title: "\(AppInfo.name) is not recording",
                        body: "Open the app to resume recording.", after: 20)
        }
    }

    /// The audio stops here: finish the open sentence and the audio segment (what follows starts a new timeline),
    /// then write the note after the sentence it follows.
    private func pause(note: String) {
        guard let engine, let transcript else { return }
        let date = Date()
        audioWriter?.closeSegment()
        engine.flush {
            let text = transcript.note(note, at: date)
            Task { @MainActor in self.show(text, isNote: true) }
        }
    }

    private func show(_ text: String, isNote: Bool) {
        lines.append(DisplayLine(id: nextLineID, text: text, isNote: isNote))
        nextLineID += 1
        if lines.count > Self.maxDisplayLines {
            lines.removeFirst(lines.count - Self.maxDisplayLines)
        }
        checkDisk()
    }

    private func publishLevel(_ rms: Float) {
        guard isForeground else { return }
        let now = Date()
        guard now.timeIntervalSince(lastLevelPublish) > 0.1 else { return }
        lastLevelPublish = now
        // -50 dB ... 0 dB mapped to 0 ... 1
        let db = 20 * log10(max(rms, 0.00001))
        level = max(0, min(1, (db + 50) / 50))
    }

    /// Once a minute while lines arrive: stop cleanly before the disk is full rather than fail mid-file.
    private func checkDisk() {
        guard isActive, Date().timeIntervalSince(lastDiskCheck) > 60 else { return }
        lastDiskCheck = Date()
        if SessionFiles.freeDiskBytes() < Self.minFreeBytes / 3 {
            Alerts.send(id: "disk", title: "\(AppInfo.name) stopped", body: "The phone is almost out of storage.", after: 1)
            stop()
        }
    }

    // MARK: - Sessions

    func refreshSessions() {
        // only when something changed: publishing the same list again redraws every screen that shows it
        let found = SessionFiles.list()
        if found != sessions { sessions = found }
    }

    func delete(_ session: SessionInfo) {
        SessionFiles.delete(session)
        refreshSessions()
    }

    /// The folder of the session being recorded, which must not be deleted.
    var currentSessionName: String? { transcript?.directory.lastPathComponent }
}

enum Alerts {
    static func send(id: String, title: String, body: String, after seconds: TimeInterval) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, seconds), repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    static func cancel(ids: [String]) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }
}
