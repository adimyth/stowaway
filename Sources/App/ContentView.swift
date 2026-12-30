import SwiftUI
import UIKit

enum AppInfo {
    static var name: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? "Recorder"
    }
}

/// The whole app is one list of recordings with a record button under it. Recording opens a quiet full-screen
/// view that can be put away; a recording opens its transcript and player; settings live in a sheet.
struct ContentView: View {
    @EnvironmentObject private var recorder: Recorder
    @EnvironmentObject private var later: LaterTranscriber
    @EnvironmentObject private var summaries: SummaryWriter
    @EnvironmentObject private var tagger: SpeakerTagger
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("appearance") private var appearance = Appearance.system
    @StateObject private var library = Library()
    @State private var path: [SessionInfo] = []
    @State private var showRecording = false
    @State private var showSettings = false
    @State private var showAsk = false
    /// A question typed into the search field, handed to Ask.
    @State private var askFirst: String?
    @State private var query = ""
    /// The session being recorded, to open it when the recording ends.
    @State private var liveSessionName: String?
    /// Recordings whose transcript was already attempted this run, so a failure is not retried forever.
    @State private var triedTranscribing: Set<String> = []

    var body: some View {
        NavigationStack(path: $path) {
            HomeList(library: library, query: query, liveName: recorder.currentSessionName, ask: { askFirst = $0; showAsk = true },
                     open: { path = [$0] }, reload: { library.load(recorder.sessions) })
                .navigationTitle(AppInfo.name)
                .toolbarBackground(Color.paper, for: .navigationBar)
                .navigationDestination(for: SessionInfo.self) { session in
                    // its own identity: going from one recording straight to another must not keep the first one's text
                    SessionDetailView(session: session).id(session.name)
                }
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button("Ask") { askFirst = nil; showAsk = true }
                            .fontWeight(.semibold)
                            .disabled(recorder.sessions.isEmpty)
                            .accessibilityHint("Ask a question about your recordings")
                    }
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button { showSettings = true } label: {
                            Image(systemName: "slider.horizontal.3")
                        }
                        .accessibilityLabel("Settings")
                    }
                }
                .sheet(isPresented: $showAsk) {
                    AskView(sessions: recorder.sessions, scope: nil, first: askFirst) { name in
                        if let session = recorder.sessions.first(where: { $0.name == name }) { path = [session] }
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if path.isEmpty {
                        RecordDock(showRecording: $showRecording, showSettings: $showSettings)
                    }
                }
        }
        .tint(.ember)
        .preferredColorScheme(appearance.scheme)
        .fullScreenCover(isPresented: $showRecording) {
            RecordingView()
                .environmentObject(recorder)
                .tint(.ember)
                .preferredColorScheme(appearance.scheme)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(library: library)
                .environmentObject(recorder)
                .environmentObject(summaries)
                .environmentObject(tagger)
                .tint(.ember)
                .preferredColorScheme(appearance.scheme)
        }
        .alert("Transcription", isPresented: Binding(
            get: { later.errorMessage != nil },
            set: { if !$0 { later.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(later.errorMessage ?? "")
        }
        .onChange(of: later.finished) { _ in
            library.load(recorder.sessions)
            if later.running == nil { writeSummaries() }
        }
        .onChange(of: summaries.finished) { _ in library.load(recorder.sessions) }
        .onChange(of: tagger.finished) { _ in
            if tagger.running == nil { writeSummaries() }
        }
        .alert("Voices", isPresented: Binding(
            get: { tagger.errorMessage != nil },
            set: { if !$0 { tagger.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(tagger.errorMessage ?? "")
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                transcribeIfCharging()
                writeSummaries()
            }
        }
        .alert("Summary", isPresented: Binding(
            get: { summaries.errorMessage != nil },
            set: { if !$0 { summaries.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(summaries.errorMessage ?? "")
        }
        .alert(AppInfo.name, isPresented: Binding(
            get: { recorder.errorMessage != nil },
            set: { if !$0 { recorder.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(recorder.errorMessage ?? "")
        }
        .onAppear { library.load(recorder.sessions) }
        .onChange(of: recorder.sessions) { library.load($0) }
        .onChange(of: recorder.status) { status in
            switch status {
            case .starting:
                // a transcript of another recording needs the recogniser this one is about to use; speakers,
                // summaries and questions carry on
                later.stop()
                showRecording = true
            case .recording:
                liveSessionName = recorder.currentSessionName
                writeSummaries()
                // for testing: look at another recording while this one is being made
                if ProcessInfo.processInfo.arguments.contains("-browseWhileRecording") { showRecording = false }
            case .idle:
                // the recording ended: put the live view away and show what was recorded
                showRecording = false
                if let name = liveSessionName, let session = recorder.sessions.first(where: { $0.name == name }) {
                    path = [session]
                }
                liveSessionName = nil
                writeSummaries()
            default:
                break
            }
        }
        .task {
            // For screenshots in the simulator.
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-openLast"), let last = recorder.sessions.first { path = [last] }
            if let i = args.firstIndex(of: "-openNamed"), args.count > i + 1,
               let named = recorder.sessions.first(where: { $0.name == args[i + 1] }) { path = [named] }
            if args.contains("-openSettings") { showSettings = true }
            if args.contains("-openAsk") { showAsk = true }
            // for testing from the Mac: generate one recording's summary again
            if let i = args.firstIndex(of: "-regenerate"), args.count > i + 1,
               let named = recorder.sessions.first(where: { $0.name == args[i + 1] }) {
                path = [named]
                summaries.retry(named)
                summaries.write(for: named)
            }
            if args.contains("-transcribePending") {
                later.transcribe(recorder.sessions, languages: recorder.languageCodes)
            } else {
                transcribeIfCharging()
            }
            // a fresh launch does not report "became active": catch up on voices and summaries here too
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            writeSummaries()
        }
    }

    /// Everything a finished recording still lacks is done by itself, one thing at a time: the transcript (after
    /// battery saver), then who spoke, then the summary. Only while the app is on screen and not recording.
    private func writeSummaries() {
        guard UIApplication.shared.applicationState == .active else { return }
        if later.running != nil || ModelGate.user != nil { return }
        if recorder.status != .idle {
            // while recording: everything but transcripts, and not for the recording being made
            let others = recorder.sessions.filter { $0.name != recorder.currentSessionName && !LaterTranscriber.isPending($0) }
            if recorder.isActive, !tagger.tagMissing(in: others), summaries.roomWhileRecording {
                summaries.writeMissing(in: others)
            }
            return
        }
        let pending = recorder.sessions.filter { LaterTranscriber.isPending($0) && !triedTranscribing.contains($0.name) }
        // on a nearly empty battery the transcript waits for the charger (or for "Generate transcript")
        UIDevice.current.isBatteryMonitoringEnabled = true
        let level = UIDevice.current.batteryLevel
        let low = UIDevice.current.batteryState == .unplugged && level >= 0 && level <= 0.2
        if !pending.isEmpty && !low {
            pending.forEach { triedTranscribing.insert($0.name) }
            later.transcribe(pending, languages: recorder.languageCodes)
            return
        }
        if tagger.tagMissing(in: recorder.sessions) { return }
        summaries.writeMissing(in: recorder.sessions)
    }

    /// Battery saver's recordings are transcribed by themselves when the phone is on charge and the app is open.
    private func transcribeIfCharging() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let state = UIDevice.current.batteryState
        guard recorder.status == .idle, state == .charging || state == .full else { return }
        later.transcribe(recorder.sessions, languages: recorder.languageCodes)
    }
}

enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "Same as the phone"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    var scheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

// MARK: - Library

/// What the list shows for one recording, read from its files once.
struct SessionSummary: Identifiable, Equatable {
    let session: SessionInfo
    let title: String
    let start: Date?
    let duration: TimeInterval
    let sentences: Int
    let preview: String
    /// Everything said, lowercased, for search.
    let text: String
    let original: String
    /// Recorded in battery saver and not transcribed yet.
    let pending: Bool
    /// The written summary, when there is one.
    let summary: String

    var id: String { session.id }
}

@MainActor
final class Library: ObservableObject {
    @Published private(set) var summaries: [SessionSummary] = []
    @Published private(set) var totalBytes: Int64 = 0

    func load(_ sessions: [SessionInfo]) {
        Task.detached(priority: .userInitiated) {
            let summaries = sessions.map(Self.summarize)
            let bytes = sessions.reduce(Int64(0)) { $0 + SessionFiles.size(of: $1) }
            await MainActor.run {
                self.summaries = summaries
                self.totalBytes = bytes
            }
        }
    }

    nonisolated private static func summarize(_ session: SessionInfo) -> SessionSummary {
        let spoken = SessionReader.entries(of: session).filter { !$0.isNote }
        let all = spoken.map(\.text).joined(separator: " ")
        // 32 kbit/s audio: 4000 bytes a second
        let duration = Double(SessionFiles.audioBytes(of: session)) / 4000
        let start = SessionReader.startDate(of: session)
        return SessionSummary(
            session: session,
            title: SessionTitle.title(of: session, start: start),
            start: start,
            duration: duration,
            sentences: spoken.count,
            preview: String(all.prefix(160)),
            text: all.lowercased(),
            original: all,
            pending: Untranscribed.exists(in: session.url),
            summary: SummaryStore.read(in: session.url)?.summary ?? "")
    }
}

// MARK: - Home

extension HomeList {
    /// The recordings that have the typed words, in any order and with little words ("whom", "did", "the") left
    /// out; the exact phrase still counts. `needle` is what a row shows the surroundings of.
    static func search(_ typed: String, in all: [SessionSummary]) -> (shown: [SessionSummary], needle: String) {
        guard !typed.isEmpty else { return (all, "") }
        let phrase = all.filter { $0.text.contains(typed) || $0.title.lowercased().contains(typed) }
        if !phrase.isEmpty { return (phrase, typed) }
        let terms = Asker.terms(of: typed)
        guard !terms.isEmpty else { return ([], typed) }
        func has(_ s: SessionSummary, _ term: String) -> Bool { s.text.contains(term) || s.title.lowercased().contains(term) }
        // every word; failing that, the recordings with the most of them
        let every = all.filter { s in terms.allSatisfy { has(s, $0) } }
        if !every.isEmpty {
            let rarest = terms.min { a, b in all.filter { has($0, a) }.count < all.filter { has($0, b) }.count } ?? terms[0]
            return (every, rarest)
        }
        let counted = all.map { s in (s, terms.filter { has(s, $0) }.count) }.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }
        guard let best = counted.first?.1 else { return ([], typed) }
        let some = counted.filter { $0.1 == best }.map(\.0)
        let word = terms.first { t in some.contains { has($0, t) } } ?? terms[0]
        return (some, word)
    }
}

private struct HomeList: View {
    @ObservedObject var library: Library
    let query: String
    let liveName: String?
    let ask: (String) -> Void
    let open: (SessionInfo) -> Void
    let reload: () -> Void
    @EnvironmentObject private var recorder: Recorder
    @State private var renaming: SessionInfo?

    var body: some View {
        let typed = query.trimmingCharacters(in: .whitespaces).lowercased()
        let found = Self.search(typed, in: library.summaries)
        let shown = found.shown
        let needle = found.needle
        return ScrollViewReader { proxy in
        List {
            if library.summaries.isEmpty {
                EmptyLibrary()
                    .plainRow()
            } else if !typed.isEmpty {
                // search finds words; a question is for Ask, which reads the recordings and answers
                if typed.split(separator: " ").count >= 3 {
                    Button { ask(query.trimmingCharacters(in: .whitespaces)) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "sparkle.magnifyingglass")
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Ask this instead").font(.rowTitle)
                                Text("Reads your recordings and answers the question").font(.meta).foregroundStyle(Color.ink2)
                            }
                            Spacer()
                        }
                        .foregroundStyle(Color.ember)
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                    .plainRow()
                }
                if shown.isEmpty {
                    Text("No recording has the words “\(query)”.")
                        .foregroundStyle(Color.ink2)
                        .plainRow()
                }
            }
            ForEach(days(of: shown), id: \.title) { day in
                Text(day.title)
                    .eyebrow()
                    .padding(.top, 14)
                    .padding(.leading, 4)
                    .plainRow()
                    .accessibilityAddTraits(.isHeader)
                ForEach(day.items) { summary in
                    let isLive = summary.session.name == liveName
                    Button { open(summary.session) } label: {
                        SessionRow(summary: summary, isLive: isLive, needle: needle)
                    }
                    .buttonStyle(.plain)
                    .plainRow()
                    .swipeActions {
                        if !isLive {
                            Button("Delete", role: .destructive) { recorder.delete(summary.session) }
                        }
                        Button("Title") { renaming = summary.session }
                            .tint(.gray)
                    }
                    .contextMenu {
                        Button { renaming = summary.session } label: { Label("Change title", systemImage: "pencil") }
                        if !isLive {
                            Button(role: .destructive) { recorder.delete(summary.session) } label: { Label("Delete", systemImage: "trash") }
                        }
                    }
                }
            }
            Color.clear.frame(height: 28).plainRow().id("listEnd")
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color.paper.ignoresSafeArea())
        .modifier(RenameAlert(session: $renaming, done: reload))
        .onAppear { recorder.refreshSessions() }
        .task {
            // for screenshots: the end of the list, to see that the last recording clears the record button
            guard ProcessInfo.processInfo.arguments.contains("-scrollBottom") else { return }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            proxy.scrollTo("listEnd", anchor: .bottom)
        }
        }
    }

    private struct Day {
        let title: String
        var items: [SessionSummary]
    }

    private func days(of summaries: [SessionSummary]) -> [Day] {
        let calendar = Calendar.current
        let format = DateFormatter()
        format.dateFormat = "EEEE d MMMM"
        var out: [Day] = []
        for summary in summaries {
            var title = "Earlier"
            if let start = summary.start {
                title = calendar.isDateInToday(start) ? "Today"
                    : calendar.isDateInYesterday(start) ? "Yesterday" : format.string(from: start)
            }
            if out.last?.title == title {
                out[out.count - 1].items.append(summary)
            } else {
                out.append(Day(title: title, items: [summary]))
            }
        }
        return out
    }
}

private struct EmptyLibrary: View {
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "waveform")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(Color.ink2)
            Text("Nothing recorded yet")
                .font(.headline)
            Text("Tap the button below, then lock the phone and put it away. It keeps listening and transcribes what is said, on this phone only.")
                .font(.subheadline)
                .foregroundStyle(Color.ink2)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 80)
        .padding(.horizontal, 24)
    }
}

private extension View {
    /// A list row that is only its content, on the page colour.
    func plainRow() -> some View {
        listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
    }
}

/// One recording as a card: its title with the time and date at the right end, what it was about, and how long
/// it is, or what is being done to it.
private struct SessionRow: View {
    let summary: SessionSummary
    let isLive: Bool
    let needle: String
    @EnvironmentObject private var later: LaterTranscriber
    @EnvironmentObject private var tagger: SpeakerTagger
    @EnvironmentObject private var summaries: SummaryWriter

    var body: some View {
        let work = isLive ? nil : workStatus(for: summary.session.name, later: later, tagger: tagger, summaries: summaries)
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 10) {
                Text(summary.title)
                    .font(.rowTitle)
                    .foregroundStyle(Color.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(time)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Color.ink2)
                    Text(day)
                        .font(.caption)
                        .foregroundStyle(Color.ink3)
                }
            }
            if let work {
                HStack(spacing: 10) {
                    WaveToLines(progress: work.progress, columns: 16, height: 18)
                        .frame(width: 84)
                    Text(work.stage.line)
                        .font(.subheadline)
                        .foregroundStyle(Color.ink2)
                }
                .padding(.vertical, 3)
            } else {
                Text(snippet)
                    .font(.subheadline)
                    .foregroundStyle(Color.ink2)
                    .lineLimit(2)
                    .lineSpacing(2)
                    .multilineTextAlignment(.leading)
            }
            HStack(spacing: 6) {
                if isLive {
                    Circle().fill(Color.ember).frame(width: 7, height: 7)
                    Text("Recording now")
                        .foregroundStyle(Color.ember)
                } else {
                    Image(systemName: "waveform")
                    Text(formatLength(summary.duration))
                }
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(Color.ink3)
            .padding(.top, 1)
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.hairline))
        .contentShape(Rectangle())
    }

    private var time: String {
        guard let start = summary.start else { return "" }
        return DateFormatter.localizedString(from: start, dateStyle: .none, timeStyle: .short)
    }

    /// "30 Dec", or with the year when it is not this one.
    private var day: String {
        guard let start = summary.start else { return "" }
        let f = DateFormatter()
        f.dateFormat = Calendar.current.isDate(start, equalTo: Date(), toGranularity: .year) ? "d MMM" : "d MMM yyyy"
        return f.string(from: start)
    }

    /// The first words said, or the words around what the search found.
    private var snippet: String {
        if summary.pending && !isLive && needle.isEmpty && summary.sentences == 0 {
            return "The audio is saved. The transcript will be generated."
        }
        if summary.sentences == 0 { return isLive ? "Listening…" : "No speech was transcribed" }
        if needle.isEmpty && !summary.summary.isEmpty { return summary.summary }
        guard !needle.isEmpty, let range = summary.text.range(of: needle) else { return summary.preview }
        let offset = summary.text.distance(from: summary.text.startIndex, to: range.lowerBound)
        let text = summary.original
        guard text.count == summary.text.count else { return summary.preview }
        let from = text.index(text.startIndex, offsetBy: max(0, offset - 40))
        let to = text.index(from, offsetBy: 160, limitedBy: text.endIndex) ?? text.endIndex
        return (offset > 40 ? "…" : "") + text[from..<to]
    }
}

