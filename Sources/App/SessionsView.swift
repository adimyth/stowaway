import SwiftUI
import UIKit

/// One recording: its transcript, and a player for its audio. Tapping a line plays the audio from that line.
struct SessionDetailView: View {
    let session: SessionInfo
    @EnvironmentObject private var recorder: Recorder
    @EnvironmentObject private var later: LaterTranscriber
    @EnvironmentObject private var summaries: SummaryWriter
    @EnvironmentObject private var tagger: SpeakerTagger
    @State private var pending = false
    /// Line id to who said it, and to the voice the model gave it.
    @State private var speakers: [Int: String] = [:]
    @State private var voices: [Int: String] = [:]
    @State private var naming: NamedVoice?
    @State private var nameText = ""

    struct NamedVoice: Identifiable {
        let voice: String
        var id: String { voice }
    }
    @State private var tab = Tab.summary
    /// The transcript was already started from this screen once.
    @State private var triedTranscript = false
    @State private var asking = false
    @State private var summary: SummaryText?

    enum Tab: String, CaseIterable, Identifiable {
        case summary = "Summary", transcript = "Transcript"
        var id: String { rawValue }
    }

    @StateObject private var player = SessionPlayer()
    @State private var entries: [SessionEntry] = []
    @State private var loaded = false
    @State private var exported: ExportedFile?
    @State private var renaming: SessionInfo?
    @State private var name = ""
    /// Read from the disk once by `load`, not on every redraw: a long recording's page is redrawn several times a
    /// second while its summary arrives.
    @State private var audioBytes: Int64 = 0
    @State private var started: Date?
    @State private var files: [URL] = []

