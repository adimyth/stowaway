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
    /// The session being recorded, to open it when the recording ends.
    @State private var liveSessionName: String?
    /// Recordings whose transcript was already attempted this run, so a failure is not retried forever.
    @State private var triedTranscribing: Set<String> = []

    var body: some View {
        NavigationStack(path: $path) {
            HomeList(library: library, liveName: recorder.currentSessionName,
                     open: { path = [$0] }, reload: { library.load(recorder.sessions) })
                // the page has its own masthead; the title is only what the way back is called
                .navigationTitle("Recordings")
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: SessionInfo.self) { session in
                    // its own identity: going from one recording straight to another must not keep the first one's text
                    SessionDetailView(session: session).id(session.name)
                }
                .safeAreaInset(edge: .top, spacing: 0) {
                    HomeBar(canAsk: !recorder.sessions.isEmpty, ask: { showAsk = true }, settings: { showSettings = true })
                }
                .sheet(isPresented: $showAsk) {
                    AskView(sessions: recorder.sessions, scope: nil) { name in
                        if let session = recorder.sessions.first(where: { $0.name == name }) { path = [session] }
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if path.isEmpty {
                        RecordDock(showRecording: $showRecording, showSettings: $showSettings)
                    }
                }
        }
        .tint(.accent)
        .preferredColorScheme(appearance.scheme)
        .fullScreenCover(isPresented: $showRecording) {
            RecordingView()
                .environmentObject(recorder)
                .tint(.accent)
                .preferredColorScheme(appearance.scheme)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(library: library)
                .environmentObject(recorder)
                .environmentObject(summaries)
                .environmentObject(tagger)
                .tint(.accent)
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
    /// The first words said.
    let preview: String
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
            pending: Untranscribed.exists(in: session.url),
            summary: SummaryStore.read(in: session.url)?.summary ?? "")
    }
}

// MARK: - Home

/// Across the top of the home page: the date, Ask and Settings.
private struct HomeBar: View {
    let canAsk: Bool
    let ask: () -> Void
    let settings: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            TimelineView(.everyMinute) { context in
                Text(Self.format.string(from: context.date.addingTimeInterval(Today.shift)))
                    .eyebrow()
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button(action: ask) {
                Text("Ask")
                    .font(.display(18, .regular, italic: true))
                    .foregroundStyle(canAsk ? Color.accent : Color.ink3)
                    .frame(minWidth: 44, minHeight: 44)
                    .padding(.horizontal, 6)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canAsk)
            .accessibilityHint("Ask a question about your recordings")
            Button(action: settings) {
                Image(systemName: "slider.horizontal.3")
                    .foregroundStyle(Color.ink)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
        }
        .padding(.leading, 22)
        .padding(.trailing, 10)
        .background(Color.paper.ignoresSafeArea(edges: .top))
    }

    private static let format: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEEE d MMMM"
        return f
    }()
}

/// Which day counts as today. In the simulator `-daysAgo 1` moves it back and `-nowIs 2026-12-30T18:17:00` sets
/// the clock the screens show, for screenshots and demos of older recordings.
enum Today {
    static let shift: TimeInterval = {
        #if targetEnvironment(simulator)
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-daysAgo"), args.count > i + 1, let days = Double(args[i + 1]) { return -days * 86400 }
        if let i = args.firstIndex(of: "-nowIs"), args.count > i + 1 {
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
            if let date = f.date(from: args[i + 1]) { return date.timeIntervalSinceNow }
        }
        #endif
        return 0
    }()

    /// In the simulator `-stageElapsed 4560` shows a recording as that many seconds further on than it is, to
    /// re-enact a long recording in a demo. Only what the screen displays changes.
    static let staged: TimeInterval = {
        #if targetEnvironment(simulator)
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-stageElapsed"), args.count > i + 1, let seconds = Double(args[i + 1]) { return seconds }
        #endif
        return 0
    }()

    static func holds(_ date: Date) -> Bool {
        Calendar.current.isDate(date, inSameDayAs: Date().addingTimeInterval(shift))
    }
}

/// The top of the page, like a newspaper's: the name, a double rule, and what today holds.
private struct Masthead: View {
    let summaries: [SessionSummary]