/// "42 min", "1 h 05 min", "35 s".
func formatLength(_ seconds: TimeInterval) -> String {
    let s = Int(seconds.rounded())
    if s < 60 { return "\(s) s" }
    if s < 3600 { return "\(s / 60) min" }
    return String(format: "%d h %02d min", s / 3600, s / 60 % 60)
}

// MARK: - Record dock

/// Under the list: the record button, or while recording a strip that says so and opens the live view.
/// What everyone who records other people has to know. Shown once before the first recording, and in Settings.
enum Consent {
    static let notice = "Stowaway records everyone within earshot. In many places it is against the law to record a conversation unless the people in it have agreed. Tell them before you start. Recordings stay on this phone."
}

private struct RecordDock: View {
    @EnvironmentObject private var recorder: Recorder
    @AppStorage("consentSeen") private var consentSeen = false
    @State private var askConsent = false
    @Binding var showRecording: Bool
    @Binding var showSettings: Bool

    var body: some View {
        Group {
            if recorder.status == .idle {
                idle
            } else {
                live
            }
        }
        .frame(maxWidth: .infinity)
        .background(Color.paper.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Rectangle().fill(Color.hairline).frame(height: 1) }
    }

    private var idle: some View {
        VStack(spacing: 6) {
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                if consentSeen { recorder.start() } else { askConsent = true }
            } label: {
                ZStack {
                    Circle().fill(Color.card)
                    Circle().strokeBorder(Color.hairline, lineWidth: 3)
                    Circle().fill(Color.ember).padding(7)
                }
                .frame(width: 68, height: 68)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Start recording")
            .alert("Tell people you are recording", isPresented: $askConsent) {
                Button("I will. Start recording") {
                    consentSeen = true
                    recorder.start()
                }
                Button("Not now", role: .cancel) {}
            } message: {
                Text(Consent.notice)
            }
            .onAppear { if ProcessInfo.processInfo.arguments.contains("-showConsent") { askConsent = true } }
            Text("Tap once, then put your phone away")
                .font(.footnote)
                .foregroundStyle(Color.ink2)
        }
        .padding(.top, 12)
        .padding(.bottom, 6)
    }

