import Foundation
import CTinyASR

// Thin Swift wrapper over the TinyASR C API (include/tinyasr.h, include/tinylid.h).
// Nothing here is thread-safe per object: the TranscriptionEngine calls it from one serial queue.

struct ASRWord {
    let text: String
    let start: Double
    let end: Double
    /// Written without a space before it (Chinese characters, line breaks).
    let join: Bool
}

enum ASREvent {
    /// Final words, appended to the transcript.
    case commit([ASRWord])
    /// Words that may still change; each partial replaces the previous one.
    case partial(String)
}

struct ASRError: Error, CustomStringConvertible {
    let description: String
}

func joinWords(_ words: [ASRWord]) -> String {
    var out = ""
    for w in words {
        if !out.isEmpty && !w.join && !out.hasSuffix("\n") { out += " " }
        out += w.text
    }
    return out.trimmingCharacters(in: .whitespacesAndNewlines)
}

private func parseWords(_ any: Any?) -> [ASRWord] {
    guard let arr = any as? [[String: Any]] else { return [] }
    return arr.compactMap { d in
        guard let text = d["text"] as? String else { return nil }
        return ASRWord(
            text: text,
            start: (d["start"] as? NSNumber)?.doubleValue ?? 0,
            end: (d["end"] as? NSNumber)?.doubleValue ?? 0,
            join: (d["join"] as? Bool) ?? false)
    }
}

private func parseJSON(_ cstr: UnsafePointer<CChar>?) -> Any? {
    guard let cstr else { return nil }
    let data = Data(bytes: cstr, count: strlen(cstr))
    return try? JSONSerialization.jsonObject(with: data)
}

/// A loaded recognizer (.tzf) with its Silero VAD. About 120 MiB of RAM each.
final class ASRModel {
    let ptr: OpaquePointer
    let languages: [String]

    init(asrPath: String, vadPath: String, threads: UInt32) throws {
        var err = [CChar](repeating: 0, count: 512)
        guard let p = tinyasr_load_file(asrPath, vadPath, &err, err.count) else {
            throw ASRError(description: "Could not load model: \(String(cString: err))")
        }
        ptr = p
        tinyasr_set_threads(p, threads)
        var langs: [String] = []
        for i in 0..<tinyasr_lang_count(p) {
            if let c = tinyasr_lang(p, i) { langs.append(String(cString: c)) }
        }
        languages = langs
    }

    /// Only while no recognizer of this model is running.
    func setThreads(_ threads: UInt32) {
        tinyasr_set_threads(ptr, threads)
    }

    deinit { tinyasr_free(ptr) }
}

protocol Recognizer: AnyObject {
    func push(_ samples: UnsafeBufferPointer<Float>) -> [ASREvent]
    func finish() -> [ASREvent]
}

/// Sentence-by-sentence recognition (the library's "file" mode fed as audio arrives): one full-context decode per
/// sentence, at most 20 s per piece. Cheapest on battery and bounded in memory, so it is the all-day default.
final class SentenceRecognizer: Recognizer {
    private let model: ASRModel
    private var f: OpaquePointer?

    init(model: ASRModel, lang: String) throws {
        self.model = model
        var err = [CChar](repeating: 0, count: 512)
        guard let p = tinyasr_file_new(model.ptr, lang, 0, &err, err.count) else {
            throw ASRError(description: "Could not start recognition (\(lang)): \(String(cString: err))")
        }
        f = p
    }

    deinit { tinyasr_file_free(f) }

    private func drain() -> [ASREvent] {
        var out: [ASREvent] = []
        while let c = tinyasr_file_next(f) {
            let words = parseWords(parseJSON(c))
            if !words.isEmpty { out.append(.commit(words)) }
        }
        return out
    }

    func push(_ samples: UnsafeBufferPointer<Float>) -> [ASREvent] {
        guard samples.count > 0 else { return [] }
        tinyasr_file_push(f, samples.baseAddress, samples.count)
        return drain()
    }