    var body: some View {
        let today = summaries.filter { $0.start.map(Today.holds) ?? false }
        VStack(alignment: .leading, spacing: 0) {
            Text(AppInfo.name)
                .font(.display(58, .regular, italic: true))
                .tracking(-1.5)
                .foregroundStyle(Color.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .accessibilityAddTraits(.isHeader)
            Rule(weight: 3).padding(.top, 8)
            Rule().padding(.top, 3)
            HStack {
                Text(today.isEmpty ? "Nothing recorded today" : today.count == 1 ? "1 recording today" : "\(today.count) recordings today")
                Spacer()
                if !today.isEmpty {
                    Text(formatLength(today.reduce(0) { $0 + $1.duration }))
                }
            }
            .font(.footnote)
            .foregroundStyle(Color.ink2)
            .padding(.vertical, 8)
        }
        .padding(.top, 2)
    }
}

private struct HomeList: View {
    @ObservedObject var library: Library
    let liveName: String?
    let open: (SessionInfo) -> Void
    let reload: () -> Void
    @EnvironmentObject private var recorder: Recorder
    @State private var renaming: SessionInfo?

    var body: some View {
        let groups = days(of: library.summaries)
        return ScrollViewReader { proxy in
        List {
            Masthead(summaries: library.summaries)
                .plainRow()
            if library.summaries.isEmpty {
                EmptyLibrary()
                    .plainRow()
            }
            ForEach(groups, id: \.key) { day in
                // today's recordings follow the masthead, which carries the date
                if day.title != "Today" {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(day.title)
                            .font(.display(17, .regular, italic: true))
                            .foregroundStyle(Color.ink)
                        Text(day.detail)
                            .eyebrow()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 10)
                    .padding(.bottom, 2)
                    .overlay(alignment: .top) { Rule() }
                    .plainRow()
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                }
                ForEach(day.items) { summary in
                    let isLive = summary.session.name == liveName
                    Button { open(summary.session) } label: {
                        SessionRow(summary: summary, isLive: isLive,
                                   ruleAbove: day.title == "Today" && summary.id == day.items.first?.id,
                                   ruleBelow: summary.id != day.items.last?.id)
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
        /// The date, to tell one Monday from the next.
        let key: String
        /// "Today", "Yesterday", or the weekday.
        let title: String
        /// The date written out, beside the title.
        let detail: String
        var items: [SessionSummary]
    }

    private func days(of summaries: [SessionSummary]) -> [Day] {
        let calendar = Calendar.current
        let key = DateFormatter()
        key.dateFormat = "yyyy-MM-dd"
        let full = DateFormatter()
        full.dateFormat = "EEEE d MMMM"
        let weekday = DateFormatter()
        weekday.dateFormat = "EEEE"
        let date = DateFormatter()
        var out: [Day] = []
        for summary in summaries {
            var day = Day(key: "earlier", title: "Earlier", detail: "", items: [summary])
            if let start = summary.start {
                if Today.holds(start) {
                    day = Day(key: key.string(from: start), title: "Today", detail: full.string(from: start), items: [summary])
                } else if Today.holds(start.addingTimeInterval(86400)) {
                    day = Day(key: key.string(from: start), title: "Yesterday", detail: full.string(from: start), items: [summary])
                } else {
                    date.dateFormat = calendar.isDate(start, equalTo: Date(), toGranularity: .year) ? "d MMMM" : "d MMMM yyyy"
                    day = Day(key: key.string(from: start), title: weekday.string(from: start), detail: date.string(from: start), items: [summary])
                }
            }
            if out.last?.key == day.key {
                out[out.count - 1].items.append(summary)
            } else {
                out.append(day)
            }
        }
        return out
    }
}

private struct EmptyLibrary: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("An empty page.")
                .font(.display(26, .medium))
                .foregroundStyle(Color.ink)
            Text("Tap the button below, then lock the phone and put it away. It keeps listening and writes down what is said, on this phone only.")
                .font(.display(17))
                .lineSpacing(4)
                .foregroundStyle(Color.ink2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 28)
        .overlay(alignment: .top) { Rule(color: .hairline) }
    }
}

private extension View {
    /// A list row that is only its content, on the page colour, inside the page's margins.
    func plainRow() -> some View {
        listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 0, leading: 22, bottom: 0, trailing: 22))
    }
}

/// One recording as a line in a table of contents: when it started, its title and what it came to, and how
/// long it is. What is being done to it stands in for the gist while that runs.
private struct SessionRow: View {
    let summary: SessionSummary
    let isLive: Bool
    let ruleAbove: Bool
    let ruleBelow: Bool
    @EnvironmentObject private var later: LaterTranscriber
    @EnvironmentObject private var tagger: SpeakerTagger
    @EnvironmentObject private var summaries: SummaryWriter