    private var live: some View {
        Button { showRecording = true } label: {
            HStack(spacing: 12) {
                Circle()
                    .fill(recorder.isPaused ? Color.orange : Color.ember)
                    .frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(statusTitle(recorder.status))
                            .font(.subheadline.weight(.semibold))
                        if let start = recorder.startedAt {
                            TimelineView(.periodic(from: start, by: 1)) { context in
                                Text(formatDuration(context.date.timeIntervalSince(start)))
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundStyle(Color.ink2)
                            }
                        }
                    }
                    Text(lastWords)
                        .font(.footnote)
                        .foregroundStyle(Color.ink2)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.ink2)
            }
            .padding(.horizontal)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the recording")
    }

    private var lastWords: String {
        if recorder.isSaving { return "Battery saver: saving audio, transcript when it ends" }
        if !recorder.partial.isEmpty { return recorder.partial }
        return recorder.lines.reversed().compactMap(LiveLine.init).first { !$0.isNote }?.text ?? "Listening…"
    }
}

func statusTitle(_ status: Recorder.Status) -> String {
    switch status {
    case .idle: return "Ready"
    case .starting: return "Getting ready…"
    case .recording: return "Recording"
    case .paused: return "Not recording"
    case .stopping: return "Finishing…"
    }
}

/// A line of the running transcript, taken apart: "[12:30:08] (en) text" or "[12:30:08] -- note --".
struct LiveLine: Identifiable {
    let id: Int
    let time: String
    let text: String
    let isNote: Bool

