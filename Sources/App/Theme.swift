import CoreText
import SwiftUI
import UIKit

/// Paper and ink, like a printed notebook: warm paper in the light, warm charcoal in the dark, black rules,
/// one accent for what can be tapped or is being pointed at, and red for recording and nothing else.
enum Palette {
    static let paper = dynamic((0.953, 0.933, 0.890), (0.082, 0.078, 0.067))
    static let card = dynamic((0.980, 0.968, 0.937), (0.125, 0.121, 0.106))
    static let hairline = dynamic((0.835, 0.800, 0.729), (0.235, 0.224, 0.196))
    /// Text: what is read, what supports it, and what is only there to be found (times, labels).
    static let ink = dynamic((0.106, 0.102, 0.090), (0.937, 0.910, 0.855))
    static let ink2 = dynamic((0.396, 0.373, 0.329), (0.710, 0.682, 0.627))
    static let ink3 = dynamic((0.435, 0.412, 0.365), (0.610, 0.584, 0.537))
    /// The accent, vermilion. Change these two values to change it everywhere (light, dark).
    static let accent = dynamic((0.722, 0.208, 0.094), (1.0, 0.557, 0.447))
    /// Recording: the dot in the record button and the level of the microphone.
    static let ember = UIColor(red: 0.898, green: 0.282, blue: 0.176, alpha: 1)
    /// The same red, dark or light enough to be read as text on the page.
    static let emberInk = dynamic((0.722, 0.196, 0.102), (1.0, 0.520, 0.400))

    private static func dynamic(_ light: (CGFloat, CGFloat, CGFloat), _ dark: (CGFloat, CGFloat, CGFloat)) -> UIColor {
        UIColor { traits in
            let c = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        }
    }

    /// The navigation bar in the app's own colours and typeface.
    static func applyChrome() {
        let bar = UINavigationBarAppearance()
        bar.configureWithOpaqueBackground()
        bar.backgroundColor = paper
        bar.shadowColor = .clear
        bar.largeTitleTextAttributes = [.font: Typeface.display(34, .medium), .foregroundColor: ink]
        bar.titleTextAttributes = [.font: Typeface.display(17, .semibold), .foregroundColor: ink]
        let back = UIBarButtonItemAppearance(style: .plain)
        back.normal.titleTextAttributes = [.font: Typeface.display(18, .regular, italic: true), .foregroundColor: ink]
        bar.backButtonAppearance = back
        UINavigationBar.appearance().standardAppearance = bar
        UINavigationBar.appearance().scrollEdgeAppearance = bar
        UINavigationBar.appearance().compactAppearance = bar
        UINavigationBar.appearance().tintColor = ink
    }
}

/// The typefaces. Display is Fraunces, a serif with a lively italic (titles, the masthead, what is read, labels
/// that speak); everything small and functional is the system's sans. Without the font files the system's
/// serif stands in.
enum Typeface {
    private static let hasFraunces = !UIFont.fontNames(forFamilyName: "Fraunces").isEmpty

    /// Fraunces is one variable font per slant. Its axes, by their four-letter tags as numbers.
    private enum Axis {
        static let weight = 0x7767_6874   // wght
        static let opticalSize = 0x6F70_737A   // opsz
        static let softness = 0x534F_4654   // SOFT
        static let wonky = 0x574F_4E4B   // WONK
    }

