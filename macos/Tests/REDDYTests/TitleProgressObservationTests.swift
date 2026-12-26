import Testing
import Foundation
import os
@testable import REDDY

/// Batch 1: a resume point saved for one title reaches the views of that title and no others, and the poster bars follow it (MAF-MF2: they had stopped
/// updating after playback). Live TV rows follow per-row flags. Isolated temporary database and preferences.
@MainActor @Suite("Per-title progress and marks", .serialized)
struct TitleProgressObservationTests {
    private func world() throws -> (AppContainer, AppState) {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("b1-progress-\(UUID().uuidString).sqlite").path
        let c = try AppContainer(databasePath: path, credentials: InMemoryCredentialStore())
        let s = AppState(container: c, defaults: UserDefaults.test(suiteName: "b1-\(UUID().uuidString)")!)
        return (c, s)
    }

    private func save(_ c: AppContainer, _ id: String, seconds: Double) throws {
        try c.historyRepo.saveProgress(WatchProgress(itemID: id, kind: .movie, seriesID: nil, positionSeconds: seconds, durationSeconds: 6000, updatedAt: Date(), completed: false))
    }

    @Test func aSavedResumePointRedrawsOnlyThatTitle() async throws {
        let (c, s) = try world()
        try save(c, "m1", seconds: 600); try save(c, "m2", seconds: 1200)
        s.reloadWatched(); await s.settleWatched()
        #expect(s.partialProgress("m1") == 0.1)
        #expect(s.partialProgress("m2") == 0.2)

        let m1 = OSAllocatedUnfairLock(initialState: false), m2 = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking { _ = s.partialProgress("m1") } onChange: { m1.withLock { $0 = true } }
        withObservationTracking { _ = s.partialProgress("m2") } onChange: { m2.withLock { $0 = true } }

        try save(c, "m1", seconds: 1800)          // playback moves one title on
        s.reloadWatched(); await s.settleWatched()
        #expect(s.partialProgress("m1") == 0.3, "the bar follows the new resume point (it used to stay stale)")
        #expect(m1.withLock { $0 }, "the views of the title that changed are told")
        #expect(!m2.withLock { $0 }, "no other title's views are told")
    }

    @Test func anUnchangedReloadTellsNobody() async throws {
        let (c, s) = try world()
        try save(c, "m1", seconds: 600)
        s.reloadWatched(); await s.settleWatched()
        let fired = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking { _ = s.partialProgress("m1") } onChange: { fired.withLock { $0 = true } }
        s.reloadWatched(); await s.settleWatched()
        #expect(!fired.withLock { $0 }, "the same values publish nothing")
    }

    /// Waits (bounded) for a change that is published on the next turn of the main loop.
    private func settle(_ flag: OSAllocatedUnfairLock<Bool>) async { for _ in 0..<200 where !flag.withLock({ $0 }) { await Task.yield() } }

    /// Browsing a large library creates one resume cell per poster shown, with no resume point changing. The limit must hold then too (it was checked only when
    /// progress changed), a view still holding a dropped cell must be told so it reads a current one, and the values must stay right.
    @Test func browsingKeepsResumeCellsBoundedAndHeldViewsCurrent() async throws {
        let (c, s) = try world()
        try save(c, "m1", seconds: 600)
        s.reloadWatched(); await s.settleWatched()
        let held = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking { _ = s.partialProgress("m1") } onChange: { held.withLock { $0 = true } }          // a poster on screen
        for i in 0..<(AppState.partialCellLimit + 50) { _ = s.partialProgress("t\(i)") }          // scrolling past thousands of posters
        #expect(s.partialCellCount <= AppState.partialCellLimit, "cells stay within the limit while browsing (\(s.partialCellCount))")
        await settle(held)
        #expect(held.withLock { $0 }, "the poster still showing a dropped cell is told, so it reads a current one")
        #expect(s.partialProgress("m1") == 0.1, "and reads the right value")
        let moved = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking { _ = s.partialProgress("m1") } onChange: { moved.withLock { $0 = true } }
        try save(c, "m1", seconds: 1200)
        s.reloadWatched(); await s.settleWatched()
        #expect(moved.withLock { $0 } && s.partialProgress("m1") == 0.2, "the new cell follows the next resume point")
    }

    /// The marks store (heart, tick, Watch Later, NEW, queue) holds at most `capacity` titles; past it a tile still showing a let-go object is told and gets
    /// current values, and the values follow the app-wide sets.
    @Test func marksStoreStaysWithinCapacityAndKeepsValuesRight() async throws {
        let (c, s) = try world()
        try c.favoritesRepo.setFavorite("fav", kind: .movie, on: true)
        await s.reloadAsync()
        let store = TitleMarksStore()
        let first = store.marks(for: "fav", state: s, queue: nil)
        #expect(first.values.isFavorite)
        let told = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking { _ = first.values } onChange: { told.withLock { $0 = true } }          // a tile showing it
        for i in 0..<(TitleMarksStore.capacity + 10) { _ = store.marks(for: "t\(i)", state: s, queue: nil) }
        #expect(store.count <= TitleMarksStore.capacity, "held marks stay within the capacity (\(store.count))")
        #expect(told.withLock { $0 }, "the tile holding a let-go object is told")
        let again = store.marks(for: "fav", state: s, queue: nil)
        #expect(again !== first && again.values.isFavorite, "asked again, it gets a current object with the right values")
        #expect(!store.marks(for: "t1", state: s, queue: nil).values.isFavorite)
    }

    @Test func liveRowFlagsWriteOnlyTheRowsThatChange() {
        let flags = LiveRowFlags()
        let a = flags.flag("a"), b = flags.flag("b"), c = flags.flag("c")
        flags.setPlaying("a")
        #expect(a.playing && !b.playing && !c.playing)
        let watched = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking { _ = c.playing; _ = c.selected } onChange: { watched.withLock { $0 = true } }
        flags.setPlaying("b"); flags.setSelected("b")
        #expect(!a.playing && b.playing && b.selected)
        #expect(!watched.withLock { $0 }, "a row that is neither the old nor the new channel is not touched")
        #expect(flags.flag("d").playing == false && LiveRowFlags().flag("x").selected == false)
        flags.setPlaying("e")
        #expect(flags.flag("e").playing, "a row created after the change starts with the current value")
    }
}
