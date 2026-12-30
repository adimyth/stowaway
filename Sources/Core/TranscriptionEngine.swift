import Foundation

/// A language the app can listen for. Any combination can be on at once: the language being spoken never has to be
/// chosen (see TranscriptionEngine).
/// The writing a language is in: sentences from two models are compared by how much each wrote, letter for letter.
enum Script {
    case latin, cyrillic, arabic, devanagari, bengali, gurmukhi, gujarati, odia, tamil, telugu, kannada, malayalam, sinhala, kana, han

    /// How much one letter says, next to a Latin one: a Chinese character is a whole syllable or word.
    var weight: Double {
        switch self {
        case .latin, .cyrillic: return 1
        case .arabic: return 1.4
        case .kana: return 2
        case .han: return 3
        default: return 1.8
        }
    }

    static func of(_ u: Unicode.Scalar) -> Script? {
        switch u.value {
        case 0x30...0x39, 0x41...0x5A, 0x61...0x7A, 0xC0...0x24F: return .latin
        case 0x0400...0x04FF: return .cyrillic
        case 0x0600...0x06FF, 0x0750...0x077F, 0xFB50...0xFDFF, 0xFE70...0xFEFF: return .arabic
        case 0x0900...0x097F: return .devanagari
        case 0x0980...0x09FF: return .bengali
        case 0x0A00...0x0A7F: return .gurmukhi
        case 0x0A80...0x0AFF: return .gujarati
        case 0x0B00...0x0B7F: return .odia
        case 0x0B80...0x0BFF: return .tamil
        case 0x0C00...0x0C7F: return .telugu
        case 0x0C80...0x0CFF: return .kannada
        case 0x0D00...0x0D7F: return .malayalam
        case 0x0D80...0x0DFF: return .sinhala
        case 0x3040...0x30FF: return .kana
        case 0x3400...0x9FFF: return .han
        default: return nil
        }
    }
}

