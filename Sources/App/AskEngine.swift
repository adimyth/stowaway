import SwiftUI
import UIKit

/// Puts a question to the recordings and holds the answers of this sitting. The model runs on the phone.
@MainActor
final class AskEngine: ObservableObject {
    struct Turn: Identifiable, Equatable {
        let id = UUID()
        let question: String
        var draft = ""
        var answer: AskAnswer?
        var problem: String?
    }

    @Published private(set) var turns: [Turn] = []
    @Published private(set) var running = false
    private var cancel: (() -> Void)?

    /// Whether a question can be put right now, and if not, why.
    func blocked(recording: Bool) -> String? {
        if !SummaryWriter.available { return "Asking is not part of this build." }
        if OnDeviceModels.sources().isEmpty {
            return OnDeviceModels.builtInProblem ?? "Asking needs the language model. Get it in Settings › Summaries."
        }
        if running { return nil }
        if ModelGate.user != nil { return "A summary is being generated. Ask when it is done." }
        return nil
    }

    func clear() {
        stop()
        turns = []
    }

    func stop() {
        cancel?()
    }

    func ask(_ question: String, about sessions: [SessionInfo]) {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let sources = OnDeviceModels.sources()
        guard !question.isEmpty, !running, ModelGate.user == nil else { return }
        turns.append(Turn(question: question))
        let turn = turns[turns.count - 1].id
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-demoAsk") {
            demo(turn, sessions: sessions)
            return
        }
        #endif
        guard !sources.isEmpty else {
            update(turn) { $0.problem = "There is no language model on this phone yet." }
            return
        }
        running = true
        ModelGate.user = "ask"
        UIApplication.shared.isIdleTimerDisabled = true
        let flag = CancelFlag()
        cancel = { flag.cancel() }
        DispatchQueue.global(qos: .userInitiated).async {
            let began = Date()
            let documents = Self.documents(of: sessions)
            var answer: AskAnswer?
            var problem: String?
            for source in sources {
                problem = nil
                do {
                    let model = try OnDeviceModels.open(source)
                    flag.attach(model)
                    var last = Date.distantPast
                    answer = try Asker.answer(question: question, documents: documents, with: model) { written in
                        guard !written.isEmpty, Date().timeIntervalSince(last) > 0.15 else { return }
                        last = Date()
                        Task { @MainActor in self.update(turn) { $0.draft = written } }
                    }
                    break
                } catch let error as SummaryError where error.message == SummaryError.cancelled.message {
                    break
                } catch {
                    problem = error.localizedDescription
                    if flag.cancelled { break }
                }
            }
            SummaryWriter.log("ask: \(documents.count) recordings, \(answer == nil ? "no answer" : "answered") after \(SummaryWriter.since(began)) s\(problem.map { ": " + $0 } ?? ""), free \(SummaryWriter.freeMB()) MB")
            Task { @MainActor in
                self.running = false
                ModelGate.user = nil
                self.cancel = nil
                UIApplication.shared.isIdleTimerDisabled = false
                self.update(turn) {
                    $0.answer = answer
                    if answer == nil { $0.problem = flag.cancelled ? "Stopped." : (problem ?? "No answer.") }
                }
            }
        }
    }

    private func update(_ id: UUID, _ change: (inout Turn) -> Void) {
        guard let i = turns.firstIndex(where: { $0.id == id }) else { return }
        change(&turns[i])
    }

    /// The recordings as the question is put to them: the newest sixty that have something said in them.
    nonisolated private static func documents(of sessions: [SessionInfo]) -> [AskDocument] {
        var out: [AskDocument] = []
        for session in sessions.prefix(60) {
            let entries = SessionReader.entries(of: session).filter { !$0.isNote }
            guard !entries.isEmpty, let start = SessionReader.startDate(of: session) else { continue }
            var who: [Int: String] = [:]
            if let labels = SpeakerLabels.load(for: session) { who = labels.names(for: entries, sessionStart: start) }
            out.append(AskDocument(name: session.name, title: SessionTitle.title(of: session, start: start), start: start,
                                   summary: SummaryStore.read(in: session.url),
                                   lines: entries.map { .init(time: $0.date, speaker: who[$0.id], text: $0.text) }))
        }
        return out
    }

    #if targetEnvironment(simulator)
    /// The simulator cannot run a model: this plays an answer arriving, to look at the screen.
    private func demo(_ turn: UUID, sessions: [SessionInfo]) {
        running = true
        let text = "Two prices came up. The supplier quoted about 35 USD a unit for the standard pump (Pump supplier at hall 2, 09:52), and said the price falls with quantity; 500 units can reach Mumbai in three weeks (09:55).\n\n* Minimum order quantity was asked for and not settled\n* You said you would send the quantity needed for a quote"
        let first = sessions.first
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            for step in 1...30 {
                try? await Task.sleep(nanoseconds: 90_000_000)
                update(turn) { $0.draft = String(text.prefix(text.count * step / 30)) }
            }
            let sources: [AskSource] = first.map { s in
                let start = SessionReader.startDate(of: s) ?? Date()
                return [AskSource(session: s.name, title: SessionTitle.title(of: s, start: start), time: start.addingTimeInterval(72),
                                  text: "We can do thirty five dollars a unit, and less if the quantity is higher.")]
            } ?? []
            update(turn) { $0.answer = AskAnswer(text: text, sources: sources, model: "demo", seconds: 4.5) }
            running = false
        }
    }
    #endif
}

