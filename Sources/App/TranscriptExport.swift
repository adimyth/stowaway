import SwiftUI
import UIKit

/// A transcript as a file to send somewhere: PDF or plain text.
enum ExportFormat: String, CaseIterable, Identifiable {
    case pdf, text

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pdf: return "PDF"
        case .text: return "Plain text"
        }
    }

    var symbol: String {
        switch self {
        case .pdf: return "doc.richtext"
        case .text: return "doc.plaintext"
        }
    }

    var fileExtension: String {
        switch self {
        case .pdf: return "pdf"
        case .text: return "txt"
        }
    }
}

enum TranscriptExporter {
    /// Writes the file into a temporary folder and returns where it is.
    static func export(_ entries: [SessionEntry], of session: SessionInfo, as format: ExportFormat, summary: SummaryText? = nil,
                       speakers: [Int: String] = [:]) throws -> URL {
        let start = SessionReader.startDate(of: session)
        let heading = DateFormatter()
        heading.dateFormat = "EEEE d MMMM yyyy, HH:mm"
        let named = SessionTitle.title(of: session, start: start)
        let title = start.map { "\(named), \(heading.string(from: $0))" } ?? named
        let length = formatLength(Double(SessionFiles.audioBytes(of: session)) / 4000)
        let spoken = entries.filter { !$0.isNote }.count
        let subtitle = "\(length) · \(spoken) \(spoken == 1 ? "sentence" : "sentences") · transcribed on the phone by \(AppInfo.name)"

        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd HH.mm"
        let name = "Transcript \(start.map(stamp.string(from:)) ?? session.name).\(format.fileExtension)"
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Export", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)

        let clock = SessionDetailView.clock
        switch format {
        case .text:
            var out = "\(title)\n\(subtitle)\n\n"
            if let summary {
                if !summary.summary.isEmpty { out += "SUMMARY\n\(summary.summary)\n\n" }
                if !summary.points.isEmpty { out += "KEY POINTS\n" + summary.points.map { "- \($0)\n" }.joined() + "\n" }
                if !summary.todos.isEmpty { out += "TO-DOS\n" + summary.todos.map { "- \($0)\n" }.joined() + "\n" }
                out += "TRANSCRIPT\n"
            }
            for e in entries {
                out += e.isNote ? "[\(clock.string(from: e.date))] -- \(e.text) --\n" : "[\(clock.string(from: e.date))] \(speakers[e.id].map { $0 + ": " } ?? "")\(e.text)\n"
            }
            try Data(out.utf8).write(to: url)
        case .pdf:
            try pdf(attributed(title: title, subtitle: subtitle, entries: entries, summary: summary, speakers: speakers)).write(to: url)
        }
        return url
    }

    private static func attributed(title: String, subtitle: String, entries: [SessionEntry], summary: SummaryText?,
                                   speakers: [Int: String]) -> NSMutableAttributedString {
        let grey = UIColor(white: 0.42, alpha: 1)
        let out = NSMutableAttributedString()
        func add(_ text: String, _ font: UIFont, _ color: UIColor, after: CGFloat) {
            let style = NSMutableParagraphStyle()
            style.paragraphSpacing = after
            style.lineSpacing = 2
            out.append(NSAttributedString(string: text + "\n", attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style]))
        }
        add(title, .systemFont(ofSize: 18, weight: .semibold), .black, after: 2)
        add(subtitle, .systemFont(ofSize: 10), grey, after: 18)
        if let summary {
            let heading = UIFont.systemFont(ofSize: 9, weight: .semibold)
            if !summary.summary.isEmpty {
                add("SUMMARY", heading, grey, after: 3)
                add(summary.summary, .systemFont(ofSize: 11.5), .black, after: 12)
            }
            if !summary.points.isEmpty {
                add("KEY POINTS", heading, grey, after: 3)
                for (i, point) in summary.points.enumerated() {
                    add("•  \(point)", .systemFont(ofSize: 11.5), .black, after: i == summary.points.count - 1 ? 12 : 3)
                }
            }
            if !summary.todos.isEmpty {
                add("TO-DOS", heading, grey, after: 3)
                for (i, todo) in summary.todos.enumerated() {
                    add("☐  \(todo)", .systemFont(ofSize: 11.5), .black, after: i == summary.todos.count - 1 ? 12 : 3)
                }
            }
            add("TRANSCRIPT", heading, grey, after: 8)
        }
        let clock = SessionDetailView.clock
        for e in entries {
            if e.isNote {
                add("\(clock.string(from: e.date))  \(e.text)", .italicSystemFont(ofSize: 9.5), grey, after: 10)
            } else {
                add(clock.string(from: e.date) + (speakers[e.id].map { "   " + $0 } ?? ""),
                    .monospacedDigitSystemFont(ofSize: 8.5, weight: .regular), grey, after: 1)
                add(e.text, .systemFont(ofSize: 11.5), .black, after: 10)
            }
        }
        return out
    }

    /// A4 pages with margins, as many as the text needs.
    private static func pdf(_ text: NSAttributedString) -> Data {
        let page = CGRect(x: 0, y: 0, width: 595.2, height: 841.8)
        let renderer = UIPrintPageRenderer()
        renderer.addPrintFormatter(UISimpleTextPrintFormatter(attributedText: text), startingAtPageAt: 0)
        renderer.setValue(page, forKey: "paperRect")
        renderer.setValue(page.insetBy(dx: 54, dy: 60), forKey: "printableRect")
        let data = NSMutableData()
        UIGraphicsBeginPDFContextToData(data, page, nil)
        renderer.prepare(forDrawingPages: NSRange(location: 0, length: renderer.numberOfPages))
        for i in 0..<renderer.numberOfPages {
            UIGraphicsBeginPDFPage()
            renderer.drawPage(at: i, in: UIGraphicsGetPDFContextBounds())
        }
        UIGraphicsEndPDFContext()
        return data as Data
    }
}

/// The system share sheet for a file.
struct ShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct ExportedFile: Identifiable {
    let url: URL
    var id: String { url.path }
}