/// A language the app can listen for. Any combination can be on at once: the language being spoken never has to be
/// chosen (see TranscriptionEngine). Several languages share one model file (TinyASR ships 40 files for 75
/// languages); the ones here are the most spoken languages of the world and of India.
enum LanguageChoice: String, CaseIterable, Identifiable {
    case english = "en"
    case hindi = "hi"
    case chinese = "zh"
    case spanish = "es"
    case arabic = "ar"
    case french = "fr"
    case portuguese = "pt"
    case russian = "ru"
    case indonesian = "id"
    case german = "de"
    case japanese = "ja"
    case marathi = "mr"
    case urdu = "ur"
    case bengali = "bn"
    case telugu = "te"
    case tamil = "ta"
    case gujarati = "gu"
    case kannada = "kn"
    case malayalam = "ml"
    case punjabi = "pa"
    case odia = "or"
    case assamese = "as"
    case sinhala = "si"
    case italian = "it"
    case ukrainian = "uk"
    case malay = "ms"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .english: return "English"
        case .hindi: return "Hindi and Hinglish"
        case .chinese: return "Chinese (Mandarin)"
        case .spanish: return "Spanish"
        case .arabic: return "Arabic"
        case .french: return "French"
        case .portuguese: return "Portuguese"
        case .russian: return "Russian"
        case .indonesian: return "Indonesian"
        case .german: return "German"
        case .japanese: return "Japanese"
        case .marathi: return "Marathi"
        case .urdu: return "Urdu"
        case .bengali: return "Bengali"
        case .telugu: return "Telugu"
        case .tamil: return "Tamil"
        case .gujarati: return "Gujarati"
        case .kannada: return "Kannada"
        case .malayalam: return "Malayalam"
        case .punjabi: return "Punjabi"
        case .odia: return "Odia"
        case .assamese: return "Assamese"
        case .sinhala: return "Sinhala"
        case .italian: return "Italian"
        case .ukrainian: return "Ukrainian"
        case .malay: return "Malay"
        }
    }

    var shortTitle: String {
        switch self {
        case .english: return "English"
        case .hindi: return "Hindi"
        case .chinese: return "Chinese"
        case .spanish: return "Spanish"
        case .arabic: return "Arabic"
        case .french: return "French"
        case .portuguese: return "Portuguese"
        case .russian: return "Russian"
        case .indonesian: return "Indonesian"
        case .german: return "German"
        case .japanese: return "Japanese"
        case .marathi: return "Marathi"
        case .urdu: return "Urdu"
        case .bengali: return "Bengali"
        case .telugu: return "Telugu"
        case .tamil: return "Tamil"
        case .gujarati: return "Gujarati"
        case .kannada: return "Kannada"
        case .malayalam: return "Malayalam"
        case .punjabi: return "Punjabi"
        case .odia: return "Odia"
        case .assamese: return "Assamese"
        case .sinhala: return "Sinhala"
        case .italian: return "Italian"
        case .ukrainian: return "Ukrainian"
        case .malay: return "Malay"
        }
    }

    /// The TinyASR model file that has this language.
    var file: String {
        switch self {
        case .english: return "en-ru-uk.tzf"
        case .hindi: return "hi-mr-ur.tzf"
        case .chinese: return "zh.tzf"
        case .spanish: return "en-es-it-pt.tzf"
        case .arabic: return "ar.tzf"
        case .french: return "fr-de.tzf"
        case .portuguese: return "en-es-it-pt.tzf"
        case .russian: return "en-ru-uk.tzf"
        case .indonesian: return "id-ms.tzf"
        case .german: return "fr-de.tzf"
        case .japanese: return "ja.tzf"
        case .marathi: return "hi-mr-ur.tzf"
        case .urdu: return "hi-mr-ur.tzf"
        case .bengali: return "gu-bn-pa-si-or-as.tzf"
        case .telugu: return "ta-te-kn-ml.tzf"
        case .tamil: return "ta-te-kn-ml.tzf"
        case .gujarati: return "gu-bn-pa-si-or-as.tzf"
        case .kannada: return "ta-te-kn-ml.tzf"
        case .malayalam: return "ta-te-kn-ml.tzf"
        case .punjabi: return "gu-bn-pa-si-or-as.tzf"
        case .odia: return "gu-bn-pa-si-or-as.tzf"
        case .assamese: return "gu-bn-pa-si-or-as.tzf"
        case .sinhala: return "gu-bn-pa-si-or-as.tzf"
        case .italian: return "en-es-it-pt.tzf"
        case .ukrainian: return "en-ru-uk.tzf"
        case .malay: return "id-ms.tzf"
        }
    }

    var script: Script {
        switch self {
        case .english: return .latin
        case .hindi: return .devanagari
        case .chinese: return .han
        case .spanish: return .latin
        case .arabic: return .arabic
        case .french: return .latin
        case .portuguese: return .latin
        case .russian: return .cyrillic
        case .indonesian: return .latin
        case .german: return .latin
        case .japanese: return .kana
        case .marathi: return .devanagari
        case .urdu: return .arabic
        case .bengali: return .bengali
        case .telugu: return .telugu
        case .tamil: return .tamil
        case .gujarati: return .gujarati
        case .kannada: return .kannada
        case .malayalam: return .malayalam
        case .punjabi: return .gurmukhi
        case .odia: return .odia
        case .assamese: return .bengali
        case .sinhala: return .sinhala
        case .italian: return .latin
        case .ukrainian: return .cyrillic
        case .malay: return .latin
        }
    }

    /// The heading it is listed under in Settings.
    var group: String {
        switch self {
        case .english: return "Most used"
        case .hindi: return "Most used"
        case .chinese: return "Most used"
        case .spanish: return "Most used"
        case .arabic: return "Most used"
        case .french: return "Most used"
        case .portuguese: return "Most used"
        case .russian: return "Most used"
        case .indonesian: return "Most used"
        case .german: return "Most used"
        case .japanese: return "Most used"
        case .marathi: return "India"
        case .urdu: return "India"
        case .bengali: return "India"
        case .telugu: return "India"
        case .tamil: return "India"
        case .gujarati: return "India"
        case .kannada: return "India"
        case .malayalam: return "India"
        case .punjabi: return "India"
        case .odia: return "India"
        case .assamese: return "India"
        case .sinhala: return "More"
        case .italian: return "More"
        case .ukrainian: return "More"
        case .malay: return "More"
        }
    }

    static let groups = ["Most used", "India", "More"]

    /// What is listened for unless the user changes it.
    static let standard: [LanguageChoice] = [.english, .hindi]
    /// Every language on is another model running over the same audio: more than this is slow and hot.
    static let most = 4

    // What the models do with a language that is not theirs (measured with background chatter mixed in):
    //   English model: writes nothing, or nonsense, for Hindi and Chinese.
    //   Hindi model: writes Hinglish well, and plain English only in a quiet room; with chatter it drops English.
    //   Chinese model: writes English as well as the English model does.
    // So with several languages on, every language's model transcribes everything and the best sentence is kept
    // (feedParallel); only word-by-word display picks one model for each few seconds of speech.

    static func modelFile(for lang: String) -> String {
        LanguageChoice(rawValue: lang)?.file ?? "en-ru-uk.tzf"
    }

    static func script(of lang: String) -> Script {
        if lang == "zh" { return .han }
        return LanguageChoice(rawValue: lang)?.script ?? .latin
    }

    /// Where a model file is: in the app, or among the ones fetched later.
    static func modelURL(file: String, bundled: URL) -> URL {
        let inApp = bundled.appendingPathComponent(file)
        if FileManager.default.fileExists(atPath: inApp.path) { return inApp }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("LanguageModels", isDirectory: true).appendingPathComponent(file)
    }
}