    var body: some View {
        VStack(spacing: 0) {
            Button { renaming = session } label: {
                VStack(alignment: .leading, spacing: 8) {
                    Text(subtitle)
                        .eyebrow(.accent)
                    Text(name)
                        .font(.display(32, .medium))
                        .tracking(-0.5)
                        .foregroundStyle(Color.ink)
                        .multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 22)
                .padding(.top, 4)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Changes the title")
            // Summary and Transcript, as the two sections of the page
            HStack(spacing: 24) {
                ForEach(Tab.allCases) { choice in
                    Button { tab = choice } label: {
                        Text(choice.rawValue)
                            .eyebrow(tab == choice ? .ink : .ink2)
                            .frame(height: 44)
                            .overlay(alignment: .bottom) {
                                Rule(weight: 2, color: tab == choice ? .accent : .clear).padding(.bottom, 9)
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(tab == choice ? .isSelected : [])
                }
                Spacer(minLength: 0)
            }
            .overlay(alignment: .top) { Rule(weight: 3) }
            .overlay(alignment: .bottom) { Rule() }
            .padding(.horizontal, 22)
            .padding(.top, 14)
            .padding(.bottom, 12)
            if tab == .summary {
                SummaryPane(session: session, summary: summary, sentences: entries.filter { !$0.isNote }.count,
                            recording: isLive, work: work)
            } else {
                transcript
            }
            Rule().padding(.horizontal, 22)
            if recorder.isActive {
                Text("Stop the recording to listen.")
                    .font(.display(15, .regular, italic: true))
                    .foregroundStyle(Color.ink2)
                    .padding()
            } else if player.segments.isEmpty {
                Text(loaded ? "This recording has no audio file." : "Loading…")
                    .font(.display(15, .regular, italic: true))
                    .foregroundStyle(Color.ink2)
                    .padding()
            } else {
                PlayerBar(player: player)
            }
        }
        .background(Color.paper.ignoresSafeArea())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(Color.paper, for: .navigationBar)
        .modifier(RenameAlert(session: $renaming, done: load))
        .sheet(isPresented: $asking) {
            AskView(sessions: [session], scope: name)
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("Ask") { asking = true }
                    .font(.display(18, .regular, italic: true))
                    .disabled(entries.allSatisfy(\.isNote))
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Button { renaming = session } label: {
                        Label("Change title", systemImage: "pencil")
                    }
                    Section("Send the transcript as") {
                        ForEach(ExportFormat.allCases) { format in
                            Button {
                                export(format)
                            } label: {
                                Label(format.title, systemImage: format.symbol)
                            }
                        }
                    }
                    Button {
                        UIPasteboard.general.string = entries.filter { !$0.isNote }.map(\.text).joined(separator: "\n\n")
                    } label: {
                        Label("Copy transcript", systemImage: "doc.on.doc")
                    }
                    ShareLink(items: isLive ? allFiles() : files) {
                        Label("Send audio and transcript", systemImage: "waveform")
                    }
                    if summary != nil && SummaryWriter.available && summaries.modelReady && summaries.running == nil && !isLive {
                        Button {
                            SummaryStore.remove(in: session.url)
                            load()
                            tab = .summary
                            summaries.write(for: session)
                        } label: {
                            Label("Regenerate summary", systemImage: "text.badge.star")
                        }
                    }
                    if !pending && !recorder.isActive && !player.segments.isEmpty {
                        Button {
                            SummaryStore.remove(in: session.url)
                            summaries.retry(session)
                            player.stop(releaseAudio: true)
                            later.transcribeAgain(session, languages: recorder.languageCodes)
                        } label: {
                            Label("Transcribe again", systemImage: "arrow.clockwise")
                        }
                    }
                } label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            }
        }
        .onChange(of: summaries.finished) { _ in
            load()
            ensure()
        }
        .onChange(of: tagger.finished) { _ in
            load()
            ensure()
        }
        .alert("Who is this?", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Name", text: $nameText)
            Button("Save") {
                if let naming { tagger.name(naming.voice, as: nameText, in: session) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The name is used for this voice in this recording.")
        }
        .onAppear {
            load()
            // with nothing to summarise, or no way to, the transcript is the page to show
            if summary == nil && (!SummaryWriter.available || !summaries.modelReady) { tab = .transcript }
            if ProcessInfo.processInfo.arguments.contains("-showSummary") { tab = .summary }
            if ProcessInfo.processInfo.arguments.contains("-showTranscript") { tab = .transcript }
            #if targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("-demoSummary") {
                var text = """
                TITLE: Pump supplier pricing and delivery
                SUMMARY: A supplier of industrial pumps and valves explained their range and asked about order sizes. They can ship five hundred units to Mumbai within three weeks. Pricing depends on the quantity ordered.
                KEY POINTS:
                - Minimum order quantity was asked for and not settled
                - 500 units can reach Mumbai in three weeks
                - The supplier also makes machine parts
                TO-DOS:
                - Me: send the quantity needed for a quote
                """
                // a recording that has its summary shows that one arriving
                if let stored = SummaryStore.read(in: session.url), !stored.summary.isEmpty {
                    text = "TITLE: \(stored.title)\nSUMMARY: \(stored.summary)\nKEY POINTS:\n"
                        + stored.points.map { "- \($0)\n" }.joined() + "TO-DOS:\n" + stored.todos.map { "- \($0)\n" }.joined()
                }
                summaries.demo(for: session, text: text)
                load()
            }
            #endif
            ensure()
            if ProcessInfo.processInfo.arguments.contains("-markMeFirst"),
               let first = entries.first(where: { !$0.isNote }), let voice = voices[first.id] {
                tagger.markAsMe(voice, in: session)
                tab = .transcript
            }
            if !recorder.isActive { player.load(session) }
            loaded = true
            // For checking playback in the simulator without touching the screen.
            if ProcessInfo.processInfo.arguments.contains("-autoplay") {
                // from the second sentence, as a tap on it would, so the marked line can be seen
                let spoken = entries.filter { !$0.isNote }
                if spoken.count > 1 { player.play(from: spoken[1].date) } else { player.play() }
            }
            if ProcessInfo.processInfo.arguments.contains("-transcribeAgain") {
                later.transcribeAgain(session, languages: recorder.languageCodes)
            }
            if ProcessInfo.processInfo.arguments.contains("-exportAll") {
                let out = session.url.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("ExportTest")
                try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
                for format in ExportFormat.allCases {
                    var who: [Int: String] = [:]
                    if let labels = SpeakerLabels.load(for: session), let start = SessionReader.startDate(of: session) {
                        who = labels.names(for: entries, sessionStart: start)
                    }
                    if let url = try? TranscriptExporter.export(entries, of: session, as: format, summary: SummaryStore.read(in: session.url), speakers: who) {
                        try? FileManager.default.removeItem(at: out.appendingPathComponent(url.lastPathComponent))
                        try? FileManager.default.copyItem(at: url, to: out.appendingPathComponent(url.lastPathComponent))
                    }
                }
            }
        }
        .onChange(of: later.finished) { _ in
            load()
            if !recorder.isActive { player.load(session) }
            ensure()
        }
        .sheet(item: $exported) { file in
            ShareSheet(url: file.url)
        }
        .onDisappear { player.stop(releaseAudio: recorder.status == .idle) }
        .onChange(of: recorder.isActive) { active in
            // a recording started or ended while this screen was open
            if active {
                player.stop(releaseAudio: false)
            } else {
                load()
                player.load(session)
                ensure()
            }
        }
    }

    /// What is being done to this recording right now.
    private var work: WorkStatus? {
        workStatus(for: session.name, later: later, tagger: tagger, summaries: summaries)
    }

    /// This is the recording being made right now.
    private var isLive: Bool { recorder.isActive && recorder.currentSessionName == session.name }

    /// Whatever this recording still lacks is started by itself: the transcript, then who spoke, then the summary.
    /// While another recording is being made, speakers and the summary still are; a transcript waits, because it
    /// needs the recogniser that the recording is using.
    private func ensure() {
        guard !isLive, UIApplication.shared.applicationState == .active else { return }
        if later.running != nil || tagger.running != nil || summaries.running != nil || ModelGate.user != nil { return }
        if LaterTranscriber.isPending(session) {
            if !triedTranscript && !recorder.isActive {
                triedTranscript = true
                later.transcribe([session], languages: recorder.languageCodes)
            }
            return
        }
        guard entries.contains(where: { !$0.isNote }) else { return }
        if tagger.mayStart(for: session) {
            tagger.tag(session)
        } else if summary == nil, summaries.mayStart(for: session), !recorder.isActive || summaries.roomWhileRecording {
            summaries.write(for: session)
        }
    }

    /// "Wed 30 Dec · 15:34 · 43 min · 3 voices", over the title.
    private var subtitle: String {
        // a recording still being made grows, so that one is measured each time
        var parts = [formatLength(Double(isLive ? SessionFiles.audioBytes(of: session) : audioBytes) / 4000)]
        if let date = started {
            let f = DateFormatter()
            f.dateFormat = "EEE d MMM"
            parts.insert(DateFormatter.localizedString(from: date, dateStyle: .none, timeStyle: .short), at: 0)
            parts.insert(f.string(from: date), at: 0)
        }
        let count = Set(voices.values).count
        if count > 1 { parts.append("\(count) voices") }
        return parts.joined(separator: " · ")
    }

    /// Shown on top of the transcript while it is being written, or when it could not be.
    @ViewBuilder
    private var transcriptStatus: some View {
        if let work, work.stage == .transcript {
            WorkCard(status: work)
                .padding(.horizontal, 22)
                .padding(.bottom, 8)
        } else if pending && !recorder.isActive {
            HStack(spacing: 12) {
                Text(later.running == nil ? "This recording has no transcript yet." : "Waiting for another recording's transcript to finish.")
                    .font(.subheadline)
                    .foregroundStyle(Color.ink2)
                Spacer(minLength: 0)
                if later.running == nil {
                    Button("Generate transcript") {
                        later.transcribe([session], languages: recorder.languageCodes)
                    }
                    .buttonStyle(InkButton())
                }
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 8)
        }
    }

    private func load() {
        started = SessionReader.startDate(of: session)
        audioBytes = SessionFiles.audioBytes(of: session)
        files = allFiles()
        name = SessionTitle.title(of: session, start: started)
        summary = SummaryStore.read(in: session.url)
        speakers = [:]
        voices = [:]
        pending = LaterTranscriber.isPending(session)
        entries = SessionReader.entries(of: session).filter { !($0.isNote && $0.text.hasPrefix("language:")) }
        if let labels = SpeakerLabels.load(for: session), let start = SessionReader.startDate(of: session) {
            let spoken = entries.filter { !$0.isNote }
            for (i, entry) in spoken.enumerated() {
                let next = i + 1 < spoken.count ? spoken[i + 1].date : nil
                if let voice = labels.voice(of: entry, sessionStart: start, next: next) {
                    voices[entry.id] = voice
                    speakers[entry.id] = labels.name(of: voice)
                }
            }
        }
    }

    /// The line being heard: the last one that starts at or before the playback time.
    private var activeID: Int? {
        guard player.position > 0 || player.isPlaying, let now = player.currentDate else { return nil }
        return entries.last { !$0.isNote && $0.date <= now.addingTimeInterval(0.5) }?.id
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    transcriptStatus
                    if entries.allSatisfy(\.isNote) && !pending {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("No speech was transcribed in this recording.")
                                .font(.display(20, .medium))
                            Text("Listen to the audio below to check what the microphone picked up.")
                                .font(.display(17, .regular, italic: true))
                                .foregroundStyle(Color.ink2)
                        }
                        .padding(.horizontal, 22)
                        .padding(.vertical, 12)
                    }
                    ForEach(entries) { entry in
                        if entry.isNote {
                            Text("\(Self.clock.string(from: entry.date))  \(entry.text)")
                                .font(.footnote)
                                .foregroundStyle(Color.ink2)
                                .padding(.horizontal, 22)
                                .padding(.vertical, 6)
                        } else {
                            Button {
                                // nothing is played while the microphone is recording
                                guard !player.segments.isEmpty, !recorder.isActive else { return }
                                // a second early: file names and the session's start are whole seconds
                                player.play(from: entry.date.addingTimeInterval(-1))
                            } label: {
                                EntryRow(entry: entry, speaker: speakers[entry.id], isActive: entry.id == activeID,
                                         canPlay: !player.segments.isEmpty && !recorder.isActive)
                            }
                            .buttonStyle(.plain)
                            .id(entry.id)
                            .contextMenu {
                                if let voice = voices[entry.id] {
                                    Button { tagger.markAsMe(voice, in: session) } label: {
                                        Label("This is me", systemImage: "person.fill.checkmark")
                                    }
                                    Button {
                                        nameText = ""
                                        naming = NamedVoice(voice: voice)
                                    } label: {
                                        Label("Name this speaker", systemImage: "pencil")
                                    }
                                }
                                Button { UIPasteboard.general.string = entry.text } label: {
                                    Label("Copy", systemImage: "doc.on.doc")
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 8)
            }
            .onChange(of: activeID) { id in
                guard let id, player.isPlaying else { return }
                withAnimation { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }

    private func export(_ format: ExportFormat) {
        if let url = try? TranscriptExporter.export(entries, of: session, as: format, summary: summary, speakers: speakers) {
            exported = ExportedFile(url: url)
        }
    }

    private func allFiles() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: session.url, includingPropertiesForKeys: nil)) ?? []
        return files.filter { !$0.lastPathComponent.hasPrefix("debug") && $0.pathExtension != "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static let clock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm:ss"
        return f
    }()
}

private struct EntryRow: View {
    let entry: SessionEntry
    let speaker: String?
    let isActive: Bool
    let canPlay: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(SessionDetailView.clock.string(from: entry.date))
                    .font(.meta)
                    .foregroundStyle(isActive ? Color.accent : Color.ink3)
                if let speaker {
                    Text(speaker)
                        .eyebrow(speaker == "Me" ? .accent : .ink2)
                }
                if isActive {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.caption2)
                        .foregroundStyle(Color.accent)
                        .accessibilityHidden(true)
                }
            }
            Text(entry.text)
                .font(.reading)
                .lineSpacing(4)
                .foregroundStyle(Color.ink)
                .multilineTextAlignment(.leading)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        // the line being heard: highlighted like a marker over print, with a stroke in the margin
        .background(isActive ? Color.accent.opacity(0.13) : Color.clear)
        .overlay(alignment: .leading) {
            if isActive { Rectangle().fill(Color.accent).frame(width: 3) }
        }
        .animation(.easeOut(duration: 0.2), value: isActive)
        .contentShape(Rectangle())
        .accessibilityHint(canPlay ? "Plays the recording from this sentence" : "")
    }
}

