import Foundation
#if canImport(llama)
import llama
#endif

/// What is written about a recording: a title, a short summary, the points made and what is to be done.
struct SummaryText: Equatable {
    var title = ""
    var summary = ""
    var points: [String] = []
    var todos: [String] = []
    var model = ""
    var created = Date()
    /// How long the phone took to write it.
    var seconds = 0.0

    var isEmpty: Bool { summary.isEmpty && points.isEmpty && todos.isEmpty }
}

/// `summary.json` in a recording's folder.
enum SummaryStore {
    static func url(in directory: URL) -> URL { directory.appendingPathComponent("summary.json") }

    static func read(in directory: URL) -> SummaryText? {
        guard let data = try? Data(contentsOf: url(in: directory)),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var s = SummaryText()
        s.title = o["title"] as? String ?? ""
        s.summary = o["summary"] as? String ?? ""
        s.points = o["points"] as? [String] ?? []
        s.todos = o["todos"] as? [String] ?? []
        s.model = o["model"] as? String ?? ""
        s.seconds = o["seconds"] as? Double ?? 0
        if let t = o["created"] as? String, let d = ISO8601DateFormatter().date(from: t) { s.created = d }
        return s.isEmpty ? nil : s
    }

    static func write(_ s: SummaryText, in directory: URL) throws {
        let o: [String: Any] = [
            "title": s.title, "summary": s.summary, "points": s.points, "todos": s.todos,
            "model": s.model, "created": ISO8601DateFormatter().string(from: s.created), "seconds": s.seconds,
        ]
        try JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys])
            .write(to: url(in: directory), options: .atomic)
    }

    static func remove(in directory: URL) {
        try? FileManager.default.removeItem(at: url(in: directory))
    }
}

struct SummaryError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    static let cancelled = SummaryError(message: "Stopped.")
    /// The question did not fit in what the model can read at once.
    static let tooLong = SummaryError(message: "The recording is too long for the summary model.")
}

/// A language model that runs on the phone: the one built into iOS, or a model file run with llama.cpp.
/// Not thread-safe: use from one queue.
protocol TextModel: AnyObject {
    /// How much the model can read and write in one go, in its own tokens.
    var contextTokens: Int { get }
    var name: String { get }
    /// Set from any thread to stop the work in progress.
    var cancelled: Bool { get set }
    /// How many tokens a text takes (an estimate where the model has no way to count).
    func count(_ text: String) -> Int
    /// Runs the model on one question and returns its whole answer. `onProgress` gets 0...1 while reading and
    /// the text so far while writing.
    func answer(system: String, user: String, maxTokens: Int, onProgress: (Double, String) -> Void) throws -> String
}

/// The words the model is given, and how its answer is read. No model needed: this part runs anywhere.
enum SummaryPrompt {
    static let system = """
    You write notes from machine transcripts of spoken conversations. The transcript may mix languages \
    and contains recognition mistakes. Where a line names its speaker, "Me" is the owner of the phone and the \
    other labels are guesses that can be wrong; many lines have no speaker. Use only what the transcript supports. Never \
    invent names, numbers or decisions. Write in plain English.
    """

    /// The whole transcript, or the notes made from its parts, into the final answer.
    static func final(_ text: String, fromNotes: Bool) -> String {
        """
        \(fromNotes ? "These are notes made from consecutive parts of one recording." : "This is the transcript of one recording. Each line starts with its clock time.")

        \(text)

        Write exactly these four sections and nothing else:

        TITLE: a specific title of at most six words saying what this conversation was about
        SUMMARY: three to five sentences on what was discussed and what was concluded
        KEY POINTS:
        - the facts, numbers, prices, dates and decisions that were stated, one per line, at most eight
        TO-DOS:
        - things someone said they will do or asked to be done, one per line, with who if it is clear. Write "- None" if there are none.
        """
    }

    /// One part of a long transcript, into notes for the final pass.
    static func notes(_ text: String, part: Int, of parts: Int) -> String {
        """
        This is part \(part) of \(parts) of the transcript of one recording. Each line starts with its clock time.

        \(text)

        Write notes on this part in at most ten lines and 200 words: what was discussed, the facts, numbers, prices, \
        dates and decisions that were stated, with who or what each is about, and anything someone said they will do \
        or asked to be done. Plain lines starting with "- ". Nothing else.
        """
    }

    /// What a model that fills in the four fields itself is asked (its fields carry their own descriptions).
    static func material(_ text: String, fromNotes: Bool) -> String {
        """
        \(fromNotes ? "These are notes made from consecutive parts of one recording, in order." : "This is the transcript of one recording. Each line starts with its clock time.")

        \(text)

        Summarise the whole recording, from its beginning to its end, not only how it starts. Say who and what each \
        point is about. Leave out anything you are not sure of.
        """
    }

