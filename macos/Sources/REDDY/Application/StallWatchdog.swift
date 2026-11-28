#if os(macOS) && DEBUG
import AppKit
import os

/// Debug builds only: finds out WHERE the interface freezes. A background thread asks the main thread to answer every 50 ms; when it does not answer for 150 ms,
/// the system `sample` tool records the main thread's call stack for one second into `Logs/Stalls/` (next to the app's other logs), and a line goes to the stall log.
/// Nothing is sent anywhere. Not compiled into release builds.
enum StallWatchdog {
    private static let log = Logger(subsystem: "app.streamsetu.mac", category: "stall")
    private nonisolated(unsafe) static var started = false

    static func start() {
        guard !started else { return }
        started = true
        let pid = ProcessInfo.processInfo.processIdentifier
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("REDDY/Logs/Stalls", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let t = Thread {
            var lastSample = Date.distantPast
            while true {
                let answered = DispatchSemaphore(value: 0)
                let sent = Date()
                DispatchQueue.main.async { answered.signal() }
                if answered.wait(timeout: .now() + 0.15) == .timedOut {
                    // The main thread is stuck right now: record what it is doing, at most once every 8 seconds.
                    if Date().timeIntervalSince(lastSample) > 8 {
                        lastSample = Date()
                        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
                        let file = dir.appendingPathComponent("stall-\(stamp).txt").path
                        let p = Process()
                        p.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
                        p.arguments = ["\(pid)", "1", "-mayDie", "-file", file]
                        try? p.run()
                        p.waitUntilExit()
                    }
                    answered.wait()
                    log.notice("main thread unresponsive for \(Int(Date().timeIntervalSince(sent) * 1000)) ms (stack in Logs/Stalls)")
                }
                Thread.sleep(forTimeInterval: 0.05)
            }
        }
        t.name = "StallWatchdog"; t.qualityOfService = .utility; t.start()
    }
}
#endif
