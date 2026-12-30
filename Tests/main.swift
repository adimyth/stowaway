import Foundation

// Mac command-line check of the app's recognition core:
//   asrtest <models dir> <16 kHz mono 16-bit wav> <en|hi|mr|zh|auto> [live] [outdir]
func readWav(_ path: String) -> [Float] {
    let data = FileManager.default.contents(atPath: path)!
    // find the "data" chunk
    var i = 12
    while i + 8 <= data.count {
        let id = String(decoding: data[i..<i + 4], as: UTF8.self)
        let size = Int(data[i + 4]) | Int(data[i + 5]) << 8 | Int(data[i + 6]) << 16 | Int(data[i + 7]) << 24
        if id == "data" {
            let body = data[(i + 8)..<min(i + 8 + size, data.count)]
            return body.withUnsafeBytes { raw in
                raw.bindMemory(to: Int16.self).map { Float($0) / 32768 }
            }
        }
        i += 8 + size + (size & 1)
    }
    fatalError("no data chunk")
}

if let v = ProcessInfo.processInfo.environment["AUTO_CONFIRM"], let n = Int(v) { TranscriptionEngine.autoConfirmWindows = n }
if let v = ProcessInfo.processInfo.environment["AUTO_SHARE"], let f = Float(v) { TranscriptionEngine.autoShare = f }
if ProcessInfo.processInfo.environment["AUTO_EN_ON_ZH"] == "1" { TranscriptionEngine.autoEnglishOnChineseModel = true }
if let v = ProcessInfo.processInfo.environment["AUTO_HI_SHARE"], let f = Float(v) { TranscriptionEngine.autoHindiShare = f }
if let v = ProcessInfo.processInfo.environment["AUTO_LEAVE_HI"], let f = Float(v) { TranscriptionEngine.autoLeaveHindiShare = f }
if let v = ProcessInfo.processInfo.environment["AUTO_HI_CONFIRM"], let n = Int(v) { TranscriptionEngine.autoHindiConfirmWindows = n }
if let v = ProcessInfo.processInfo.environment["SETTLE"], let f = Double(v) { TranscriptionEngine.parallelSettleSeconds = f }
let args = CommandLine.arguments
let modelsDir = URL(fileURLWithPath: args[1])
let samples = readWav(args[2])
let languages = args[3] == "auto" ? LanguageChoice.standard.map(\.rawValue) : args[3].split(separator: ",").map(String.init)
let live = args.count > 4 && args[4] == "live"
let start = Date()
let engine = TranscriptionEngine(config: .init(modelsDir: modelsDir, languages: languages, liveWords: live), sessionStart: start)
var writer: TranscriptWriter?
if args.count > 5 {
    writer = try TranscriptWriter(directory: URL(fileURLWithPath: args[5]), start: start, languageTitle: languages.joined(separator: ", "))
}
var partials = 0
engine.onLine = { line in
    let s = String(format: "%6.2f-%6.2f", line.start, line.end)
    print("LINE [\(s)] (\(line.lang)) \(line.text)")
    writer?.append(line, showLanguage: languages.count > 1)
}
engine.onPartial = { text in partials += 1; if partials % 15 == 0 { print("   partial: \(text)") } }
engine.onNotice = { date, msg in
    print("NOTE \(msg)")
    writer?.note(msg, at: date)
}
let sem = DispatchSemaphore(value: 0)
var loadError: Error?
engine.prepare { loadError = $0; sem.signal() }
sem.wait()
if let loadError { print("LOAD FAILED: \(loadError)"); exit(1) }
let t0 = Date()
// feed 100 ms chunks, stamped as if captured in real time; LOOP=<n> plays the file n times over (a soak test)
let loops = ProcessInfo.processInfo.environment["LOOP"].flatMap(Int.init) ?? 1
let gapAt = ProcessInfo.processInfo.environment["GAP_AT"].flatMap(Double.init)
let toggleAt = ProcessInfo.processInfo.environment["TOGGLE_AT"].flatMap(Double.init)
var toggled = false
var fed = 0
var lines = 0
func rssMiB() -> Double {
    var info = mach_task_basic_info()
    var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
    _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count) } }
    return Double(info.resident_size) / 1048576
}
for loop in 0..<loops {
    var i = 0
    while i < samples.count {
        let n = min(1600, samples.count - i)
        let t = Double(fed) / 16000
        // GAP_AT=<seconds>: pretend the capture stopped for a minute at that point (an interruption)
        let gap = gapAt.map { t >= $0 ? 60.0 : 0 } ?? 0
        // TOGGLE_AT=<seconds>: switch word-by-word on or off at that point, as the app's toggle does mid-recording
        if let at = toggleAt, !toggled, t >= at {
            toggled = true
            while engine.backlogSeconds > 0 { usleep(2000) }
            print("TOGGLE word-by-word -> \(!live)")
            engine.setLiveWords(!live)
        }
        engine.push(Array(samples[i..<i + n]), at: start.addingTimeInterval(t + gap))
        i += n
        fed += n
        while engine.backlogSeconds > 20 { usleep(2000) }
    }
    if loops > 1 && (loop + 1) % max(1, loops / 8) == 0 {
        print(String(format: "SOAK %5.0f min of audio fed, RSS %.0f MiB", Double(fed) / 16000 / 60, rssMiB()))
    }
}
engine.flushSync()
let wall = Date().timeIntervalSince(t0)
let audio = Double(fed) / 16000
var usage = rusage()
getrusage(RUSAGE_SELF, &usage)
print(String(format: "HANDOVER longest %.1f s", TranscriptionEngine.longestHandover))
print(String(format: "DONE audio %.1f s in %.2f s (%.0fx realtime), %d partials, peak RSS %.0f MiB",
             audio, wall, audio / wall, partials, Double(usage.ru_maxrss) / 1048576))
