import Testing
import SwiftUI
import AppKit
import Foundation
@testable import REDDY

/// Opt-in scroll measurement (Batch 2): `PERF_BENCH=1 swift test --filter ScrollBench`. Skipped unless PERF_BENCH=1.
/// Synthetic movie libraries of PERF_SCROLL_SIZES titles (default 1000,10000,50000), each in its own throwaway database; the real screens
/// (`ContentRouter`) are hosted in an off-screen window and their AppKit scroll views are moved step by step, as a fling would move them.
/// Each step is one main-thread pass (move, layout, draw) and is timed; screen and tile body evaluations, main-thread allocations and memory are counted.
/// Limits: no display link or GPU work is measured (an off-screen window, so "frame time" here is the main-thread time of a step, not a presented frame);
/// steps are fixed 60 pt (vertical) and 40 pt (horizontal) moves.
@Suite("Scroll bench (opt-in)", .serialized, .tags(.perfBench), .enabled(if: ProcessInfo.processInfo.environment["PERF_BENCH"] == "1"))
@MainActor struct ScrollBench {
    static let sizes: [Int] = (ProcessInfo.processInfo.environment["PERF_SCROLL_SIZES"] ?? "1000,10000,50000").split(separator: ",").compactMap { Int($0) }

    // MARK: main-thread allocation counter (libmalloc's logging hook; counts allocations made on the main thread only)
    typealias MallocLogger = @convention(c) (UInt32, UInt, UInt, UInt, UInt, UInt32) -> Void
    nonisolated(unsafe) static var mainAllocs = 0
    static func countAllocations(_ on: Bool) {
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "malloc_logger") else { return }
        let p = sym.assumingMemoryBound(to: Optional<MallocLogger>.self)
        p.pointee = on ? { t, _, _, _, _, _ in if t & 2 != 0, pthread_main_np() == 1 { ScrollBench.mainAllocs &+= 1 } } : nil
    }
    static func footprintMB() -> Double {
        var info = task_vm_info_data_t(); var n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
        return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    struct World { let c: AppContainer; let state: AppState; let artwork: ArtworkService }
    static func makeWorld(_ n: Int) throws -> World {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("scroll-bench-\(n)-\(UUID().uuidString).sqlite").path
        let c = try AppContainer(databasePath: path, credentials: InMemoryCredentialStore())
        let src = PlaylistSource(name: "Synthetic", type: .xtream, baseURL: "http://provider.example:8080", lastSync: Date().addingTimeInterval(-3600), syncStatus: "completed", capabilities: SourceCapabilities(live: false, movies: true, series: true, epg: false))
        try c.catalog.save(source: src); try c.catalog.saveCapabilities(src.capabilities, sourceID: src.id)
        let folders = max(12, min(80, n / 250))
        let mcats = (0..<folders).map { FixtureLibrary.category(src, .movie, "MOVIES \($0)", $0) }
        let genres = ["Drama", "Action", "Comedy", "Thriller", "Sci-Fi", "Documentary", "Family"]
        let movies: [Movie] = (0..<n).map { i in
            var m = TestSupport.movie(src, "m\(i)", PerfBaselineBench.title(i), year: 1975 + i % 50)
            m.categoryID = mcats[i % folders].id; m.categoryName = mcats[i % folders].name; m.genre = genres[i % 7]; m.rating = String(format: "%.1f", 3.0 + Double(i % 70) / 10)
            m.durationSeconds = 4800 + Double(i % 90) * 60; m.overview = "A synthetic summary."; m.posterURL = nil
            m.addedAt = Date().addingTimeInterval(-Double(n - i) * 300); return m }
        _ = try c.indexer.commitMovies(source: src, categories: mcats, movies: movies)
        let scats = (0..<12).map { FixtureLibrary.category(src, .series, "SERIES \($0)", $0) }
        let shows: [Series] = (0..<min(2_000, n / 5)).map { i in
            var s = TestSupport.series(src, "s\(i)", PerfBaselineBench.title(i + 3)); s.categoryID = scats[i % 12].id; s.categoryName = scats[i % 12].name
            s.genre = genres[i % 7]; s.releaseYear = 1985 + i % 40; s.rating = String(format: "%.1f", 4.0 + Double(i % 55) / 10); return s }
        _ = try c.indexer.commitSeries(source: src, categories: scats, series: shows)
        let art = ArtworkService(cache: ImageCache(root: FileManager.default.temporaryDirectory.appendingPathComponent("scroll-bench-art-\(UUID().uuidString)"), http: HTTPClient()))
        let state = AppState(container: c, defaults: UserDefaults.test(suiteName: "scroll-\(UUID().uuidString)")!)
        state.reload(); state.loaded = true
        return World(c: c, state: state, artwork: art)
    }

    nonisolated static func runLoop(_ t: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(t)) }
    static func settle(_ s: Double) async { let end = CFAbsoluteTimeGetCurrent() + s; while CFAbsoluteTimeGetCurrent() < end { try? await Task.sleep(nanoseconds: 5_000_000); runLoop(0.001) } }

    static func scrollViews(_ v: NSView) -> [NSScrollView] { ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap(scrollViews) }
    static func vertical(_ host: NSView) -> NSScrollView? {
        scrollViews(host).filter { ($0.documentView?.frame.height ?? 0) > $0.contentView.bounds.height + 1 && ($0.documentView?.frame.width ?? 0) <= $0.contentView.bounds.width + 1 }
            .max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }
    }
    static func horizontal(_ host: NSView) -> NSScrollView? {
        scrollViews(host).filter { ($0.documentView?.frame.width ?? 0) > $0.contentView.bounds.width + 1 && $0.window != nil }
            .min { $0.convert($0.bounds, to: nil).maxY > $1.convert($1.bounds, to: nil).maxY }          // the topmost row on screen (AppKit y grows upward)
    }

    struct Run { var steps: [Double] = []; var bodies: [String: Int] = [:]; var allocs = 0; var memBefore = 0.0; var memAfter = 0.0 }

    /// Moves `sv` by `delta` per step for `count` steps (negative = back), one timed main-thread pass per step, then lets queued work run briefly.
    static func drive(_ host: NSView, _ sv: NSScrollView, horizontal: Bool, delta: CGFloat, count: Int, into r: inout Run) {
        for _ in 0..<count {
            // A real scroll-wheel event (pixel units, as a precise mouse or a trackpad sends), handed to the scroll view the way AppKit hands it one: SwiftUI's own
            // scroll handling runs (position tracking, lazy realization), which moving the clip view directly would skip.
            guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: horizontal ? 0 : Int32(-delta), wheel2: horizontal ? Int32(-delta) : 0, wheel3: 0),
                  let ev = NSEvent(cgEvent: cg) else { continue }
            let t0 = CFAbsoluteTimeGetCurrent()
            sv.scrollWheel(with: ev)
            runLoop(0.0005)          // SwiftUI's update for the move runs here, inside the timed step
            host.layoutSubtreeIfNeeded(); host.displayIfNeeded()
            r.steps.append((CFAbsoluteTimeGetCurrent() - t0) * 1000)
        }
    }

    static func host(_ w: World, tab: AppTab, size: CGSize = CGSize(width: 1100, height: 760)) async -> (NSHostingView<AnyView>, NSWindow, AppRouter) {
        let router = AppRouter(); router.navigate(tab, nil)
        let view = ContentRouter().environment(w.state).environment(router).environment(\.container, w.c).environment(\.artwork, w.artwork).environment(w.c.settings).reddyTheme(w.c.settings).background(ColorTokens.background)
        let host = NSHostingView(rootView: AnyView(view.frame(width: size.width, height: size.height))); host.frame = NSRect(origin: .zero, size: size)
        let win = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        win.contentView = host; win.setFrameOrigin(NSPoint(x: 12 - size.width, y: 40)); win.orderFrontRegardless()
        host.layoutSubtreeIfNeeded(); await settle(2.0)
        return (host, win, router)
    }

    static func report(_ section: String, _ key: String, _ r: Run) {
        let s = r.steps
        var v: [String: Double] = ["steps": Double(s.count), "p50_ms": PerfBaselineBench.pct(s, 0.5), "p95_ms": PerfBaselineBench.pct(s, 0.95), "p99_ms": PerfBaselineBench.pct(s, 0.99), "max_ms": s.max() ?? 0,
                                   "hitches_over_8.3ms": Double(s.filter { $0 > 8.33 }.count), "hitches_over_16.7ms": Double(s.filter { $0 > 16.67 }.count), "hitch_ms_over_16.7": s.filter { $0 > 16.67 }.map { $0 - 16.67 }.reduce(0, +),
                                   "main_allocs": Double(r.allocs), "main_allocs_per_step": s.isEmpty ? 0 : Double(r.allocs) / Double(s.count), "footprint_mb_growth": r.memAfter - r.memBefore]
        for (k, n) in r.bodies where n > 0 { v["bodies_" + k] = Double(n) }
        PerfBaselineBench.record(section, key, v)
    }

    static func measure(_ host: NSView, _ body: (inout Run) -> Void) -> Run {
        var r = Run()
        r.memBefore = footprintMB()
        Perf.resetCounters(); Perf.collecting = true
        mainAllocs = 0; countAllocations(true)
        body(&r)
        countAllocations(false); r.allocs = mainAllocs
        Perf.collecting = false
        r.bodies = Perf.counts().filter { $0.key.hasSuffix("Body") }
        r.memAfter = footprintMB()
        return r
    }

    // MARK: Movies grid: fling down (pages load on the way), reverse, and back down; then leave and come back (the place must be restored)
    @Test func moviesGrid() async throws {
        _ = NSApplication.shared
        UserDefaults.app.set(true, forKey: "settings.reducemotion"); defer { UserDefaults.app.removeObject(forKey: "settings.reducemotion") }
        for n in Self.sizes {
            let w = try Self.makeWorld(n)
            FolderViewMode.save(.grid, .movie, profile: w.c.profiles.activeID)
            let (host, win, router) = await Self.host(w, tab: .movies)
            guard let sv = Self.vertical(host) else { Issue.record("no vertical scroll view on Movies (\(n))"); win.orderOut(nil); continue }
            let r = Self.measure(host) { r in
                Self.drive(host, sv, horizontal: false, delta: 60, count: 150, into: &r)
                Self.drive(host, sv, horizontal: false, delta: -60, count: 40, into: &r)
                Self.drive(host, sv, horizontal: false, delta: 60, count: 40, into: &r)
            }
            Self.report("scroll_movies_grid", "\(n) titles", r)
            // Restoration: the place before leaving, against the place after Home and back.
            await Self.settle(0.6)
            let before = sv.contentView.bounds.origin.y
            router.navigate(.home, nil); host.layoutSubtreeIfNeeded(); await Self.settle(1.0)
            router.navigate(.movies, nil); host.layoutSubtreeIfNeeded(); await Self.settle(1.5)
            let after = Self.vertical(host)?.contentView.bounds.origin.y ?? -1
            PerfBaselineBench.record("scroll_movies_grid_restore", "\(n) titles", ["y_before": before, "y_after_return": after, "difference": abs(after - before)])
            win.orderOut(nil)
        }
    }

    // MARK: Movies folder rows: fling down through the rows (rows and their tiles load on the way), then one row sideways
    @Test func moviesFolders() async throws {
        _ = NSApplication.shared
        UserDefaults.app.set(true, forKey: "settings.reducemotion"); defer { UserDefaults.app.removeObject(forKey: "settings.reducemotion") }
        for n in Self.sizes {
            let w = try Self.makeWorld(n)
            FolderViewMode.save(.folders, .movie, profile: w.c.profiles.activeID)
            let (host, win, router) = await Self.host(w, tab: .movies)
            guard let sv = Self.vertical(host) else { Issue.record("no vertical scroll view on Movies folders (\(n))"); win.orderOut(nil); continue }
            let r = Self.measure(host) { r in
                Self.drive(host, sv, horizontal: false, delta: 60, count: 120, into: &r)
                Self.drive(host, sv, horizontal: false, delta: -60, count: 30, into: &r)
            }
            Self.report("scroll_movies_folders", "\(n) titles: vertical", r)
            await Self.settle(0.6)
            if let row = Self.horizontal(host) {
                let h = Self.measure(host) { r in
                    Self.drive(host, row, horizontal: true, delta: 40, count: 40, into: &r)
                    Self.drive(host, row, horizontal: true, delta: -40, count: 15, into: &r)
                }
                Self.report("scroll_movies_folders", "\(n) titles: one row sideways", h)
            } else { Issue.record("no folder row on screen (\(n))") }
            await Self.settle(0.6)
            let before = sv.contentView.bounds.origin.y
            router.navigate(.home, nil); host.layoutSubtreeIfNeeded(); await Self.settle(1.0)
            router.navigate(.movies, nil); host.layoutSubtreeIfNeeded(); await Self.settle(1.5)
            let after = Self.vertical(host)?.contentView.bounds.origin.y ?? -1
            PerfBaselineBench.record("scroll_movies_folders_restore", "\(n) titles", ["y_before": before, "y_after_return": after, "difference": abs(after - before)])
            win.orderOut(nil)
        }
    }

    // MARK: Home: one rail sideways (the leading card changes many times), then the page down and back up
    @Test func homeRails() async throws {
        _ = NSApplication.shared
        UserDefaults.app.set(true, forKey: "settings.reducemotion"); defer { UserDefaults.app.removeObject(forKey: "settings.reducemotion") }
        for n in Self.sizes {
            let w = try Self.makeWorld(n)
            let (host, win, _) = await Self.host(w, tab: .home)
            await Self.settle(1.5)
            if let rail = Self.horizontal(host) {
                let h = Self.measure(host) { r in
                    Self.drive(host, rail, horizontal: true, delta: 40, count: 60, into: &r)
                    Self.drive(host, rail, horizontal: true, delta: -40, count: 20, into: &r)
                }
                Self.report("scroll_home", "\(n) titles: one rail sideways", h)
            } else { Issue.record("no rail on Home (\(n))") }
            if let sv = Self.vertical(host) {
                let v = Self.measure(host) { r in
                    Self.drive(host, sv, horizontal: false, delta: 60, count: 60, into: &r)
                    Self.drive(host, sv, horizontal: false, delta: -60, count: 60, into: &r)
                }
                Self.report("scroll_home", "\(n) titles: page down and up", v)
            } else { Issue.record("no vertical scroll view on Home (\(n))") }
            win.orderOut(nil)
        }
    }
}