struct TranscriptLine {
    /// Wall-clock time the line's first word was spoken.
    let date: Date
    /// Seconds from the start of the recording session to the first and last word.
    let start: Double
    let end: Double
    let lang: String
    let text: String
}

/// Turns 16 kHz mono audio into transcript lines. All recognition runs on one serial queue; callbacks are made on
/// that queue. Audio capture never waits for it: `push` only enqueues.
final class TranscriptionEngine {
    struct Config {
        var modelsDir: URL
        /// Language codes to listen for, at least one. With several, the engine works out which is being spoken.
        var languages: [String]
        /// Word-by-word preview (live session) instead of sentence-by-sentence.
        var liveWords: Bool
    }

    var onLine: ((TranscriptLine) -> Void)?
    var onPartial: ((String) -> Void)?
    /// Things worth a line in the transcript that are not speech (language switch, skipped audio, errors).
    var onNotice: ((Date, String) -> Void)?

    private let config: Config
    private let sessionStart: Date
    private let queue = DispatchQueue(label: "exposcribe.asr", qos: .utility)

    // Queue-confined state.
    private var models: [String: ASRModel] = [:]
    private var lid: LanguageID?
    private var recognizer: Recognizer?
    private var lang: String
    private var anchor = Date()          // wall time of the recognizer's sample 0
    private var samplesSinceAnchor = 0
    private var samplesSinceCommit = 0
    private var autoWindow: [Float] = []
    private var failed = false
    // Auto, sentence by sentence: every candidate language's model hears the same audio (see feedParallel).
    private var parallel: [(lang: String, recognizer: Recognizer)] = []
    private var candidates: [Candidate] = []
    private var nextCandidate = 0
    private var liveWords: Bool          // word-by-word (live session) or sentence-by-sentence

    /// More than one language is on: which one is being spoken has to be worked out.
    private var several: Bool { config.languages.count > 1 }

    // Backlog accounting, shared with the capture thread.
    private let lock = NSLock()
    private var enabled = true
    private var queuedSamples = 0
    private var skippedSamples = 0
    private var needsReanchor = false

