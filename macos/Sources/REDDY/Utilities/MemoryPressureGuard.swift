import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Frees what can be rebuilt (pictures held in memory) when the system says it is short of memory, so the app is not the one that
/// gets stopped. It never touches playback: a playing stream keeps its own buffers and keeps playing.
final class MemoryPressureGuard: @unchecked Sendable {
    private var source: DispatchSourceMemoryPressure?
    private var observer: NSObjectProtocol?
    private let relieve: @Sendable (_ critical: Bool) async -> Void

    init(relieve: @escaping @Sendable (_ critical: Bool) async -> Void) {
        self.relieve = relieve
        let s = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .global(qos: .utility))
        s.setEventHandler { [relieve, weak s] in
            let critical = s?.data.contains(.critical) ?? true
            Task(priority: .utility) { await relieve(critical) }
        }
        s.resume()
        source = s
        #if canImport(UIKit)
        observer = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil) { [relieve] _ in
            Task(priority: .utility) { await relieve(true) }          // on iPhone and iPad this warning comes shortly before the app is stopped
        }
        #endif
    }

    deinit { source?.cancel(); if let observer { NotificationCenter.default.removeObserver(observer) } }
}
