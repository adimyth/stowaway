import Foundation
import UIKit

/// What the app costs while it works: every few seconds, the processor time it used, the memory it holds and
/// what it was doing, appended to `Documents/usage.csv`. Nothing is logged while the app is idle.
@MainActor
final class UsageMonitor {
    static let shared = UsageMonitor()

    private weak var recorder: Recorder?
    private weak var later: LaterTranscriber?
    private weak var tagger: SpeakerTagger?
    private weak var summaries: SummaryWriter?
    private var timer: Timer?
    private var lastCPU = 0.0
    private var lastTime = Date()
    private var lastPhase = "idle"
    private var handle: FileHandle?
    private static let interval = 5.0

    func start(recorder: Recorder, later: LaterTranscriber, tagger: SpeakerTagger, summaries: SummaryWriter) {
        guard timer == nil else { return }
        self.recorder = recorder
        self.later = later
        self.tagger = tagger
        self.summaries = summaries
        UIDevice.current.isBatteryMonitoringEnabled = true
        lastCPU = Self.cpuSeconds()
        lastTime = Date()
        let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sample() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// What the app is doing, in the words the log is read by.
    private var phase: String {
        if let name = summaries?.running { return "summary \(name)" }
        if let name = tagger?.running { return "speakers \(name)" }
        if let name = later?.running { return "transcript \(name)" }
        guard let recorder, recorder.status != .idle else { return "idle" }
        if recorder.isPaused { return "recording paused" }
        if recorder.isSaving { return "recording saver" }
        let screen = recorder.isForeground ? "screen on" : "screen off"
        return recorder.liveWords && recorder.isForeground ? "recording live \(screen)" : "recording \(screen)"
    }

    private func sample() {
        let now = Date()
        let cpu = Self.cpuSeconds()
        let elapsed = now.timeIntervalSince(lastTime)
        let percent = elapsed > 0 ? (cpu - lastCPU) / elapsed * 100 : 0
        lastCPU = cpu
        lastTime = now
        let phase = self.phase
        defer { lastPhase = phase }
        // idle is logged once, as the line that closes a stretch of work
        if phase == "idle" && lastPhase == "idle" { return }
        let level = UIDevice.current.batteryLevel
        let line = String(format: "%@,%@,%.1f,%.0f,%.0f,%d,%d\n",
                          Self.stamp.string(from: now), phase, percent, Self.footprintMB(), Self.availableMB(),
                          ProcessInfo.processInfo.thermalState.rawValue, level < 0 ? -1 : Int((level * 100).rounded()))
        write(line)
    }

    private func write(_ line: String) {
        if handle == nil {
            let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("usage.csv")
            if !FileManager.default.fileExists(atPath: url.path) {
                try? Data("time,phase,cpu_percent_of_one_core,memory_mb,available_mb,thermal,battery\n".utf8).write(to: url)
            }
            handle = try? FileHandle(forWritingTo: url)
            _ = try? handle?.seekToEnd()
        }
        try? handle?.write(contentsOf: Data(line.utf8))
    }

    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    /// Processor seconds this app has used so far, on all its threads, finished ones included.
    private static func cpuSeconds() -> Double {
        var total = 0.0
        var basic = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let ok = withUnsafeMutablePointer(to: &basic) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        if ok == KERN_SUCCESS {
            total += Double(basic.user_time.seconds) + Double(basic.user_time.microseconds) / 1e6
            total += Double(basic.system_time.seconds) + Double(basic.system_time.microseconds) / 1e6
        }
        var times = task_thread_times_info()
        var timesCount = mach_msg_type_number_t(MemoryLayout<task_thread_times_info>.size / MemoryLayout<natural_t>.size)
        let ok2 = withUnsafeMutablePointer(to: &times) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(timesCount)) {
                task_info(mach_task_self_, task_flavor_t(TASK_THREAD_TIMES_INFO), $0, &timesCount)
            }
        }
        if ok2 == KERN_SUCCESS {
            total += Double(times.user_time.seconds) + Double(times.user_time.microseconds) / 1e6
            total += Double(times.system_time.seconds) + Double(times.system_time.microseconds) / 1e6
        }
        return total
    }

    /// The memory the system charges to this app (what its limit is measured against).
    private static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return ok == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    private static func availableMB() -> Double {
        Double(os_proc_available_memory()) / 1_048_576
    }
}
