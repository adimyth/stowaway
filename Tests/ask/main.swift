import Foundation
import AppKit

// asktest ask <model.gguf> <contextTokens> "<question>" <transcript.txt>[=Title] ...   (a summary.json next to a transcript is used)
// asktest fix <model.gguf> <contextTokens> <transcript.txt>                              (prints the model's corrected lines)
let args = CommandLine.arguments
guard args.count >= 5 else { print("usage: asktest ask|fix <model.gguf> <contextTokens> ..."); exit(2) }
let ctx = Int(args[3]) ?? 8192

func lines(of path: String) throws -> [String] {
    try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n").map(String.init)
        .filter { $0.hasPrefix("[") && !$0.contains("] -- ") }
}

/// The Mac's own spelling dictionary, standing in for the phone's.
func isWord(_ word: String) -> Bool {
    // American or British spelling: both are words
    ["en", "en_GB"].contains { NSSpellChecker.shared.checkSpelling(of: word, startingAt: 0, language: $0, wrap: false,
                                                                   inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound }
}

func run() throws {
    if args[1] == "suspects" || args[1] == "words" {
        // asktest suspects|words <model.gguf> <ctx> <transcript.txt>: the words that would be asked about, and what becomes of them
        var rows: [(text: String, lang: String?)] = []
        var lang: String? = nil
        for line in try lines(of: args[4]) {
            guard let close = line.firstIndex(of: "]") else { continue }
            var said = String(line[line.index(after: close)...]).trimmingCharacters(in: .whitespaces)
            if said.hasPrefix("("), let end = said.firstIndex(of: ")"), said.distance(from: said.startIndex, to: end) <= 4 {
                lang = String(said[said.index(after: said.startIndex)..<end])
                said = String(said[said.index(after: end)...]).trimmingCharacters(in: .whitespaces)
            }
            rows.append((said, lang))
        }
        let asked = Corrector.suspects(in: rows, isWord: isWord)
        let total = rows.reduce(0) { $0 + Corrector.words(in: $1.text).count }
        print("\(rows.count) lines, \(total) words in Latin letters, \(asked.count) to ask about")
        if args[1] == "suspects" {
            print(asked.map(\.word).joined(separator: ", "))
            return
        }
        let model = try LanguageModel(path: args[2], contextTokens: ctx, gpu: true, threads: 6)
        let t = Date()
        var taken = 0
        for suspect in asked {
            let sentence = rows[suspect.line].text
            let one = [(text: sentence, lang: rows[suspect.line].lang)]
            _ = one
            let close = Array((NSSpellChecker.shared.guesses(forWordRange: NSRange(location: 0, length: (suspect.word as NSString).length),
                              in: suspect.word, language: "en", inSpellDocumentWithTag: 0) ?? []).prefix(6))
            let hints = args.contains("--hints") ? close : []
            let reply = try model.answer(system: Corrector.system,
                                         user: Corrector.prompt(sentence: sentence, before: suspect.line > 0 ? rows[suspect.line - 1].text : nil, word: suspect.word, close: hints),
                                         maxTokens: 12) { _, _ in }
            let new = Corrector.reading(LanguageModelText.plain(reply))
            let ok = new.map { Corrector.accepts(old: suspect.word, new: $0, close: hints, isWord: isWord) } ?? false
            if ok { taken += 1 }
            var near = sentence
            if let r = sentence.range(of: suspect.word) {
                let a = sentence.index(r.lowerBound, offsetBy: -40, limitedBy: sentence.startIndex) ?? sentence.startIndex
                let b = sentence.index(r.upperBound, offsetBy: 40, limitedBy: sentence.endIndex) ?? sentence.endIndex
                near = String(sentence[a..<b])
            }
            print("\(ok ? "TAKEN " : "left  ") \(suspect.word) -> \(new ?? "SAME")  [\(close.prefix(4).joined(separator: " "))] | …\(near)…")
        }
        print(String(format: "\n%d of %d taken, %.1f s (%.2f s a word)", taken, asked.count, Date().timeIntervalSince(t),
                     Date().timeIntervalSince(t) / Double(max(1, asked.count))))
        return
    }
    let model = try LanguageModel(path: args[2], contextTokens: ctx, gpu: true, threads: 6)
    if args[1] == "fix" {
        let text = try lines(of: args[4]).joined(separator: "\n")
        let system = """
        You correct machine transcripts of speech. Fix only words that were clearly misheard, using the words around \
        them. Keep every line, its time and its speaker label exactly. Keep Hindi in Devanagari and English in Latin \
        letters. Do not translate, summarise, add or remove anything. If a line is fine, repeat it unchanged.
        """
        let t = Date()
        let out = try model.answer(system: system, user: "Correct this transcript and return it in the same format:\n\n\(text)",
                                   maxTokens: model.count(text) + 200) { _, _ in }
        print(out.trimmingCharacters(in: .whitespacesAndNewlines))
        print(String(format: "\n(%.1f s for %d tokens of transcript)", Date().timeIntervalSince(t), model.count(text)))
        return
    }
    let stamp = DateFormatter()
    stamp.dateFormat = "HH:mm:ss"
    var documents: [AskDocument] = []
    for (i, spec) in args[5...].enumerated() {
        let parts = spec.split(separator: "=", maxSplits: 1).map(String.init)
        let url = URL(fileURLWithPath: parts[0])
        let day = Calendar.current.startOfDay(for: Date()).addingTimeInterval(Double(-i) * 86400)
        var rows: [AskDocument.Line] = []
        for line in try lines(of: parts[0]) {
            guard let close = line.firstIndex(of: "]") else { continue }
            let clockText = String(line[line.index(after: line.startIndex)..<close])
            guard let t = stamp.date(from: clockText) else { continue }
            let c = Calendar.current.dateComponents([.hour, .minute, .second], from: t)
            let seconds: Int = (c.hour ?? 0) * 3600 + (c.minute ?? 0) * 60 + (c.second ?? 0)
            let time: Date = day.addingTimeInterval(Double(seconds))
            let said = String(line[line.index(after: close)...]).trimmingCharacters(in: .whitespaces)
            rows.append(AskDocument.Line(time: time, speaker: nil, text: said))
        }
        let summary = SummaryStore.read(in: url.deletingLastPathComponent())
        let title = parts.count > 1 ? parts[1] : (summary?.title ?? url.deletingPathExtension().lastPathComponent)
        documents.append(AskDocument(name: "doc\(i)", title: title, start: rows.first?.time ?? day, summary: summary, lines: rows))
    }
    let question = args[4]
    let fixed = model.count(Asker.system(today: Date())) + 500
    let (context, _) = Asker.context(question: question, documents: documents, budget: model.contextTokens - fixed, count: model.count)
    print("terms: \(Asker.terms(of: question)); context \(model.count(context)) tokens of \(model.contextTokens)")
    let answer = try Asker.answer(question: question, documents: documents, with: model) { _ in }
    print("\nQ: \(question)\nA: \(answer.text)\n")
    for s in answer.sources { print("  source: \(s.title) \(stamp.string(from: s.time))  \(s.text.prefix(70))") }
    print(String(format: "(%.1f s)", answer.seconds))
}
try run()
