import AVFoundation
import SwiftUI
import UIKit
#if canImport(FluidAudio)
import FluidAudio
#endif

/// Who spoke when in one recording, as the voice model heard it: stretches of time each given to a voice, and one
/// fingerprint per voice. Kept as `speakers.json` in the recording's folder. Which voice is "Me" is worked out
/// when it is read, from the owner's voice, so teaching the app your voice relabels every recording at once.
struct SpeakerData {
    struct Stretch {
        let start: Double
        let end: Double
        let voice: String
    }

    var stretches: [Stretch] = []
    var fingerprints: [String: [Float]] = [:]
    /// Names the owner gave to voices in this recording.
    var names: [String: String] = [:]

    static func url(in directory: URL) -> URL { directory.appendingPathComponent("speakers.json") }

    static func exists(in directory: URL) -> Bool { FileManager.default.fileExists(atPath: url(in: directory).path) }

    static func read(in directory: URL) -> SpeakerData? {
        guard let data = try? Data(contentsOf: url(in: directory)),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var out = SpeakerData()
        for item in o["stretches"] as? [[Any]] ?? [] {
            guard item.count == 3, let a = (item[0] as? NSNumber)?.doubleValue, let b = (item[1] as? NSNumber)?.doubleValue,
                  let voice = item[2] as? String else { continue }
            out.stretches.append(Stretch(start: a, end: b, voice: voice))
        }
        for (voice, vector) in o["fingerprints"] as? [String: [NSNumber]] ?? [:] {
            out.fingerprints[voice] = vector.map(\.floatValue)
        }
        out.names = o["names"] as? [String: String] ?? [:]
        return out
    }

    func write(in directory: URL) throws {
        let o: [String: Any] = [
            "stretches": stretches.map { [($0.start * 100).rounded() / 100, ($0.end * 100).rounded() / 100, $0.voice] as [Any] },
            "fingerprints": fingerprints.mapValues { $0.map { Double($0) } },
            "names": names,
        ]
        try JSONSerialization.data(withJSONObject: o).write(to: Self.url(in: directory), options: .atomic)
    }
}

/// The labels for one recording's lines.
struct SpeakerLabels {
    let data: SpeakerData
    /// The voice that matches the owner's, if one does.
    let me: String?
    private let order: [String]

    init(data: SpeakerData, owner: [Float]?) {
        self.data = data
        var best: (String, Float)?
        if let owner {
            for (voice, print) in data.fingerprints {
                let c = Self.cosine(owner, print)
                if c >= 0.5 && c > (best?.1 ?? -1) { best = (voice, c) }
            }
        }
        me = best?.0
        // the other voices, numbered in the order they first speak
        var seen: [String] = []
        for s in data.stretches where s.voice != best?.0 && !seen.contains(s.voice) { seen.append(s.voice) }
        order = seen
    }

    /// The voice heard most between two times (seconds from the start of the recording).
    func voice(from start: Double, to end: Double) -> String? {
        var seconds: [String: Double] = [:]
        for s in data.stretches where s.end > start && s.start < end {
            seconds[s.voice, default: 0] += min(s.end, end) - max(s.start, start)
        }
        return seconds.max { $0.value < $1.value }?.key
    }

    func name(of voice: String) -> String {
        if let given = data.names[voice], !given.isEmpty { return given }
        if voice == me { return "Me" }
        if order.count == 1 { return me == nil ? "Speaker 1" : "Other" }
        return "Speaker \((order.firstIndex(of: voice) ?? 0) + 1)"
    }

    static func cosine(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return -1 }
        var dot: Float = 0, na: Float = 0, nb: Float = 0
        for i in a.indices {
            dot += a[i] * b[i]
            na += a[i] * a[i]
            nb += b[i] * b[i]
        }
        return na > 0 && nb > 0 ? dot / (na.squareRoot() * nb.squareRoot()) : -1
    }
}

extension SpeakerLabels {
    /// The labels of a recording, with the owner's voice as it is known now. Nil until the recording is labelled.
    static func load(for session: SessionInfo) -> SpeakerLabels? {
        guard let data = SpeakerData.read(in: session.url), !data.stretches.isEmpty else { return nil }
        return SpeakerLabels(data: data, owner: SpeakerTagger.owner())
    }

    /// The voice of a transcript line. `next` is when the following line starts, for lines saved without an end.
    func voice(of entry: SessionEntry, sessionStart: Date, next: Date?) -> String? {
        let start = entry.date.timeIntervalSince(sessionStart)
        var end = (entry.end ?? next ?? entry.date.addingTimeInterval(20)).timeIntervalSince(sessionStart)
        end = min(max(end, start + 0.5), start + 30)
        return voice(from: start, to: end)
    }

    /// "Me", a given name, or "Speaker 2" for every spoken line, by line id.
    func names(for entries: [SessionEntry], sessionStart: Date) -> [Int: String] {
        var out: [Int: String] = [:]
        let spoken = entries.filter { !$0.isNote }
        for (i, entry) in spoken.enumerated() {
            let next = i + 1 < spoken.count ? spoken[i + 1].date : nil
            if let voice = voice(of: entry, sessionStart: sessionStart, next: next) { out[entry.id] = name(of: voice) }
        }
        return out
    }
}

