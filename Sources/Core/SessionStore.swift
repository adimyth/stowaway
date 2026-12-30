import Foundation

/// One recording session on disk: Documents/Sessions/<yyyy-MM-dd_HH-mm-ss>/
///   transcript.txt    readable transcript, one timestamped line per sentence, appended and synced as it arrives
///   transcript.jsonl  the same lines as JSON (wall time, offsets into the session, language)
///   audio_<HH-mm-ss>.m4a  the recording, in segments named by the wall time they start at
struct SessionInfo: Identifiable, Hashable {
    let url: URL
    var id: String { url.lastPathComponent }
    var name: String { url.lastPathComponent }
    var transcriptURL: URL { url.appendingPathComponent("transcript.txt") }
}

enum SessionFiles {
    static var root: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("Sessions", isDirectory: true)
    }

    static func list() -> [SessionInfo] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.hasDirectoryPath }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
            .map(SessionInfo.init)
    }

    static func size(of session: SessionInfo) -> Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: session.url, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    /// Bytes of saved audio, from which the list estimates a recording's length without opening every file.
    static func audioBytes(of session: SessionInfo) -> Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: session.url, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.filter { $0.pathExtension == "m4a" }
            .reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    static func delete(_ session: SessionInfo) {
        try? FileManager.default.removeItem(at: session.url)
    }

    static func freeDiskBytes() -> Int64 {
        let values = try? root.deletingLastPathComponent().resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
    }
}

/// Appends to a session's transcript files. Every line is written and synced at once, so a crash or a dead battery
/// loses at most the sentence being spoken. Thread-safe.
final class TranscriptWriter {
    let directory: URL
    private let txt: FileHandle
    private let jsonl: FileHandle
    private let lock = NSLock()
    private let clock: DateFormatter
    private let iso = ISO8601DateFormatter()
    private var lastLang: String?

    init(directory: URL, start: Date, languageTitle: String) throws {
        self.directory = directory
        let fm = FileManager.default
        // Files must stay writable while the phone is locked.
        var attrs: [FileAttributeKey: Any] = [:]
        #if os(iOS)
        attrs[.protectionKey] = FileProtectionType.completeUntilFirstUserAuthentication
        #endif
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: attrs)
        let txtURL = directory.appendingPathComponent("transcript.txt")
        let jsonlURL = directory.appendingPathComponent("transcript.jsonl")
        for url in [txtURL, jsonlURL] where !fm.fileExists(atPath: url.path) {
            guard fm.createFile(atPath: url.path, contents: nil, attributes: attrs) else {
                throw ASRError(description: "Could not create \(url.lastPathComponent)")
            }
        }
        txt = try FileHandle(forWritingTo: txtURL)
        jsonl = try FileHandle(forWritingTo: jsonlURL)
        txt.seekToEndOfFile()
        jsonl.seekToEndOfFile()
        clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.dateFormat = "HH:mm:ss"
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "EEE d MMM yyyy, HH:mm"
        write(txt, "Stowaway recording, \(day.string(from: start))\nLanguage: \(languageTitle)\n\n")
    }

    deinit {
        try? txt.close()
        try? jsonl.close()
    }

    private func write(_ handle: FileHandle, _ string: String) {
        // the throwing call: the older write(_:) raises an exception when the disk is full
        try? handle.write(contentsOf: Data(string.utf8))
        try? handle.synchronize()
    }

    /// Returns the line as written to transcript.txt (without the newline).
    @discardableResult
    func append(_ line: TranscriptLine, showLanguage: Bool) -> String {
        lock.lock()
        defer { lock.unlock() }
        var text = "[\(clock.string(from: line.date))] "
        if showLanguage && line.lang != lastLang { text += "(\(line.lang)) " }
        lastLang = line.lang
        text += line.text
        write(txt, text + "\n")
        let record: [String: Any] = [
            "time": iso.string(from: line.date),
            "start": (line.start * 100).rounded() / 100,
            "end": (line.end * 100).rounded() / 100,
            "lang": line.lang,
            "text": line.text,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]) {
            write(jsonl, String(decoding: data, as: UTF8.self) + "\n")
        }
        return text
    }

    /// A line that is not speech: "recording interrupted", "resumed", "language: hi".
    @discardableResult
    func note(_ message: String, at date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        let text = "[\(clock.string(from: date))] -- \(message) --"
        write(txt, text + "\n")
        let record: [String: Any] = ["time": iso.string(from: date), "note": message]
        if let data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]) {
            write(jsonl, String(decoding: data, as: UTF8.self) + "\n")
        }
        return text
    }
}

/// Battery saver: the stretches of a recording that were saved but not transcribed, kept in the session folder
/// until they have been. `to` is nil while the stretch is still being recorded.
enum Untranscribed {
    struct Span {
        var from: Date
        var to: Date?
        /// "Transcribe again": the sentences already in the transcript are replaced, not added to.
        var replace = false
    }

    static func url(in directory: URL) -> URL { directory.appendingPathComponent("untranscribed.json") }

    static func exists(in directory: URL) -> Bool { FileManager.default.fileExists(atPath: url(in: directory).path) }