    /// One part of a long recording, for a model that fills in fields.
    static func part(_ text: String, part: Int, of parts: Int) -> String {
        """
        This is part \(part) of \(parts) of the transcript of one recording. Each line starts with its clock time. \
        The transcript has recognition mistakes; a line that makes no sense is one of them and is to be ignored.

        \(text)

        Pick out what matters most in this part. Use only what these lines say.
        """
    }

    /// The points of all parts, for the title and the summary.
    static func overview(_ points: [String]) -> String {
        """
        These are the main points of one recording, in the order they were said:

        \(points.map { "- " + $0 }.joined(separator: "\n"))

        Write the title and the summary of the whole recording from these points only.
        """
    }

    /// Limits no model is trusted to keep: no repeats, at most eight key points and eight to-dos.
    static func tidy(_ text: SummaryText) -> SummaryText {
        func unique(_ lines: [String], most: Int) -> [String] {
            var seen: Set<String> = []
            var out: [String] = []
            for line in lines {
                let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
                let key = t.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". "))
                if t.isEmpty || seen.contains(key) { continue }
                seen.insert(key)
                out.append(t)
                if out.count == most { break }
            }
            return out
        }
        var out = text
        out.points = unique(text.points, most: 8)
        out.todos = unique(text.todos, most: 8)
        out.title = out.title.trimmingCharacters(in: CharacterSet(charactersIn: " .\"“”"))
        if out.title.count > 60 { out.title = String(out.title.prefix(60)) }
        // a summary that says the same sentences twice
        let sentences = out.summary.split(separator: ". ").map(String.init)
        var kept: [String] = []
        for s in sentences where !kept.contains(where: { $0 == s || ($0.count > 20 && $0.hasPrefix(s)) }) { kept.append(s) }
        if kept.count < sentences.count { out.summary = kept.joined(separator: ". ") }
        return out
    }

    /// Reads the four sections out of the model's answer, forgiving about decoration.
    static func parse(_ raw: String) -> SummaryText {
        var text = raw
        // the end of a thought whose beginning was not kept: the answer is what follows it
        for close in ["<channel|>", "</think>"] {
            if let b = text.range(of: close, options: .backwards), text.range(of: close == "</think>" ? "<think>" : "<|channel>") == nil {
                text = String(text[b.upperBound...])
            }
        }
        // reasoning some models put first
        while let a = text.range(of: "<think>"), let b = text.range(of: "</think>"), a.lowerBound < b.lowerBound {
            text.removeSubrange(a.lowerBound..<b.upperBound)
        }
        var out = SummaryText()
        enum Part { case none, title, summary, points, todos }
        var part = Part.none
        var summary: [String] = []

        func clean(_ s: Substring) -> String {
            var t = s.trimmingCharacters(in: .whitespaces)
            t = t.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "")
            while let f = t.first, "#-*•–—·>".contains(f) || f == " " { t.removeFirst() }
            if let dot = t.firstIndex(of: "."), t.distance(from: t.startIndex, to: dot) <= 2,
               t[t.startIndex..<dot].allSatisfy(\.isNumber) {
                t = String(t[t.index(after: dot)...])
            }
            return t.trimmingCharacters(in: CharacterSet(charactersIn: " \t\"“”"))
        }

        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let c = clean(line)
            if c.isEmpty { continue }
            let upper = c.uppercased()
            var rest: String?
            for (name, p) in [("TITLE", Part.title), ("SUMMARY", .summary), ("KEY POINTS", .points),
                              ("TO-DOS", .todos), ("TO DOS", .todos), ("TODOS", .todos), ("ACTION ITEMS", .todos)] {
                if upper.hasPrefix(name) {
                    let after = c.dropFirst(name.count).trimmingCharacters(in: .whitespaces)
                    if after.isEmpty || after.hasPrefix(":") {
                        part = p
                        rest = String(after.drop { $0 == ":" }).trimmingCharacters(in: .whitespaces)
                    }
                    break
                }
            }
            let content = rest ?? c
            if content.isEmpty { continue }
            switch part {
            case .none: break
            case .title: if out.title.isEmpty { out.title = content }
            case .summary: summary.append(content)
            case .points: out.points.append(content)
            case .todos:
                let low = content.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". "))
                if !["none", "none stated", "no to-dos", "n/a", "nothing"].contains(low) { out.todos.append(content) }
            }
        }
        out.summary = summary.joined(separator: " ")
        return tidy(out)
    }
}