/// Works out who spoke when in finished recordings, on the phone, and keeps the owner's voice.
@MainActor
final class SpeakerTagger: ObservableObject {
    /// The recording being worked on.
    @Published private(set) var running: String?
    @Published private(set) var progress = 0.0
    /// Goes up when a recording was labelled or the owner's voice changed, so views read again.
    @Published private(set) var finished = 0
    @Published var errorMessage: String?
    /// How many samples of the owner's voice are kept.
    @Published private(set) var ownerSamples = 0

    static var available: Bool {
        #if canImport(FluidAudio)
        return true
        #else
        return false
        #endif
    }

    private var attempted: Set<String> = []
    private var work: Task<Void, Never>?

    init() {
        ownerSamples = Self.readOwner().count
    }

    // MARK: The owner's voice: Application Support/voice.json

    private static var ownerURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("voice.json")
    }

    nonisolated private static func readOwner() -> [[Float]] {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        guard let data = try? Data(contentsOf: base.appendingPathComponent("voice.json")),
              let o = try? JSONSerialization.jsonObject(with: data) as? [[NSNumber]] else { return [] }
        return o.map { $0.map(\.floatValue) }
    }

    /// The owner's voice: the average of the samples, each scaled to the same length first.
    nonisolated static func owner() -> [Float]? {
        let samples = readOwner()
        guard let size = samples.first?.count, size > 0 else { return nil }
        var sum = [Float](repeating: 0, count: size)
        for sample in samples where sample.count == size {
            let norm = sample.reduce(0) { $0 + $1 * $1 }.squareRoot()
            guard norm > 0 else { continue }
            for i in 0..<size { sum[i] += sample[i] / norm }
        }
        return sum
    }

    /// "This is me": the voice of a line the owner picked becomes a sample of the owner's voice.
    func markAsMe(_ voice: String, in session: SessionInfo) {
        guard let print = SpeakerData.read(in: session.url)?.fingerprints[voice] else { return }
        var samples = Self.readOwner()
        samples.append(print)
        if samples.count > 6 { samples.removeFirst(samples.count - 6) }
        try? FileManager.default.createDirectory(at: Self.ownerURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONSerialization.data(withJSONObject: samples.map { $0.map { Double($0) } }) {
            try? data.write(to: Self.ownerURL, options: .atomic)
        }
        ownerSamples = samples.count
        finished += 1
    }

    func forgetOwner() {
        try? FileManager.default.removeItem(at: Self.ownerURL)
        ownerSamples = 0
        finished += 1
    }

    func name(_ voice: String, as name: String, in session: SessionInfo) {
        guard var data = SpeakerData.read(in: session.url) else { return }
        data.names[voice] = name.trimmingCharacters(in: .whitespacesAndNewlines)
        try? data.write(in: session.url)
        finished += 1
    }

    // MARK: Labelling

    /// Recordings from the last two days that are transcribed and not labelled get labelled, newest first.
    /// Returns whether one is being worked on.
    @discardableResult
    func tagMissing(in sessions: [SessionInfo]) -> Bool {
        guard Self.available else { return false }
        if running != nil { return true }
        let recent = Date().addingTimeInterval(-2 * 86400)
        for session in sessions where !attempted.contains(session.name) {
            guard let start = SessionReader.startDate(of: session), start > recent,
                  !SpeakerData.exists(in: session.url), !Untranscribed.exists(in: session.url),
                  SessionReader.entries(of: session).contains(where: { !$0.isNote }) else { continue }
            tag(session)
            return true
        }
        return false
    }

    func tag(_ session: SessionInfo) {
        #if canImport(FluidAudio)
        guard running == nil else { return }
        attempted.insert(session.name)
        running = session.name
        progress = 0
        UIApplication.shared.isIdleTimerDisabled = true
        work = Task.detached(priority: .utility) {
            var problem: String?
            do {
                try await Self.run(session) { fraction in
                    Task { @MainActor in
                        if self.running != nil { self.progress = fraction }
                    }
                }
            } catch is CancellationError {
                problem = nil
            } catch {
                problem = "Could not tell the voices apart: \(error.localizedDescription)"
            }
            await MainActor.run {
                self.running = nil
                self.work = nil
                UIApplication.shared.isIdleTimerDisabled = false
                self.errorMessage = problem
                self.finished += 1
            }
        }
        #endif
    }

    /// Whether this recording's voices may be worked out without being asked for.
    func mayStart(for session: SessionInfo) -> Bool {
        Self.available && running == nil && !attempted.contains(session.name) && !SpeakerData.exists(in: session.url)
    }

    /// A recording is starting.
    func stop() {
        work?.cancel()
    }

    /// Do a recording again, for instance after it was transcribed again.
    func forget(_ session: SessionInfo) {
        attempted.remove(session.name)
        try? FileManager.default.removeItem(at: SpeakerData.url(in: session.url))
    }

    #if canImport(FluidAudio)
    /// The models ship inside the app; they are copied once to a folder the library may write to.
    nonisolated private static func modelsFolder() throws -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = base.appendingPathComponent("SpeakerModels", isDirectory: true)
        let copy = folder.appendingPathComponent("speaker-diarization", isDirectory: true)
        if !FileManager.default.fileExists(atPath: copy.appendingPathComponent("Segmentation.mlmodelc").path) {
            guard let bundled = Bundle.main.resourceURL?.appendingPathComponent("SpeakerModels/speaker-diarization"),
                  FileManager.default.fileExists(atPath: bundled.path) else {
                throw SummaryError(message: "the voice models are missing from the app")
            }
            try? FileManager.default.removeItem(at: copy)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: bundled, to: copy)
        }
        return folder
    }

    nonisolated private static func run(_ session: SessionInfo, progress: @escaping @Sendable (Double) -> Void) async throws {
        let began = Date()
        let wav = FileManager.default.temporaryDirectory.appendingPathComponent("voices-\(session.name).wav")
        defer { try? FileManager.default.removeItem(at: wav) }
        let seconds = try SessionAudio.writeWave(of: session, to: wav)
        guard seconds > 1 else { throw SummaryError(message: "the recording has no audio") }
        try Task.checkCancellation()
        progress(0.1)

        var config = OfflineDiarizerConfig()
        config.segmentation.batchSize = min(config.segmentation.batchSize, 8)
        let manager = OfflineDiarizerManager(config: config)
        ModelHub.offlineMode = true
        try await manager.prepareModels(directory: try modelsFolder())
        try Task.checkCancellation()
        let result = try await manager.process(wav) { done, total in
            progress(0.1 + 0.85 * Double(done) / Double(max(total, 1)))
        }
        try Task.checkCancellation()

        var data = SpeakerData()
        data.stretches = result.segments.map {
            .init(start: Double($0.startTimeSeconds), end: Double($0.endTimeSeconds), voice: $0.speakerId)
        }
        data.fingerprints = result.speakerDatabase ?? [:]
        try data.write(in: session.url)
        SummaryWriter.log("\(session.name): voices: \(data.fingerprints.count) found in \(Int(seconds)) s of audio, took \(String(format: "%.1f", Date().timeIntervalSince(began))) s")
    }
    #endif
}

