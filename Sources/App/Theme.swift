import SwiftUI
import UIKit

/// Warm paper and ink in the light, warm charcoal in the dark, and one accent.
enum Palette {
    static let paper = dynamic((0.961, 0.945, 0.918), (0.086, 0.086, 0.094))
    static let card = dynamic((1.0, 0.992, 0.976), (0.133, 0.133, 0.145))
    static let hairline = dynamic((0.89, 0.87, 0.835), (0.2, 0.2, 0.22))
    /// Text: what is read, what supports it, and what is only there to be found (times, labels).
    static let ink = dynamic((0.13, 0.11, 0.09), (0.95, 0.93, 0.89))
    static let ink2 = dynamic((0.38, 0.35, 0.31), (0.72, 0.69, 0.64))
    static let ink3 = dynamic((0.43, 0.40, 0.36), (0.58, 0.56, 0.52))
    static let ember = UIColor(red: 0.86, green: 0.30, blue: 0.22, alpha: 1)

    private static func dynamic(_ light: (CGFloat, CGFloat, CGFloat), _ dark: (CGFloat, CGFloat, CGFloat)) -> UIColor {
        UIColor { traits in
            let c = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        }
    }

    /// The navigation bar and the Summary/Transcript switch in the app's own colours and typeface.
    static func applyChrome() {
        func serif(_ size: CGFloat, _ weight: UIFont.Weight) -> UIFont {
            let base = UIFont.systemFont(ofSize: size, weight: weight)
            return base.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: size) } ?? base
        }
        let bar = UINavigationBarAppearance()
        bar.configureWithOpaqueBackground()
        bar.backgroundColor = paper
        bar.shadowColor = .clear
        bar.largeTitleTextAttributes = [.font: serif(34, .bold), .foregroundColor: ink]
        bar.titleTextAttributes = [.font: serif(17, .semibold), .foregroundColor: ink]
        UINavigationBar.appearance().standardAppearance = bar
        UINavigationBar.appearance().scrollEdgeAppearance = bar
        UINavigationBar.appearance().compactAppearance = bar
        let switcher = UISegmentedControl.appearance()
        switcher.selectedSegmentTintColor = card
        switcher.setTitleTextAttributes([.foregroundColor: ink, .font: UIFont.systemFont(ofSize: 14, weight: .semibold)], for: .selected)
        switcher.setTitleTextAttributes([.foregroundColor: ink2, .font: UIFont.systemFont(ofSize: 14, weight: .medium)], for: .normal)
    }
}

extension Color {
    /// The one accent colour: the record button, and whatever is live or playing.
    static let ember = Color(Palette.ember)
    /// The page behind everything.
    static let paper = Color(Palette.paper)
    /// Cards and bars that sit on the page.
    static let card = Color(Palette.card)
    /// Thin lines around cards and between areas.
    static let hairline = Color(Palette.hairline)
    static let ink = Color(Palette.ink)
    static let ink2 = Color(Palette.ink2)
    static let ink3 = Color(Palette.ink3)
}

extension Font {
    /// What was said and what is written about it: a serif, for reading.
    static let reading = Font.system(.body, design: .serif)
    static let rowTitle = Font.system(.headline, design: .serif)
    /// Times and lengths.
    static let meta = Font.system(.caption).monospacedDigit()
}

extension View {
    /// A small spaced-out label over a block: "SUMMARY", "TODAY".
    func eyebrow() -> some View {
        font(.caption2.weight(.semibold))
            .tracking(1.0)
            .textCase(.uppercase)
            .foregroundStyle(Color.ink3)
    }
}

// MARK: - Work in progress

/// What is being done to a finished recording, in the order it is done.
enum WorkStage: Int {
    case transcript, voices, summary

    var line: String {
        switch self {
        case .transcript: return "Generating transcript"
        case .voices: return "Identifying speakers"
        case .summary: return "Generating summary"
        }
    }
}

struct WorkStatus: Equatable {
    let stage: WorkStage
    let progress: Double
}