/// Lets a hot phone cool between pieces of work: waits while iOS reports serious heat, for at most `most` seconds.
enum Heat {
    static func coolDown(most: Double = 20, cancelled: () -> Bool) {
        let began = Date()
        while ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue,
              Date().timeIntervalSince(began) < most, !cancelled() {
            Thread.sleep(forTimeInterval: 0.5)
        }
    }
}

/// A model that can be made to fill in the summary's fields, with limits it cannot break.
protocol StructuredSummaryModel: TextModel {
    /// A recording short enough to be read at once.
    func structuredSummary(system: String, user: String) throws -> SummaryText
    /// One part of a longer one: its one to three most important points, and any to-dos in it.
    func structuredPart(system: String, user: String) throws -> (points: [String], todos: [String])
    /// The title and summary, from the points of all parts.
    func structuredOverview(system: String, user: String) throws -> (title: String, summary: String)
}

#if canImport(llama)

/// A language model file, loaded for as long as this object lives. Not thread-safe: use from one queue.
final class LanguageModel: TextModel {
    private let model: OpaquePointer
    private let context: OpaquePointer
    private let vocab: OpaquePointer
    private let template: String
    let contextTokens: Int
    let name: String
    /// Set from any thread to stop the work in progress.
    var cancelled = false

    private static var started = false

    init(path: String, contextTokens: Int, gpu: Bool, threads: Int) throws {
        if !Self.started {
            llama_log_set({ _, _, _ in }, nil)
            llama_backend_init()
            Self.started = true
        }
        var mp = llama_model_default_params()
        mp.n_gpu_layers = gpu ? 999 : 0
        guard let model = llama_model_load_from_file(path, mp) else {
            throw SummaryError(message: "The summary model could not be opened.")
        }
        var cp = llama_context_default_params()
        let trained = Int(llama_model_n_ctx_train(model))
        let n = min(contextTokens, trained > 0 ? trained : contextTokens)
        cp.n_ctx = UInt32(n)
        cp.n_batch = 512
        cp.n_threads = Int32(threads)
        cp.n_threads_batch = Int32(threads)
        guard let context = llama_init_from_model(model, cp) else {
            llama_model_free(model)
            throw SummaryError(message: "There is not enough free memory for the summary model right now.")
        }
        self.model = model
        self.context = context
        self.vocab = llama_model_get_vocab(model)
        self.contextTokens = Int(llama_n_ctx(context))
        self.template = llama_model_chat_template(model, nil).map { String(cString: $0) } ?? ""
        self.name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        llama_set_abort_callback(context, { data in
            guard let data else { return false }
            return Unmanaged<LanguageModel>.fromOpaque(data).takeUnretainedValue().cancelled
        }, Unmanaged.passUnretained(self).toOpaque())
    }

    deinit {
        llama_free(context)
        llama_model_free(model)
    }

    func tokens(_ text: String, special: Bool = false) -> [llama_token] {
        let bytes = Int32(text.utf8.count)
        var out = [llama_token](repeating: 0, count: Int(bytes) + 16)
        var n = llama_tokenize(vocab, text, bytes, &out, Int32(out.count), special, special)
        if n < 0 {
            out = [llama_token](repeating: 0, count: Int(-n))
            n = llama_tokenize(vocab, text, bytes, &out, Int32(out.count), special, special)
        }
        return Array(out.prefix(Int(max(0, n))))
    }

    func count(_ text: String) -> Int { tokens(text).count }

    /// The conversation in the form this model was trained on.
    private func prompt(system: String, user: String) -> String {
        if template.contains("<|im_start|>") {
            // ChatML (Qwen and others); an empty think block switches reasoning off where the model has it
            let think = template.contains("<think>") ? "<think>\n\n</think>\n\n" : ""
            return "<|im_start|>system\n\(system)<|im_end|>\n<|im_start|>user\n\(user)<|im_end|>\n<|im_start|>assistant\n\(think)"
        }
        if template.contains("<start_of_turn>") {
            return "<start_of_turn>user\n\(system)\n\n\(user)<end_of_turn>\n<start_of_turn>model\n"
        }
        if template.contains("<|turn>") {
            return "<|turn>system\n\(system)<turn|>\n<|turn>user\n\(user)<turn|>\n<|turn>model\n"
        }
        return "\(system)\n\n\(user)\n\n"
    }