    var body: some View {
        let work = isLive ? nil : workStatus(for: summary.session.name, later: later, tagger: tagger, summaries: summaries)
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(time)
                .font(.system(size: 13, weight: .medium).monospacedDigit())
                .foregroundStyle(isLive ? Color.emberInk : Color.accent)
                .lineLimit(1)
                .frame(width: Self.timeWidth, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                Text(summary.title)
                    .font(.rowTitle)
                    .foregroundStyle(Color.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let work {
                    HStack(spacing: 10) {
                        WaveToLines(progress: work.progress, columns: 12, height: 16)
                            .frame(width: 54)
                        Text(work.stage.line)
                            .font(.subheadline)
                            .foregroundStyle(Color.ink2)
                            .lineLimit(1)
                    }
                    .padding(.vertical, 2)
                } else {
                    Text(gist)
                        .font(.subheadline)
                        .foregroundStyle(Color.ink2)
                        .lineLimit(2)
                        .lineSpacing(2)
                        .multilineTextAlignment(.leading)
                }
            }
            Spacer(minLength: 6)
            Text(isLive ? "now" : formatLength(summary.duration))
                .font(.caption.monospacedDigit())
                .foregroundStyle(isLive ? Color.emberInk : Color.ink2)
        }
        .padding(.vertical, 13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { if ruleAbove { Rule(color: .hairline) } }
        .overlay(alignment: .bottom) { if ruleBelow { Rule(color: .hairline) } }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var time: String {
        guard let start = summary.start else { return "" }
        return DateFormatter.localizedString(from: start, dateStyle: .none, timeStyle: .short)
    }

    /// One width for every row's time, so the titles line up: wider where the clock says AM and PM.
    private static let timeWidth: CGFloat = {
        let twelveHour = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current)?.contains("a") ?? false
        return UIFontMetrics.default.scaledValue(for: twelveHour ? 66 : 42)
    }()

    /// What the recording came to: its summary, else the first words said.
    private var gist: String {
        if isLive { return summary.sentences == 0 ? "Listening…" : summary.preview }
        if summary.pending && summary.sentences == 0 {
            return "The audio is saved. The transcript will be generated."
        }
        if summary.sentences == 0 { return "No speech was transcribed" }
        return summary.summary.isEmpty ? summary.preview : summary.summary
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
        .overlay(alignment: .top) { Rule().padding(.horizontal, 22) }
    }

    private var idle: some View {
        Button {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            if consentSeen { recorder.start() } else { askConsent = true }
        } label: {
            HStack(spacing: 18) {
                ZStack {
                    Circle().fill(Color.ink)
                    Circle().fill(Color.ember).frame(width: 26, height: 26)
                }
                .frame(width: 76, height: 76)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Start listening")
                        .font(.display(22, .medium))
                        .foregroundStyle(Color.ink)
                    Text("Tap once, then put your phone away.")
                        .font(.display(15, .regular, italic: true))
                        .foregroundStyle(Color.ink2)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Start recording")
        .accessibilityHint("Tap once, then put your phone away")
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
        .padding(.horizontal, 22)
        .padding(.top, 16)
        .padding(.bottom, 8)
    }

    private var live: some View {
        Button { showRecording = true } label: {
            HStack(spacing: 14) {
                Circle()
                    .fill(recorder.isPaused ? Color.ink3 : Color.ember)
                    .frame(width: 12, height: 12)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(statusTitle(recorder.status))
                            .font(.display(20, .medium))
                            .foregroundStyle(Color.ink)
                        if let start = recorder.startedAt {
                            TimelineView(.periodic(from: start, by: 1)) { context in
                                Text(formatDuration(context.date.timeIntervalSince(start) + Today.staged))
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundStyle(Color.ink2)
                            }
                        }
                    }
                    Text(lastWords)
                        .font(.display(15, .regular, italic: true))
                        .foregroundStyle(Color.ink2)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.ink2)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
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
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.down")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.ink)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Hide. The recording carries on")
                Circle()
                    .fill(recorder.status == .recording ? Color.ember : Color.ink3)
                    .frame(width: 9, height: 9)
                    .accessibilityHidden(true)
                Text(statusTitle(recorder.status))
                    .eyebrow(recorder.status == .recording ? .emberInk : .ink2)
                Spacer(minLength: 8)
                Text(listening)
                    .eyebrow()
                    .lineLimit(1)
                    .accessibilityLabel("Listening for \(listening)")
            }
            .padding(.leading, 10)
            .padding(.trailing, 22)

            VStack(alignment: .leading, spacing: 4) {
                clock
                if case .paused(let why) = recorder.status {
                    Text(why)
                        .font(.display(17, .regular, italic: true))
                        .foregroundStyle(Color.emberInk)
                } else if let start = recorder.startedAt {
                    Text("since \(DateFormatter.localizedString(from: start.addingTimeInterval(Today.shift - Today.staged), dateStyle: .none, timeStyle: .short))")
                        .font(.display(17, .regular, italic: true))
                        .foregroundStyle(Color.ink2)
                }
                LevelLine(level: recorder.status == .recording ? recorder.level : 0)
                    .padding(.top, 14)
            }
            .padding(.horizontal, 22)
            .padding(.top, 12)
            .padding(.bottom, 18)

            Rule().padding(.horizontal, 22)
            HStack {
                Text("Live Transcription")
                    .eyebrow()
                Spacer()
                Toggle("Live Transcription", isOn: $recorder.liveWords)
                    .labelsHidden()
                    .tint(.accent)
            }
            .padding(.horizontal, 22)
            .padding(.top, 10)
            LiveTranscript()
            Rule().padding(.horizontal, 22)

            HStack(spacing: 18) {
                // only the circle stops it: a recording must not end on a stray touch
                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    recorder.stop()
                } label: {
                    ZStack {
                        Circle().strokeBorder(Color.ink, lineWidth: 2)
                        if busy {
                            ProgressView()
                        } else {
                            RoundedRectangle(cornerRadius: 4).fill(Color.ember).frame(width: 24, height: 24)
                        }
                    }
                    .frame(width: 76, height: 76)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(busy)
                .accessibilityLabel("Stop recording")
                VStack(alignment: .leading, spacing: 2) {
                    Text(busy ? statusTitle(recorder.status) : "Stop")
                        .font(.display(22, .medium))
                        .foregroundStyle(Color.ink)
                    Text("Lock the phone. It keeps listening.")
                        .font(.display(15, .regular, italic: true))
                        .foregroundStyle(Color.ink2)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 22)
            .padding(.top, 16)
            .padding(.bottom, 8)
        }
        .background(Color.paper.ignoresSafeArea())
    }

    private var busy: Bool { recorder.status == .starting || recorder.status == .stopping }

    /// "English · Hindi": what is being listened for.
    private var listening: String {
        LanguageChoice.allCases.filter { recorder.languages.contains($0) }
            .map { String(describing: $0).capitalized }
            .joined(separator: " · ")
    }

    @ViewBuilder
    private var clock: some View {
        if let start = recorder.startedAt {
            TimelineView(.periodic(from: start, by: 1)) { context in
                Text(formatDuration(context.date.timeIntervalSince(start) + Today.staged))
                    .font(.display(84, .light).monospacedDigit())
                    .tracking(-2)
                    .foregroundStyle(Color.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
        } else {
            Text("0:00")
                .font(.display(84, .light).monospacedDigit())
                .tracking(-2)
                .foregroundStyle(Color.ink3)
        }
    }
}

/// The last few seconds of microphone level as one line of ink: it should move when someone speaks.
private struct LevelLine: View {
    let level: Float
    @State private var history = [Float](repeating: 0, count: 44)

    var body: some View {
        Canvas { context, size in
            let step = size.width / CGFloat(history.count - 1)
            let mid = size.height / 2
            var path = Path()
            path.move(to: CGPoint(x: 0, y: mid))
            for i in 1..<history.count {
                // one arc per reading, up then down, as tall as the reading is loud
                let sign: CGFloat = i % 2 == 0 ? 1 : -1
                let reach = sign * CGFloat(min(1, history[i])) * mid * 1.9
                let x = CGFloat(i) * step
                path.addQuadCurve(to: CGPoint(x: x, y: mid), control: CGPoint(x: x - step / 2, y: mid + reach))
            }
            context.stroke(path, with: .color(.accent), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
        }
        .frame(height: 40)
        .onChange(of: level) { new in
            history.removeFirst()
            history.append(new)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Microphone level")
        .accessibilityValue("\(Int(level * 100)) percent")
    }
}

/// What is being said, like a page being written: earlier sentences step back, the newest stands out.
private struct LiveTranscript: View {
    @EnvironmentObject private var recorder: Recorder

    var body: some View {
        let lines = recorder.lines.compactMap(LiveLine.init)
        let newest = recorder.partial.isEmpty ? lines.last { !$0.isNote }?.id : nil
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if recorder.isSaving {
                        Text("Battery saver is on. The audio is being saved, and the transcript and summary are generated when the recording ends.")
                            .font(.display(17, .regular, italic: true))
                            .lineSpacing(4)
                            .foregroundStyle(Color.ink2)
                    } else if lines.isEmpty && recorder.partial.isEmpty {
                        Text(recorder.liveWords ? "Listening. Words appear here as they are spoken."
                                                : "Listening. Each sentence appears here a few seconds after it is finished.")
                            .font(.display(17, .regular, italic: true))
                            .lineSpacing(4)
                            .foregroundStyle(Color.ink2)
                    }
                    ForEach(lines) { line in
                        if line.isNote {
                            Text("\(line.time)  \(line.text)")
                                .font(.footnote)
                                .foregroundStyle(Color.ink2)
                        } else {
                            Text(line.text)
                                .font(.display(line.id == newest ? 21 : 17))
                                .lineSpacing(line.id == newest ? 6 : 4)
                                .foregroundStyle(line.id == newest ? Color.ink : Color.ink2)
                                .textSelection(.enabled)
                        }
                    }
                    if !recorder.partial.isEmpty {
                        (Text(recorder.partial) + Text(" ▍").foregroundColor(.accent))
                            .font(.display(21))
                            .lineSpacing(6)
                            .foregroundStyle(Color.ink)
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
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
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Settings")
                        .font(.display(48, .regular, italic: true))
                        .tracking(-1)
                        .foregroundStyle(Color.ink)
                        .padding(.bottom, 8)
                        .accessibilityAddTraits(.isHeader)

                    SettingsSection(title: "Listen for", detail: "\(recorder.languages.count) of \(LanguageChoice.most)", heavy: true,
                                    footer: recorder.status == .idle
                                        ? "Pick the languages you expect to hear, up to \(LanguageChoice.most). All of them are listened for at once and the language is worked out sentence by sentence, so there is nothing to choose while recording. A language mixed with English (Hinglish) needs only that language. Fewer languages use less battery."
                                        : "The languages can be changed when the recording is stopped.") {
                        ForEach(LanguageChoice.groups, id: \.self) { group in
                            Text(group)
                                .eyebrow()
                                .padding(.top, 2)
                            Flow(spacing: 8) {
                                ForEach(LanguageChoice.allCases.filter { $0.group == group }) { choice in
                                    language(choice)
                                }
                            }
                        }
                    }

                    SettingsSection(title: "Battery saver",
                                    footer: "In battery saver the audio is only saved while recording, and the transcript is generated when the recording ends. Under 20% battery it waits for the charger. Automatic turns battery saver on in Low Power Mode or under 20% battery.") {
                        Choices(options: Recorder.SaverMode.allCases, title: \.title, selection: $recorder.saver)
                    }

                    SettingsSection(title: "Live Transcription",
                                    footer: "Off: each sentence appears a few seconds after it is finished. On: words appear at once while you watch, which uses more battery and catches less in a noisy room. It pauses by itself when the phone is locked.") {
                        Toggle(isOn: $recorder.liveWords) {
                            Text("Show words as they are spoken")
                                .font(.display(17))
                                .foregroundStyle(Color.ink)
                        }
                        .tint(.accent)
                    }

                    SettingsSection(title: "Appearance") {
                        Choices(options: Appearance.allCases, title: \.title, selection: $appearance)
                    }

                    SettingsSection(title: "Who is speaking",
                                    footer: "Each recording's voices are told apart on this phone after it ends. To teach it yours, hold a line you said in any transcript and choose “This is me”; every recording is then relabelled. It is right most of the time on long turns and often wrong on short ones or in a crowd.") {
                        if tagger.ownerSamples == 0 {
                            SettingsRow(label: "Your voice", value: "Not known yet")
                        } else {
                            SettingsRow(label: "Your voice", value: tagger.ownerSamples == 1 ? "Known from 1 line" : "Known from \(tagger.ownerSamples) lines")
                            Button("Forget my voice", role: .destructive) { tagger.forgetOwner() }
                                .font(.display(17, .regular, italic: true))
                                .foregroundStyle(Color.emberInk)
                                .frame(minHeight: 44)
                        }
                    }

                    SettingsSection(title: "Summaries",
                                    footer: "Each recording gets a title, a summary, key points and to-dos, generated on this phone while the app is open. Gemma 4, Google's open model, writes the better summaries and also handles Hindi; it is a one-time \(SummaryWriter.modelSize) download. Without it, iPhones with Apple Intelligence use that instead: nothing to download, but its summaries are rougher and it does not know Hindi.") {
                        SummaryModelRow()
                    }

                    SettingsSection(title: "On this phone",
                                    footer: "Audio and transcripts never leave the phone. They are also in the Files app: On My iPhone › \(AppInfo.name) › Sessions.") {
                        SettingsRow(label: "Recordings", value: "\(library.summaries.count)")
                        SettingsRow(label: "Space used", value: ByteCountFormatter.string(fromByteCount: library.totalBytes, countStyle: .file))
                        SettingsRow(label: "Space free", value: ByteCountFormatter.string(fromByteCount: SessionFiles.freeDiskBytes(), countStyle: .file))
                    }

                    SettingsSection(title: "Recording other people", footer: Consent.notice) { EmptyView() }

                    SettingsSection(title: "Built with",
                                    footer: "Speech recognition: TinyASR by Telegram (Apache 2.0). Summaries: llama.cpp (MIT) running Gemma 4 by Google (Apache 2.0). Voices: FluidAudio (Apache 2.0) with pyannote speaker-diarization-community-1 and WeSpeaker models (CC BY 4.0). Typeface: Fraunces (SIL Open Font License).") { EmptyView() }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 22)
                .padding(.bottom, 24)
            }
            .background(Color.paper.ignoresSafeArea())
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color.paper, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .font(.display(18, .regular, italic: true))
                }
            }
        }
    }

    /// One language as a tag to switch on and off: filled when it is listened for.
    private func language(_ choice: LanguageChoice) -> some View {
        let on = recorder.languages.contains(choice)
        let full = !on && recorder.languages.count >= LanguageChoice.most
        return Button {
            if on {
                recorder.languages.remove(choice)
            } else {
                recorder.languages.insert(choice)
            }
        } label: {
            Text(choice.title)
                .font(.subheadline.weight(on ? .semibold : .regular))
                .foregroundStyle(on ? Color.paper : full ? Color.ink3 : Color.ink)
                .padding(.horizontal, 12)
                .frame(minHeight: 40)
                .background(on ? Color.ink : Color.clear, in: RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(on ? Color.ink : Color.hairline))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(full || recorder.status != .idle)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A part of the settings page: its name under a rule, what can be set, and a few words on what it does.
private struct SettingsSection<Content: View>: View {
    let title: String
    var detail = ""
    /// The first section's rule is the heavy one that closes the page's heading.
    var heavy = false
    var footer = ""
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.display(22, .medium))
                    .foregroundStyle(Color.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if !detail.isEmpty {
                    Text(detail).eyebrow()
                }
            }
            content
            if !footer.isEmpty {
                Text(footer)
                    .font(.footnote)
                    .lineSpacing(3)
                    .foregroundStyle(Color.ink2)
            }
        }
        .padding(.top, 14)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Rule(weight: heavy ? 3 : 1) }
    }
}

/// A name and its value on one line.
struct SettingsRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(.display(17))
                .foregroundStyle(Color.ink)
            Spacer(minLength: 8)
            Text(value)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(Color.ink2)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A few choices side by side, the chosen one underlined: Automatic, Always, Off.
private struct Choices<Option: Identifiable & Hashable>: View {
    let options: [Option]
    let title: KeyPath<Option, String>
    @Binding var selection: Option