/// Sound turning into lines of text, as far along as the work is: the bars on the right are still sound, the
/// lines on the left are written. The app's icon, moving.
struct WaveToLines: View {
    /// 0...1; nil sweeps across again and again.
    var progress: Double?
    var columns = 34
    var height: CGFloat = 56
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: still)) { timeline in
            let t: Double = still ? 0 : timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                draw(in: &context, size: size, t: t)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

extension WaveToLines {
    fileprivate func draw(in context: inout GraphicsContext, size: CGSize, t: Double) {
        let n = columns
        let step: CGFloat = size.width / CGFloat(n)
        let bar: CGFloat = max(2, step * 0.44)
        let mid: CGFloat = size.height / 2
        let rowGap: CGFloat = size.height / 3.6
        var front: Double
        if let progress {
            front = (0.04 + 0.96 * max(0, min(1, progress))) * Double(n)
        } else {
            front = t.truncatingRemainder(dividingBy: 3.4) / 3.4 * Double(n + 6) - 3
        }
        let lengths: [Double] = [1.0, 0.88, 0.6]
        for i in 0..<n {
            let x: CGFloat = (CGFloat(i) + 0.5) * step
            // 0 while this column is still sound, 1 once it is text
            let k: Double = max(0, min(1, (front - Double(i)) / 3))
            if k < 1 {
                let a: Double = sin(t * 5.4 + Double(i) * 0.9) * cos(t * 1.9 + Double(i) * 0.31)
                let envelope: Double = 0.3 + 0.7 * abs(sin(Double(i) * 0.37 + t * 0.7))
                let tall: CGFloat = max(3, size.height * 0.92 * CGFloat((0.5 + 0.5 * a) * envelope))
                let h: CGFloat = tall * CGFloat(1 - k) + 3 * CGFloat(k)
                let rect = CGRect(x: x - bar / 2, y: mid - h / 2, width: bar, height: h)
                context.fill(Path(roundedRect: rect, cornerRadius: bar / 2), with: .color(Color.ember.opacity(0.9 * (1 - k))))
            }
            if k > 0 {
                for row in 0..<3 {
                    if Double(i) > lengths[row] * Double(n) - 1 { continue }
                    if (i * 7 + row * 5) % 9 == 0 { continue } // the gaps between words
                    let y: CGFloat = mid + CGFloat(row - 1) * rowGap
                    let rect = CGRect(x: x - step / 2 - 0.5, y: y - 1.5, width: step + 1, height: 3)
                    context.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(Color.ink.opacity(0.5 * k)))
                }
            }
        }
    }
}

/// The animation with one line saying what is being done, and which of the three steps it is.
struct WorkCard: View {
    let status: WorkStatus

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            WaveToLines(progress: status.progress)
            HStack(spacing: 10) {
                Text(status.stage.line)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.ink2)
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    ForEach(0..<3, id: \.self) { step in
                        Capsule()
                            .fill(step == status.stage.rawValue ? Color.ember : step < status.stage.rawValue ? Color.ink3 : Color.hairline)
                            .frame(width: step == status.stage.rawValue ? 18 : 8, height: 4)
                    }
                }
                .accessibilityHidden(true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.hairline))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(status.stage.line), \(Int(status.progress * 100)) percent")
    }
}

/// What is being done to a recording right now, if anything.
@MainActor
func workStatus(for name: String, later: LaterTranscriber, tagger: SpeakerTagger, summaries: SummaryWriter) -> WorkStatus? {
    if later.running == name { return WorkStatus(stage: .transcript, progress: later.progress) }
    if tagger.running == name { return WorkStatus(stage: .voices, progress: tagger.progress) }
    if summaries.running == name { return WorkStatus(stage: .summary, progress: summaries.progress) }
    return nil
}

/// A recording's title: the one the owner gave it, else the one its summary has, else one from the time of day.
enum SessionTitle {
    private static func url(of session: SessionInfo) -> URL { session.url.appendingPathComponent("meta.json") }

    static func custom(of session: SessionInfo) -> String? {
        guard let data = try? Data(contentsOf: url(of: session)),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let title = object["title"] as? String, !title.isEmpty else { return nil }
        return title
    }

    static func set(_ title: String, for session: SessionInfo) {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty {
            try? FileManager.default.removeItem(at: url(of: session))
        } else if let data = try? JSONSerialization.data(withJSONObject: ["title": clean]) {
            try? data.write(to: url(of: session), options: .atomic)
        }
    }

    static func title(of session: SessionInfo, start: Date?) -> String {
        if let custom = custom(of: session) { return custom }
        if let written = SummaryStore.read(in: session.url)?.title, !written.isEmpty { return written }
        return fallback(start)
    }

    static func fallback(_ start: Date?) -> String {
        guard let start else { return "Recording" }
        switch Calendar.current.component(.hour, from: start) {
        case 5..<12: return "Morning recording"
        case 12..<17: return "Afternoon recording"
        case 17..<21: return "Evening recording"
        default: return "Night recording"
        }
    }
}

/// Asks for a recording's title.
struct RenameAlert: ViewModifier {
    @Binding var session: SessionInfo?
    let done: () -> Void
    @State private var text = ""

    func body(content: Content) -> some View {
        content
            .alert("Title", isPresented: Binding(get: { session != nil }, set: { if !$0 { session = nil } })) {
                TextField("What was this about?", text: $text)
                Button("Save") {
                    if let session { SessionTitle.set(text, for: session) }
                    done()
                }
                Button("Cancel", role: .cancel) {}
            }
            .onChange(of: session) { new in
                text = new.flatMap(SessionTitle.custom) ?? ""
            }
    }
}
