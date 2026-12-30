import Foundation

/// Which language model does the writing: the one built into iOS when the phone has it (nothing to download),
/// otherwise a model file fetched once. Both run on the phone.
enum OnDeviceModels {
    enum Source: Equatable {
        case builtIn
        case file(URL)

        var label: String {
            switch self {
            case .builtIn: return "Apple Intelligence"
            case .file(let url): return url.deletingPathExtension().lastPathComponent
            }
        }
    }

    /// "auto" (the built-in model first) or "file" (the downloaded model first).
    static let preferenceKey = "summaryModel"

    /// Whether this build can run the built-in model at all (it needs the iOS 26 SDK).
    static var builtInCompiled: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) { return true }
        #endif
        return false
    }

    static var builtInAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) { return AppleModel.isAvailable }
        #endif
        return false
    }

    /// Why the built-in model cannot be used, for the screen; nil when it can, or when this build has no way to.
    static var builtInProblem: String? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) { return AppleModel.unavailableReason }
        #endif
        return nil
    }

    static var fileCompiled: Bool {
        #if canImport(llama)
        return true
        #else
        return false
        #endif
    }

    /// The models that can be used right now, the preferred one first. The next one is tried when one fails.
    static func sources() -> [Source] {
        var out: [Source] = []
        if builtInAvailable { out.append(.builtIn) }
        if fileCompiled, let url = SummaryWriter.modelURL() { out.append(.file(url)) }
        // the downloaded model first when it is there: its summaries are the better ones (the built-in model's
        // were judged not good enough on 2026-12-30); the built-in one is the fallback, and the choice on
        // phones that have nothing downloaded
        if UserDefaults.standard.string(forKey: preferenceKey) != "apple", out.count == 2 { out.reverse() }
        return out
    }

    static func open(_ source: Source) throws -> TextModel {
        switch source {
        case .builtIn:
            #if canImport(FoundationModels)
            if #available(iOS 26.0, *) { return AppleModel() }
            #endif
            throw SummaryError(message: "The model built into iOS is not part of this build.")
        case .file(let url):
            #if canImport(llama)
            return try LanguageModel(path: url.path, contextTokens: 8192, gpu: true, threads: 4)
            #else
            throw SummaryError(message: "Model files cannot be run in this build.")
            #endif
        }
    }
}

/// One thing at a time uses the language model: a summary or a question.
@MainActor
enum ModelGate {
    static var user: String?
}

/// Lets the main thread stop the model, which runs on another.
final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var cancelled = false
    private weak var model: TextModel?

    func attach(_ model: TextModel) {
        lock.lock(); defer { lock.unlock() }
        self.model = model
        if cancelled { model.cancelled = true }
    }

    func cancel() {
        lock.lock(); defer { lock.unlock() }
        cancelled = true
        model?.cancelled = true
    }
}
