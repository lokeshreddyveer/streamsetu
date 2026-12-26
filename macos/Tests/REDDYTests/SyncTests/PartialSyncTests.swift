import Testing
import Foundation
@testable import REDDY

/// A real provider that fails or stalls on chosen lists, to see how a sync copes with a partly working source.
private struct FlakyProvider: SourceProvider {
    let inner: SourceProvider
    var failMovies = false
    var failChannels = false
    var stallChannels = false
    var oneChannelThenStall = false
    var source: PlaylistSource { inner.source }
    func validate() async throws -> SourceCapabilities { try await inner.validate() }
    func categories(_ kind: ContentKind) async throws -> [CatalogCategory] { try await inner.categories(kind) }
    func categoryFetch(_ kind: ContentKind) async throws -> CategoryFetch { try await inner.categoryFetch(kind) }
    func channels() -> AsyncThrowingStream<[Channel], Error> {
        if failChannels { return .init { $0.finish(throwing: SourceError.invalidResponse("channels down")) } }
        if stallChannels { return .producing { _ in try await Task.sleep(nanoseconds: 60_000_000_000) } }
        if oneChannelThenStall {
            let inner = inner
            return .producing { out in
                for try await batch in inner.channels() { if let first = batch.first { out.yield([first]) }; break }
                try await Task.sleep(nanoseconds: 60_000_000_000)
            }
        }
        return inner.channels()
    }
    func movies() -> AsyncThrowingStream<[Movie], Error> {
        failMovies ? .init { $0.finish(throwing: SourceError.invalidResponse("disk full")) } : inner.movies()
    }
    func series() -> AsyncThrowingStream<[Series], Error> { inner.series() }
    func epgLocation() -> URL? { inner.epgLocation() }
    func streamURL(kind: ContentKind, ref: String) throws -> URL { try inner.streamURL(kind: kind, ref: ref) }
}