/// A recording's audio files as one 16 kHz mono 16-bit wave file, with silence where the recording was paused,
/// so that a time in the file is a time since the recording began.
enum SessionAudio {
    @discardableResult
    static func writeWave(of session: SessionInfo, to url: URL) throws -> Double {
        guard let sessionStart = SessionReader.startDate(of: session) else { return 0 }
        let segments = SessionReader.segments(of: session)
        FileManager.default.createFile(atPath: url.path, contents: Data(count: 44))
        let out = try FileHandle(forWritingTo: url)
        defer { try? out.close() }
        out.seekToEndOfFile()
        var written = 0 // samples
        var clock = segments.first?.start ?? sessionStart
        for segment in segments {
            // files that follow each other without a pause are one stretch of audio (their names are whole seconds)
            let start = abs(segment.start.timeIntervalSince(clock)) < 2 ? clock : segment.start
            let wanted = Int((start.timeIntervalSince(sessionStart) * 16000).rounded())
            if wanted > written {
                var gap = wanted - written
                while gap > 0 {
                    let n = min(gap, 160_000)
                    out.write(Data(count: n * 2))
                    gap -= n
                }
                written = wanted
            }
            let file = try AVAudioFile(forReading: segment.url)
            let format = file.processingFormat
            guard format.sampleRate == 16000, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 10 * 16000) else { continue }
            var frames = 0
            while file.framePosition < file.length {
                try file.read(into: buffer)
                guard buffer.frameLength > 0, let samples = buffer.floatChannelData?[0] else { break }
                var pcm = [Int16](repeating: 0, count: Int(buffer.frameLength))
                for i in pcm.indices { pcm[i] = Int16(max(-1, min(1, samples[i])) * 32767) }
                pcm.withUnsafeBytes { out.write(Data($0)) }
                frames += pcm.count
            }
            written += frames
            clock = start.addingTimeInterval(Double(frames) / 16000)
        }
        // the header, now that the length is known
        var header = Data()
        func put32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { header.append(contentsOf: $0) } }
        func put16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { header.append(contentsOf: $0) } }
        let bytes = UInt32(written * 2)
        header.append(contentsOf: Array("RIFF".utf8)); put32(36 + bytes)
        header.append(contentsOf: Array("WAVEfmt ".utf8)); put32(16); put16(1); put16(1)
        put32(16000); put32(32000); put16(2); put16(16)
        header.append(contentsOf: Array("data".utf8)); put32(bytes)
        out.seek(toFileOffset: 0)
        out.write(header)
        return Double(written) / 16000
    }
}