    private static let sampleRate = 16000
    /// Auto mode decides the language on windows of this much audio.
    private static let autoWindowSamples = 6 * sampleRate
    /// Audio waiting for recognition beyond this is skipped (it is still in the saved recording).
    private static let maxBacklogSamples = 90 * sampleRate
    /// A live session that has committed nothing for this long is hearing noise: restart it so its window stays short.
    private static let liveStallSamples = 45 * sampleRate
    /// A live session is restarted at the first sentence end after this much audio.
    private static let liveRotateSamples = 600 * sampleRate

    init(config: Config, sessionStart: Date) {
        self.config = config
        self.sessionStart = sessionStart
        self.liveWords = config.liveWords
        self.lang = config.languages.first ?? "en"
    }

    /// Loads the model for the starting language. Call before recording so a missing or bad model is reported up front.
    func prepare(completion: @escaping (Error?) -> Void) {
        queue.async {
            do {
                for lang in self.config.languages { _ = try self.model(for: lang) }
                if self.several {
                    self.lid = try LanguageID(
                        modelPath: self.config.modelsDir.appendingPathComponent("tinylid.bin").path,
                        vadPath: self.config.modelsDir.appendingPathComponent("silero_vad.onnx").path)
                }
                completion(nil)
            } catch {
                completion(error)
            }
        }
    }

    /// 16 kHz mono samples captured starting at `time`.
    func push(_ samples: [Float], at time: Date) {
        guard !samples.isEmpty else { return }
        lock.lock()
        if !enabled {
            lock.unlock()
            return
        }
        if queuedSamples > Self.maxBacklogSamples {
            skippedSamples += samples.count
            needsReanchor = true
            lock.unlock()
            return
        }
        queuedSamples += samples.count
        lock.unlock()
        queue.async {
            self.lock.lock()
            self.queuedSamples -= samples.count
            let skipped = self.skippedSamples
            let reanchor = self.needsReanchor
            self.skippedSamples = 0
            self.needsReanchor = false
            self.lock.unlock()
            if reanchor {
                self.endRecognizer()
                let secs = skipped / Self.sampleRate
                self.onNotice?(time, "transcription fell behind, \(secs) s not transcribed (the audio is saved)")
            }
            self.process(samples, at: time)
        }
    }

    /// Battery saver: off, audio pushed here is ignored (it is in the saved recording, to be transcribed later).
    /// Turning it off finishes the open sentence first.
    func setEnabled(_ on: Bool) {
        lock.lock()
        enabled = on
        lock.unlock()
        if !on { flush() }
    }

    /// Blocks until everything pushed so far has been through the recognizers (open sentences stay open).
    func waitUntilIdle() {
        queue.sync {}
    }

    /// Switch between word-by-word and sentence-by-sentence while recording. The open sentence is finished in the
    /// old mode; the audio that follows is heard in the new one.
    func setLiveWords(_ live: Bool) {
        queue.async {
            guard live != self.liveWords else { return }
            self.finishStretch()
            self.liveWords = live
            // no recognizer is running now, which is when the thread count may change
            for model in self.models.values { model.setThreads(live ? 2 : 1) }
        }
    }

    /// Seconds of audio waiting to be transcribed.
    var backlogSeconds: Double {
        lock.lock()
        defer { lock.unlock() }
        return Double(queuedSamples) / Double(Self.sampleRate)
    }

    /// The audio stops here (pause, interruption, stop): finish the open sentence. The next push starts a new
    /// timeline at its own time.
    func flush(completion: (() -> Void)? = nil) {
        queue.async {
            self.finishStretch()
            completion?()
        }
    }

    /// Blocks until everything pushed so far is transcribed and flushed.
    func flushSync() {
        let done = DispatchSemaphore(value: 0)
        flush { done.signal() }
        done.wait()
    }

    // MARK: - On the queue

    /// Transcribes what is still waiting in Auto's window and finishes the open sentence.
    private func finishStretch() {
        if !parallel.isEmpty {
            endParallel()
            return
        }
        if !autoWindow.isEmpty {
            let window = autoWindow
            autoWindow = []
            feed(window)
        }
        endRecognizer()
    }

