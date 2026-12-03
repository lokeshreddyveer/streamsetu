#if os(macOS)
import AppKit
import os

/// Writes a line to the system log whenever one turn of the main run loop takes longer than 250 ms (the interface was frozen for that long): how long, and which
/// window and screen was up. Nothing is sent anywhere; read it with `log show --predicate 'subsystem == "app.streamsetu.mac" AND category == "stall"'`.
@MainActor
enum MainStallLog {
    nonisolated(unsafe) private static var observer: CFRunLoopObserver?
    nonisolated(unsafe) private static var turnStart: CFAbsoluteTime = 0
    private static let log = Logger(subsystem: "app.streamsetu.mac", category: "stall")
    static let threshold: CFTimeInterval = 0.25

    static func start() {
        guard observer == nil else { return }
        let activities: CFRunLoopActivity = [.afterWaiting, .beforeWaiting]
        // The handler runs on the main thread by definition. It is `@Sendable` and touches no main-actor state on the hot path, so the compiler adds no executor check at its entry:
        // that check, made inside a run-loop callout very early in launch, crashed the Debug app now and then. The window title is read only on the rare slow turn.
        let obs = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, activities.rawValue, true, 0) { @Sendable _, activity in
            if activity == .afterWaiting { turnStart = CFAbsoluteTimeGetCurrent(); return }
            guard turnStart > 0 else { return }
            let took = CFAbsoluteTimeGetCurrent() - turnStart
            turnStart = 0
            if took >= threshold {
                DispatchQueue.main.async {
                    let title = NSApp.keyWindow?.title ?? "no window"
                    log.notice("main thread busy \(Int(took * 1000)) ms; window: \(title, privacy: .public)")
                }
            }
        }
        observer = obs
        CFRunLoopAddObserver(CFRunLoopGetMain(), obs, .commonModes)
    }
}
#endif
