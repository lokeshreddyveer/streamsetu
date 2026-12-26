import Foundation
import os

/// Local SQLite database: one serialized writer and a small pool of read-only connections (WAL), so UI reads
/// are never blocked by a long catalog import, nor by another long read (a broad search, a Smart Mix build).
/// Everything stays on this device.
final class DatabaseManager: @unchecked Sendable {
    let path: String
    private let writer: Connection
    private struct Reader { let connection: Connection; let queue: DispatchQueue }
    private let readers: [Reader]
    /// A read connection only the main thread uses. The pool above is shared with long background reads (a broad search, a catalog page), and a main-thread read that queued
    /// behind one froze the screen until it finished (and got the app killed when that happened while it was leaving the foreground). Main-thread reads are short.
    private let mainReader: Reader
    /// How many reads each connection is running or has waiting; a new read goes to the least busy one.
    private let load = OSAllocatedUnfairLock(initialState: [Int]())
    private let writeQueue = DispatchQueue(label: "app.reddy.db.write")
    static let defaultReaderCount = 3
    /// Page cache of each read connection, in KiB (SQLite's own default is 2,000 KiB).
    static let defaultReaderCacheKiB = 32_768

    /// `migrator` brings the file up to date on the writer before the readers open. The default is the app's own migration list; another store
    /// (the music graph) passes its own, so its file never receives the app's tables.
    init(path: String, readerCount: Int = DatabaseManager.defaultReaderCount, readerCacheKiB: Int = DatabaseManager.defaultReaderCacheKiB,
         walCheckpointPages: Int = 8000, writerCacheKiB: Int = 32_768,
         migrator: (Connection) throws -> Void = DatabaseMigrator.migrate) throws {
        self.path = path
        writer = try Connection(path: path, readOnly: false)
        try writer.exec("PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA foreign_keys=ON; PRAGMA temp_store=MEMORY; PRAGMA busy_timeout=5000; PRAGMA wal_autocheckpoint=\(walCheckpointPages); PRAGMA cache_size=-\(writerCacheKiB);")
        try migrator(writer)
        var pool: [Reader] = []
        for i in 0..<max(1, readerCount) {
            let c = try Connection(path: path, readOnly: true)
            try c.exec("PRAGMA busy_timeout=5000; PRAGMA query_only=ON; PRAGMA cache_size=-\(readerCacheKiB); PRAGMA mmap_size=268435456; PRAGMA temp_store=MEMORY;")
            pool.append(Reader(connection: c, queue: DispatchQueue(label: "app.reddy.db.read.\(i)", qos: .userInitiated)))
        }
        readers = pool
        let mc = try Connection(path: path, readOnly: true)
        try mc.exec("PRAGMA busy_timeout=5000; PRAGMA query_only=ON; PRAGMA cache_size=-\(max(2_048, readerCacheKiB / 4)); PRAGMA mmap_size=268435456; PRAGMA temp_store=MEMORY;")
        mainReader = Reader(connection: mc, queue: DispatchQueue(label: "app.reddy.db.read.main", qos: .userInteractive))
        let n = pool.count
        load.withLock { $0 = Array(repeating: 0, count: n) }
    }

    var readerCount: Int { readers.count }

    /// `~/Library/Application Support/REDDY/Database/reddy.sqlite` (override with REDDY_DB for tests).
    static func standard() throws -> DatabaseManager {
        if let p = ProcessInfo.processInfo.environment["REDDY_DB"] { return try DatabaseManager(path: p) }
        let dir = StorageService.databaseDirectory
        return try DatabaseManager(path: dir.appendingPathComponent("reddy.sqlite").path)
    }

    func read<T>(_ body: (Connection) throws -> T) throws -> T {
        if Thread.isMainThread {
            let m = mainReader
            return try Perf.main("dbRead", owner: path) { try m.queue.sync { try body(m.connection) } }
        }
        let i = load.withLock { l -> Int in
            let k = l.indices.min { l[$0] < l[$1] } ?? 0
            l[k] += 1
            return k
        }
        defer { load.withLock { $0[i] -= 1 } }
        let r = readers[i]
        return try Perf.main("dbRead", owner: path) { try r.queue.sync { try body(r.connection) } }
    }

    /// Runs `body` in one transaction. Throwing rolls everything back.
    func write<T>(_ body: (Connection) throws -> T) throws -> T {
        try Perf.main("dbWrite", owner: path) { try writeQueue.sync {
            try writer.exec("BEGIN IMMEDIATE")
            do {
                let r = try body(writer)
                try writer.exec("COMMIT")
                return r
            } catch {
                try? writer.exec("ROLLBACK")
                throw error
            }
        } }
    }

    /// Runs `body` on the writer, outside a transaction (VACUUM and wal_checkpoint cannot run inside one). It shares the
    /// write queue, so it can never overlap a catalog import or any other write.
    func maintenance<T>(_ body: (Connection) throws -> T) throws -> T { try writeQueue.sync { try body(writer) } }

    func optimize() { try? write { try $0.exec("PRAGMA optimize") } }
}
