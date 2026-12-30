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

    /// The question the -demoAsk test switch puts.
    static var demoQuestion: String {
        #if targetEnvironment(simulator)
        if let saved = Saved.current { return saved.question }
        #endif
        return "Which prices came up?"
    }

    /// Whether a question can be put right now, and if not, why.
    func blocked(recording: Bool) -> String? {
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-demoAsk") { return nil }
        #endif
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
    /// A question and its answer saved as Documents/demo_ask.json (an answer generated elsewhere by the same
    /// model and code), shown in place of the built-in example.
    struct Saved: Decodable {
        struct Line: Decodable { let session: String; let time: String; let text: String }
        let question: String
        let answer: String
        let seconds: Double
        let sources: [Line]

        static let current: Saved? = {
            let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("demo_ask.json")
            return (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
        }()
    }

    private func demo(_ turn: UUID, sessions: [SessionInfo]) {
        running = true
        let saved = Saved.current
        let text = saved?.answer ?? "Two prices came up. The supplier quoted about 35 USD a unit for the standard pump (Pump supplier at hall 2, 09:52), and said the price falls with quantity; 500 units can reach Mumbai in three weeks (09:55).\n\n* Minimum order quantity was asked for and not settled\n* You said you would send the quantity needed for a quote"
        let first = sessions.first
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            for step in 1...30 {
                try? await Task.sleep(nanoseconds: 90_000_000)
                update(turn) { $0.draft = String(text.prefix(text.count * step / 30)) }
            }
            var sources: [AskSource] = first.map { s in
                let start = SessionReader.startDate(of: s) ?? Date()
                return [AskSource(session: s.name, title: SessionTitle.title(of: s, start: start), time: start.addingTimeInterval(72),
                                  text: "We can do thirty five dollars a unit, and less if the quantity is higher.")]
            } ?? []
            if let saved {
                let stamp = DateFormatter()
                stamp.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
                sources = saved.sources.compactMap { line in
                    guard let s = sessions.first(where: { $0.name == line.session }), let time = stamp.date(from: line.time) else { return nil }
                    return AskSource(session: s.name, title: SessionTitle.title(of: s, start: SessionReader.startDate(of: s) ?? time), time: time, text: line.text)
                }
            }
            update(turn) { $0.answer = AskAnswer(text: text, sources: sources, model: "demo", seconds: saved?.seconds ?? 4.5) }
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
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Ask")
                            .font(.display(48, .regular, italic: true))
                            .tracking(-1)
                            .foregroundStyle(Color.ink)
                            .accessibilityAddTraits(.isHeader)
                        Rule(weight: 3).padding(.top, 6)
                        Rule().padding(.top, 3)
                        Text(scope.map { "About “\($0)”" } ?? "Across your \(sessions.count) recordings")
                            .eyebrow()
                            .padding(.vertical, 10)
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
                    .padding(.horizontal, 22)
                    .padding(.bottom, 16)
                }
                .onChange(of: ask.turns) { turns in
                    // the question stays at the top with its answer under it, however long the answer grows
                    if let last = turns.last { withAnimation { proxy.scrollTo(last.id, anchor: .top) } }
                }
            }
            .background(Color.paper.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) { bar }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color.paper, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .font(.display(18, .regular, italic: true))
                }
                ToolbarItem(placement: .confirmationAction) {
                    if !ask.turns.isEmpty {
                        Button("Clear") { ask.clear() }
                            .font(.display(18, .regular, italic: true))
                    }
                }
            }
            .onAppear {
                if ProcessInfo.processInfo.arguments.contains("-demoAsk"), ask.turns.isEmpty {
                    ask.ask(AskEngine.demoQuestion, about: sessions)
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
        VStack(alignment: .leading, spacing: 0) {
            Text("Ask anything about what was said.")
                .font(.display(24, .medium))
                .foregroundStyle(Color.ink)
                .padding(.top, 14)
            Text("The answer is generated on this phone from your transcripts and summaries, and points at the lines it came from. Check anything important against the recording.")
                .font(.subheadline)
                .lineSpacing(3)
                .foregroundStyle(Color.ink2)
                .padding(.top, 8)
                .padding(.bottom, 18)
            ForEach(suggestions, id: \.self) { text in
                Button {
                    question = ""
                    typing = false
                    ask.ask(text, about: sessions)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(text)
                            .font(.display(18, .regular, italic: true))
                            .foregroundStyle(Color.ink)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 8)
                        Image(systemName: "arrow.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Color.accent)
                    }
                    .padding(.vertical, 14)
                    .frame(minHeight: 44)
                    .overlay(alignment: .top) { Rule(color: .hairline) }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(ask.blocked(recording: recorder.isActive) != nil)
            }
        }
        .overlay(alignment: .top) { Rule(color: .hairline) }
    }

    private var bar: some View {
        let blocked = ask.blocked(recording: recorder.isActive)
        return VStack(alignment: .leading, spacing: 6) {
            if let blocked {
                Text(blocked)
                    .font(.display(15, .regular, italic: true))
                    .foregroundStyle(Color.ink2)
            }
            HStack(alignment: .bottom, spacing: 12) {
                TextField("Ask about what was said", text: $question, axis: .vertical)
                    .font(.display(18))
                    .lineLimit(1...4)
                    .focused($typing)
                    .submitLabel(.send)
                    .onSubmit(send)
                    .padding(.vertical, 10)
                    .overlay(alignment: .bottom) { Rule() }
                if ask.running {
                    Button { ask.stop() } label: {
                        ZStack {
                            Circle().strokeBorder(Color.ink, lineWidth: 2)
                            RoundedRectangle(cornerRadius: 3).fill(Color.ink).frame(width: 14, height: 14)
                        }
                        .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Stop")
                } else {
                    let empty = blocked != nil || question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    Button(action: send) {
                        ZStack {
                            Circle().fill(empty ? Color.hairline : Color.ink)
                            Image(systemName: "arrow.up")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(Color.paper)
                        }
                        .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .disabled(empty)
                    .accessibilityLabel("Ask")
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(Color.paper)
        .overlay(alignment: .top) { Rule().padding(.horizontal, 22) }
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
        VStack(alignment: .leading, spacing: 12) {
            // the question as a heading, the answer under it as running text: a column of questions and answers
            Text(turn.question)
                .font(.display(22, .medium))
                .foregroundStyle(Color.ink)
                .padding(.top, 16)
            let text = turn.answer?.text ?? turn.draft
            if working && text.isEmpty {
                WaveToLines(progress: nil, height: 44)
                Text("Reading your recordings")
                    .font(.display(17, .regular, italic: true))
                    .foregroundStyle(Color.ink2)
            }
            if !text.isEmpty {
                Text(Self.tidy(text))
                    .font(.reading)
                    .lineSpacing(5)
                    .foregroundStyle(Color.ink)
                    .textSelection(.enabled)
            }
            if let problem = turn.problem {
                Text(problem)
                    .font(.display(17, .regular, italic: true))
                    .foregroundStyle(Color.ink2)
            }
            if let sources = turn.answer?.sources, !sources.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("From")
                        .font(.display(17, .regular, italic: true))
                        .foregroundStyle(Color.ink2)
                    ForEach(sources) { source in
                        Button {
                            open?(source.session)
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("\(source.title) · \(SessionDetailView.clock.string(from: source.time))")
                                    .eyebrow(open == nil ? .ink2 : .accent)
                                    .multilineTextAlignment(.leading)
                                Text(source.text)
                                    .font(.subheadline)
                                    .foregroundStyle(Color.ink2)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(open == nil)
                    }
                }
                .padding(.top, 12)
                .overlay(alignment: .top) { Rule(color: .hairline) }
            }
        }
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Rule() }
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