    init?(_ line: DisplayLine) {
        var rest = Substring(line.text)
        var time = ""
        if rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
            time = String(rest[rest.index(after: rest.startIndex)..<close])
            rest = rest[rest.index(after: close)...].drop { $0 == " " }
        }
        if line.isNote {
            var note = String(rest)
            if note.hasPrefix("-- ") { note.removeFirst(3) }
            if note.hasSuffix(" --") { note.removeLast(3) }
            // which language the recogniser is on is its own business
            if note.hasPrefix("language:") { return nil }
            text = note
        } else {
            if rest.hasPrefix("("), let close = rest.firstIndex(of: ")"), rest.distance(from: rest.startIndex, to: close) <= 4 {
                rest = rest[rest.index(after: close)...].drop { $0 == " " }
            }
            text = String(rest)
        }
        id = line.id
        self.time = time
        isNote = line.isNote
    }
}

// MARK: - Recording

/// The live view: how long, whether the microphone hears anything, what was said, and Stop. It can be put away
/// (the recording carries on) and nothing on it needs attention.
private struct RecordingView: View {
    @EnvironmentObject private var recorder: Recorder
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.down")
                        .font(.title3.weight(.semibold))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Hide. The recording carries on")
                Spacer()
                Menu {
                    Toggle("Live Transcription", isOn: $recorder.liveWords)
                    Text("Uses more battery")
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Options")
            }
            .padding(.horizontal, 8)

