import SwiftUI
import UIKit
import os

/// Writes the summary of a recording with a language model that runs on the phone: the one built into iOS, or a
/// model file downloaded once (see OnDeviceModels). Nothing about a recording leaves the phone.
@MainActor
final class SummaryWriter: NSObject, ObservableObject, URLSessionDownloadDelegate {
    nonisolated static let modelFile = "gemma-4-E2B-it-Q4_K_M.gguf"
    static let modelLink = URL(string: "https://huggingface.co/unsloth/gemma-4-E2B-it-GGUF/resolve/main/gemma-4-E2B-it-Q4_K_M.gguf")!
    static let modelSize = "3.1 GB"

    /// The recording being summarised.
    @Published private(set) var running: String?
    @Published private(set) var progress = 0.0
    /// The summary as far as the model has written it, to show it arriving.
    @Published private(set) var draft: SummaryText?
    /// Goes up when a summary was written, so views read it again.
    @Published private(set) var finished = 0
    @Published var errorMessage: String?
    /// 0...1 while the model is being downloaded.
    @Published private(set) var downloading: Double?
    @Published private(set) var modelReady = false
    /// Simulator demos only: the recording whose voices are shown as being told apart.
    @Published private(set) var demoVoices: String?
    private var demoPlayed = false

    /// Whether this build can run a model at all (the simulator build cannot).
    static var available: Bool { OnDeviceModels.fileCompiled || OnDeviceModels.builtInCompiled }

    /// Set while the model runs and cleared when it ends: still set at launch means it took the app down, and
    /// summaries are then only written when asked for, never by themselves.
    private static let runningKey = "summaryRunning"
    private var crashedLastTime = UserDefaults.standard.bool(forKey: SummaryWriter.runningKey)

    private var session: URLSession?
    private var attempted: Set<String> = []
    private var cancel: (() -> Void)?

    override init() {
        super.init()
        modelReady = !OnDeviceModels.sources().isEmpty
        if crashedLastTime { Self.log("the app ended while a summary was being written: automatic summaries are off until one succeeds") }
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            // the graphics processor is not available in the background
            MainActor.assumeIsolated { self?.stop() }
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            // Apple Intelligence may have been switched on or off meanwhile
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    /// Looks again for a model that can be used.
    func refresh() {
        modelReady = !OnDeviceModels.sources().isEmpty
    }

    /// The model summaries are generated with right now.
    var modelInUse: OnDeviceModels.Source? { OnDeviceModels.sources().first }

    var fileModelPresent: Bool { Self.modelURL() != nil }

    /// Whether a summary may be generated while a recording is being made. The model built into iOS lives outside
    /// the app; the larger model is measured to take about 150 MB of the app's allowance (3.4 GB on an iPhone 17); a recording must never be put at
    /// risk for a summary of another one.
    var roomWhileRecording: Bool {
        guard case .file = modelInUse else { return modelInUse != nil }
        return Self.freeMB() >= 1500
    }

    // MARK: The model file

    private static var downloadFolder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("SummaryModel", isDirectory: true)
    }

