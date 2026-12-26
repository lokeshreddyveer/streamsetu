import Testing
import Foundation
import os
@testable import REDDY

@Suite struct DatabaseMainReaderTests {
    private func makeDB() throws -> DatabaseManager {
        try DatabaseManager(path: FileManager.default.temporaryDirectory.appendingPathComponent("reddy-mainread-\(UUID().uuidString).sqlite").path, readerCount: 1)
    }

    @Test func aMainThreadReadDoesNotWaitBehindALongBackgroundRead() async throws {
        let db = try makeDB()
        let started = OSAllocatedUnfairLock(initialState: false)
        let long = Task.detached { try db.read { _ in started.withLock { $0 = true }; Thread.sleep(forTimeInterval: 1.5) } }
        while !started.withLock({ $0 }) { try await Task.sleep(nanoseconds: 5_000_000) }
        let ms = await MainActor.run { () -> Double in
            let t = CFAbsoluteTimeGetCurrent()
            _ = try? db.read { try $0.scalarInt("SELECT 1") }
            return (CFAbsoluteTimeGetCurrent() - t) * 1000
        }
        _ = try await long.value
        #expect(ms < 500, "the main-thread read took \(Int(ms)) ms")
    }

    @Test func mainThreadReadsSeeWhatWasWritten() async throws {
        let db = try makeDB()
        try db.write { try $0.exec("CREATE TABLE t(x INTEGER); INSERT INTO t VALUES (7)") }
        let v = await MainActor.run { try? db.read { try $0.scalarInt("SELECT x FROM t") } }
        #expect(v == 7)
    }
}

@MainActor @Suite struct PeopleIndexSaveSeriesTests {
    private func setup() throws -> (db: DatabaseManager, index: PeopleIndex, source: UUID) {
        let db = try DatabaseManager(path: FileManager.default.temporaryDirectory.appendingPathComponent("reddy-people-\(UUID().uuidString).sqlite").path)
        return (db, PeopleIndex(db: db), UUID())
    }

    private func doneAt(_ db: DatabaseManager, _ id: String) -> Int? {
        let n = try? db.read { try $0.scalarInt("SELECT COUNT(*) FROM people_done WHERE item_id = ?", [id]) }
        guard n == 1 else { return nil }
        return try? db.read { try $0.scalarInt("SELECT CAST(done_at * 1000000 AS INTEGER) FROM people_done WHERE item_id = ?", [id]) }
    }

    @Test func savingTheSamePeopleAgainWritesNothing() throws {
        let (db, index, source) = try setup()
        let data = ["s1": ["Mahesh Babu", "Nani"], "s2": ["Ileana"]]
        index.saveSeries(data, sourceID: source)
        let first = doneAt(db, "s1")
        #expect(first != nil)
        Thread.sleep(forTimeInterval: 0.05)
        index.saveSeries(data, sourceID: source)
        #expect(doneAt(db, "s1") == first)
        let rows = (try? db.read { try $0.scalarInt("SELECT COUNT(*) FROM people") }) ?? 0
        #expect(rows == 3)
    }

    @Test func aChangedCastIsReplacedAndOthersAreLeftAlone() throws {
        let (db, index, source) = try setup()
        index.saveSeries(["s1": ["Mahesh Babu", "Nani"], "s2": ["Ileana"]], sourceID: source)
        let other = doneAt(db, "s2")
        Thread.sleep(forTimeInterval: 0.05)
        index.saveSeries(["s1": ["Mahesh Babu", "Shruti Haasan"], "s2": ["Ileana"]], sourceID: source)
        let names = (try? db.read { try $0.query("SELECT name FROM people WHERE item_id='s1' ORDER BY name", []) { $0.string(0) } }) ?? []
        #expect(names == ["Mahesh Babu", "Shruti Haasan"])
        #expect(doneAt(db, "s2") == other)
    }

    @Test func titlesWithNoUsableNamesAreStillRememberedOnlyWhenTheyHaveNames() throws {
        let (db, index, source) = try setup()
        index.saveSeries(["s1": [], "s2": ["Al"]], sourceID: source)       // no names at all, and a name too short to keep
        #expect(doneAt(db, "s1") == nil)
        #expect(doneAt(db, "s2") != nil)
    }
}
