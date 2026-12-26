import Testing
import SwiftUI
import AppKit
import Foundation
@testable import REDDY

/// Batch 2: scrolling must not run a whole page (or a whole Home row) again. The real screens are hosted off screen and scrolled with real scroll-wheel events.
@Suite("Scroll invalidation", .serialized)
@MainActor struct ScrollInvalidationTests {

    // MARK: helpers

    @Test func indexedElementsMatchEnumeratedForArraysAndSlices() {
        let a = Array(10..<30)
        #expect(a.indexedElements.map { [$0.offset, $0.element] } == Array(a.enumerated()).map { [$0.offset, $0.element] })
        let slice = a[5..<12]          // a slice keeps its parent's indices; the offsets still start at 0
        #expect(slice.indexedElements.map(\.offset) == Array(0..<7))
        #expect(slice.indexedElements.map(\.element) == Array(slice))
        #expect([Int]().indexedElements.isEmpty)
        #expect(a.indexedElements.count == a.count && a.indexedElements[a.index(a.startIndex, offsetBy: 3)].offset == 3)
    }

    @Test func scrollAnchorTellsOnlyScrolledPlaces() {
        let anchor = ScrollAnchor<String>()
        var told: [String] = []
        anchor.track { told.append($0) }
        anchor.binding.wrappedValue = "row-3"          // the scroll view reports a row crossing
        anchor.binding.wrappedValue = nil              // "not known": never remembered
        anchor.place("row-9")                          // the screen puts the view back: not a scroll, not told
        #expect(told == ["row-3"])
        #expect(anchor.binding.wrappedValue == "row-9" && anchor.id == "row-9")
    }

    // MARK: screens

    static func world(_ n: Int) throws -> ScrollBench.World { try ScrollBench.makeWorld(n) }

    static func wheel(_ sv: NSScrollView, _ host: NSView, horizontal: Bool, delta: CGFloat, count: Int) {
        var run = ScrollBench.Run()
        ScrollBench.drive(host, sv, horizontal: horizontal, delta: delta, count: count, into: &run)
    }

    @Test func scrollingTheGridDoesNotRunThePageAgain() async throws {
        _ = NSApplication.shared
        UserDefaults.app.set(true, forKey: "settings.reducemotion"); defer { UserDefaults.app.removeObject(forKey: "settings.reducemotion") }
        let w = try Self.world(600)
        FolderViewMode.save(.grid, .movie, profile: w.c.profiles.activeID)
        let (host, win, router) = await ScrollBench.host(w, tab: .movies)
        defer { win.orderOut(nil) }
        let sv = try #require(ScrollBench.vertical(host))
        Perf.resetCounters(); Perf.collecting = true
        Self.wheel(sv, host, horizontal: false, delta: 60, count: 30)          // within the first page: no page is loaded on the way
        Self.wheel(sv, host, horizontal: false, delta: -60, count: 10)
        Perf.collecting = false
        let moved = sv.contentView.bounds.origin.y
        #expect(moved > 600, "the grid scrolled (\(moved) pt)")
        #expect((Perf.counts()["LibraryScreenBody"] ?? 0) == 0, "the page ran again while scrolling: \(Perf.counts()["LibraryScreenBody"] ?? 0) times")
        #expect((Perf.counts()["GridTileBody"] ?? 0) > 0, "cards scrolled into view were built")
        // Leaving and coming back lands on the same place (the title that was at the top is at the top again).
        await ScrollBench.settle(0.5)
        let before = sv.contentView.bounds.origin.y
        router.navigate(.home, nil); host.layoutSubtreeIfNeeded(); await ScrollBench.settle(1.0)
        router.navigate(.movies, nil); host.layoutSubtreeIfNeeded(); await ScrollBench.settle(1.5)
        let after = try #require(ScrollBench.vertical(host)).contentView.bounds.origin.y
        #expect(abs(after - before) < 320, "restored within one row: before \(before), after \(after)")
    }

    @Test func scrollingTheFolderRowsDoesNotRunThePageAgainAndComesBack() async throws {
        _ = NSApplication.shared
        UserDefaults.app.set(true, forKey: "settings.reducemotion"); defer { UserDefaults.app.removeObject(forKey: "settings.reducemotion") }
        let w = try Self.world(3_000)
        FolderViewMode.save(.folders, .movie, profile: w.c.profiles.activeID)
        let (host, win, router) = await ScrollBench.host(w, tab: .movies)
        defer { win.orderOut(nil) }
        let sv = try #require(ScrollBench.vertical(host))
        Perf.resetCounters(); Perf.collecting = true
        Self.wheel(sv, host, horizontal: false, delta: 60, count: 25)
        Perf.collecting = false
        #expect(sv.contentView.bounds.origin.y > 600)
        #expect((Perf.counts()["LibraryScreenBody"] ?? 0) == 0, "the page ran again while scrolling the folder rows: \(Perf.counts()["LibraryScreenBody"] ?? 0)")
        #expect((Perf.counts()["FolderRowsSectionBody"] ?? 0) <= 1, "the folder list ran again per row crossing: \(Perf.counts()["FolderRowsSectionBody"] ?? 0)")
        await ScrollBench.settle(0.5)
        let before = sv.contentView.bounds.origin.y
        router.navigate(.home, nil); host.layoutSubtreeIfNeeded(); await ScrollBench.settle(1.0)
        router.navigate(.movies, nil); host.layoutSubtreeIfNeeded(); await ScrollBench.settle(1.5)
        let after = try #require(ScrollBench.vertical(host)).contentView.bounds.origin.y
        #expect(abs(after - before) < 320, "the folder row at the top is at the top again: before \(before), after \(after)")
    }

    @Test func scrollingAHomeRowSidewaysDoesNotRunTheRowAgain() async throws {
        _ = NSApplication.shared
        UserDefaults.app.set(true, forKey: "settings.reducemotion"); defer { UserDefaults.app.removeObject(forKey: "settings.reducemotion") }
        let w = try Self.world(1_000)
        let (host, win, _) = await ScrollBench.host(w, tab: .home)
        defer { win.orderOut(nil) }
        await ScrollBench.settle(1.0)
        let rail = try #require(ScrollBench.horizontal(host))
        Perf.resetCounters(); Perf.collecting = true
        Self.wheel(rail, host, horizontal: true, delta: 40, count: 40)
        Self.wheel(rail, host, horizontal: true, delta: -40, count: 10)
        Perf.collecting = false
        #expect(rail.contentView.bounds.origin.x > 400, "the row scrolled")
        #expect((Perf.counts()["RailBody"] ?? 0) == 0, "the row ran again as its leading card changed: \(Perf.counts()["RailBody"] ?? 0) times")
        #expect((Perf.counts()["DiscoverBody"] ?? 0) == 0)
    }
}