    static func display(_ size: CGFloat, _ weight: UIFont.Weight = .regular, italic: Bool = false) -> UIFont {
        guard hasFraunces else { return system(size, weight, italic: italic) }
        let heaviness: CGFloat
        switch weight {
        case .light, .thin, .ultraLight: heaviness = 300
        case .medium: heaviness = 500
        case .semibold: heaviness = 600
        case .bold, .heavy, .black: heaviness = 700
        default: heaviness = 400
        }
        // the optical size follows the point size, as a browser does: finer details when set large
        let axes: [NSNumber: NSNumber] = [
            NSNumber(value: Axis.weight): NSNumber(value: Double(heaviness)),
            NSNumber(value: Axis.opticalSize): NSNumber(value: Double(min(144, max(9, size)))),
            NSNumber(value: Axis.softness): 0,
            NSNumber(value: Axis.wonky): 0,
        ]
        let descriptor = UIFontDescriptor(fontAttributes: [
            .name: italic ? "Fraunces-Italic" : "Fraunces-Regular",
            UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): axes,
        ])
        return UIFont(descriptor: descriptor, size: size)
    }

    private static func system(_ size: CGFloat, _ weight: UIFont.Weight, italic: Bool) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight).fontDescriptor
        var descriptor = base.withDesign(.serif) ?? base
        if italic, let slanted = descriptor.withSymbolicTraits(descriptor.symbolicTraits.union(.traitItalic)) {
            descriptor = slanted
        }
        return UIFont(descriptor: descriptor, size: size)
    }
}

extension Color {
    /// What can be tapped, and what is being pointed at: links, the time of a recording, the line being played.
    static let accent = Color(Palette.accent)
    /// Recording, and nothing else.
    static let ember = Color(Palette.ember)
    static let emberInk = Color(Palette.emberInk)
    /// The page behind everything.
    static let paper = Color(Palette.paper)
    /// Form rows that sit on the page (Settings).
    static let card = Color(Palette.card)
    /// Thin lines between rows.
    static let hairline = Color(Palette.hairline)
    static let ink = Color(Palette.ink)
    static let ink2 = Color(Palette.ink2)
    static let ink3 = Color(Palette.ink3)
}

extension Font {
    /// The display serif at a size. Text sizes (up to 24) grow with the phone's text size setting; larger ones are fixed.
    static func display(_ size: CGFloat, _ weight: UIFont.Weight = .regular, italic: Bool = false) -> Font {
        let scaled = size <= 24 ? UIFontMetrics.default.scaledValue(for: size) : size
        return Font(Typeface.display(scaled, weight, italic: italic))
    }

    /// What was said and what is written about it: a serif, for reading.
    static let reading = Font.display(17)
    static let rowTitle = Font.display(20, .medium)
    /// Times and lengths.
    static let meta = Font.system(.caption).monospacedDigit()
}

extension View {
    /// A small spaced-out label: "SUMMARY", "WEDNESDAY 30 DECEMBER".
    func eyebrow(_ color: Color = .ink2) -> some View {
        font(.system(size: 11, weight: .semibold))
            .tracking(1.5)
            .textCase(.uppercase)
            .foregroundStyle(color)
    }
}

/// The one solid button: ink on paper, for the single thing a page asks you to do.
struct InkButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.paper)
            .padding(.horizontal, 18)
            .frame(minHeight: 44)
            .background(enabled ? Color.ink : Color.ink3, in: RoundedRectangle(cornerRadius: 4))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// A printed rule across the page: black and thin or thick, or a pale one between rows.
struct Rule: View {
    var weight: CGFloat = 1
    var color: Color = .ink

    var body: some View {
        Rectangle().fill(color).frame(height: weight).accessibilityHidden(true)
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
                    .font(.display(17, .regular, italic: true))
                    .foregroundStyle(Color.ink2)
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    ForEach(0..<3, id: \.self) { step in
                        Capsule()
                            .fill(step == status.stage.rawValue ? Color.accent : step < status.stage.rawValue ? Color.ink3 : Color.hairline)
                            .frame(width: step == status.stage.rawValue ? 18 : 8, height: 4)
                    }
                }
                .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Rule() }
        .overlay(alignment: .bottom) { Rule(color: .hairline) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(status.stage.line), \(Int(status.progress * 100)) percent")
    }
}

/// What is being done to a recording right now, if anything.
@MainActor
func workStatus(for name: String, later: LaterTranscriber, tagger: SpeakerTagger, summaries: SummaryWriter) -> WorkStatus? {
    if later.running == name { return WorkStatus(stage: .transcript, progress: later.progress) }
    if tagger.running == name { return WorkStatus(stage: .voices, progress: tagger.progress) }
    if summaries.demoVoices == name { return WorkStatus(stage: .voices, progress: summaries.progress) }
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