/// The Ask screen: questions and their answers, about one recording or all of them.
struct AskView: View {
    /// What the question is put to.
    let sessions: [SessionInfo]
    /// The recording's title when it is about one, nil for all.
    let scope: String?
    /// A question to put at once (typed into the search field).
    var first: String? = nil
    /// Opens a recording an answer points at (only when asking about all of them).
    var open: ((String) -> Void)?
    @EnvironmentObject private var ask: AskEngine
    @EnvironmentObject private var recorder: Recorder
    @EnvironmentObject private var summaries: SummaryWriter
    @Environment(\.dismiss) private var dismiss
    @State private var question = ""
    @FocusState private var typing: Bool

    private var suggestions: [String] {
        scope == nil
            ? ["What did I agree to do this week?", "Which prices or numbers came up?", "What was decided, and where?"]
            : ["What was decided?", "What do I need to do?", "Which numbers and dates came up?"]
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Text(scope.map { "About “\($0)”" } ?? "Across your \(sessions.count) recordings")
                            .font(.footnote)
                            .foregroundStyle(Color.ink3)
                        if ask.turns.isEmpty {
                            intro
                        }
                        ForEach(ask.turns) { turn in
                            TurnView(turn: turn, working: ask.running && turn.id == ask.turns.last?.id, open: open.map { o in
                                { name in dismiss(); o(name) }
                            })
                            .id(turn.id)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .padding(.vertical, 12)
                }
                .onChange(of: ask.turns) { turns in
                    if let last = turns.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
            }
            .background(Color.paper.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) { bar }
            .navigationTitle("Ask")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if !ask.turns.isEmpty { Button("Clear") { ask.clear() } }
                }
            }
            .onAppear {
                if ProcessInfo.processInfo.arguments.contains("-demoAsk"), ask.turns.isEmpty {
                    ask.ask("Which prices came up?", about: sessions)
                } else if let first, !first.isEmpty, ask.blocked(recording: recorder.isActive) == nil {
                    // the question came from the search field: put it at once
                    ask.ask(first, about: sessions)
                } else {
                    typing = ask.turns.isEmpty
                }
            }
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Ask anything about what was said.")
                .font(.system(.title3, design: .serif).weight(.semibold))
                .foregroundStyle(Color.ink)
            Text("The answer is generated on this phone from your transcripts and summaries, and points at the lines it came from. Check anything important against the recording.")
                .font(.subheadline)
                .foregroundStyle(Color.ink2)
            ForEach(suggestions, id: \.self) { text in
                Button {
                    question = ""
                    typing = false
                    ask.ask(text, about: sessions)
                } label: {
                    Text(text)
                        .font(.subheadline)
                        .foregroundStyle(Color.ink)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(Color.card, in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.hairline))
                }
                .buttonStyle(.plain)
                .disabled(ask.blocked(recording: recorder.isActive) != nil)
            }
        }
    }

    private var bar: some View {
        let blocked = ask.blocked(recording: recorder.isActive)
        return VStack(alignment: .leading, spacing: 6) {
            if let blocked {
                Text(blocked)
                    .font(.footnote)
                    .foregroundStyle(Color.ink2)
            }
            HStack(alignment: .bottom, spacing: 10) {
                TextField("Ask about what was said", text: $question, axis: .vertical)
                    .lineLimit(1...4)
                    .focused($typing)
                    .submitLabel(.send)
                    .onSubmit(send)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color.paper, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.hairline))
                if ask.running {
                    Button { ask.stop() } label: {
                        Image(systemName: "stop.circle.fill").font(.system(size: 32))
                    }
                    .accessibilityLabel("Stop")
                } else {
                    Button(action: send) {
                        Image(systemName: "arrow.up.circle.fill").font(.system(size: 32))
                    }
                    .disabled(blocked != nil || question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("Ask")
                }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(Color.card)
        .overlay(alignment: .top) { Rectangle().fill(Color.hairline).frame(height: 1) }
    }

    private func send() {
        let text = question
        guard ask.blocked(recording: recorder.isActive) == nil else { return }
        question = ""
        typing = false
        ask.ask(text, about: sessions)
    }
}

private struct TurnView: View {
    let turn: AskEngine.Turn
    let working: Bool
    let open: ((String) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(turn.question)
                .font(.system(.headline, design: .serif))
                .foregroundStyle(Color.ink)
            let text = turn.answer?.text ?? turn.draft
            VStack(alignment: .leading, spacing: 12) {
                if working && text.isEmpty {
                    WaveToLines(progress: nil, height: 44)
                    Text("Reading your recordings")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.ink2)
                }
                if !text.isEmpty {
                    Text(Self.tidy(text))
                        .font(.reading)
                        .lineSpacing(4)
                        .foregroundStyle(Color.ink)
                        .textSelection(.enabled)
                }
                if let problem = turn.problem {
                    Text(problem)
                        .font(.subheadline)
                        .foregroundStyle(Color.ink2)
                }
                if let sources = turn.answer?.sources, !sources.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("From").eyebrow()
                        ForEach(sources) { source in
                            Button {
                                open?(source.session)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(source.title) · \(SessionDetailView.clock.string(from: source.time))")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(open == nil ? Color.ink2 : Color.accent)
                                    Text(source.text)
                                        .font(.footnote)
                                        .foregroundStyle(Color.ink2)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(open == nil)
                        }
                    }
                    .padding(.top, 2)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.hairline))
        }
    }

    /// The model's list marks and emphasis, as plain text.
    static func tidy(_ raw: String) -> String {
        raw.replacingOccurrences(of: "**", with: "")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                let t = line.drop { $0 == " " }
                for mark in ["*   ", "* ", "- "] where t.hasPrefix(mark) { return "•  " + t.dropFirst(mark.count) }
                return String(line)
            }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