    /// A model put into the app's Models folder by hand wins over the downloaded one.
    nonisolated static func modelURL() -> URL? {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Models", isDirectory: true)
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("SummaryModel", isDirectory: true)
        for folder in [docs, base] {
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            if let model = files.filter({ $0.pathExtension == "gguf" }).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }).first {
                return model
            }
        }
        return nil
    }

    func downloadModel() {
        guard downloading == nil, Self.modelURL() == nil else { return }
        downloading = 0
        UIApplication.shared.isIdleTimerDisabled = true
        let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        self.session = session
        session.downloadTask(with: Self.modelLink).resume()
    }

    func cancelDownload() {
        session?.invalidateAndCancel()
        session = nil
        downloading = nil
        UIApplication.shared.isIdleTimerDisabled = false
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                                totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let fraction = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        Task { @MainActor in
            if self.downloading != nil { self.downloading = fraction }
        }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // the file is gone when this returns: move it now
        var problem: String?
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        if status != 200 {
            problem = "The download failed (\(status))."
        } else {
            do {
                let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("SummaryModel", isDirectory: true)
                try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
                var target = base.appendingPathComponent(Self.modelFile)
                try? FileManager.default.removeItem(at: target)
                try FileManager.default.moveItem(at: location, to: target)
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try? target.setResourceValues(values)
            } catch {
                problem = "The model could not be saved: \(error.localizedDescription)"
            }
        }
        Task { @MainActor in
            self.downloading = nil
            self.session = nil
            UIApplication.shared.isIdleTimerDisabled = false
            self.refresh()
            self.errorMessage = problem
            self.finished += 1
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, (error as NSError).code != NSURLErrorCancelled else { return }
        Task { @MainActor in
            self.downloading = nil
            self.session = nil
            UIApplication.shared.isIdleTimerDisabled = false
            self.errorMessage = "The download stopped: \(error.localizedDescription)"
        }
    }

    // MARK: Writing

    /// Recordings from the last two days that have a transcript and no summary get one, newest first.
    func writeMissing(in sessions: [SessionInfo]) {
        guard Self.available, running == nil, modelReady, !crashedLastTime else { return }
        let recent = Date().addingTimeInterval(-2 * 86400)
        for session in sessions where !attempted.contains(session.name) {
            guard let start = SessionReader.startDate(of: session), start > recent,
                  SummaryStore.read(in: session.url) == nil, !Untranscribed.exists(in: session.url) else { continue }
            attempted.insert(session.name)
            if write(for: session, then: sessions) { return }
        }
    }

    @discardableResult
    func write(for session: SessionInfo, minimumSentences: Int = 1, then rest: [SessionInfo] = []) -> Bool {
        let sources = OnDeviceModels.sources()
        guard running == nil, ModelGate.user == nil, !sources.isEmpty else { return false }
        let entries = SessionReader.entries(of: session).filter { !$0.isNote }
        guard entries.count >= minimumSentences else { return false }
        let clock = SessionDetailView.clock
        // with the speakers where they are known: "[12:30:07] Me: ..."
        var who: [Int: String] = [:]
        if let labels = SpeakerLabels.load(for: session), let start = SessionReader.startDate(of: session) {
            who = labels.names(for: entries, sessionStart: start)
        }
        let lines = entries.map { "[\(clock.string(from: $0.date))] \(who[$0.id].map { $0 + ": " } ?? "")\($0.text)" }

        attempted.insert(session.name)
        UserDefaults.standard.set(true, forKey: Self.runningKey)
        running = session.name
        ModelGate.user = "summary"
        progress = 0
        draft = nil
        UIApplication.shared.isIdleTimerDisabled = true
        let flag = CancelFlag()
        cancel = { flag.cancel() }
        let directory = session.url
        let name = session.name
        DispatchQueue.global(qos: .userInitiated).async {
            var problem: String?
            let began = Date()
            // the preferred model first; the other one if that fails (the built-in one knows fewer languages)
            for (i, source) in sources.enumerated() {
                problem = nil
                Self.log("\(name): start, \(lines.count) lines, model \(source.label), free for the app \(Self.freeMB()) MB")
                do {
                    let model = try OnDeviceModels.open(source)
                    flag.attach(model)
                    Self.log("\(name): model open after \(Self.since(began)) s, context \(model.contextTokens), free \(Self.freeMB()) MB")
                    var last = Date.distantPast
                    var result = try Summarizer.summarize(lines: lines, with: model) { fraction, written in
                        guard Date().timeIntervalSince(last) > 0.2 else { return }
                        last = Date()
                        let draft = written.isEmpty ? nil : SummaryPrompt.parse(written)
                        Task { @MainActor in
                            if self.running != nil {
                                self.progress = fraction
                                if let draft, !draft.isEmpty || !draft.title.isEmpty { self.draft = draft }
                            }
                        }
                    }
                    result.seconds = Date().timeIntervalSince(began)
                    try SummaryStore.write(result, in: directory)
                    Self.log("\(name): generated after \(Self.since(began)) s with \(model.name), free \(Self.freeMB()) MB, thermal \(ProcessInfo.processInfo.thermalState.rawValue)")
                    break
                } catch let error as SummaryError where error.message == SummaryError.cancelled.message {
                    problem = nil
                    break
                } catch {
                    problem = error.localizedDescription
                    Self.log("\(name): \(source.label) failed after \(Self.since(began)) s: \(error.localizedDescription)\(i + 1 < sources.count ? "; trying the other model" : "")")
                    if flag.cancelled { break }
                }
            }
            if flag.cancelled { Self.log("\(name): stopped after \(Self.since(began)) s") }
            Task { @MainActor in
                self.running = nil
                ModelGate.user = nil
                self.draft = nil
                self.cancel = nil
                UserDefaults.standard.set(false, forKey: Self.runningKey)
                if problem == nil, !flag.cancelled { self.crashedLastTime = false }
                UIApplication.shared.isIdleTimerDisabled = false
                self.errorMessage = flag.cancelled ? nil : problem
                // one that was stopped (the phone was locked, the app left) is tried again when the app is back
                if flag.cancelled { self.attempted.remove(name) }
                self.finished += 1
                if problem == nil, !flag.cancelled { self.writeMissing(in: rest) }
            }
        }
        return true
    }

    // MARK: A log of how the model ran, for tuning: Documents/summary.log

    nonisolated static func freeMB() -> Int { Int(os_proc_available_memory() / 1_048_576) }

    nonisolated static func since(_ date: Date) -> String { String(format: "%.1f", Date().timeIntervalSince(date)) }

    nonisolated static func log(_ text: String) {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("summary.log")
        let stamp = ISO8601DateFormatter().string(from: Date())
        let line = Data("\(stamp) \(text)\n".utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(line)
            try? handle.close()
        } else {
            try? line.write(to: url)
        }
    }

    #if targetEnvironment(simulator)
    /// The simulator cannot run the model: this plays a summary arriving, to look at the screen.
    /// A summary the recording already has is set aside while its arrival is played, and put back at the end.
    func demo(for session: SessionInfo, text: String) {
        // once: the page that asks for it appears again when the list behind it reloads
        guard running == nil, !demoPlayed else { return }
        demoPlayed = true
        let real = session.url.appendingPathComponent("summary.json")
        let held = session.url.appendingPathComponent("summary.held.json")
        if FileManager.default.fileExists(atPath: real.path) {
            try? FileManager.default.removeItem(at: held)
            try? FileManager.default.moveItem(at: real, to: held)
        }
        running = session.name
        demoVoices = session.name
        progress = 0
        draft = nil
        Task { @MainActor in
            for step in 0...24 {
                try? await Task.sleep(nanoseconds: 150_000_000)
                progress = Double(step) / 24
            }
            demoVoices = nil
            progress = 0
            for step in 0...60 {
                try? await Task.sleep(nanoseconds: 150_000_000)
                progress = Double(step) / 60
                if step > 20 {
                    let shown = String(text.prefix(text.count * (step - 20) / 40))
                    draft = SummaryPrompt.parse(shown)
                }
            }
            if FileManager.default.fileExists(atPath: held.path) { try? FileManager.default.moveItem(at: held, to: real) }
            running = nil
            draft = nil
            finished += 1
        }
    }
    #endif

    /// A recording is starting, or the app is leaving the screen.
    func stop() {
        cancel?()
    }

    /// Whether a summary may be started without being asked for: the model is here, nothing is being written,
    /// this recording was not already tried, and the last attempt did not take the app down.
    func mayStart(for session: SessionInfo) -> Bool {
        Self.available && modelReady && running == nil && !crashedLastTime && !attempted.contains(session.name)
    }

    /// Forget that a recording was tried, so it is tried again.
    func retry(_ session: SessionInfo) {
        attempted.remove(session.name)
    }
}