    var body: some View {
        HStack(spacing: 22) {
            ForEach(options) { option in
                Button { selection = option } label: {
                    Text(option[keyPath: title])
                        .font(.display(17, selection == option ? .medium : .regular))
                        .foregroundStyle(selection == option ? Color.ink : Color.ink2)
                        .frame(minHeight: 44)
                        .overlay(alignment: .bottom) {
                            Rule(weight: 2, color: selection == option ? .accent : .clear).padding(.bottom, 6)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == option ? .isSelected : [])
            }
        }
    }
}

/// Lays its views out like words in a paragraph: left to right, onto the next line when one is full.
private struct Flow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = arrange(subviews, in: width)
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: rows.last.map { $0.y + $0.height } ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(subviews, in: bounds.width) {
            for item in row.items {
                subviews[item.index].place(at: CGPoint(x: bounds.minX + item.x, y: bounds.minY + row.y), proposal: .unspecified)
            }
        }
    }

    private struct Row {
        var y: CGFloat
        var height: CGFloat = 0
        var width: CGFloat = 0
        var items: [(index: Int, x: CGFloat)] = []
    }

    private func arrange(_ subviews: Subviews, in width: CGFloat) -> [Row] {
        var rows = [Row(y: 0)]
        for (index, view) in subviews.enumerated() {
            let size = view.sizeThatFits(.unspecified)
            var row = rows[rows.count - 1]
            if !row.items.isEmpty && row.width + spacing + size.width > width {
                rows.append(Row(y: row.y + row.height + spacing))
                row = rows[rows.count - 1]
            }
            let x = row.items.isEmpty ? 0 : row.width + spacing
            row.items.append((index, x))
            row.width = x + size.width
            row.height = max(row.height, size.height)
            rows[rows.count - 1] = row
        }
        return rows
    }
}

