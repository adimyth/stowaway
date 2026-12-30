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

    var body: some View {
        VStack(spacing: 0) {
            Button { renaming = session } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(name)
                        .font(.system(.title2, design: .serif).weight(.semibold))
                        .foregroundStyle(Color.ink)
                        .multilineTextAlignment(.leading)
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(Color.ink3)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal)
                .padding(.top, 2)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Changes the title")
            Picker("Show", selection: $tab) {
                ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.top, 10)
            .padding(.bottom, 10)
            if tab == .summary {
                SummaryPane(session: session, summary: summary, sentences: entries.filter { !$0.isNote }.count,
                            recording: isLive, work: work)
            } else {
                transcript
            }
            Rectangle().fill(Color.hairline).frame(height: 1)
            if recorder.isActive {
                Label("Stop the recording to listen.", systemImage: "speaker.slash")
                    .font(.subheadline)
                    .foregroundStyle(Color.ink2)
                    .padding()
            } else if player.segments.isEmpty {
                Label(loaded ? "This recording has no audio file." : "Loading…", systemImage: "waveform.slash")
                    .font(.subheadline)
                    .foregroundStyle(Color.ink2)
                    .padding()
            } else {
                PlayerBar(player: player)
            }
        }
        .background(Color.paper.ignoresSafeArea())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.paper, for: .navigationBar)
        .modifier(RenameAlert(session: $renaming, done: load))
        .sheet(isPresented: $asking) {
            AskView(sessions: [session], scope: name)
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("Ask") { asking = true }
                    .fontWeight(.semibold)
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
                    ShareLink(items: allFiles()) {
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
                summaries.demo(for: session, text: """
                TITLE: Pump supplier pricing and delivery
                SUMMARY: A supplier of industrial pumps and valves explained their range and asked about order sizes. They can ship five hundred units to Mumbai within three weeks. Pricing depends on the quantity ordered.
                KEY POINTS:
                - Minimum order quantity was asked for and not settled
                - 500 units can reach Mumbai in three weeks
                - The supplier also makes machine parts
                TO-DOS:
                - Me: send the quantity needed for a quote
                """)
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
            if ProcessInfo.processInfo.arguments.contains("-autoplay") { player.play() }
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

    /// "Wed 30 Dec, 15:34 · 43 min", under the title.
    private var subtitle: String {
        let length = formatLength(Double(SessionFiles.audioBytes(of: session)) / 4000)
        guard let date = SessionReader.startDate(of: session) else { return length }
        let f = DateFormatter()
        f.dateFormat = "EEE d MMM, HH:mm"
        return "\(f.string(from: date)) · \(length)"
    }

    /// Shown on top of the transcript while it is being written, or when it could not be.
    @ViewBuilder
    private var transcriptStatus: some View {
        if let work, work.stage == .transcript {
            WorkCard(status: work)
                .padding(.horizontal)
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
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
    }

    private func load() {
        name = SessionTitle.title(of: session, start: SessionReader.startDate(of: session))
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
                                .font(.headline)
                            Text("Listen to the audio below to check what the microphone picked up.")
                                .font(.subheadline)
                                .foregroundStyle(Color.ink2)
                        }
                        .padding()
                    }
                    ForEach(entries) { entry in
                        if entry.isNote {
                            Text("\(Self.clock.string(from: entry.date))  \(entry.text)")
                                .font(.footnote)
                                .foregroundStyle(Color.ink2)
                                .padding(.horizontal)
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
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(SessionDetailView.clock.string(from: entry.date))
                        .font(.meta)
                        .foregroundStyle(isActive ? Color.ember : Color.ink3)
                    if let speaker {
                        Text(speaker)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(speaker == "Me" ? Color.ember : Color.ink2)
                    }
                }
                Text(entry.text)
                    .font(.reading)
                    .lineSpacing(3)
                    .foregroundStyle(Color.ink)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
            if canPlay {
                Image(systemName: isActive ? "speaker.wave.2.fill" : "play.circle")
                    .foregroundStyle(isActive ? Color.ember : Color.ink3)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isActive ? Color.accentColor.opacity(0.12) : Color.clear)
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
                    Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 52))
                }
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
        .padding(.horizontal)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(Color.card.ignoresSafeArea(edges: .bottom))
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
            .padding(.horizontal)
            .padding(.bottom, 16)
            .animation(.easeOut(duration: 0.25), value: summaries.draft)
        }
    }

    @ViewBuilder
    private func written(_ s: SummaryText, final: Bool) -> some View {
        if !final, !s.title.isEmpty {
            Text(s.title)
                .font(.system(.title3, design: .serif).weight(.semibold))
                .foregroundStyle(Color.ink)
        }
        if !s.summary.isEmpty {
            card("Summary") {
                Text(s.summary)
                    .font(.reading)
                    .lineSpacing(4)
                    .foregroundStyle(Color.ink)
                    .textSelection(.enabled)
            }
        }
        if !s.points.isEmpty {
            card("Key points") {
                ForEach(Array(s.points.enumerated()), id: \.offset) { _, point in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Circle().fill(Color.ember).frame(width: 5, height: 5).offset(y: -3)
                        Text(point)
                            .font(.reading)
                            .lineSpacing(3)
                            .foregroundStyle(Color.ink)
                            .textSelection(.enabled)
                    }
                }
            }
        }
        if final || !s.todos.isEmpty {
            card("To-dos") {
                if s.todos.isEmpty {
                    Text("None came up.")
                        .font(.reading)
                        .foregroundStyle(Color.ink3)
                }
                ForEach(Array(s.todos.enumerated()), id: \.offset) { _, todo in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: "square")
                            .font(.footnote)
                            .foregroundStyle(Color.ink3)
                        Text(todo)
                            .font(.reading)
                            .lineSpacing(3)
                            .foregroundStyle(Color.ink)
                            .textSelection(.enabled)
                    }
                }
            }
        }
        if final {
            Text("Generated on this phone from the transcript. Check anything important against the recording.")
                .font(.footnote)
                .foregroundStyle(Color.ink3)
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
            card("Summary") {
                Text(summaries.running == nil ? "There is no summary of this recording yet."
                                              : "Waiting for another recording's summary to finish.")
                    .font(.reading)
                    .foregroundStyle(Color.ink2)
                if summaries.running == nil {
                    Button("Generate summary") { summaries.write(for: session) }
                        .buttonStyle(.borderedProminent)
                }
            }
        } else {
            card("Summary") {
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
            .font(.reading)
            .lineSpacing(3)
            .foregroundStyle(Color.ink2)
            .padding(.top, 6)
    }

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .eyebrow()
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.hairline))
    }
}