    /// Runs the model on one question and returns its whole answer. `onProgress` gets 0...1 while reading and
    /// the text so far while writing.
    func answer(system: String, user: String, maxTokens: Int, onProgress: (Double, String) -> Void) throws -> String {
        var input = tokens(prompt(system: system, user: user), special: true)
        guard input.count + 64 < contextTokens else { throw SummaryError.tooLong }
        llama_memory_clear(llama_get_memory(context), true)
        let params = llama_sampler_chain_default_params()
        guard let sampler = llama_sampler_chain_init(params) else { throw SummaryError(message: "The summary model failed to start.") }
        defer { llama_sampler_free(sampler) }
        llama_sampler_chain_add(sampler, llama_sampler_init_top_k(40))
        llama_sampler_chain_add(sampler, llama_sampler_init_penalties(llama_vocab_n_tokens(vocab), 64, 1.1, 0, 0))
        llama_sampler_chain_add(sampler, llama_sampler_init_top_p(0.9, 1))
        llama_sampler_chain_add(sampler, llama_sampler_init_temp(0.3))
        llama_sampler_chain_add(sampler, llama_sampler_init_dist(1234))

        // read the question
        var at = 0
        let step = 256
        while at < input.count {
            if cancelled { throw SummaryError.cancelled }
            let n = min(step, input.count - at)
            let status = input.withUnsafeMutableBufferPointer { buffer in
                llama_decode(context, llama_batch_get_one(buffer.baseAddress! + at, Int32(n)))
            }
            if status != 0 { throw cancelled ? SummaryError.cancelled : SummaryError(message: "The summary model stopped (\(status)).") }
            at += n
            onProgress(Double(at) / Double(input.count), "")
        }

        // write the answer
        // Gemma 4 now and then reasons first, inside "<|channel>thought ... <channel|>": that is let through
        // without counting against the answer's length, and cut from the answer
        var bytes: [UInt8] = []
        var produced = 0
        var answered = 0
        var thinking = false
        let room = contextTokens - input.count - 8
        var piece = [CChar](repeating: 0, count: 256)
        while answered < maxTokens && produced < min(room, maxTokens + 900) {
            if cancelled { throw SummaryError.cancelled }
            var token = llama_sampler_sample(sampler, context, -1)
            if llama_vocab_is_eog(vocab, token) { break }
            let n = llama_token_to_piece(vocab, token, &piece, Int32(piece.count), 0, false)
            if n > 0 { bytes.append(contentsOf: piece.prefix(Int(n)).map { UInt8(bitPattern: $0) }) }
            produced += 1
            if produced % 4 == 0 || produced < 8 {
                let text = String(decoding: bytes, as: UTF8.self)
                if let open = text.range(of: "<|channel>", options: .backwards) {
                    thinking = text.range(of: "<channel|>", range: open.upperBound..<text.endIndex) == nil
                }
            }
            if !thinking { answered += 1 }
            let status = llama_decode(context, llama_batch_get_one(&token, 1))
            if status != 0 { throw cancelled ? SummaryError.cancelled : SummaryError(message: "The summary model stopped (\(status)).") }
            if produced % 8 == 0 { onProgress(1, Self.withoutThoughts(String(decoding: bytes, as: UTF8.self))) }
        }
        return Self.withoutThoughts(String(decoding: bytes, as: UTF8.self))
    }

    /// The answer without any reasoning the model wrote first.
    static func withoutThoughts(_ raw: String) -> String {
        var text = raw
        // the end of a thought whose beginning was not kept
        if text.range(of: "<|channel>") == nil, let b = text.range(of: "<channel|>", options: .backwards) {
            text = String(text[b.upperBound...])
        }
        for (open, close) in [("<|channel>", "<channel|>"), ("<think>", "</think>")] {
            while let a = text.range(of: open) {
                if let b = text.range(of: close, range: a.upperBound..<text.endIndex) {
                    text.removeSubrange(a.lowerBound..<b.upperBound)
                } else {
                    text.removeSubrange(a.lowerBound..<text.endIndex)
                }
            }
        }
        return text
    }
}

#endif

enum Summarizer {
    /// Title, summary, points and to-dos for a transcript given as "[time] text" lines. A transcript longer than
    /// the model can read at once is read in parts, and the notes on the parts are summarised.
    /// `onProgress`: 0...1 over the whole job, and the answer as far as it is written (empty while reading).
    static func summarize(lines: [String], with model: TextModel, onProgress: (Double, String) -> Void) throws -> SummaryText {
        // a model that can only estimate its tokens may find a part too long after all: smaller parts then
        var share = 1.0
        while true {
            do {
                return try summarize(lines: lines, with: model, share: share, onProgress: onProgress)
            } catch let error as SummaryError where error.message == SummaryError.tooLong.message && share > 0.3 {
                share *= 0.6
            }
        }
    }