    private func model(for lang: String) throws -> ASRModel {
        let file = LanguageChoice.modelFile(for: lang)
        // one model object per language, also for languages that share a file: they are run side by side
        if let m = models[lang] { return m }
        let m = try ASRModel(
            asrPath: LanguageChoice.modelURL(file: file, bundled: config.modelsDir).path,
            vadPath: config.modelsDir.appendingPathComponent("silero_vad.onnx").path,
            threads: liveWords ? 2 : 1)
        models[lang] = m
        return m
    }

    private func process(_ samples: [Float], at time: Date) {
        guard !failed else { return }
        if recognizer != nil || !autoWindow.isEmpty || !parallel.isEmpty {
            // A gap in the capture (an interruption whose flush has not arrived yet, a restart of the microphone):
            // what follows is a new stretch of audio with its own start time.
            let expected = anchor.addingTimeInterval(Double(samplesSinceAnchor + autoWindow.count) / Double(Self.sampleRate))
            if time.timeIntervalSince(expected) > 1.0 {
                finishStretch()
            }
        }
        if recognizer == nil && autoWindow.isEmpty && parallel.isEmpty {
            anchor = time
            samplesSinceAnchor = 0
        }
        guard several, lid != nil else {
            feed(samples)
            return
        }
        if !liveWords {
            feedParallel(samples)
            return
        }
        autoWindow.append(contentsOf: samples)
        while autoWindow.count >= Self.autoWindowSamples {
            let window = Array(autoWindow.prefix(Self.autoWindowSamples))
            autoWindow.removeFirst(Self.autoWindowSamples)
            chooseLanguage(for: window)
            feed(window)
        }
    }

    /// Auto mode: which of the candidate languages this window of audio is in. The language changes only when the
    /// window has enough speech and one candidate clearly leads the others; noise, short remarks and close calls
    /// keep the current one. Accented or noisy English scores low in absolute terms (its probability leaks to
    /// languages that are not candidates), which is why the test is the lead over the other candidates, with
    /// only a small floor on the probability itself.
    private func chooseLanguage(for window: [Float]) {
        guard let lid, let probs = lid.probabilities(window, among: config.languages, minSpeech: 2.0) else { return }
        let total = probs.values.reduce(0, +)
        guard total > 0, let (winner, p) = probs.max(by: { $0.value < $1.value }) else { return }
        var best = winner
        if Self.autoEnglishOnChineseModel && best == "en" { best = "zh" }
        // Hindi is the costly mistake: in a noisy room the Hindi model writes nothing for English or Chinese, and a
        // Hindi-speaking crowd in the background pulls the language detector towards it. So going to Hindi takes a
        // bigger lead (and may take several windows), and leaving it takes a smaller one.
        let entering = best == "hi"
        let leaving = lang == "hi"
        let share = entering ? Self.autoHindiShare : leaving ? Self.autoLeaveHindiShare : Self.autoShare
        let confirm = entering ? Self.autoHindiConfirmWindows : Self.autoConfirmWindows
        guard best != lang, p / total >= share, p >= 0.08 else {
            pendingLang = nil
            return
        }
        pendingCount = pendingLang == best ? pendingCount + 1 : 1
        pendingLang = best
        guard pendingCount >= confirm else { return }
        pendingLang = nil
        endRecognizer()
        lang = best
        onNotice?(anchor, "language: \(best)")
    }

    /// Auto's tuning. Consecutive windows that must agree before the language changes.
    static var autoConfirmWindows = 1
    /// The lead the winning language needs over the other candidates.
    static var autoShare: Float = 0.7
    static var autoHindiShare: Float = 0.9
    static var autoLeaveHindiShare: Float = 0.5
    static var autoHindiConfirmWindows = 1
    /// Send English to the Chinese model (which writes English too), so only Hindi against the rest is decided.
    static var autoEnglishOnChineseModel = false
    private var pendingLang: String?
    private var pendingCount = 0