/// Settings: which model generates summaries, and the button to fetch the larger one.
struct SummaryModelRow: View {
    @EnvironmentObject private var summaries: SummaryWriter
    @AppStorage(OnDeviceModels.preferenceKey) private var preference = "file"

    var body: some View {
        if !SummaryWriter.available {
            Text("Not available in this build")
                .font(.display(17, .regular, italic: true))
                .foregroundStyle(Color.ink2)
        } else {
            if let model = summaries.modelInUse, summaries.modelReady {
                SettingsRow(label: "Model in use", value: model == .builtIn ? "Apple Intelligence" : "Gemma 4")
            }
            if let problem = OnDeviceModels.builtInProblem {
                Text(problem)
                    .font(.footnote)
                    .foregroundStyle(Color.ink2)
            }
            if OnDeviceModels.builtInAvailable && summaries.fileModelPresent {
                HStack(alignment: .firstTextBaseline) {
                    Text("Use first")
                        .font(.display(17))
                        .foregroundStyle(Color.ink)
                    Spacer(minLength: 8)
                    Picker("Use first", selection: $preference) {
                        Text("Gemma 4").tag("file")
                        Text("Apple Intelligence").tag("apple")
                    }
                    .labelsHidden()
                    .tint(.accent)
                }
                .onChange(of: preference) { _ in summaries.refresh() }
                .onAppear { if preference != "apple" { preference = "file" } }
            }
            if OnDeviceModels.fileCompiled && !summaries.fileModelPresent {
                if let fraction = summaries.downloading {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("Downloading… \(Int(fraction * 100))%")
                                .font(.display(17))
                                .foregroundStyle(Color.ink)
                            Spacer()
                            Button("Cancel") { summaries.cancelDownload() }
                                .font(.display(17, .regular, italic: true))
                                .foregroundStyle(Color.accent)
                                .buttonStyle(.plain)
                        }
                        ProgressView(value: fraction)
                            .tint(.ink)
                        Text("Keep the app open.")
                            .font(.footnote)
                            .foregroundStyle(Color.ink2)
                    }
                } else {
                    Button("Download Gemma 4 (\(SummaryWriter.modelSize))") { summaries.downloadModel() }
                        .buttonStyle(InkButton())
                }
            }
        }
    }
}
