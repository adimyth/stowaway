import Foundation

/// One recording as the question is put to it.
struct AskDocument {
    struct Line {
        let time: Date
        let speaker: String?
        let text: String
    }
    let name: String
    let title: String
    let start: Date
    let summary: SummaryText?
    let lines: [Line]
}

/// A line the answer was drawn from.
struct AskSource: Identifiable, Equatable {
    let session: String
    let title: String
    let time: Date
    let text: String
    var id: String { "\(session)-\(time.timeIntervalSince1970)" }
}

struct AskAnswer: Equatable {
    var text = ""
    var sources: [AskSource] = []
    var model = ""
    var seconds = 0.0
}

/// Answers a question from one recording or from all of them, with a language model on the phone. What the model
/// is shown is chosen here: the whole transcript when it fits, otherwise the summaries and the lines that share
/// words with the question.
enum Asker {
    static func system(today: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEEE d MMMM yyyy"
        return """
        You answer questions about the user's own recorded conversations, from machine transcripts that contain \
        recognition mistakes and may mix English and Hindi. "Me" is the user. Use only what is given below; if the \
        answer is not there, say that it does not come up in the recordings. Never invent names, numbers or decisions. \
        Answer in plain English, in a few sentences or a short list. Begin each point with the fact itself, never \
        with where it comes from. End each point with the time it was said, in brackets, like (19:32). Put the \
        recording's name in the brackets too only when the answer draws on more than one recording; otherwise do \
        not mention the recording's name or the date at all. Today is \(f.string(from: today)).
        """
    }

    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm:ss"
        return f
    }()
    private static let day: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE d MMM yyyy, HH:mm"
        return f
    }()

    private static let common: Set<String> = [
        "the", "and", "for", "are", "was", "were", "what", "when", "where", "who", "whom", "which", "why", "how", "did",
        "does", "do", "is", "it", "in", "on", "of", "to", "a", "an", "we", "i", "me", "my", "our", "you", "your", "they",
        "them", "that", "this", "these", "those", "with", "about", "from", "any", "all", "have", "has", "had", "say",
        "said", "tell", "told", "talk", "talked", "there", "their", "been", "will", "would", "could", "should", "can",
        "at", "by", "or", "as", "be", "but", "not", "so", "if", "than", "then", "into", "out", "up", "get", "got",
        "meeting", "meetings", "recording", "recordings", "conversation", "conversations", "discuss", "discussed",
        "mention", "mentioned", "anything", "something", "please", "give", "list", "summarise", "summarize",
    ]

    /// The words of a question worth looking for.
    static func terms(of question: String) -> [String] {
        var out: [String] = []
        for word in question.lowercased().split(whereSeparator: { !($0.isLetter || $0.isNumber) }) {
            let w = String(word)
            let ascii = w.unicodeScalars.allSatisfy { $0.value < 0x80 }
            if common.contains(w) || (ascii && w.count < 3) || w.count < 2 { continue }
            // "prices" finds "price" and "pricing"
            let stem = ascii && w.count > 5 ? String(w.prefix(w.count - 2)) : (ascii && w.count > 3 && w.hasSuffix("s") ? String(w.dropLast()) : w)
            if !out.contains(stem) { out.append(stem) }
        }
        return out
    }

    private struct Hit {
        let doc: Int
        let line: Int
        var score: Double
    }

    private static func show(_ line: AskDocument.Line) -> String {
        "[\(clock.string(from: line.time))] \(line.speaker.map { $0 + ": " } ?? "")\(line.text)"
    }

    private static func header(_ d: AskDocument) -> String {
        "### \(d.title) (\(day.string(from: d.start)))"
    }

    private static func about(_ d: AskDocument) -> String {
        guard let s = d.summary else { return "" }
        var out = s.summary
        if !s.points.isEmpty { out += "\nKey points: " + s.points.joined(separator: "; ") }
        if !s.todos.isEmpty { out += "\nTo-dos: " + s.todos.joined(separator: "; ") }
        return out
    }

    /// What the model is shown for this question, and the lines it was most likely drawn from.
    static func context(question: String, documents: [AskDocument], budget: Int, count: (String) -> Int) -> (text: String, sources: [AskSource]) {
        let terms = terms(of: question)
        // how telling each word is: rare words count for more
        var hits: [Hit] = []
        var seen = [Int](repeating: 0, count: terms.count)
        var lineTerms: [[(Int, Int, [Int])]] = []
        var total = 0
        for (d, doc) in documents.enumerated() {
            var rows: [(Int, Int, [Int])] = []
            for (l, line) in doc.lines.enumerated() {
                total += 1
                let low = line.text.lowercased()
                let found = terms.indices.filter { low.contains(terms[$0]) }
                if !found.isEmpty {
                    rows.append((d, l, found))
                    for t in found { seen[t] += 1 }
                }
            }
            lineTerms.append(rows)
        }
        for rows in lineTerms {
            for (d, l, found) in rows {
                let score = found.reduce(0.0) { $0 + log(Double(total + 1) / Double(seen[$1] + 1)) + 1 }
                hits.append(Hit(doc: d, line: l, score: score * (1 + 0.5 * Double(found.count - 1))))
            }
        }
        hits.sort { $0.score > $1.score }
        let sources = hits.prefix(5).map { h -> AskSource in
            let doc = documents[h.doc]
            return AskSource(session: doc.name, title: doc.title, time: doc.lines[h.line].time, text: doc.lines[h.line].text)
        }

        // one recording that fits whole: nothing to choose
        if documents.count == 1, let doc = documents.first {
            let whole = header(doc) + "\n" + doc.lines.map(show).joined(separator: "\n")
            if count(whole) <= budget { return (whole, Array(sources)) }
        }

        var used = 0
        var blocks: [String] = []
        // what each recording was about, the ones the question touches first, then the newest
        var docScore = [Double](repeating: 0, count: documents.count)
        for h in hits { docScore[h.doc] += h.score }
        for (d, doc) in documents.enumerated() {
            let low = (doc.title + " " + about(doc)).lowercased()
            docScore[d] += Double(terms.filter { low.contains($0) }.count) * 4
        }
        let order = documents.indices.sorted {
            docScore[$0] != docScore[$1] ? docScore[$0] > docScore[$1] : documents[$0].start > documents[$1].start
        }
        let aboutRoom = hits.isEmpty ? budget : budget * 45 / 100
        var described: Set<Int> = []
        for d in order {
            let block = header(documents[d]) + "\n" + about(documents[d])
            let n = count(block) + 2
            if used + n > aboutRoom { continue }
            blocks.append(block)
            described.insert(d)
            used += n
        }

        // then the lines that share words with the question, each with the line before and after it
        var chosen: [Int: Set<Int>] = [:]
        for h in hits {
            let doc = documents[h.doc]
            var want: [Int] = []
            for l in [h.line - 1, h.line, h.line + 1] where l >= 0 && l < doc.lines.count && !(chosen[h.doc]?.contains(l) ?? false) {
                want.append(l)
            }
            let n = want.reduce(0) { $0 + count(show(doc.lines[$1])) + 1 } + (chosen[h.doc] == nil ? count(header(doc)) + 8 : 0)
            if used + n > budget { continue }
            chosen[h.doc, default: []].formUnion(want)
            used += n
        }
        // a general question ("what are my to-dos?") shares no words with any line: the transcript from the start then
        if hits.isEmpty, let d = order.first, documents.count == 1 || described.isEmpty {
            var lines: [Int] = []
            for l in documents[d].lines.indices {
                let n = count(show(documents[d].lines[l])) + 1
                if used + n > budget { break }
                lines.append(l)
                used += n
            }
            chosen[d] = Set(lines)
        }
        for d in order where chosen[d] != nil {
            let doc = documents[d]
            let lines = chosen[d]!.sorted().map { show(doc.lines[$0]) }.joined(separator: "\n")
            blocks.append("Lines from \"\(doc.title)\" (\(day.string(from: doc.start))):\n\(lines)")
        }
        return (blocks.joined(separator: "\n\n"), Array(sources))
    }

    static func prompt(question: String, context: String, several: Bool) -> String {
        """
        \(several ? "These are the user's recordings: what each was about, and the lines closest to the question." : "This is one of the user's recordings.")

        \(context)

        Question: \(question)
        """
    }

    /// `onProgress`: the answer as far as it is written (empty while the model reads).
    static func answer(question: String, documents: [AskDocument], with model: TextModel, today: Date = Date(),
                       onProgress: (String) -> Void) throws -> AskAnswer {
        let began = Date()
        let system = system(today: today)
        let answerRoom = 450
        let fixed = model.count(system) + model.count(prompt(question: question, context: "", several: true)) + 48
        var share = 1.0
        while true {
            let budget = Int(Double(model.contextTokens - fixed - answerRoom) * share)
            guard budget > 200 else { throw SummaryError(message: "The question is too long for the model.") }
            let (context, sources) = context(question: question, documents: documents, budget: budget, count: model.count)
            do {
                let raw = try model.answer(system: system, user: prompt(question: question, context: context, several: documents.count > 1),
                                           maxTokens: answerRoom) { _, written in onProgress(written) }
                let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                // an answer that says it is not there has nothing to point at
                let low = text.lowercased()
                let absent = ["does not come up", "do not come up", "doesn't come up", "not mentioned", "no information",
                              "do not have information", "does not appear", "not in the recording", "no mention", "not discussed"].contains { low.contains($0) }
                return AskAnswer(text: text, sources: absent ? [] : Array(sources.prefix(3)),
                                 model: model.name, seconds: Date().timeIntervalSince(began))
            } catch let error as SummaryError where error.message == SummaryError.tooLong.message && share > 0.3 {
                share *= 0.6
            }
        }
    }
}