    // MARK: Auto, sentence by sentence
    //
    // Guessing the language first and then running one model loses speech whenever the guess is wrong, and in a
    // crowd it often is (measured on an hour recorded at a trade show: 448 s of speech transcribed that way, 851 s
    // by the three models together). So in this mode every candidate's model transcribes everything, which costs
    // about three times the little processor time one model takes, and where their sentences overlap the one that
    // understood most is kept.

    /// A sentence from one of the models, waiting until the other models have had their say about the same audio.
    private struct Candidate {
        let id: Int
        let line: TranscriptLine
        var score: Double
        /// The language of the model that wrote it.
        let model: String
        /// When each of its words was spoken, in seconds from the start of the session.
        var spans: [(Double, Double)] = []
        /// Whether language identification has had its say on this one.
        var judged = false
    }

    /// The audio of the last while, kept only when two of the languages are written alike (English and Spanish,
    /// Hindi and Marathi): there the amount written says little, and the sound decides.
    private var recent: [Float] = []
    /// Where `recent` starts, in samples since `anchor`.
    private var recentStart = 0
    private static let recentSamples = 90 * sampleRate
    private lazy var alike: Bool = {
        let scripts = config.languages.map { LanguageChoice.script(of: $0) }
        return Set(scripts).count < scripts.count
    }()

    /// How long after a sentence's end the other models may still deliver a sentence that overlaps it: a model
    /// cuts a sentence at 20 s at most and hands it over within some seconds of its end.
    static var parallelSettleSeconds = 45.0
    /// Diagnostics: the longest a model took to hand over a sentence after its last word (seconds of audio).
    private(set) static var longestHandover = 0.0

    private func feedParallel(_ samples: [Float]) {
        if parallel.isEmpty {
            do {
                for lang in config.languages {
                    parallel.append((lang, try SentenceRecognizer(model: try model(for: lang), lang: lang)))
                }
            } catch {
                parallel = []
                failed = true
                onNotice?(Date(), "TRANSCRIPTION STOPPED: \(error) (recording continues)")
                return
            }
        }
        var i = 0
        let step = Self.sampleRate
        while i < samples.count {
            let n = min(step, samples.count - i)
            if alike {
                if recent.isEmpty { recentStart = samplesSinceAnchor }
                recent.append(contentsOf: samples[i..<i + n])
                if recent.count > Self.recentSamples {
                    let extra = recent.count - Self.recentSamples
                    recent.removeFirst(extra)
                    recentStart += extra
                }
            }
            samplesSinceAnchor += n
            for (lang, recognizer) in parallel {
                let events = samples.withUnsafeBufferPointer { recognizer.push(UnsafeBufferPointer(rebasing: $0[i..<i + n])) }
                collect(events, from: lang)
            }
            i += n
            settle(all: false)
        }
    }

    private func endParallel() {
        for (lang, recognizer) in parallel {
            collect(recognizer.finish(), from: lang)
        }
        parallel = []
        settle(all: true)
        recent = []
        onPartial?("")
        anchor = anchor.addingTimeInterval(Double(samplesSinceAnchor) / Double(Self.sampleRate))
        samplesSinceAnchor = 0
    }

    private func collect(_ events: [ASREvent], from model: String) {
        for e in events {
            guard case .commit(let all) = e, !all.isEmpty else { continue }
            // A model that understood nothing in the middle of a sentence (someone spoke another language there)
            // hands over one sentence with a hole in it: each side of the hole is weighed on its own, so the
            // other language's sentence that fills the hole is not measured against the whole.
            var runs: [[ASRWord]] = [[]]
            for word in all {
                if let before = runs[runs.count - 1].last, word.start - before.end > Self.holeSeconds {
                    runs.append([])
                }
                runs[runs.count - 1].append(word)
            }
            for words in runs {
                guard let first = words.first, let last = words.last else { continue }
                let text = joinWords(words)
                guard !text.isEmpty else { continue }
                let (score, script) = Self.weigh(text, model: model)
                guard score > 0 else { continue }
                let date = anchor.addingTimeInterval(first.start)
                let start = date.timeIntervalSince(sessionStart)
                let line = TranscriptLine(date: date, start: start, end: start + (last.end - first.start), lang: script, text: text)
                let offset = start - first.start
                candidates.append(Candidate(id: nextCandidate, line: line, score: score, model: model,
                                            spans: words.map { ($0.start + offset, min(max($0.end, $0.start + 0.05), $0.start + 1.0) + offset) }))
                nextCandidate += 1
                Self.longestHandover = max(Self.longestHandover, Double(samplesSinceAnchor) / Double(Self.sampleRate) - last.end)
                // shown at once, in grey, until the sentence is settled
                onPartial?(text)
            }
        }
    }