            VStack(spacing: 6) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(recorder.status == .recording ? Color.ember : recorder.isPaused ? .orange : Color.ink3)
                        .frame(width: 10, height: 10)
                    Text(statusTitle(recorder.status))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.ink2)
                }
                if let start = recorder.startedAt {
                    TimelineView(.periodic(from: start, by: 1)) { context in
                        Text(formatDuration(context.date.timeIntervalSince(start)))
                            .font(.system(size: 54, weight: .light, design: .serif).monospacedDigit())
                            .foregroundStyle(Color.ink)
                    }
                } else {
                    Text("0:00")
                        .font(.system(size: 54, weight: .light, design: .serif).monospacedDigit())
                        .foregroundStyle(Color.ink3)
                }
                if case .paused(let why) = recorder.status {
                    Text(why)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                }
                LevelWave(level: recorder.status == .recording ? recorder.level : 0)
                    .padding(.top, 4)
            }
            .padding(.bottom, 12)

            Divider()
            LiveTranscript()
            Divider()

            VStack(spacing: 8) {
                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    recorder.stop()
                } label: {
                    ZStack {
                        Circle().fill(Color.card)
                        Circle().strokeBorder(Color.hairline, lineWidth: 3)
                        if busy {
                            ProgressView()
                        } else {
                            RoundedRectangle(cornerRadius: 7).fill(Color.ember).frame(width: 28, height: 28)
                        }
                    }
                    .frame(width: 68, height: 68)
                }
                .buttonStyle(.plain)
                .disabled(busy)
                .accessibilityLabel("Stop recording")
                Text(busy ? statusTitle(recorder.status) : "Lock the phone or switch apps: it keeps listening")
                    .font(.footnote)
                    .foregroundStyle(Color.ink2)
            }
            .padding(.top, 12)
            .padding(.bottom, 6)
        }
        .background(Color.paper.ignoresSafeArea())
    }

    private var busy: Bool { recorder.status == .starting || recorder.status == .stopping }
}