    private static func summarize(lines: [String], with model: TextModel, share: Double,
                                  onProgress: (Double, String) -> Void) throws -> SummaryText {
        let overhead = model.count(SummaryPrompt.system) + model.count(SummaryPrompt.final("", fromNotes: false)) + 48
        let answerRoom = 700
        let budget = Int(Double(model.contextTokens - overhead - answerRoom) * share)
        guard budget > 300 else { throw SummaryError(message: "The summary model's memory is too small.") }

        // pack the lines into as few parts as fit
        var parts: [[String]] = [[]]
        var used = 0
        for line in lines {
            let n = model.count(line) + 1
            if used + n > budget && !parts[parts.count - 1].isEmpty {
                parts.append([])
                used = 0
            }
            parts[parts.count - 1].append(line)
            used += n
        }

        var text = parts[0].joined(separator: "\n")
        var fromNotes = false
        if parts.count > 1, let structured = model as? StructuredSummaryModel {
            // A small model that fills in fields: each part gives its own points, written next to the lines they
            // come from, and the key points are chosen from those. Asked for the points of the whole recording
            // from notes, such a model repeats itself and makes things up.
            var perPart: [[String]] = []
            var todos: [String] = []
            for (i, part) in parts.enumerated() {
                onProgress(0.9 * Double(i) / Double(parts.count), "")
                let found = try structured.structuredPart(system: SummaryPrompt.system,
                                                          user: SummaryPrompt.part(part.joined(separator: "\n"), part: i + 1, of: parts.count))
                perPart.append(found.points)
                todos += found.todos
            }
            // the first point of every part, then the second ones, until there are eight; back in spoken order
            var chosen: [(part: Int, rank: Int, text: String)] = []
            for rank in 0..<3 {
                for (i, points) in perPart.enumerated() where rank < points.count { chosen.append((i, rank, points[rank])) }
            }
            // more parts than room: spread over the recording rather than its first eight parts
            let first = chosen.filter { $0.rank == 0 }
            if first.count > 8 {
                chosen = (0..<8).map { first[$0 * first.count / 8] }
            }
            let points = SummaryPrompt.tidy(SummaryText(points: chosen.map(\.text))).points
            let kept = chosen.filter { points.contains($0.text.trimmingCharacters(in: .whitespacesAndNewlines)) }
                .sorted { ($0.part, $0.rank) < ($1.part, $1.rank) }.map(\.text)
            onProgress(0.9, "")
            let overview = try structured.structuredOverview(system: SummaryPrompt.system,
                                                             user: SummaryPrompt.overview(perPart.flatMap { $0.prefix(2) }))
            var out = SummaryText()
            out.title = overview.title
            out.summary = overview.summary
            out.points = kept
            out.todos = todos
            out = SummaryPrompt.tidy(out)
            out.model = model.name
            out.created = Date()
            return out
        }
        if parts.count > 1 {
            // the notes on all parts have to fit in the last question
            let noteRoom = max(120, min(400, budget / parts.count - 24))
            var notes: [String] = []
            for (i, part) in parts.enumerated() {
                if i > 0 { Heat.coolDown { model.cancelled } }
                let step = 0.8 / Double(parts.count)
                let note = try model.answer(system: SummaryPrompt.system,
                                            user: SummaryPrompt.notes(part.joined(separator: "\n"), part: i + 1, of: parts.count),
                                            maxTokens: noteRoom) { read, _ in
                    onProgress((Double(i) + read * 0.7) * step, "")
                }
                notes.append("Part \(i + 1) (\(part.first?.prefix(10) ?? "")):\n\(note.trimmingCharacters(in: .whitespacesAndNewlines))")
            }
            text = notes.joined(separator: "\n\n")
            fromNotes = true
        }
        let base = parts.count > 1 ? 0.8 : 0.0
        if let structured = model as? StructuredSummaryModel {
            onProgress(base + (1 - base) * 0.5, "")
            var out = SummaryPrompt.tidy(try structured.structuredSummary(system: SummaryPrompt.system,
                                                                          user: SummaryPrompt.material(text, fromNotes: fromNotes)))
            out.model = model.name
            out.created = Date()
            return out
        }
        let raw = try model.answer(system: SummaryPrompt.system, user: SummaryPrompt.final(text, fromNotes: fromNotes),
                                   maxTokens: answerRoom) { read, written in
            let done = written.isEmpty ? read * 0.6 : 0.6 + 0.4 * min(1, Double(written.count) / 1500)
            onProgress(base + (1 - base) * done, written)
        }
        var out = SummaryPrompt.parse(raw)
        if out.isEmpty {
            // the sections were not followed: keep what was written rather than nothing
            out.summary = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        out.model = model.name
        out.created = Date()
        return out
    }
}