@Suite("Partial sync") @MainActor struct PartialSyncTests {
    func container() throws -> AppContainer {
        try AppContainer(databasePath: FileManager.default.temporaryDirectory.appendingPathComponent("reddy-partial-\(UUID().uuidString).sqlite").path,
                         credentials: InMemoryCredentialStore())
    }
    func source(_ c: AppContainer) throws -> PlaylistSource {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("list-\(UUID().uuidString).m3u")
        try ("#EXTM3U\n" + SyncTests.sample).write(to: u, atomically: true, encoding: .utf8)
        return try c.sources.addM3UFile(name: "Local", fileURL: u)
    }
    fileprivate func flaky(_ c: AppContainer, _ id: UUID, _ edit: (inout FlakyProvider) -> Void) throws {
        c.sources.invalidateProvider(id)
        var p = FlakyProvider(inner: try c.sources.makeProvider(for: try #require(try c.catalog.source(id: id))))
        edit(&p)
        c.sources.useProvider(p)
    }

    @Test func aFailedListLeavesThePartialStatusAndKeepsWhatLoaded() async throws {
        let c = try container(); let src = try source(c)
        try flaky(c, src.id) { $0.failMovies = true }
        await c.sync.start(sourceID: src.id)?.value
        let s = try #require(try c.catalog.source(id: src.id))
        #expect(s.syncStatus == "partial")
        #expect(s.lastSync != nil)
        #expect(try c.catalog.counts(sourceID: src.id).channels == 2, "what loaded is kept")
        #expect(try c.catalog.partialRuns()[src.id] == 1)
        #expect(try c.catalog.syncStates(sourceID: src.id).contains { $0.scope == "movies" && $0.error != nil })
    }

    @Test func aPartialSourceIsRetriedAfterTheBackoffNotBefore() async throws {
        let c = try container(); let src = try source(c)
        try flaky(c, src.id) { $0.failMovies = true }
        await c.sync.start(sourceID: src.id)?.value
        let s = try #require(try c.catalog.source(id: src.id)); let runs = try c.catalog.partialRuns()
        let last = try #require(s.lastSync)
        #expect(SyncScheduler.dueSources([s], now: last.addingTimeInterval(5 * 60), interval: 12 * 3600, partialRuns: runs).isEmpty)
        #expect(SyncScheduler.dueSources([s], now: last.addingTimeInterval(16 * 60), interval: 12 * 3600, partialRuns: runs).count == 1)
    }

    @Test func repeatedPartialResultsBackOffAndAreCappedByTheNormalWindow() async throws {
        let c = try container(); let src = try source(c)
        for _ in 0..<3 { try flaky(c, src.id) { $0.failMovies = true }; await c.sync.start(sourceID: src.id)?.value }
        #expect(try c.catalog.partialRuns()[src.id] == 3)
        #expect(SyncScheduler.partialWait(after: 1) == 15 * 60 && SyncScheduler.partialWait(after: 2) == 30 * 60 && SyncScheduler.partialWait(after: 3) == 60 * 60)
        let s = try #require(try c.catalog.source(id: src.id)); let last = try #require(s.lastSync); let runs = try c.catalog.partialRuns()
        #expect(SyncScheduler.dueSources([s], now: last.addingTimeInterval(45 * 60), interval: 12 * 3600, partialRuns: runs).isEmpty)
        #expect(SyncScheduler.dueSources([s], now: last.addingTimeInterval(61 * 60), interval: 12 * 3600, partialRuns: runs).count == 1)
        #expect(SyncScheduler.dueSources([s], now: last.addingTimeInterval(61 * 60), interval: 30 * 60, partialRuns: runs).count == 1, "never longer than the window")
        #expect(SyncScheduler.partialWait(after: 40) == SyncScheduler.partialWait(after: 10), "the doubling stops")
    }

    @Test func aGoodRunAfterPartialOnesCompletesTheCatalogAndClearsTheCount() async throws {
        let c = try container(); let src = try source(c)
        try flaky(c, src.id) { $0.failMovies = true }
        await c.sync.start(sourceID: src.id)?.value
        #expect(try c.catalog.counts(sourceID: src.id).movies == 0)
        c.sources.invalidateProvider(src.id)
        await c.sync.start(sourceID: src.id)?.value
        #expect(try c.catalog.source(id: src.id)?.syncStatus == "completed")
        #expect(try c.catalog.counts(sourceID: src.id).movies == 1 && c.catalog.counts(sourceID: src.id).channels == 2)
        #expect(try c.catalog.partialRuns()[src.id] == nil)
    }

    @Test func aTotalFailureIsNotMarkedFreshAndKeepsTheOldCatalog() async throws {
        let c = try container(); let src = try source(c)
        await c.sync.start(sourceID: src.id)?.value
        let before = try #require(try c.catalog.source(id: src.id)?.lastSync)
        try flaky(c, src.id) { $0.failChannels = true; $0.failMovies = true }
        await c.sync.start(sourceID: src.id)?.value
        let s = try #require(try c.catalog.source(id: src.id))
        #expect(s.syncStatus == "failed")
        #expect(s.lastSync == before, "a failed refresh does not move the freshness stamp")
        #expect(try c.catalog.counts(sourceID: src.id).channels == 2)
        #expect(try c.catalog.partialRuns()[src.id] == nil)
    }

    @Test func aCancelledSyncIsNotMarkedFresh() async throws {
        let c = try container(); let src = try source(c)
        await c.sync.start(sourceID: src.id)?.value
        let before = try #require(try c.catalog.source(id: src.id)?.lastSync)
        try flaky(c, src.id) { $0.stallChannels = true }
        let task = await c.sync.start(sourceID: src.id)
        try await Task.sleep(nanoseconds: 300_000_000)
        await c.sync.cancel(sourceID: src.id)
        await task?.value
        let s = try #require(try c.catalog.source(id: src.id))
        #expect(s.syncStatus == "idle")
        #expect(s.lastSync == before)
    }

    @Test func cancellingMidDownloadNeverCommitsTheHalfReadList() async throws {
        let c = try container(); let src = try source(c)
        await c.sync.start(sourceID: src.id)?.value
        #expect(try c.catalog.counts(sourceID: src.id).channels == 2)
        try flaky(c, src.id) { $0.oneChannelThenStall = true }
        let task = await c.sync.start(sourceID: src.id)
        try await Task.sleep(nanoseconds: 400_000_000)
        await c.sync.cancel(sourceID: src.id)
        await task?.value
        #expect(try c.catalog.counts(sourceID: src.id).channels == 2, "the one channel read before the cancel must not replace the catalog")
        #expect(try c.catalog.source(id: src.id)?.syncStatus == "idle")
    }

    @Test func removingASourceForgetsItsPartialCount() async throws {
        let c = try container(); let src = try source(c)
        try flaky(c, src.id) { $0.failMovies = true }
        await c.sync.start(sourceID: src.id)?.value
        #expect(try c.catalog.partialRuns()[src.id] == 1)
        try c.sources.remove(src.id)
        #expect(try c.catalog.partialRuns()[src.id] == nil)
    }
}
