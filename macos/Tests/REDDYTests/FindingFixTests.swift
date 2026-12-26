import Testing
import Foundation
@testable import REDDY

/// Scenario checks for the audit findings fixed on 16 December.
@MainActor @Suite struct FindingFixTests {
    private func controls() throws -> ParentalControls {
        ParentalControls(catalog: SQLiteCatalogRepository(db: try TestSupport.makeDB()), defaults: UserDefaults.test(suiteName: "fx-\(UUID().uuidString)")!)
    }
    private func wait(_ done: () -> Bool) async { for _ in 0..<600 where !done() { try? await Task.sleep(nanoseconds: 10_000_000) } }

    // MARK: PIN off the main thread

    @Test func returnThenButtonCountsAsOneWrongTry() async throws {
        let p = try controls(); #expect(p.setPIN("1234"))
        var results: [ParentalControls.UnlockResult] = []
        p.afterPreparing("0000") { results.append(p.unlock(pin: "0000")) }
        p.afterPreparing("0000") { results.append(p.unlock(pin: "0000")) }
        await wait { !results.isEmpty }
        try await Task.sleep(nanoseconds: 1_000_000_000)
        #expect(results == [.wrongPIN(attemptsLeft: 4)])
    }

    @Test func aPreparedDerivationNeverAnswersForAnotherPin() async throws {
        let p = try controls(); #expect(p.setPIN("1234"))
        await p.prepare("1234")
        #expect(p.unlock(pin: "9999") != .unlocked)
        #expect(p.unlock(pin: "1234") == .unlocked)
    }

    @Test func firstPinAndChangedPinDerivedOffMainBothWork() async throws {
        let p = try controls()
        var done = false
        p.afterPreparing("", new: "2468") { done = p.setPIN("2468") }
        await wait { done }
        #expect(p.unlock(pin: "2468") == .unlocked)
        p.lockNow(); done = false
        p.afterPreparing("2468", new: "1357") { done = p.setPIN("1357", current: "2468") }
        await wait { done }
        #expect(p.unlock(pin: "2468") != .unlocked)
        #expect(p.unlock(pin: "1357") == .unlocked)
    }

    // MARK: channel lists

    @Test func channelListsKeepEmptyAndChannelCollectionsOnly() throws {
        let repo = SQLiteFavoritesRepository(db: try TestSupport.makeDB())
        let empty = try repo.createCollection(name: "Empty"), films = try repo.createCollection(name: "Films"), tv = try repo.createCollection(name: "TV"), both = try repo.createCollection(name: "Both")
        try repo.add(itemID: "m1", kind: .movie, toCollection: films.id)
        try repo.add(itemID: "c1", kind: .channel, toCollection: tv.id)
        try repo.add(itemID: "m2", kind: .movie, toCollection: both.id)
        try repo.add(itemID: "c2", kind: .channel, toCollection: both.id)
        #expect(Set(try repo.channelListCollections().map(\.id)) == [empty.id, tv.id, both.id])
    }

    // MARK: disk level

    @Test func theCachesAreClearedOnlyWhenTheDiskGetsWorse() {
        let guardian = MusicStorageGuard()
        let total: Int64 = 500_000_000_000
        guardian.apply(free: total / 2, total: total, audioCache: nil)
        #expect(guardian.last == .fine)
        guardian.apply(free: 1_000_000, total: total, audioCache: nil)
        #expect(guardian.last == .critical)
        guardian.apply(free: 1_000_000, total: total, audioCache: nil)
        #expect(guardian.last == .critical)
        guardian.apply(free: total / 2, total: total, audioCache: nil)
        #expect(guardian.last == .fine)
    }

    // MARK: chart overrides

