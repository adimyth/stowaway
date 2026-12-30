import AVFoundation
import Foundation

/// Microphone capture that keeps going with the screen locked and comes back by itself after interruptions (calls,
/// Siri, another app taking the microphone), route changes and audio-server resets.
///
/// Everything that touches the engine runs on `control`. Samples are delivered on the audio tap's thread as 16 kHz
/// mono float, which is what TinyASR takes.
final class AudioCapture {
    enum Event {
        case started
        case interrupted(String)
        case resumed
        /// Still trying; the message says why it is not recording.
        case failing(String)
    }

    var onBuffer: ((AVAudioPCMBuffer, Date) -> Void)?
    var onLevel: ((Float) -> Void)?
    var onEvent: ((Event) -> Void)?
    /// Diagnostics: what the microphone path looks like each time it starts.
    var onInfo: ((String) -> Void)?
    /// Diagnostics: where to save the first seconds of unconverted microphone audio (nil: don't).
    var rawSampleURL: URL?

    static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!

    private let control = DispatchQueue(label: "exposcribe.capture")
    private var engine = AVAudioEngine()
    private var converter: AVAudioConverter?
    private var wanted = false        // the user wants recording
    private var running = false       // the engine is delivering audio
    private var tapInstalled = false
    private var interrupted = false
    private var lastBuffer = Date.distantPast
    private var failingSince: Date?
    private var watchdog: DispatchSourceTimer?
    private var observers: [NSObjectProtocol] = []
    private let lastBufferLock = NSLock()

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
        watchdog?.cancel()
    }

    // MARK: - Public

    func start(completion: @escaping (Error?) -> Void) {
        control.async {
            self.wanted = true
            self.observe()
            do {
                try self.configureSession()
                try self.startEngine()
                self.startWatchdog()
                self.onEvent?(.started)
                completion(nil)
            } catch {
                self.wanted = false
                self.teardownEngine()
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                completion(error)
            }
        }
    }

    func stop(completion: (() -> Void)? = nil) {
        control.async {
            self.wanted = false
            self.watchdog?.cancel()
            self.watchdog = nil
            self.teardownEngine()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            completion?()
        }
    }

    /// Stops without waiting for the queue's other work: for app termination.
    func stopNow() {
        control.sync {
            self.wanted = false
            self.watchdog?.cancel()
            self.watchdog = nil
            self.teardownEngine()
        }
    }

    // MARK: - Session and engine (on `control`)

    private func configureSession() throws {
        let session = AVAudioSession.sharedInstance()
        // Mixable, so music or a video in another app neither stops the recording nor is stopped by it. A2DP keeps
        // that audio on Bluetooth headphones; the hands-free Bluetooth microphone is deliberately not allowed, so
        // the phone's own microphone is always the one recording.
        let options: AVAudioSession.CategoryOptions = [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP]
        if session.category != .playAndRecord || session.categoryOptions != options {
            try session.setCategory(.playAndRecord, mode: .default, options: options)
        }
        // A ringing call or an alarm does not interrupt the recording (an answered call still does), and the phone
        // keeps its notification sounds and vibration while recording.
        try? session.setPrefersNoInterruptionsFromSystemAlerts(true)
        try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
        try session.setActive(true)
        // Only when it is not already the input: setting it again would be a route change, which restarts the engine.
        if session.currentRoute.inputs.first?.portType != .builtInMic,
           let builtIn = session.availableInputs?.first(where: { $0.portType == .builtInMic }) {
            try? session.setPreferredInput(builtIn)
        }
    }

    private func startEngine() throws {
        teardownEngine()
        // A fresh engine each time: a reused one can keep the previous input format after a route change, and a tap
        // with a stale format raises an exception.
        engine = AVAudioEngine()
        let engine = self.engine
        let input = engine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0, inFormat.channelCount > 0 else {
            throw ASRError(description: "The microphone is not available right now")
        }
        // More than one microphone channel (some iPhones offer several): take the first one ourselves rather than
        // leave the mix-down to the converter, which has no channel layout to go by.
        let takeFirstChannel = inFormat.channelCount > 1 && inFormat.commonFormat == .pcmFormatFloat32 && !inFormat.isInterleaved
        let sourceFormat = takeFirstChannel
            ? AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: inFormat.sampleRate, channels: 1, interleaved: false)!
            : inFormat
        guard let converter = AVAudioConverter(from: sourceFormat, to: Self.format) else {
            throw ASRError(description: "Cannot convert microphone audio (\(inFormat))")
        }
        self.converter = converter
        let ratio = Self.format.sampleRate / inFormat.sampleRate
        let session = AVAudioSession.sharedInstance()
        let inputs = session.currentRoute.inputs.map { "\($0.portType.rawValue) '\($0.portName)' source=\($0.selectedDataSource?.dataSourceName ?? "-") ch=\($0.channels?.count ?? 0)" }
        onInfo?("microphone format: \(inFormat.sampleRate) Hz, \(inFormat.channelCount) ch, \(inFormat.commonFormat.rawValue == 1 ? "float32" : "format \(inFormat.commonFormat.rawValue)"), interleaved=\(inFormat.isInterleaved); session: \(session.sampleRate) Hz, \(session.inputNumberOfChannels) in-ch, mode \(session.mode.rawValue), gain \(session.inputGain); inputs: \(inputs)")
        var rawFile: AVAudioFile?
        var rawFrames: AVAudioFramePosition = 0
        if let url = rawSampleURL {
            rawSampleURL = nil // once per recording
            rawFile = try? AVAudioFile(forWriting: url, settings: inFormat.settings, commonFormat: inFormat.commonFormat, interleaved: inFormat.isInterleaved)
        }
        var startError: Error?
        do {
            try objcTry {
                input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(inFormat.sampleRate / 10), format: inFormat) { [weak self] buffer, _ in
                    if let file = rawFile {
                        try? file.write(from: buffer)
                        rawFrames += AVAudioFramePosition(buffer.frameLength)
                        if Double(rawFrames) > 15 * inFormat.sampleRate { rawFile = nil } // closes the file
                    }
                    var source = buffer
                    if takeFirstChannel {
                        guard let mono = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: buffer.frameLength),
                              let from = buffer.floatChannelData?[0], let to = mono.floatChannelData?[0] else { return }
                        mono.frameLength = buffer.frameLength
                        to.update(from: from, count: Int(buffer.frameLength))
                        source = mono
                    }
                    self?.convert(source, with: converter, ratio: ratio)
                }
                self.tapInstalled = true
                engine.prepare()
                do { try engine.start() } catch { startError = error }
            }
        } catch {
            startError = error
        }
        if let startError {
            teardownEngine()
            throw startError
        }
        running = true
        interrupted = false
        markBuffer()
    }

    private func teardownEngine() {
        let engine = self.engine
        let hadTap = tapInstalled
        tapInstalled = false
        running = false
        converter = nil
        try? objcTry {
            if hadTap { engine.inputNode.removeTap(onBus: 0) }
            if engine.isRunning { engine.stop() }
        }
    }

    private func markBuffer() {
        lastBufferLock.lock()
        lastBuffer = Date()
        lastBufferLock.unlock()
    }

    private func secondsSinceBuffer() -> TimeInterval {
        lastBufferLock.lock()
        defer { lastBufferLock.unlock() }
        return Date().timeIntervalSince(lastBuffer)
    }

    /// On the tap's thread.
    private func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter, ratio: Double) {
        guard buffer.frameLength > 0 else { return }
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: capacity) else { return }
        var fed = false
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, outStatus in
            if fed {
                outStatus.pointee = .noDataNow
                return nil
            }
            fed = true
            outStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, out.frameLength > 0, let data = out.floatChannelData?[0] else { return }
        markBuffer()
        let n = Int(out.frameLength)
        var sum: Float = 0
        for i in 0..<n { sum += data[i] * data[i] }
        let rms = (sum / Float(n)).squareRoot()
        onLevel?(rms)
        // the time the buffer's first sample was captured
        let date = Date().addingTimeInterval(-Double(n) / Self.format.sampleRate)
        onBuffer?(out, date)
    }

    // MARK: - Recovery

    private func observe() {
        guard observers.isEmpty else { return }
        let nc = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        observers.append(nc.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: nil) { [weak self] note in
            guard let self,
                  let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            self.control.async {
                guard self.wanted else { return }
                switch type {
                case .began:
                    self.running = false
                    self.interrupted = true
                    self.failingSince = Date()
                    self.onEvent?(.interrupted("recording interrupted (a call or another app took the microphone)"))
                case .ended:
                    // the watchdog may already have brought it back
                    if self.running && self.secondsSinceBuffer() < 1 { return }
                    self.recover(reason: "interruption ended")
                @unknown default:
                    break
                }
            }
        })
        observers.append(nc.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: nil) { [weak self] note in
            guard let self else { return }
            self.control.async {
                // the engine stopped itself because the input changed (headset plugged in, sample rate changed)
                guard self.wanted, (note.object as AnyObject?) === self.engine, !self.interrupted else { return }
                self.recover(reason: "audio route changed")
            }
        })
        observers.append(nc.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: session, queue: nil) { [weak self] _ in
            guard let self else { return }
            self.control.async {
                guard self.wanted else { return }
                self.engine = AVAudioEngine()
                self.tapInstalled = false
                self.running = false
                self.recover(reason: "audio system restarted")
            }
        })
    }

    /// Bring the recording back. Called when an interruption ends, the route changes, or the watchdog sees no audio.
    private func recover(reason: String) {
        guard wanted else { return }
        let wasDown = failingSince != nil || interrupted
        do {
            try configureSession()
            try startEngine()
            failingSince = nil
            if wasDown { onEvent?(.resumed) }
        } catch {
            running = false
            if failingSince == nil { failingSince = Date() }
            onEvent?(.failing("\(reason): cannot restart recording yet (\(error.localizedDescription))"))
        }
    }

    /// Every 3 s: if recording is wanted and no audio has arrived lately, try to bring it back. This also retries
    /// after an interruption whose end was never announced (which iOS does not promise to do).
    private func startWatchdog() {
        watchdog?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: control)
        timer.schedule(deadline: .now() + 3, repeating: 3)
        timer.setEventHandler { [weak self] in
            guard let self, self.wanted else { return }
            if self.running && self.secondsSinceBuffer() < 3 { return }
            self.recover(reason: self.interrupted ? "still interrupted" : "no audio from the microphone")
        }
        timer.resume()
        watchdog = timer
    }
}

/// Runs `block`, turning an Objective-C exception into a Swift error.
private func objcTry(_ block: () -> Void) throws {
    var error: NSError?
    if !ESTry(block, &error) {
        throw error ?? ASRError(description: "Objective-C exception")
    }
}