/// The last few seconds of microphone level as bars: it should move when someone speaks.
private struct LevelWave: View {
    let level: Float
    @State private var history = [Float](repeating: 0, count: 36)

    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(history.indices, id: \.self) { i in
                Capsule()
                    .fill(Color.ember.opacity(0.35 + 0.65 * Double(i) / Double(history.count)))
                    .frame(width: 3, height: max(3, CGFloat(history[i]) * 40))
            }
        }
        .frame(height: 42)
        .onChange(of: level) { new in
            history.removeFirst()
            history.append(new)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Microphone level")
        .accessibilityValue("\(Int(level * 100)) percent")
    }
}

private struct LiveTranscript: View {
    @EnvironmentObject private var recorder: Recorder

    var body: some View {
        let lines = recorder.lines.compactMap(LiveLine.init)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if recorder.isSaving {
                        Label("Battery saver is on. The audio is being saved, and the transcript and summary are generated when the recording ends.", systemImage: "battery.25")
                            .font(.subheadline)
                            .foregroundStyle(Color.ink2)
                    } else if lines.isEmpty && recorder.partial.isEmpty {
                        Text(recorder.liveWords ? "Listening. Words appear here as they are spoken."
                                                : "Listening. Each sentence appears here a few seconds after it is finished.")
                            .foregroundStyle(Color.ink2)
                    }
                    ForEach(lines) { line in
                        if line.isNote {
                            Text("\(line.time)  \(line.text)")
                                .font(.footnote)
                                .foregroundStyle(Color.ink2)
                        } else {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(line.time)
                                    .font(.meta)
                                    .foregroundStyle(Color.ink3)
                                Text(line.text)
                                    .font(.reading)
                                    .lineSpacing(3)
                                    .foregroundStyle(Color.ink)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                    if !recorder.partial.isEmpty {
                        Text(recorder.partial)
                            .font(.reading)
                            .lineSpacing(3)
                            .foregroundStyle(Color.ink2)
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .onChange(of: recorder.lines.count) { _ in proxy.scrollTo("end", anchor: .bottom) }
            .onChange(of: recorder.partial) { _ in proxy.scrollTo("end", anchor: .bottom) }
        }
    }
}

// MARK: - Settings

private struct SettingsView: View {
    @EnvironmentObject private var recorder: Recorder
    @EnvironmentObject private var tagger: SpeakerTagger
    @ObservedObject var library: Library
    @Environment(\.dismiss) private var dismiss
    @AppStorage("appearance") private var appearance = Appearance.system

    var body: some View {
        NavigationStack {
            Form {
                ForEach(LanguageChoice.groups, id: \.self) { group in
                    Section {
                        ForEach(LanguageChoice.allCases.filter { $0.group == group }) { choice in
                            let on = recorder.languages.contains(choice)
                            let full = !on && recorder.languages.count >= LanguageChoice.most
                            Button {
                                if on {
                                    recorder.languages.remove(choice)
                                } else {
                                    recorder.languages.insert(choice)
                                }
                            } label: {
                                HStack {
                                    Text(choice.title)
                                        .foregroundStyle(full ? Color.ink3 : Color.ink)
                                    Spacer()
                                    if on {
                                        Image(systemName: "checkmark")
                                            .fontWeight(.semibold)
                                            .foregroundStyle(Color.ember)
                                    }
                                }
                            }
                            .tint(.primary)
                            .disabled(full)
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                        .disabled(recorder.status != .idle)
                        .listRowBackground(Color.card)
                    } header: {
                        Text(group == LanguageChoice.groups[0] ? "Listen for · \(group)" : group)
                    } footer: {
                        if group == LanguageChoice.groups.last {
                            Text(recorder.status == .idle
                                 ? "Tick the languages you expect to hear, up to \(LanguageChoice.most). Everything ticked is listened for at once and the language is worked out sentence by sentence, so there is nothing to choose while recording. A language mixed with English (Hinglish) needs only that language ticked. Fewer languages use less battery."
                                 : "The languages can be changed when the recording is stopped.")
                        }
                    }
                }
                Section {
                    Picker("Battery saver", selection: $recorder.saver) {
                        ForEach(Recorder.SaverMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .listRowBackground(Color.card)
                } footer: {
                    Text("In battery saver the audio is only saved while recording, and the transcript is generated when the recording ends. Under 20% battery it waits for the charger. Automatic turns battery saver on in Low Power Mode or under 20% battery.")
                }
                Section {
                    Toggle("Live Transcription", isOn: $recorder.liveWords)
                        .listRowBackground(Color.card)
                } footer: {
                    Text("Off: each sentence appears a few seconds after it is finished. On: words appear at once while you watch, which uses more battery and catches less in a noisy room. It pauses by itself when the phone is locked.")
                }
                Section {
                    Picker("Appearance", selection: $appearance) {
                        ForEach(Appearance.allCases) { choice in
                            Text(choice.title).tag(choice)
                        }
                    }
                    .listRowBackground(Color.card)
                }
                Section {
                    if tagger.ownerSamples == 0 {
                        Text("Not known yet")
                            .foregroundStyle(Color.ink2)
                            .listRowBackground(Color.card)
                    } else {
                        LabeledContent("Your voice", value: tagger.ownerSamples == 1 ? "Known from 1 line" : "Known from \(tagger.ownerSamples) lines")
                            .listRowBackground(Color.card)
                        Button("Forget my voice", role: .destructive) { tagger.forgetOwner() }
                            .listRowBackground(Color.card)
                    }
                } header: {
                    Text("Who is speaking")
                } footer: {
                    Text("Each recording's voices are told apart on this phone after it ends. To teach it yours, hold a line you said in any transcript and choose “This is me”; every recording is then relabelled. It is right most of the time on long turns and often wrong on short ones or in a crowd.")
                }
                Section {
                    SummaryModelRow()
                        .listRowBackground(Color.card)
                } header: {
                    Text("Summaries")
                } footer: {
                    Text("Each recording gets a title, a summary, key points and to-dos, generated on this phone while the app is open. Gemma 4, Google's open model, writes the better summaries and also handles Hindi; it is a one-time \(SummaryWriter.modelSize) download. Without it, iPhones with Apple Intelligence use that instead: nothing to download, but its summaries are rougher and it does not know Hindi.")
                }
                Section {
                    Group {
                        LabeledContent("Recordings", value: "\(library.summaries.count)")
                        LabeledContent("Space used", value: ByteCountFormatter.string(fromByteCount: library.totalBytes, countStyle: .file))
                        LabeledContent("Space free", value: ByteCountFormatter.string(fromByteCount: SessionFiles.freeDiskBytes(), countStyle: .file))
                    }
                    .listRowBackground(Color.card)
                } header: {
                    Text("On this phone")
                } footer: {
                    Text("Audio and transcripts never leave the phone. They are also in the Files app: On My iPhone › \(AppInfo.name) › Sessions.")
                }
                Section {
                    Text(Consent.notice)
                        .font(.footnote)
                        .foregroundStyle(Color.ink2)
                        .listRowBackground(Color.card)
                } header: {
                    Text("Recording other people")
                }
                Section {
                    Text("Speech recognition: TinyASR by Telegram (Apache 2.0). Summaries: llama.cpp (MIT) running Gemma 4 by Google (Apache 2.0). Voices: FluidAudio (Apache 2.0) with pyannote speaker-diarization-community-1 and WeSpeaker models (CC BY 4.0).")
                        .font(.footnote)
                        .foregroundStyle(Color.ink2)
                        .listRowBackground(Color.card)
                } header: {
                    Text("Built with")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.paper.ignoresSafeArea())
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color.paper, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

/// Settings: which model generates summaries, and the button to fetch the larger one.
struct SummaryModelRow: View {
    @EnvironmentObject private var summaries: SummaryWriter
    @AppStorage(OnDeviceModels.preferenceKey) private var preference = "file"

    var body: some View {
        if !SummaryWriter.available {
            Text("Not available in this build")
                .foregroundStyle(Color.ink2)
        } else {
            if let model = summaries.modelInUse, summaries.modelReady {
                LabeledContent("Model in use", value: model == .builtIn ? "Apple Intelligence" : "Gemma 4")
            }
            if let problem = OnDeviceModels.builtInProblem {
                Text(problem)
                    .font(.footnote)
                    .foregroundStyle(Color.ink2)
            }
            if OnDeviceModels.builtInAvailable && summaries.fileModelPresent {
                Picker("Use first", selection: $preference) {
                    Text("Gemma 4").tag("file")
                    Text("Apple Intelligence").tag("apple")
                }
                .onChange(of: preference) { _ in summaries.refresh() }
                .onAppear { if preference != "apple" { preference = "file" } }
            }
            if OnDeviceModels.fileCompiled && !summaries.fileModelPresent {
                if let fraction = summaries.downloading {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Downloading… \(Int(fraction * 100))%")
                            Spacer()
                            Button("Cancel") { summaries.cancelDownload() }
                                .buttonStyle(.borderless)
                        }
                        ProgressView(value: fraction)
                        Text("Keep the app open.")
                            .font(.footnote)
                            .foregroundStyle(Color.ink2)
                    }
                } else {
                    Button("Download Gemma 4 (\(SummaryWriter.modelSize))") { summaries.downloadModel() }
                }
            }
        }
    }
}
