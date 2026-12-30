import Foundation

// summarytest <model.gguf> <transcript.txt> [contextTokens] [gpu|cpu] [folder for summary.json]
let args = CommandLine.arguments
guard args.count >= 3 else { print("usage: summarytest <model.gguf> <transcript.txt> [contextTokens] [gpu|cpu] [folder for summary.json]"); exit(2) }
let ctx = args.count > 3 ? Int(args[3]) ?? 8192 : 8192
let gpu = !(args.count > 4 && args[4] == "cpu")
let text = try String(contentsOfFile: args[2], encoding: .utf8)
let lines = text.split(separator: "\n").map(String.init).filter { $0.hasPrefix("[") && !$0.contains("] -- ") }
func run() throws {
    let t0 = Date()
    let model = try LanguageModel(path: args[1], contextTokens: ctx, gpu: gpu, threads: 6)
    print("loaded \(model.name) in \(String(format: "%.1f", Date().timeIntervalSince(t0))) s, context \(model.contextTokens), \(lines.count) lines, \(model.count(lines.joined(separator: "\n"))) transcript tokens")
    let t1 = Date()
    var writing = false
    var s = try Summarizer.summarize(lines: lines, with: model) { p, written in
        if !written.isEmpty && !writing { writing = true; print("  \(Int(p * 100))% first words written") }
    }
    s.seconds = Date().timeIntervalSince(t1)
    print("summarised in \(String(format: "%.1f", s.seconds)) s")
    print("TITLE: \(s.title)\n\nSUMMARY: \(s.summary)\n\nKEY POINTS:")
    s.points.forEach { print(" - \($0)") }
    print("\nTO-DOS:")
    s.todos.forEach { print(" - \($0)") }
    if args.count > 5 { try SummaryStore.write(s, in: URL(fileURLWithPath: args[5])) }
}
try run()
var usage = rusage(); getrusage(RUSAGE_SELF, &usage)
print("\npeak memory \(usage.ru_maxrss / 1_048_576) MB")
