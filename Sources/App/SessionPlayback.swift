import AVFoundation
import Foundation

/// One line of a saved session: a transcribed sentence or a note ("recording resumed").
struct SessionEntry: Identifiable {
    let id: Int
    let date: Date
    let text: String
    let isNote: Bool
    let lang: String?
    /// When the line's last word was spoken, where the transcript recorded it.
    var end: Date? = nil
}

/// One saved audio file of a session, placed on the session's playback timeline (the files end to end).
struct AudioSegment {
    let url: URL
    /// Wall-clock time of the file's first sample, from its name.
    let start: Date
    let duration: TimeInterval
    /// Where the file begins on the playback timeline.
    let offset: TimeInterval
}

enum SessionReader {
    /// The session's start, from its folder name (yyyy-MM-dd_HH-mm-ss).
    static func startDate(of session: SessionInfo) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return f.date(from: session.name)
    }

    static func entries(of session: SessionInfo) -> [SessionEntry] {
        let url = session.url.appendingPathComponent("transcript.jsonl")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let iso = ISO8601DateFormatter()
        let start = startDate(of: session)
        var out: [SessionEntry] = []
        for line in text.split(separator: "\n") {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            let time = (object["time"] as? String).flatMap(iso.date(from:))
            if let note = object["note"] as? String {
                guard let time else { continue }
                out.append(SessionEntry(id: out.count, date: time, text: note, isNote: true, lang: nil))
            } else if let sentence = object["text"] as? String {
                // the offset into the session is finer than the whole-second wall time
                var date = time
                if let start, let offset = (object["start"] as? NSNumber)?.doubleValue {
                    date = start.addingTimeInterval(offset)
                }
                guard let date else { continue }
                var entry = SessionEntry(id: out.count, date: date, text: sentence, isNote: false, lang: object["lang"] as? String)
                if let start, let offset = (object["end"] as? NSNumber)?.doubleValue {
                    entry.end = start.addingTimeInterval(offset)
                }
                out.append(entry)
            }
        }
        return out
    }

    /// The session's playable audio files in time order. A file still being written, or cut off by a crash, cannot
    /// be opened and is left out.
    static func segments(of session: SessionInfo) -> [AudioSegment] {
        guard let sessionStart = startDate(of: session) else { return [] }
        let files = (try? FileManager.default.contentsOfDirectory(at: session.url, includingPropertiesForKeys: nil)) ?? []
        let calendar = Calendar.current
        var found: [(URL, Date, TimeInterval)] = []
        for url in files where url.pathExtension == "m4a" && url.lastPathComponent.hasPrefix("audio_") {
            // audio_HH-mm-ss.m4a, or audio_HH-mm-ss_2.m4a
            let stamp = url.deletingPathExtension().lastPathComponent.dropFirst("audio_".count).prefix(8)
            let parts = stamp.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3,
                  var date = calendar.date(bySettingHour: parts[0], minute: parts[1], second: parts[2], of: sessionStart) else { continue }
            if date < sessionStart.addingTimeInterval(-2) {
                date = date.addingTimeInterval(86400) // the recording ran past midnight
            }
            guard let file = try? AVAudioFile(forReading: url), file.fileFormat.sampleRate > 0, file.length > 0 else { continue }
            found.append((url, date, Double(file.length) / file.fileFormat.sampleRate))
        }
        found.sort { ($0.1, $0.0.lastPathComponent) < ($1.1, $1.0.lastPathComponent) }
        var offset: TimeInterval = 0
        return found.map { item in
            defer { offset += item.2 }
            return AudioSegment(url: item.0, start: item.1, duration: item.2, offset: offset)
        }
    }
}

/// Plays a session's audio files as one recording.
@MainActor
final class SessionPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var segments: [AudioSegment] = []
    @Published private(set) var isPlaying = false
    /// Seconds from the start of the playback timeline.
    @Published private(set) var position: TimeInterval = 0
    @Published var rate: Float = 1 {
        didSet { player?.rate = rate }
    }

    var duration: TimeInterval { segments.last.map { $0.offset + $0.duration } ?? 0 }

    /// The wall-clock time of what is being played, to find the transcript line that goes with it.
    var currentDate: Date? {
        guard segments.indices.contains(index) else { return nil }
        let segment = segments[index]
        return segment.start.addingTimeInterval(position - segment.offset)
    }

    private var player: AVAudioPlayer?
    private var index = 0
    private var timer: Timer?

    func load(_ session: SessionInfo) {
        stop(releaseAudio: false)
        segments = SessionReader.segments(of: session)
        index = 0
        position = 0
    }

    func toggle() {
        isPlaying ? pause() : play()
    }

    func play() {
        guard !segments.isEmpty else { return }
        if position >= duration - 0.05 { position = 0 }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio)
            try session.setActive(true)
        } catch {
            return
        }
        start(at: position)
    }

    func pause() {
        player?.pause()
        isPlaying = false
        timer?.invalidate()
        timer = nil
    }

    /// Stop. `releaseAudio` gives the audio back to other apps; it must be false while a recording is running or
    /// starting, because that would switch off the recording's own audio session.
    func stop(releaseAudio: Bool) {
        pause()
        player = nil
        if releaseAudio {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    func seek(to newPosition: TimeInterval) {
        position = max(0, min(newPosition, duration))
        if isPlaying {
            start(at: position)
        } else {
            player = nil
            index = segmentIndex(for: position)
        }
    }

    func skip(_ seconds: TimeInterval) {
        seek(to: position + seconds)
    }

    /// Jump to a wall-clock time and play: the audio that goes with a transcript line. A time that falls in a gap
    /// between files (the recording was interrupted) goes to the next file.
    func play(from date: Date) {
        guard !segments.isEmpty else { return }
        var target = duration
        for segment in segments {
            if date < segment.start {
                target = segment.offset
                break
            }
            if date < segment.start.addingTimeInterval(segment.duration) {
                target = segment.offset + date.timeIntervalSince(segment.start)
                break
            }
        }
        position = max(0, min(target, duration - 0.1))
        play()
    }

    private func segmentIndex(for position: TimeInterval) -> Int {
        segments.lastIndex { $0.offset <= position } ?? 0
    }

    private func start(at position: TimeInterval) {
        index = segmentIndex(for: position)
        let segment = segments[index]
        guard let player = try? AVAudioPlayer(contentsOf: segment.url) else {
            advance()
            return
        }
        player.delegate = self
        player.enableRate = true
        player.rate = rate
        player.currentTime = max(0, min(position - segment.offset, segment.duration))
        player.play()
        self.player = player
        isPlaying = true
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.tick() }
            }
        }
    }

    private func tick() {
        guard isPlaying, let player, segments.indices.contains(index) else { return }
        position = segments[index].offset + player.currentTime
    }

    /// The current file ended (or could not be opened): go on with the next one.
    private func advance() {
        if index + 1 < segments.count {
            start(at: segments[index + 1].offset)
        } else {
            position = duration
            pause()
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            guard player === self.player else { return }
            self.advance()
        }
    }
}

func formatDuration(_ seconds: TimeInterval) -> String {
    let s = max(0, Int(seconds.rounded()))
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                     : String(format: "%d:%02d", s / 60, s % 60)
}