    /// A silence this long inside one model's sentence is a hole.
    private static let holeSeconds = 1.2

    /// How much a model understood, roughly in syllables, and which language the text is in. A letter of a
    /// syllable script carries more than a Latin one. A model that is not for a Latin-written language still writes
    /// English words in Latin letters; a sentence of mostly those is English. The English model gets a small bonus
    /// on English, which it writes more accurately than the others.
    private static func weigh(_ text: String, model: String) -> (score: Double, lang: String) {
        let own = LanguageChoice.script(of: model)
        var latin = 0.0, mine = 0.0, other = 0.0
        for u in text.unicodeScalars {
            guard let script = Script.of(u) else { continue }
            if script == .latin {
                latin += 1
            } else if script == own || (own == .kana && script == .han) {
                mine += script.weight
            } else {
                other += script.weight
            }
        }
        let lang = own == .latin ? model : (mine >= latin && mine > 0 ? model : "en")
        return ((latin + mine + other) * (model == "en" ? 1.1 : 1), lang)
    }

    /// Between sentences from models whose languages are written alike, the one whose language the audio sounds
    /// like counts for more (up to 1.4 times) and the other for less (down to 0.6).
    private func judge(_ id: Int, against rivals: [Candidate]) {
        guard alike, let lid, let i = candidates.firstIndex(where: { $0.id == id }), !candidates[i].judged else { return }
        let me = candidates[i]
        let script = LanguageChoice.script(of: me.model)
        let group = [me] + rivals.filter { LanguageChoice.script(of: $0.model) == script && $0.model != me.model }
        guard group.count > 1 else { return }
        let offset = anchor.timeIntervalSince(sessionStart)
        let from = Int((group.map(\.line.start).min()! - offset) * Double(Self.sampleRate)) - recentStart
        let to = Int((group.map(\.line.end).max()! - offset) * Double(Self.sampleRate)) - recentStart
        guard from < to, to > 0, from < recent.count else { return }
        let window = Array(recent[max(0, from)..<min(recent.count, to)])
        let languages = Array(Set(group.map(\.model)))
        guard let probs = lid.probabilities(window, among: languages, minSpeech: 1.0) else { return }
        let total = languages.reduce(Float(0)) { $0 + (probs[$1] ?? 0) }
        guard total > 0 else { return }
        for c in group {
            guard let k = candidates.firstIndex(where: { $0.id == c.id }), !candidates[k].judged else { continue }
            candidates[k].score *= 0.6 + 0.8 * Double((probs[c.model] ?? 0) / total)
            candidates[k].judged = true
        }
    }

    /// Hands on the sentences nothing more can be said about: each one is kept if no other model's sentence over
    /// the same audio understood more, and then the others' are dropped.
    private func settle(all: Bool) {
        guard !candidates.isEmpty else { return }
        let now = anchor.addingTimeInterval(Double(samplesSinceAnchor) / Double(Self.sampleRate)).timeIntervalSince(sessionStart)
        let ready = candidates.filter { all || $0.line.end + Self.parallelSettleSeconds <= now }
            .sorted { $0.line.start < $1.line.start }
        guard !ready.isEmpty else { return }
        var emitted = false
        for r in ready {
            guard candidates.contains(where: { $0.id == r.id }) else { continue } // already dropped
            judge(r.id, against: candidates.filter { $0.id != r.id && Self.sameAudio(r, $0) })
            guard let r = candidates.first(where: { $0.id == r.id }) else { continue }
            let rivals = candidates.filter { $0.id != r.id && Self.sameAudio(r, $0) }
            if rivals.contains(where: { $0.score > r.score }) {
                candidates.removeAll { $0.id == r.id }
            } else {
                let gone = Set(rivals.map(\.id) + [r.id])
                candidates.removeAll { gone.contains($0.id) }
                onLine?(r.line)
                emitted = true
            }
        }
        if emitted { onPartial?(candidates.last?.line.text ?? "") }
    }

