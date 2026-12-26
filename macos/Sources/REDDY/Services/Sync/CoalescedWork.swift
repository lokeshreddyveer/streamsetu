import Foundation
import os

/// Runs a job on its own serial queue, never on the caller's thread, and folds a burst of requests into as few runs as possible: while one run is
/// going, any number of further requests cause exactly one more run after it. Used where the caller is the main thread and the job reads the database.
final class CoalescedWork: @unchecked Sendable {
    private let queue: DispatchQueue
    private let flags = OSAllocatedUnfairLock(initialState: (queued: false, again: false))
    private let job: @Sendable () -> Void

    init(label: String, qos: DispatchQoS = .utility, job: @escaping @Sendable () -> Void) {
        queue = DispatchQueue(label: label, qos: qos)
        self.job = job
    }

    func request() {
        let start = flags.withLock { f -> Bool in
            if f.queued { f.again = true; return false }
            f.queued = true; return true
        }
        guard start else { return }
        queue.async { [self] in
            repeat {
                flags.withLock { $0.again = false }
                job()
            } while flags.withLock({ f -> Bool in if f.again { return true }; f.queued = false; return false })
        }
    }

    /// Returns once everything requested so far has finished (tests).
    func drain() { queue.sync {} }
}
