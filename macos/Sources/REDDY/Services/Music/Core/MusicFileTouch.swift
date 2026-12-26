import Foundation

/// Marks a cache file as just used (its modification time is what least-recently-used eviction reads). A file used a moment ago is left alone:
/// a scroll that hits the same pictures dozens of times a second used to write the directory entry on every hit.
enum MusicFileTouch {
    /// How recent a mark must be to be left as it is. Eviction only needs the order of use; hits within half a second of the last mark add nothing.
    static let granularity: TimeInterval = 0.5

    static func touch(_ url: URL, now: Date = Date()) {
        if let m = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate, abs(now.timeIntervalSince(m)) < granularity { return }
        try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: url.path)
    }
}