    /// Two sentences are about the same audio when the words of one were spoken while the words of the other
    /// were, for more than four tenths of the shorter one.
    private static func sameAudio(_ a: Candidate, _ b: Candidate) -> Bool {
        guard min(a.line.end, b.line.end) > max(a.line.start, b.line.start) else { return false }
        func length(_ c: Candidate) -> Double { c.spans.reduce(0) { $0 + ($1.1 - $1.0) } }
        var shared = 0.0
        var j = 0
        for x in a.spans {
            while j < b.spans.count && b.spans[j].1 <= x.0 { j += 1 }
            var k = j
            while k < b.spans.count && b.spans[k].0 < x.1 {
                shared += max(0, min(x.1, b.spans[k].1) - max(x.0, b.spans[k].0))
                k += 1
            }
        }
        return shared > 0.4 * max(0.1, min(length(a), length(b)))
    }

    private func feed(_ samples: [Float]) {
        if recognizer == nil {
            do {
                let m = try model(for: lang)
                recognizer = liveWords ? try LiveRecognizer(model: m, lang: lang)
                                              : try SentenceRecognizer(model: m, lang: lang)
                samplesSinceCommit = 0
            } catch {
                failed = true
                onNotice?(Date(), "TRANSCRIPTION STOPPED: \(error) (recording continues)")
                return
            }
        }
        // Small pushes keep one call short, so a stop is never stuck behind minutes of audio.
        var i = 0
        let step = Self.sampleRate
        while i < samples.count, let r = recognizer {
            let n = min(step, samples.count - i)
            let events = samples.withUnsafeBufferPointer { r.push(UnsafeBufferPointer(rebasing: $0[i..<i + n])) }
            i += n
            samplesSinceAnchor += n
            samplesSinceCommit += n
            let committed = handle(events)
            if liveWords {
                if committed && samplesSinceAnchor > Self.liveRotateSamples {
                    endRecognizer()
                    startNext()
                } else if samplesSinceCommit > Self.liveStallSamples {
                    endRecognizer()
                    startNext()
                }
            }
        }
    }

    /// A new recognizer for the audio that follows directly (no gap in the timeline).
    private func startNext() {
        do {
            let m = try model(for: lang)
            recognizer = liveWords ? try LiveRecognizer(model: m, lang: lang)
                                          : try SentenceRecognizer(model: m, lang: lang)
        } catch {
            failed = true
            onNotice?(Date(), "TRANSCRIPTION STOPPED: \(error) (recording continues)")
        }
    }

    /// Finishes the recognizer and moves the anchor to where its audio ended.
    private func endRecognizer() {
        guard let r = recognizer else { return }
        _ = handle(r.finish())
        recognizer = nil
        onPartial?("")
        anchor = anchor.addingTimeInterval(Double(samplesSinceAnchor) / Double(Self.sampleRate))
        samplesSinceAnchor = 0
        samplesSinceCommit = 0
    }

    @discardableResult
    private func handle(_ events: [ASREvent]) -> Bool {
        var committed = false
        for e in events {
            switch e {
            case .commit(let words):
                let text = joinWords(words)
                guard !text.isEmpty, let first = words.first, let last = words.last else { continue }
                committed = true
                samplesSinceCommit = 0
                let date = anchor.addingTimeInterval(first.start)
                let start = date.timeIntervalSince(sessionStart)
                onLine?(TranscriptLine(date: date, start: start, end: start + (last.end - first.start), lang: lang, text: text))
            case .partial(let text):
                onPartial?(text)
            }
        }
        return committed
    }
}
