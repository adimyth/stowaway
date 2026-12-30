import Foundation

/// One misheard word put right. The transcript itself is never changed: corrections are kept beside it and applied
/// when it is read, so switching them off shows the words exactly as they were first heard.
struct Correction: Codable, Equatable {
    /// The whole sentence as first heard: a correction belongs to this sentence and no other.
    let sentence: String
    let old: String
    let new: String
}

/// Puts right words the recogniser misheard, on a short leash.
///
/// Only a word that is not a word can be changed ("Letest", "clotation"): a real word is never touched, however
/// wrong it may be in its place, and neither is a name, a number or anything not in Latin letters. The language
/// model only suggests what was said; a suggestion is taken when it is made of real words and sounds like what was
/// heard. So the worst a wrong suggestion can do is swap one non-word for a similar-sounding real one.
enum Corrector {
    /// Languages whose sentences are checked: English, and the ones written in another script, where a word in
    /// Latin letters is an English word in the middle of the sentence. A Spanish or French sentence is left alone.
    static let latinLanguages: Set<String> = ["es", "fr", "pt", "de", "id", "it", "ms"]

    struct Suspect: Equatable {
        let line: Int
        let word: String
    }

    static let most = 60

    private static let wordPattern = try! NSRegularExpression(pattern: "[A-Za-z][A-Za-z']*[A-Za-z]|[A-Za-z]")

    static func words(in text: String) -> [(word: String, range: Range<String.Index>)] {
        let ns = text as NSString
        return wordPattern.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap {
            guard let r = Range($0.range, in: text) else { return nil }
            return (String(text[r]), r)
        }
    }

    /// The words worth asking about: not real words, said only once in the recording (a name or a term of the trade
    /// comes back), not written like a name, and not part of a number or an address.
    static func suspects(in lines: [(text: String, lang: String?)], isWord: (String) -> Bool) -> [Suspect] {
        var said: [String: Int] = [:]
        for line in lines {
            for (word, _) in words(in: line.text) { said[word.lowercased(), default: 0] += 1 }
        }
        // names: written with a capital in the middle of a sentence and not in the dictionary ("Pushi", "Abhishek")
        var names: Set<String> = []
        for line in lines {
            for (word, range) in words(in: line.text) where word.count >= 4 && word.first!.isUppercase
                && !startsSentence(range.lowerBound, in: line.text) && !isWord(word.lowercased()) {
                names.insert(String(word.lowercased().prefix(4)))
            }
        }
        var out: [Suspect] = []
        for (i, line) in lines.enumerated() {
            if let lang = line.lang, latinLanguages.contains(lang) { continue }
            let text = line.text
            for (word, range) in words(in: text) {
                let low = word.lowercased()
                guard word.count >= 4, said[low] == 1, !isWord(low), !isWord(word) else { continue }
                // begins like a name heard elsewhere: that name, misheard ("Pushighen", "pushies")
                if names.contains(String(low.prefix(4))) { continue }
                // all capitals is an abbreviation; a capital in the middle of a sentence is a name
                if word == word.uppercased() { continue }
                if word.first!.isUppercase && !startsSentence(range.lowerBound, in: text) { continue }
                // glued to a digit, an @ or a dot: an address or a code
                if let before = text[..<range.lowerBound].last, before.isNumber || "@./_-".contains(before) { continue }
                if let after = text[range.upperBound...].first, after.isNumber || "@_".contains(after) { continue }
                out.append(Suspect(line: i, word: word))
                if out.count >= most { return out }
            }
        }
        return out
    }

    private static func startsSentence(_ index: String.Index, in text: String) -> Bool {
        let before = text[..<index].trimmingCharacters(in: .whitespaces)
        guard let last = before.last else { return true }
        return ".?!।\n".contains(last)
    }

    static let system = """
    A speech recogniser wrote down what someone said and misheard one word, writing something that is not a word. \
    You are given the sentence and that word. Reply with only the word or words that were really said in its place: \
    it sounds almost the same and fits the sentence. Reply SAME if you cannot tell or if it is a name. No explanation.
    """

    static func prompt(sentence: String, before: String?, word: String, close: [String] = []) -> String {
        var out = ""
        if let before, !before.isEmpty { out += "Said just before: \(before.suffix(200))\n" }
        out += "Sentence: \(sentence)\nMisheard word: \(word)\n"
        if !close.isEmpty { out += "Words spelled almost like it: \(close.joined(separator: ", "))\n" }
        out += "Really said:"
        return out
    }

