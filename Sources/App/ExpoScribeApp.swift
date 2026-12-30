import SwiftUI

@main
struct ExpoScribeApp: App {
    @StateObject private var recorder = Recorder()
    @StateObject private var later = LaterTranscriber()
    @StateObject private var summaries = SummaryWriter()
    @StateObject private var tagger = SpeakerTagger()
    @StateObject private var ask = AskEngine()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        Palette.applyChrome()
        #if targetEnvironment(simulator)
        TouchDots.installIfAsked()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(recorder)
                .environmentObject(later)
                .environmentObject(summaries)
                .environmentObject(tagger)
                .environmentObject(ask)
                .onChange(of: scenePhase) { phase in
                    recorder.isForeground = phase == .active
                }
                .task {
                    UsageMonitor.shared.start(recorder: recorder, later: later, tagger: tagger, summaries: summaries)
                }
                .task {
                    // For testing without touching the screen: `-autostart 20` records for 20 seconds.
                    let args = ProcessInfo.processInfo.arguments
                    guard let i = args.firstIndex(of: "-autostart") else { return }
                    let seconds = args.count > i + 1 ? Double(args[i + 1]) ?? 20 : 20
                    recorder.start()
                    try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                    recorder.stop()
                }
        }
    }
}
