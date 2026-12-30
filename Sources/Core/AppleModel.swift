import Foundation
#if canImport(FoundationModels)
import FoundationModels

/// The language model built into iOS 26 (Apple Intelligence). Nothing to download; it reads about 4,000 tokens
/// at a time, so longer transcripts are read in parts.
@available(iOS 26.0, macOS 26.0, *)
final class AppleModel: TextModel, StructuredSummaryModel {
    let contextTokens = 4096
    let name = "apple-on-device"
    var cancelled = false

    static var isAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    /// Why the built-in model cannot be used right now, in words for the screen. nil when it can.
    static var unavailableReason: String? {
        switch SystemLanguageModel.default.availability {
        case .available:
            return nil
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible:
                return "This iPhone does not have Apple Intelligence."
            case .appleIntelligenceNotEnabled:
                return "Apple Intelligence is switched off. Turn it on in Settings › Apple Intelligence & Siri."
            case .modelNotReady:
                return "iOS is still getting its model ready. Try again in a little while."
            @unknown default:
                return "The model built into iOS is not available right now."
            }
        }
    }

    /// There is no way to count this model's tokens, so this errs on the high side: about three Latin letters
    /// to a token, and more than one token for a letter of any other script.
    func count(_ text: String) -> Int {
        var ascii = 0, other = 0
        for u in text.unicodeScalars {
            if u.value < 0x80 { ascii += 1 } else { other += 1 }
        }
        return ascii / 3 + other * 3 / 2 + 1
    }

    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var text = ""
        private var result: Result<String, Error>?
        func set(text: String) { lock.lock(); self.text = text; lock.unlock() }
        func finish(_ result: Result<String, Error>) { lock.lock(); self.result = result; lock.unlock() }
        var soFar: String { lock.lock(); defer { lock.unlock() }; return text }
        var ended: Result<String, Error>? { lock.lock(); defer { lock.unlock() }; return result }
    }

    /// The summary's fields, in the order the model writes them: the points first, so the summary and the title
    /// are written with the points already in view. The counts are limits the model cannot break.
    @Generable
    struct Fields {
        @Guide(description: "The most important things said across the whole recording: facts, numbers, names, decisions. Each is one full sentence that says who or what it is about.", .count(4...8))
        var keyPoints: [String]
        @Guide(description: "True only if someone promises to do a piece of work after this conversation, or asks another person to do one. False for a talk, a show, a lecture, a broadcast or plain discussion.")
        var someoneTookOnATask: Bool
        @Guide(description: "Those tasks, each with who is to do it. Empty when someoneTookOnATask is false.", .maximumCount(6))
        var toDos: [String]
        @Guide(description: "Three to five full sentences on what the recording covered, from its beginning to its end, and what was concluded.")
        var summary: String
        @Guide(description: "A specific title of at most six words.")
        var title: String
    }

    /// What one part of a long recording gives.
    @Generable
    struct PartFields {
        @Guide(description: "The one to three most important things said in this part. Each is one full sentence that names who or what it is about. Only what the transcript says; no guesses.", .count(1...3))
        var points: [String]
        // asked before the to-dos: a small model fills in a list whenever there is one, so it first has to say
        // whether there is anything to put in it, and the list is dropped when it says no
        @Guide(description: "True only if, in this part, someone promises to do a piece of work after this conversation, or asks another person to do one. False for a talk, a show, a lecture, a broadcast or plain discussion.")
        var someoneTookOnATask: Bool
        @Guide(description: "Those tasks, each with who is to do it. Empty when someoneTookOnATask is false.", .maximumCount(2))
        var toDos: [String]
    }

    @Generable
    struct OverviewFields {
        @Guide(description: "Three to five full sentences on what the recording covered, from its beginning to its end.")
        var summary: String
        @Guide(description: "A specific title of at most six words.")
        var title: String
    }

    private final class AnyBox<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var result: Result<T, Error>?
        func finish(_ result: Result<T, Error>) { lock.lock(); self.result = result; lock.unlock() }
        var ended: Result<T, Error>? { lock.lock(); defer { lock.unlock() }; return result }
    }

    /// Has the model fill in the fields of `type`; the calling thread waits and passes a stop request on.
    private func generate<T: Generable>(_ type: T.Type, system: String, user: String, maxTokens: Int) throws -> T {
        // the description of the fields travels with the question
        guard count(system) + count(user) + 300 + maxTokens < contextTokens else { throw SummaryError.tooLong }
        let box = AnyBox<T>()
        let done = DispatchSemaphore(value: 0)
        let task = Task {
            do {
                let session = LanguageModelSession(instructions: system)
                let options = GenerationOptions(temperature: 0.2, maximumResponseTokens: maxTokens)
                box.finish(.success(try await session.respond(to: user, generating: type, options: options).content))
            } catch {
                box.finish(.failure(error))
            }
            done.signal()
        }
        while done.wait(timeout: .now() + 0.2) == .timedOut {
            if cancelled { task.cancel() }
        }
        if cancelled { throw SummaryError.cancelled }
        switch box.ended {
        case .success(let value)?: return value
        case .failure(let error)?: throw Self.translate(error)
        case nil: throw SummaryError(message: "Apple Intelligence gave no answer.")
        }
    }

    private static func real(_ todos: [String]) -> [String] {
        todos.filter { !["none", "n/a", "nothing", ""].contains($0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". "))) }
    }

    func structuredSummary(system: String, user: String) throws -> SummaryText {
        let fields = try generate(Fields.self, system: system, user: user, maxTokens: 700)
        var out = SummaryText()
        out.title = fields.title
        out.summary = fields.summary
        out.points = fields.keyPoints
        out.todos = fields.someoneTookOnATask ? Self.real(fields.toDos) : []
        return out
    }

    func structuredPart(system: String, user: String) throws -> (points: [String], todos: [String]) {
        let fields = try generate(PartFields.self, system: system, user: user, maxTokens: 260)
        return (fields.points, fields.someoneTookOnATask ? Self.real(fields.toDos) : [])
    }

    func structuredOverview(system: String, user: String) throws -> (title: String, summary: String) {
        let fields = try generate(OverviewFields.self, system: system, user: user, maxTokens: 320)
        return (fields.title, fields.summary)
    }

    func answer(system: String, user: String, maxTokens: Int, onProgress: (Double, String) -> Void) throws -> String {
        guard count(system) + count(user) + 64 < contextTokens else { throw SummaryError.tooLong }
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        let task = Task {
            do {
                let session = LanguageModelSession(instructions: system)
                let options = GenerationOptions(temperature: 0.3, maximumResponseTokens: maxTokens)
                var last = ""
                for try await partial in session.streamResponse(to: user, options: options) {
                    last = partial.content
                    box.set(text: last)
                }
                box.finish(.success(last))
            } catch {
                box.finish(.failure(error))
            }
            done.signal()
        }
        // this thread waits, hands on what is written so far, and passes a stop request on
        var shown = ""
        onProgress(1, "")
        while done.wait(timeout: .now() + 0.2) == .timedOut {
            if cancelled { task.cancel() }
            let text = box.soFar
            if text != shown {
                shown = text
                onProgress(1, text)
            }
        }
        if cancelled { throw SummaryError.cancelled }
        switch box.ended {
        case .success(let text)?:
            return text
        case .failure(let error)?:
            throw Self.translate(error)
        case nil:
            throw SummaryError(message: "Apple Intelligence gave no answer.")
        }
    }

    private static func translate(_ error: Error) -> Error {
        if let e = error as? LanguageModelSession.GenerationError {
            switch e {
            case .exceededContextWindowSize:
                return SummaryError.tooLong
            case .unsupportedLanguageOrLocale:
                return SummaryError(message: "Apple Intelligence does not work in this recording's language.")
            case .guardrailViolation:
                return SummaryError(message: "Apple Intelligence declined this recording.")
            default:
                break
            }
        }
        return SummaryError(message: "Apple Intelligence stopped: \(error.localizedDescription)")
    }
}
#endif
