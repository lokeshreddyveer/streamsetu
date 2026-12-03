import Foundation

/// How much asynchronous work is in flight right now, for the Debug UI test driver only: a script that opens a page waits for "no page loading for a moment" instead of sleeping a guessed number of seconds.
/// Background verification of songs (speculative work the page does not wait for) is counted apart, so it never holds a test up. In a release build `track` just runs the work: no counter, no lock, nothing to observe.
enum UIActivity {
    #if DEBUG
    private static let lock = NSLock()
    nonisolated(unsafe) private static var loading = 0
    nonisolated(unsafe) private static var background = 0
    nonisolated(unsafe) private static var idleSince = Date().timeIntervalSince1970

    /// Page loads running, background checks running, and when the page loads last fell to zero (seconds since 1970).
    static var snapshot: (inflight: Int, background: Int, idleSince: Double) { lock.withLock { (loading, background, idleSince) } }
    private static func begin(_ speculative: Bool) { lock.withLock { if speculative { background += 1 } else { loading += 1 } } }
    private static func end(_ speculative: Bool) {
        lock.withLock {
            if speculative { background = max(0, background - 1) } else { loading = max(0, loading - 1); if loading == 0 { idleSince = Date().timeIntervalSince1970 } }
        }
    }
    @TaskLocal static var speculative = false
    nonisolated(unsafe) private static var pending: [Int: String] = [:]
    nonisolated(unsafe) private static var nextID = 0
    /// The page loads running now, as host and path (Debug only), so a slow page can be traced to its requests.
    static var pendingPages: [String] { lock.withLock { Array(pending.values.sorted().prefix(8)) } }

    /// Debug only: every request the app starts (time, host and path, whether it is background work), for finding what a page fans out into. Written only when STREAMSETU_TESTING is set.
    static func note(_ url: URL) {
        guard ProcessInfo.processInfo.environment["STREAMSETU_TESTING"] != nil else { return }
        let line = "\(Int(Date().timeIntervalSince1970 * 1000)) \(speculative ? "bg" : "pg") \(url.host ?? "")\(url.path)\n"
        lock.withLock {
            if let h = FileHandle(forWritingAtPath: "/tmp/streamsetu-requests.log") { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
            else { try? Data(line.utf8).write(to: URL(fileURLWithPath: "/tmp/streamsetu-requests.log")) }
        }
    }
    #endif

    /// Marks work as speculative (a check the page does not wait for): requests it makes are counted as background.
    @inline(__always)
    static func asBackground<T: Sendable>(_ work: @Sendable () async throws -> T) async rethrows -> T {
        #if DEBUG
        return try await $speculative.withValue(true) { try await work() }
        #else
        return try await work()
        #endif
    }

    /// Artwork is not page data: a page is usable before its covers arrive, so a cover request counts as background work for the readiness signal.
    @inline(__always)
    static func forReadiness<T: Sendable>(_ url: URL, _ work: @Sendable () async throws -> T) async rethrows -> T {
        #if DEBUG
        let host = url.host ?? ""
        if host.hasSuffix("coverartarchive.org") || host.hasSuffix("archive.org") || host.hasSuffix("dzcdn.net") || host.hasSuffix("mzstatic.com") || ["jpg", "jpeg", "png", "webp"].contains(url.pathExtension.lowercased()) {
            return try await asBackground { try await track(work) }
        }
        if !speculative {
            let id = lock.withLock { () -> Int in nextID += 1; pending[nextID] = host + url.path; return nextID }
            defer { lock.withLock { _ = pending.removeValue(forKey: id) } }
            return try await track(work)
        }
        #endif
        return try await track(work)
    }

    @inline(__always)
    static func track<T: Sendable>(_ work: @Sendable () async throws -> T) async rethrows -> T {
        #if DEBUG
        let s = speculative
        begin(s); defer { end(s) }
        #endif
        return try await work()
    }
}