private struct PlayerBar: View {
    @ObservedObject var player: SessionPlayer
    @State private var scrubbing = false
    @State private var scrubPosition: TimeInterval = 0

    var body: some View {
        VStack(spacing: 6) {
            Slider(
                value: Binding(
                    get: { scrubbing ? scrubPosition : player.position },
                    set: { scrubPosition = $0 }),
                in: 0...max(player.duration, 1)
            ) { editing in
                if editing {
                    scrubPosition = player.position
                    scrubbing = true
                } else {
                    player.seek(to: scrubPosition)
                    scrubbing = false
                }
            }
            .accessibilityLabel("Position in the recording")
            HStack {
                Text(formatDuration(scrubbing ? scrubPosition : player.position))
                Spacer()
                Text(formatDuration(player.duration))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(Color.ink2)
            HStack {
                Menu {
                    ForEach([Float(1), 1.25, 1.5, 2], id: \.self) { rate in
                        Button(Self.label(for: rate)) { player.rate = rate }
                    }
                } label: {
                    Text(Self.label(for: player.rate))
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 56, alignment: .leading)
                }
                .accessibilityLabel("Playback speed")
                Spacer()
                Button { player.skip(-15) } label: {
                    Image(systemName: "gobackward.15").font(.title2)
                }
                .accessibilityLabel("Back 15 seconds")
                Spacer()
                Button { player.toggle() } label: {
                    ZStack {
                        Circle().fill(Color.ink)
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(Color.paper)
                            .offset(x: player.isPlaying ? 0 : 2)
                    }
                    .frame(width: 52, height: 52)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                Spacer()
                Button { player.skip(15) } label: {
                    Image(systemName: "goforward.15").font(.title2)
                }
                .accessibilityLabel("Forward 15 seconds")
                Spacer()
                Color.clear.frame(width: 56, height: 1)
            }
        }
        .tint(.ink)
        .padding(.horizontal, 22)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(Color.paper.ignoresSafeArea(edges: .bottom))
    }

    private static func label(for rate: Float) -> String {
        rate == rate.rounded() ? "\(Int(rate))×" : "\(rate)×".replacingOccurrences(of: ".0×", with: "×")
    }
}

/// The summary of one recording: written, arriving, or what stands in the way of one.
private struct SummaryPane: View {
    let session: SessionInfo
    let summary: SummaryText?
    let sentences: Int
    let recording: Bool
    let work: WorkStatus?
    @EnvironmentObject private var summaries: SummaryWriter

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let summary {
                    written(summary, final: true)
                } else if let work {
                    WorkCard(status: work)
                    // the summary, as it is being written
                    if work.stage == .summary, let draft = summaries.draft {
                        written(draft, final: false)
                    }
                } else {
                    missing
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 22)
            .padding(.bottom, 16)
            .animation(.easeOut(duration: 0.25), value: summaries.draft)
        }
    }

    @ViewBuilder
    private func written(_ s: SummaryText, final: Bool) -> some View {
        if !final, !s.title.isEmpty {
            Text(s.title)
                .font(.display(22, .medium))
                .foregroundStyle(Color.ink)
        }
        if !s.summary.isEmpty {
            // the standfirst: what it came to, set larger than the rest
            Text(s.summary)
                .font(.display(19))
                .lineSpacing(6)
                .foregroundStyle(Color.ink)
                .textSelection(.enabled)
                .padding(.top, 4)
        }
        if !s.points.isEmpty {
            section("Key points") {
                ForEach(Array(s.points.enumerated()), id: \.offset) { index, point in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("\(index + 1)")
                            .font(.display(17, .regular, italic: true))
                            .foregroundStyle(Color.accent)
                            .frame(minWidth: 14, alignment: .leading)
                            .accessibilityHidden(true)
                        Text(point)
                            .font(.reading)
                            .lineSpacing(4)
                            .foregroundStyle(Color.ink)
                            .textSelection(.enabled)
                    }
                }
            }
        }
        if final || !s.todos.isEmpty {
            section("To do") {
                if s.todos.isEmpty {
                    Text("Nothing came up.")
                        .font(.display(17, .regular, italic: true))
                        .foregroundStyle(Color.ink2)
                }
                ForEach(Array(s.todos.enumerated()), id: \.offset) { _, todo in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        RoundedRectangle(cornerRadius: 2)
                            .strokeBorder(Color.ink, lineWidth: 1.5)
                            .frame(width: 14, height: 14)
                            .offset(y: 1)
                            .accessibilityHidden(true)
                        Text(todo)
                            .font(.reading)
                            .lineSpacing(4)
                            .foregroundStyle(Color.ink)
                            .textSelection(.enabled)
                    }
                }
            }
        }
        if final {
            Text("Generated on this phone from the transcript. Check anything important against the recording.")
                .font(.footnote)
                .foregroundStyle(Color.ink2)
                .padding(.top, 4)
        }
    }

    @ViewBuilder
    private var missing: some View {
        if recording {
            note("The summary is generated when the recording ends.")
        } else if sentences == 0 {
            note("Nothing was said in this recording, so there is nothing to sum up.")
        } else if !SummaryWriter.available {
            note("Summaries are not part of this build.")
        } else if summaries.modelReady {
            section("Summary") {
                Text(summaries.running == nil ? "There is no summary of this recording yet."
                                              : "Waiting for another recording's summary to finish.")
                    .font(.display(17, .regular, italic: true))
                    .foregroundStyle(Color.ink2)
                if summaries.running == nil {
                    Button("Generate summary") { summaries.write(for: session) }
                        .buttonStyle(InkButton())
                }
            }
        } else {
            section("Summary") {
                Text("A title, summary, key points and to-dos are generated on this phone; nothing about your recordings leaves it. \(OnDeviceModels.builtInProblem.map { $0 + " Or get" } ?? "This iPhone needs") Gemma 4, a one-time \(SummaryWriter.modelSize) download.")
                    .font(.reading)
                    .lineSpacing(3)
                    .foregroundStyle(Color.ink2)
                SummaryModelRow()
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.display(17, .regular, italic: true))
            .lineSpacing(4)
            .foregroundStyle(Color.ink2)
            .padding(.top, 6)
    }

    /// A part of the page under its own name, with a pale rule over it.
    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.display(17, .regular, italic: true))
                .foregroundStyle(Color.ink2)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .padding(.top, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Rule(color: .hairline) }
    }
}