    /// The model's reply, down to the bare words.
    static func reading(_ reply: String) -> String? {
        guard let first = reply.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) })
            .first(where: { !$0.isEmpty }) else { return nil }
        var text = first
        for prefix in ["Really said:", "really said:", "Answer:"] where text.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count))
        }
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: " \"“”‘’'`*.,:;!?()[]"))
        return text.isEmpty || text.uppercased() == "SAME" ? nil : text
    }

    /// Whether a suggestion is taken: one to three real words in Latin letters that sound like what was heard.
    static func accepts(old: String, new: String, close: [String] = [], isWord: (String) -> Bool) -> Bool {
        let parts = new.split(separator: " ").map(String.init)
        guard (1...3).contains(parts.count) else { return false }
        // an abbreviation is not something a word was misheard for
        if new.count > 1 && new == new.uppercased() { return false }
        for part in parts {
            guard part.unicodeScalars.allSatisfy({ ($0.isASCII && $0.properties.isAlphabetic) || $0 == "'" || $0 == "’" }) else { return false }
            guard isWord(part.lowercased()) else { return false }
        }
        let a = Array(letters(old)), b = Array(letters(new))
        guard !a.isEmpty, !b.isEmpty, a != b else { return false }
        // close in letters, and beginning or ending alike: "letest" and "lets", "clotation" and "quotation"
        let far = Double(distance(a, b)) / Double(max(a.count, b.count))
        // one of the dictionary's own near spellings may be a little further off than a free guess
        let limit = close.contains(where: { letters($0) == String(b) }) ? 0.45 : 0.34
        guard far <= limit else { return false }
        return a.first == b.first || a.suffix(3) == b.suffix(3)
    }

    private static func letters(_ text: String) -> String {
        String(text.lowercased().filter { $0.isLetter })
    }

    static func distance(_ a: [Character], _ b: [Character]) -> Int {
        var row = Array(0...b.count)
        for i in 1...max(1, a.count) where i <= a.count {
            var previous = row[0]
            row[0] = i
            for j in 1...max(1, b.count) where j <= b.count {
                let keep = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, previous + (a[i - 1] == b[j - 1] ? 0 : 1))
                previous = keep
            }
        }
        return row[b.count]
    }

    /// Asks the model about every suspect word and returns the corrections that pass.
    static func correct(lines: [(text: String, lang: String?)], with model: TextModel, isWord: (String) -> Bool,
                        guesses: (String) -> [String] = { _ in [] },
                        onProgress: (Double) -> Void = { _ in }) throws -> [Correction] {
        let asked = suspects(in: lines, isWord: isWord)
        var out: [Correction] = []
        for (n, suspect) in asked.enumerated() {
            if model.cancelled { throw SummaryError.cancelled }
            let sentence = lines[suspect.line].text
            let before = suspect.line > 0 ? lines[suspect.line - 1].text : nil
            // a long sentence is cut to the words around the one in question
            let shown = around(suspect.word, in: sentence)
            let close = Array(guesses(suspect.word).prefix(6))
            let reply = try model.answer(system: system,
                                         user: prompt(sentence: shown, before: before, word: suspect.word, close: close),
                                         maxTokens: 12) { _, _ in }
            if let new = reading(LanguageModelText.plain(reply)),
               accepts(old: suspect.word, new: new, close: close, isWord: isWord) {
                out.append(Correction(sentence: sentence, old: suspect.word, new: keepCapital(of: suspect.word, in: new)))
            }
            onProgress(Double(n + 1) / Double(asked.count))
        }
        return out
    }

    private static func around(_ word: String, in sentence: String) -> String {
        guard sentence.count > 400, let r = sentence.range(of: word) else { return sentence }
        let from = sentence.index(r.lowerBound, offsetBy: -180, limitedBy: sentence.startIndex) ?? sentence.startIndex
        let to = sentence.index(r.upperBound, offsetBy: 180, limitedBy: sentence.endIndex) ?? sentence.endIndex
        return String(sentence[from..<to])
    }

    private static func keepCapital(of old: String, in new: String) -> String {
        guard let first = old.first, first.isUppercase, let head = new.first else { return new }
        return head.uppercased() + new.dropFirst()
    }

    /// A sentence with its corrections applied; anything else comes back unchanged.
    static func apply(_ corrections: [Correction], to sentence: String) -> String {
        var text = sentence
        for c in corrections where c.sentence == sentence {
            for (word, range) in words(in: text) where word == c.old {
                text.replaceSubrange(range, with: c.new)
                break
            }
        }
        return text
    }
}

/// What a model wrote, without what it thought on the way.
enum LanguageModelText {
    static func plain(_ text: String) -> String {
        var out = text
        for (open, close) in [("<|channel>", "<channel|>"), ("<think>", "</think>")] {
            while let a = out.range(of: open) {
                if let b = out.range(of: close, range: a.upperBound..<out.endIndex) {
                    out.removeSubrange(a.lowerBound..<b.upperBound)
                } else {
                    out.removeSubrange(a.lowerBound..<out.endIndex)
                }
            }
        }
        return out
    }
}