    func finish() -> [ASREvent] {
        tinyasr_file_finish(f)
        return drain()
    }
}

/// Word-by-word recognition (the library's live session, low-CPU setting): a streaming pass plus re-decodes of the
/// open sentence. Nicer to watch, several times the CPU of SentenceRecognizer.
final class LiveRecognizer: Recognizer {
    private let model: ASRModel
    private var s: OpaquePointer?

    init(model: ASRModel, lang: String) throws {
        self.model = model
        var err = [CChar](repeating: 0, count: 512)
        guard let p = tinyasr_session_new(model.ptr, lang, nil, 0, 1, &err, err.count) else {
            throw ASRError(description: "Could not start recognition (\(lang)): \(String(cString: err))")
        }
        s = p
    }

    deinit { tinyasr_session_free(s) }

    private func parse(_ c: UnsafePointer<CChar>?) -> [ASREvent] {
        guard let events = parseJSON(c) as? [[String: Any]] else { return [] }
        var out: [ASREvent] = []
        for e in events {
            switch e["type"] as? String {
            case "commit":
                let words = parseWords(e["words"])
                if !words.isEmpty { out.append(.commit(words)) }
            case "partial":
                out.append(.partial(joinWords(parseWords(e["open"]) + parseWords(e["tail"]))))
            default:
                break // "eou" is informational; "replace" only happens with tinypar, which is not loaded
            }
        }
        return out
    }

    func push(_ samples: UnsafeBufferPointer<Float>) -> [ASREvent] {
        guard samples.count > 0 else { return [] }
        return parse(tinyasr_session_push(s, samples.baseAddress, samples.count))
    }

    func finish() -> [ASREvent] {
        parse(tinyasr_session_finish(s))
    }
}

/// Spoken language identification (tinylid), hearing only what Silero VAD calls speech.
final class LanguageID {
    private let ptr: OpaquePointer
    private let languages: [String]

    init(modelPath: String, vadPath: String) throws {
        guard let data = FileManager.default.contents(atPath: modelPath),
              let vad = FileManager.default.contents(atPath: vadPath) else {
            throw ASRError(description: "Language-ID model files are missing")
        }
        let p: OpaquePointer? = data.withUnsafeBytes { tinylid_load($0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        guard let p else { throw ASRError(description: "tinylid.bin is not a valid model") }
        let rc: Int32 = vad.withUnsafeBytes { tinylid_set_vad(p, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        guard rc == 0 else {
            tinylid_free(p)
            throw ASRError(description: "silero_vad.onnx was rejected by tinylid")
        }
        ptr = p
        languages = (0..<tinylid_num_languages(p)).map { i in
            tinylid_language(p, i).map { String(cString: $0) } ?? ""
        }
    }

    deinit { tinylid_free(ptr) }

    /// The probability of each candidate language for the speech in the audio (music, noise and silence are left
    /// out first), or nil when there is less than `minSpeech` seconds of speech. A language that is not a candidate
    /// gives its probability to a close candidate if it has one (Urdu to Hindi), so the values need not sum to 1.
    func probabilities(_ samples: [Float], among candidates: [String], minSpeech: Double) -> [String: Float]? {
        var speech = [Float](repeating: 0, count: samples.count)
        let n = tinylid_speech(ptr, samples, samples.count, &speech)
        guard n > 0, Double(n) / 16000 >= minSpeech else { return nil }
        var probs = [Float](repeating: 0, count: languages.count)
        guard tinylid_predict(ptr, speech, Int(n), 16000, 0, &probs) == 0 else { return nil }
        var restricted = [Float](repeating: 0, count: languages.count)
        guard tinylid_restrict(ptr, probs, candidates.joined(separator: ","), &restricted) == 0 else { return nil }
        var out: [String: Float] = [:]
        for c in candidates {
            if let i = languages.firstIndex(of: c) { out[c] = restricted[i] }
        }
        return out.isEmpty ? nil : out
    }
}
