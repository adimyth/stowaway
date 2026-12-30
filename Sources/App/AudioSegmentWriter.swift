import AVFoundation
import Foundation

/// Saves the recording as AAC (.m4a) in segments. An .m4a is only playable once it is closed, so a crash or a dead
/// battery costs the segment being written: segments are kept short. Each is named by the wall time it starts at,
/// which is the same clock the transcript's lines use.
final class AudioSegmentWriter {
    private let directory: URL
    private let queue = DispatchQueue(label: "exposcribe.audiofile", qos: .utility)
    private var file: AVAudioFile?
    private var frames: AVAudioFramePosition = 0
    private var failed = false
    private let name: DateFormatter
    var onError: ((String) -> Void)?

    static let segmentSeconds: Double = 300

    init(directory: URL) {
        self.directory = directory
        name = DateFormatter()
        name.locale = Locale(identifier: "en_US_POSIX")
        name.dateFormat = "HH-mm-ss"
    }

    func write(_ buffer: AVAudioPCMBuffer, at date: Date) {
        queue.async {
            guard !self.failed else { return }
            do {
                if self.file == nil {
                    self.file = try self.open(at: date)
                    self.frames = 0
                }
                try self.file?.write(from: buffer)
                self.frames += AVAudioFramePosition(buffer.frameLength)
                if Double(self.frames) >= Self.segmentSeconds * AudioCapture.format.sampleRate {
                    self.file = nil // closes and finalizes the segment
                }
            } catch {
                self.file = nil
                self.failed = true
                self.onError?("AUDIO FILE ERROR, the recording is not being saved: \(error.localizedDescription)")
            }
        }
    }

    /// Close the current segment (the next buffer starts a new one): at a pause, an interruption, or the end.
    func closeSegment(wait: Bool = false) {
        if wait {
            queue.sync { self.file = nil }
        } else {
            queue.async { self.file = nil }
        }
    }

    private func open(at date: Date) throws -> AVAudioFile {
        var url = directory.appendingPathComponent("audio_\(name.string(from: date)).m4a")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = directory.appendingPathComponent("audio_\(name.string(from: date))_\(n).m4a")
            n += 1
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: AudioCapture.format.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32000, // about 14 MB per hour
        ]
        return try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    }
}