    static func read(in directory: URL) -> [Span] {
        guard let data = try? Data(contentsOf: url(in: directory)),
              let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        let iso = ISO8601DateFormatter()
        return list.compactMap { item in
            guard let from = (item["from"] as? String).flatMap(iso.date(from:)) else { return nil }
            return Span(from: from, to: (item["to"] as? String).flatMap(iso.date(from:)), replace: item["replace"] as? Bool ?? false)
        }
    }

    static func write(_ spans: [Span], in directory: URL) {
        let iso = ISO8601DateFormatter()
        let list: [[String: Any]] = spans.map { span in
            var item: [String: Any] = ["from": iso.string(from: span.from)]
            if let to = span.to { item["to"] = iso.string(from: to) }
            if span.replace { item["replace"] = true }
            return item
        }
        if let data = try? JSONSerialization.data(withJSONObject: list) {
            try? data.write(to: url(in: directory), options: .atomic)
        }
    }

    /// A stretch starts now.
    static func open(at date: Date, in directory: URL) {
        var spans = read(in: directory)
        guard spans.last?.to != nil || spans.isEmpty else { return }
        spans.append(Span(from: date, to: nil))
        write(spans, in: directory)
    }

    /// The recording ended (or the app is closing): the open stretch ends now.
    static func close(at date: Date, in directory: URL) {
        var spans = read(in: directory)
        guard let last = spans.indices.last, spans[last].to == nil else { return }
        spans[last].to = date
        write(spans, in: directory)
    }

    static func clear(in directory: URL) {
        try? FileManager.default.removeItem(at: url(in: directory))
    }
}

extension TranscriptWriter {
    /// Adds sentences transcribed after the fact to a finished session and puts both transcript files in time
    /// order.
    static func merge(_ lines: [TranscriptLine], into directory: URL, replacing: Bool = false) throws {
        let jsonlURL = directory.appendingPathComponent("transcript.jsonl")
        let txtURL = directory.appendingPathComponent("transcript.txt")
        let iso = ISO8601DateFormatter()
        var records: [(date: Date, order: Double, record: [String: Any])] = []
        let existing = (try? String(contentsOf: jsonlURL, encoding: .utf8)) ?? ""
        for (i, line) in existing.split(separator: "\n").enumerated() {
            guard let record = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let date = (record["time"] as? String).flatMap(iso.date(from:)) else { continue }
            if replacing {
                // the old sentences go, and with them the notes about which model was listening
                if record["text"] != nil { continue }
                if let note = record["note"] as? String, note.hasPrefix("language:") { continue }
            }
            // an offset into the session when there is one; otherwise keep the order they were written in
            let order = (record["start"] as? NSNumber)?.doubleValue ?? -1
            records.append((date, order >= 0 ? order : Double(i) * 1e-6, record))
        }
        for line in lines {
            records.append((line.date, line.start, [
                "time": iso.string(from: line.date),
                "start": (line.start * 100).rounded() / 100,
                "end": (line.end * 100).rounded() / 100,
                "lang": line.lang,
                "text": line.text,
            ]))
        }
        // whole-second wall time first; within a second, sentences by their offset and notes after them
        let sorted = records.enumerated().sorted { a, b in
            let (x, y) = (a.element, b.element)
            let (sx, sy) = (floor(x.date.timeIntervalSince1970), floor(y.date.timeIntervalSince1970))
            if sx != sy { return sx < sy }
            let (nx, ny) = (x.record["note"] != nil, y.record["note"] != nil)
            if nx != ny { return ny }
            return nx ? a.offset < b.offset : x.order < y.order
        }.map(\.element)

        var jsonl = ""
        // the header of transcript.txt: everything up to its first empty line
        let oldText = (try? String(contentsOf: txtURL, encoding: .utf8)) ?? ""
        var txt = (oldText.components(separatedBy: "\n\n").first ?? "") + "\n\n"
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.dateFormat = "HH:mm:ss"
        for item in sorted {
            if let data = try? JSONSerialization.data(withJSONObject: item.record, options: [.sortedKeys]) {
                jsonl += String(decoding: data, as: UTF8.self) + "\n"
            }
            if let note = item.record["note"] as? String {
                txt += "[\(clock.string(from: item.date))] -- \(note) --\n"
            } else if let text = item.record["text"] as? String {
                txt += "[\(clock.string(from: item.date))] \(text)\n"
            }
        }
        try Data(jsonl.utf8).write(to: jsonlURL, options: .atomic)
        try Data(txt.utf8).write(to: txtURL, options: .atomic)
    }
}

/// debug.log in the session folder: what the microphone and the recognizer were doing, for when a recording goes
/// wrong and the phone is not attached to a debugger. Thread-safe.
final class DebugLog {
    private let handle: FileHandle?
    private let lock = NSLock()
    private let clock: DateFormatter

    init(directory: URL) {
        let url = directory.appendingPathComponent("debug.log")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try? FileHandle(forWritingTo: url)
        clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.dateFormat = "HH:mm:ss.SSS"
    }

    deinit { try? handle?.close() }

    func log(_ message: String) {
        lock.lock()
        defer { lock.unlock() }
        try? handle?.write(contentsOf: Data("\(clock.string(from: Date())) \(message)\n".utf8))
    }
}
