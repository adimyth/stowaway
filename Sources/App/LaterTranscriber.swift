import AVFoundation
import Foundation
import UIKit

/// Battery saver's second half: transcribes the stretches of a recording that were only saved, when the user asks
/// or when the phone is on charge with the app open. Nothing is written until a recording is finished, so
/// stopping halfway leaves it as it was.
@MainActor
final class LaterTranscriber: ObservableObject {
    /// The session being transcribed, and how far along it is (0...1).
    @Published private(set) var running: String?
    @Published private(set) var progress: Double = 0
    /// Counts up when a session has been finished, for views to reload.
    @Published private(set) var finished = 0
    @Published var errorMessage: String?

    private var cancel = Flag()
    private var queue: [(SessionInfo, [String])] = []

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
        func set() { lock.lock(); value = true; lock.unlock() }
    }

    static func isPending(_ session: SessionInfo) -> Bool { Untranscribed.exists(in: session.url) }

    /// Transcribe these sessions one after another.
    func transcribe(_ sessions: [SessionInfo], languages: [String]) {
        for session in sessions where Self.isPending(session) && session.name != running
            && !queue.contains(where: { $0.0 == session }) {
            queue.append((session, languages))
        }
        next()
    }

    /// Transcribe a finished recording again from its audio, replacing the sentences it has.
    func transcribeAgain(_ session: SessionInfo, languages: [String]) {
        guard let start = SessionReader.startDate(of: session) else { return }
        Untranscribed.write([.init(from: start.addingTimeInterval(-5), to: start.addingTimeInterval(7 * 86400), replace: true)],
                            in: session.url)
        finished += 1 // views show it as waiting
        transcribe([session], languages: languages)
    }

    /// A recording is starting: the recognizer and the battery are needed there.
    func stop() {
        queue = []
        cancel.set()
    }

    private func next() {
        guard running == nil, !queue.isEmpty else { return }
        let (session, languages) = queue.removeFirst()
        guard let modelsDir = Bundle.main.resourceURL?.appendingPathComponent("Models") else { return }
        running = session.name
        progress = 0
        UIApplication.shared.isIdleTimerDisabled = true
        let cancel = Flag()
        self.cancel = cancel
        // the system gives a little time to finish if the app is put away meanwhile
        var task = UIBackgroundTaskIdentifier.invalid
        task = UIApplication.shared.beginBackgroundTask { UIApplication.shared.endBackgroundTask(task) }
        DispatchQueue.global(qos: .utility).async {
            let result = Result { try Self.run(session, languages: languages, modelsDir: modelsDir, cancel: cancel) { fraction in
                Task { @MainActor in self.progress = fraction }
            } }
            Task { @MainActor in
                UIApplication.shared.endBackgroundTask(task)
                UIApplication.shared.isIdleTimerDisabled = false
                self.running = nil
                if case .failure(let error) = result { self.errorMessage = "Could not transcribe the recording: \(error)" }
                self.finished += 1
                self.next()
            }
        }
    }

    nonisolated private static func run(_ session: SessionInfo, languages: [String], modelsDir: URL, cancel: Flag,
                                        progress: @escaping (Double) -> Void) throws {
        guard let sessionStart = SessionReader.startDate(of: session) else { return }
        let spans = Untranscribed.read(in: session.url)
        let segments = SessionReader.segments(of: session)
        guard !spans.isEmpty, !segments.isEmpty else {
            Untranscribed.clear(in: session.url)
            return
        }
        func wanted(_ date: Date) -> Bool {
            spans.contains { date >= $0.from.addingTimeInterval(-1) && date <= ($0.to ?? .distantFuture) }
        }

        let engine = TranscriptionEngine(config: .init(modelsDir: modelsDir, languages: languages, liveWords: false),
                                         sessionStart: sessionStart)
        let lock = NSLock()
        var lines: [TranscriptLine] = []
        engine.onLine = { line in
            lock.lock()
            lines.append(line)
            lock.unlock()
        }
        var loadError: Error?
        let loaded = DispatchSemaphore(value: 0)
        engine.prepare { error in
            loadError = error
            loaded.signal()
        }
        loaded.wait()
        if let loadError { throw loadError }

        let total = segments.reduce(0) { $0 + $1.duration }
        var done = 0.0
        var clock = segments[0].start // where the audio read so far ends, in wall time
        for segment in segments {
            // files that follow each other without a pause are one stretch of audio (their names are whole seconds)
            let start = abs(segment.start.timeIntervalSince(clock)) < 2 ? clock : segment.start
            let file = try AVAudioFile(forReading: segment.url)
            let format = file.processingFormat
            guard format.sampleRate == 16000, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 5 * 16000) else { continue }
            var offset = 0.0
            while file.framePosition < file.length {
                if cancel.isSet {
                    engine.flushSync()
                    return
                }
                try file.read(into: buffer)
                guard buffer.frameLength > 0, let data = buffer.floatChannelData?[0] else { break }
                let time = start.addingTimeInterval(offset)
                if wanted(time) {
                    engine.push(Array(UnsafeBufferPointer(start: data, count: Int(buffer.frameLength))), at: time)
                    engine.waitUntilIdle()
                }
                offset += Double(buffer.frameLength) / 16000
                progress(min(0.99, (done + offset) / max(total, 1)))
            }
            done += segment.duration
            clock = start.addingTimeInterval(offset)
        }
        engine.flushSync()
        guard !cancel.isSet else { return }
        lock.lock()
        let result = lines
        lock.unlock()
        try TranscriptWriter.merge(result, into: session.url, replacing: spans.contains { $0.replace })
        Untranscribed.clear(in: session.url)
        progress(1)
    }
}