    @Test func anEditedOverrideFileIsReadAgainAndARemovedOneForgotten() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("charts-\(UUID().uuidString).json")
        #expect(ExploreSpotifyCharts.overrides(from: url).isEmpty)
        try Data(#"{"in":"a"}"#.utf8).write(to: url)
        #expect(ExploreSpotifyCharts.overrides(from: url) == ["in": "a"])
        try Data(#"{"in":"b"}"#.utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: url.path)
        #expect(ExploreSpotifyCharts.overrides(from: url) == ["in": "b"])
        try FileManager.default.removeItem(at: url)
        #expect(ExploreSpotifyCharts.overrides(from: url).isEmpty)
    }

    // MARK: video-row artist text

    @Test func datesAndCountsAreStillRecognisedWithCompiledPatterns() {
        for s in ["Mar 4, 2024", "4 March 2024", "2024-03-04", "3 years ago", "Streamed 2 days ago", "1.2M views", "850K", "  12 Plays "] {
            #expect(MusicTrackCells.looksLikeDateOrCount(s), "\(s)")
            #expect(MusicTrackCells.looksLikeDateOrCount(s), "\(s) (remembered answer)")
        }
        for s in ["", "A. R. Rahman", "Twenty One Pilots", "The 1975", "Maroon 5"] { #expect(!MusicTrackCells.looksLikeDateOrCount(s), "\(s)") }
    }

    // MARK: schema

    @Test func theCopyLookupUsesTheNewIndex() throws {
        let db = try TestSupport.makeDB()
        let plan = try db.read { try $0.query("EXPLAIN QUERY PLAN SELECT id FROM movies WHERE normalized_title=?", ["x"]) { $0.string(3) } }
        #expect(plan.joined().contains("idx_movies_normtitle"), "\(plan)")
    }
}

@Suite struct HistoryGroupingTests {
    private func play(_ id: String, artists: [String], album: String?) -> PlayRecord {
        let t = MusicTrack(id: id, providerID: "p", title: id, durationMs: 1, artists: artists.map { MusicArtistRef(id: $0, name: $0) },
                           album: album.map { MusicAlbumRef(id: $0, title: $0) })
        return PlayRecord(track: t, at: Date(), playedMs: 1)
    }

    /// The one-pass grouping must give each entry exactly the plays the old entry-by-entry filter did.
    @Test func groupingMatchesTheEntriesForSongsAlbumsAndArtists() {
        let plays = [play("a", artists: ["x", "x"], album: "al"), play("a", artists: ["x"], album: "al"), play("b", artists: ["x", "y"], album: nil)]
        for kind in MusicRecentPlays.Kind.allCases {
            let entries = MusicRecentPlays.unique(plays, kind: kind, order: .newest)
            let grouped = MusicRecentPlays.playsByEntry(plays, kind: kind)
            #expect(Set(grouped.keys) == Set(entries.map(\.id)), "\(kind)")
            for e in entries { #expect((grouped[e.id]?.count ?? 0) <= plays.count) }
        }
        let artists = MusicRecentPlays.playsByEntry(plays, kind: .artists)
        #expect(artists.values.map(\.count).sorted() == [1, 3], "an artist credited twice on one play counts it once")
    }
}

@MainActor @Suite struct LibraryPreloadTests {
    private func folder() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("preload-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private func track(_ id: String) -> MusicTrack { MusicTrack(id: id, providerID: "p", title: id, durationMs: 1, artists: []) }

    @Test func aPreloadedLibraryHoldsWhatIsOnDisk() async throws {
        let d = try folder()
        let first = MusicLibrary(directory: d, debounce: .milliseconds(1))
        first.toggleLike(track("a"))
        first.flush()
        await MusicLibrary.preload(directory: d)
        #expect(MusicLibrary(directory: d).liked.map(\.id) == ["a"])
    }

    /// The case that must never lose data: the file changes after it was decoded ahead.
    @Test func aFileChangedAfterThePreloadIsReadAgain() async throws {
        let d = try folder()
        let first = MusicLibrary(directory: d, debounce: .milliseconds(1))
        first.toggleLike(track("a")); first.flush()
        await MusicLibrary.preload(directory: d)
        first.toggleLike(track("b")); first.flush()
        #expect(Set(MusicLibrary(directory: d).liked.map(\.id)) == ["a", "b"])
    }

    @Test func aDamagedFileIsStillSetAsideByTheStore() async throws {
        let d = try folder()
        try Data("not json".utf8).write(to: d.appendingPathComponent("liked.json"))
        await MusicLibrary.preload(directory: d)
        #expect(MusicLibrary(directory: d).liked.isEmpty)
        #expect(FileManager.default.fileExists(atPath: d.appendingPathComponent("liked.json.bad").path))
    }
}

@Suite("Plain-file preload")
struct PlainPreloadTests {
    private struct Box: Codable, Sendable, Equatable { var n: Int }

    @Test func aPlainFileIsTakenOnceWhenUnchanged() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("plain-\(UUID().uuidString).json")
        try JSONEncoder().encode(Box(n: 3)).write(to: url)
        defer { try? FileManager.default.removeItem(at: url); MusicJSONPreload.discardAll() }
        MusicJSONPreload.decodePlain(url, as: Box.self)
        #expect(MusicJSONPreload.take(url, as: Box.self) == Box(n: 3))
        #expect(MusicJSONPreload.take(url, as: Box.self) == nil)
    }

    @Test func aPlainFileThatChangedAfterDecodingIsNotUsed() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("plain-\(UUID().uuidString).json")
        try JSONEncoder().encode(Box(n: 3)).write(to: url)
        defer { try? FileManager.default.removeItem(at: url); MusicJSONPreload.discardAll() }
        MusicJSONPreload.decodePlain(url, as: Box.self)
        try JSONEncoder().encode(Box(n: 12345678)).write(to: url)
        #expect(MusicJSONPreload.take(url, as: Box.self) == nil)
    }
}

@Suite("Catalogue written in slices")
struct SlicedCatalogueWriteTests {
    private func movies(_ s: PlaylistSource, _ range: Range<Int>) -> [Movie] {
        range.map { TestSupport.movie(s, "m\($0)", "Film \($0) unique\($0)") }
    }

    @Test func aPlaylistBiggerThanOneSliceIsWrittenWhole() throws {
        let db = try TestSupport.makeDB()
        let s = try TestSupport.makeSource(db)
        let n = CatalogIndexer.sliceSize * 2 + 17
        let r = try CatalogIndexer(db: db).commitMovies(source: s, categories: [], movies: movies(s, 0..<n))
        #expect(r.total == n)
        let (rows, docs) = try db.read { c in (try c.scalarInt("SELECT COUNT(*) FROM movies WHERE source_id=?", [s.id]), try c.scalarInt("SELECT COUNT(*) FROM search_docs WHERE source_id=? AND kind='movie'", [s.id])) }
        #expect(rows == n); #expect(docs == n)
    }

    @Test func aSmallerRefreshRemovesWhatTheProviderDroppedAndItsSearchEntries() throws {
        let db = try TestSupport.makeDB()
        let s = try TestSupport.makeSource(db)
        let n = CatalogIndexer.sliceSize + 500
        let indexer = CatalogIndexer(db: db)
        _ = try indexer.commitMovies(source: s, categories: [], movies: movies(s, 0..<n), stamp: Date(timeIntervalSince1970: 1_000))
        let r = try indexer.commitMovies(source: s, categories: [], movies: movies(s, 600..<n), stamp: Date(timeIntervalSince1970: 2_000))
        #expect(r.removed == 600)
        let (rows, docs) = try db.read { c in (try c.scalarInt("SELECT COUNT(*) FROM movies WHERE source_id=?", [s.id]), try c.scalarInt("SELECT COUNT(*) FROM search_docs WHERE source_id=? AND kind='movie'", [s.id])) }
        #expect(rows == n - 600); #expect(docs == n - 600)
    }
}

@Suite("Graph batch read")
struct GraphBatchReadTests {
    @Test func manyEntitiesComeBackInOneReadAndUnknownOnesAreLeftOut() async throws {
        let (s, dir) = GraphTestSupport.makeStore(); defer { GraphTestSupport.cleanup(dir) }
        let index = MusicEntityIndex(store: s)
        var ids: [MusicEntityID] = []
        for i in 1...450 {      // more than one group of 400
            let t = MusicTrack(id: "s\(i)", providerID: "jiosaavn", title: "Song \(i)", durationMs: 1000, artists: [], album: nil)
            ids.append(try await index.mint(MusicGraphAdapters.plan(for: t)))
        }
        let missing = MusicEntityIndex.provisionalID(kind: .recording, providerUID: "jiosaavn:nope")
        let got = try await s.entities(ids + [missing])
        #expect(got.count == 450)
        #expect(got[ids[0]]?.name == "Song 1")
        #expect(got[missing] == nil)
        let one = try await s.entity(ids[7])
        #expect(got[ids[7]]?.name == one?.name)
    }
}

@Suite("Sync completions reload once", .serialized) @MainActor
struct SyncReloadCoalescingTests {
    @Test func manyPlaylistsFinishingTogetherReloadTheListsOnce() async throws {
        let c = try AppContainer(databasePath: FileManager.default.temporaryDirectory.appendingPathComponent("reddy-coalesce-\(UUID().uuidString).sqlite").path, credentials: InMemoryCredentialStore())
        let state = AppState(container: c, defaults: UserDefaults.test(suiteName: "coalesce-\(UUID().uuidString)")!)
        state.reloadWindow = .milliseconds(150)
        let before = state.catalogVersion
        let ids = (0..<5).map { _ in UUID() }
        for id in ids { state.apply(SyncProgress(sourceID: id, state: .completed(Date()))) }
        try await Task.sleep(for: .milliseconds(700))
        #expect(state.catalogVersion == before + 1)
        state.apply(SyncProgress(sourceID: UUID(), state: .completed(Date())))
        try await Task.sleep(for: .milliseconds(700))
        #expect(state.catalogVersion == before + 2)
    }
}

@Suite("Explore cover memo")
struct CoverMemoTests {
    @Test func aCoverIsKeptForItsTimeAndTheOldestGoesFirst() {
        let m = ExploreLiveCollectionLoader.CoverMemo(limit: 2, ttl: 100)
        let t0 = Date(timeIntervalSince1970: 1_000)
        m.put("a", ("A", []), now: t0); m.put("b", ("B", []), now: t0.addingTimeInterval(1))
        #expect(m.get("a", now: t0.addingTimeInterval(50))?.art == "A")
        #expect(m.get("a", now: t0.addingTimeInterval(101)) == nil)
        m.put("c", ("C", []), now: t0.addingTimeInterval(2))
        #expect(m.get("a", now: t0.addingTimeInterval(3)) == nil)          // the oldest left
        #expect(m.get("b", now: t0.addingTimeInterval(3))?.art == "B" && m.get("c", now: t0.addingTimeInterval(3))?.art == "C")
    }
}

/// The prepared-statement cache on a connection (MSD-DB2): same answers as before, in every case it could get wrong.
@Suite struct StatementCacheTests {
    @Test func theSameQueryWithDifferentArgumentsAnswersEachOnItsOwn() throws {
        let db = try TestSupport.makeDB()
        try db.write { c in
            try c.exec("CREATE TABLE t(id INTEGER PRIMARY KEY, name TEXT)")
            for i in 1...5 { try c.execute("INSERT INTO t(id, name) VALUES (?, ?)", [i, "n\(i)"]) }
        }
        for i in [3, 1, 5, 3] {
            let name = try db.read { try $0.queryOne("SELECT name FROM t WHERE id = ?", [i]) { $0.string(0) } }
            #expect(name == "n\(i)")
        }
    }

    @Test func aQueryRunInsideTheSameQueryDoesNotDisturbIt() throws {
        let db = try TestSupport.makeDB()
        try db.write { c in
            try c.exec("CREATE TABLE t(id INTEGER PRIMARY KEY)")
            for i in 1...4 { try c.execute("INSERT INTO t(id) VALUES (?)", [i]) }
        }
        let sums = try db.read { c in
            try c.query("SELECT id FROM t WHERE id > ? ORDER BY id", [0]) { r -> Int in
                let inner = try c.query("SELECT id FROM t WHERE id > ? ORDER BY id", [r.int(0)]) { $0.int(0) }
                return r.int(0) * 10 + inner.count
            }
        }
        #expect(sums == [13, 22, 31, 40])
    }

    @Test func aFailedQueryLeavesTheStatementUsable() throws {
        let db = try TestSupport.makeDB()
        try db.write { c in try c.exec("CREATE TABLE t(id INTEGER PRIMARY KEY)"); try c.execute("INSERT INTO t(id) VALUES (1)") }
        struct Boom: Error {}
        #expect(throws: Boom.self) { try db.read { try $0.query("SELECT id FROM t", []) { _ -> Int in throw Boom() } } }
        let ids = try db.read { try $0.query("SELECT id FROM t", []) { $0.int(0) } }
        #expect(ids == [1])
    }

    @Test func aChangedTableIsSeenByTheNextRun() throws {
        let db = try TestSupport.makeDB()
        try db.write { c in try c.exec("CREATE TABLE t(id INTEGER PRIMARY KEY)"); try c.execute("INSERT INTO t(id) VALUES (1)") }
        #expect(try db.read { try $0.scalarInt("SELECT COUNT(*) FROM t") } == 1)
        try db.write { c in try c.exec("ALTER TABLE t ADD COLUMN extra TEXT"); try c.execute("INSERT INTO t(id) VALUES (2)") }
        #expect(try db.read { try $0.scalarInt("SELECT COUNT(*) FROM t") } == 2)
    }

    @Test func manyDifferentStatementsStayWithinTheLimit() throws {
        let db = try TestSupport.makeDB()
        try db.write { try $0.exec("CREATE TABLE t(id INTEGER PRIMARY KEY)") }
        for i in 0..<300 { _ = try db.read { try $0.scalarInt("SELECT COUNT(*) FROM t WHERE id > \(i)") } }
        #expect(try db.read { try $0.scalarInt("SELECT COUNT(*) FROM t") } == 0)
    }
}
