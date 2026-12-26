#if DEBUG && os(macOS)
import AppKit
import Foundation

/// Debug builds started with STREAMSETU_TESTING and STREAMSETU_PERFLOG=<file> only: appends one JSON object per line (frame intervals, long main-thread passes, resident memory)
/// that the UI tests read back (see UITests/StreamSetuMacUITests/PerfLog.swift for the format). Time is ProcessInfo.systemUptime, shared with the test runner.
@MainActor
final class PerfLogWriter: NSObject {
    static let shared = PerfLogWriter()
    private var handle: FileHandle?
    private var link: CADisplayLink?
    private var last = 0.0
    private var frames = 0
    private var observer: CFRunLoopObserver?
    private let passStart = Locked<Double>(0)

    static func startIfRequested() {
        let env = ProcessInfo.processInfo.environment
        guard env["STREAMSETU_TESTING"] != nil, let path = env["STREAMSETU_PERFLOG"], !path.isEmpty else { return }
        shared.start(path: path)
    }

    private func start(path: String) {
        guard handle == nil else { return }
        FileManager.default.createFile(atPath: path, contents: nil)
        handle = FileHandle(forWritingAtPath: path)
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let l = screen.displayLink(target: self, selector: #selector(tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
        let ps = passStart
        var pending: [String] = []
        let obs = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue, true, 0) { [weak self] _, activity in
            let now = ProcessInfo.processInfo.systemUptime
            if activity == .afterWaiting { ps.withLock { $0 = now }; return }
            let began = ps.withLock { $0 }
            guard began > 0 else { return }
            let ms = (now - began) * 1000
            if ms > 16 { pending.append(String(format: "{\"t\":%.3f,\"k\":\"stall\",\"ms\":%.1f}\n", now, ms)) }
            if !pending.isEmpty, let me = self { let lines = pending; pending = []; DispatchQueue.main.async { me.write(lines.joined()) } }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), obs, .commonModes)
        observer = obs
    }

    @objc private func tick(_ l: CADisplayLink) {
        let now = ProcessInfo.processInfo.systemUptime
        if last > 0 { write(String(format: "{\"t\":%.3f,\"k\":\"frame\",\"dt\":%.2f}\n", now, (now - last) * 1000)) }
        last = now
        frames += 1
        if frames % 30 == 0 { write(String(format: "{\"t\":%.3f,\"k\":\"mem\",\"mb\":%.1f}\n", now, Self.residentMB())) }
    }

    private func write(_ s: String) { if let d = s.data(using: .utf8) { try? handle?.write(contentsOf: d) } }

    private static func residentMB() -> Double {
        var info = mach_task_basic_info(), count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let r = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count) } }
        return r == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : 0
    }
}
#endif
