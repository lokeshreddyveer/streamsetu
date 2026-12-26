import Testing
import AppKit
import Foundation
@testable import REDDY

/// Stand-in for the native player window: records what the controller asks for and lets a test deliver what a person does to the window.
@MainActor final class FakePlayerWindow: PlayerWindowing {
    var onUserClose: (() -> Void)?, onFrameChange: ((NSRect) -> Void)?, onFullscreenRequest: (() -> Void)?
    var frame = NSRect.zero
    var isMiniaturized = false
    private(set) var shows = 0, hides = 0, dismissals = 0, lastTitle = "", maximum = CGSize.zero
    func show(frame r: NSRect, title: String) { shows += 1; frame = r; lastTitle = title; isMiniaturized = false }
    func setTitle(_ t: String) { lastTitle = t }
    func setMaximum(_ s: CGSize) { maximum = s }
    func hide() { hides += 1 }
    func dismiss() { dismissals += 1 }
    // what a person does
    func userCloses() { onUserClose?() }
    func userMoves(to r: NSRect) { frame = r; onFrameChange?(r) }
    func userMiniaturizes() { isMiniaturized = true }
}

@Suite("Player window geometry") struct PlayerWindowGeometryTests {
    let screen = NSRect(x: 0, y: 0, width: 1440, height: 875)
    let second = NSRect(x: 1440, y: 0, width: 1920, height: 1055)

    @Test func firstOpeningIsAboutEightyPercentCentredAndFitsTheScreen() {
        let f = PlayerWindowGeometry.initial(in: screen)
        #expect(f.width == (1440 * 0.8).rounded())
        #expect(f.height <= 875 * 0.8 + 0.5)
        #expect(abs(f.midX - screen.midX) <= 1 && abs(f.midY - screen.midY) <= 1)
        #expect(screen.contains(f))
        // a small screen never produces a window below the smallest usable size
        let tiny = PlayerWindowGeometry.initial(in: NSRect(x: 0, y: 0, width: 500, height: 400))
        #expect(tiny.width >= PlayerWindowGeometry.minimumContent.width && tiny.height >= PlayerWindowGeometry.minimumContent.height)
    }

    @Test func aSavedFrameThatStillFitsIsKeptExactly() {
        let saved = NSRect(x: 100, y: 100, width: 900, height: 600)
        #expect(PlayerWindowGeometry.restore(saved: saved, screens: [screen], preferred: screen) == saved)
    }

    @Test func noSavedFrameOrAnInvalidOneGivesTheCentredDefault() {
        let d = PlayerWindowGeometry.initial(in: screen)
        #expect(PlayerWindowGeometry.restore(saved: nil, screens: [screen], preferred: screen) == d)
        #expect(PlayerWindowGeometry.restore(saved: NSRect(x: 0, y: 0, width: 10, height: 10), screens: [screen], preferred: screen) == d)
        #expect(PlayerWindowGeometry.restore(saved: NSRect(x: CGFloat.nan, y: 0, width: 900, height: 600), screens: [screen], preferred: screen) == d)
        #expect(PlayerWindowGeometry.restore(saved: NSRect(x: 0, y: 0, width: 900, height: 600), screens: [], preferred: screen) == d)
    }

    @Test func aFrameOnADisconnectedDisplayComesBackOnAConnectedOne() {
        let onSecond = NSRect(x: 1700, y: 100, width: 1000, height: 700)
        let r = PlayerWindowGeometry.restore(saved: onSecond, screens: [screen], preferred: screen)
        #expect(screen.contains(r), "the window is brought back inside the display that is left")
        // the same frame is kept while that display is still connected
        #expect(PlayerWindowGeometry.restore(saved: onSecond, screens: [screen, second], preferred: screen) == onSecond)
    }

    @Test func aWindowLargerThanTheScreenOrHangingOffAnEdgeIsPulledIn() {
        let huge = PlayerWindowGeometry.restore(saved: NSRect(x: -200, y: -100, width: 3000, height: 2000), screens: [screen], preferred: screen)
        #expect(screen.contains(huge))
        let edge = PlayerWindowGeometry.restore(saved: NSRect(x: 900, y: 500, width: 800, height: 500), screens: [screen], preferred: screen)
        #expect(screen.contains(edge) && edge.size == CGSize(width: 800, height: 500))
    }

    @Test func aSmallerResolutionStillShowsTheWholeWindow() {
        let smaller = NSRect(x: 0, y: 0, width: 1024, height: 640)
        let r = PlayerWindowGeometry.restore(saved: NSRect(x: 300, y: 200, width: 1200, height: 800), screens: [smaller], preferred: smaller)
        #expect(smaller.contains(r))
    }

    @Test func theStoreKeepsTheLastNormalFrameInItsOwnDefaultsAndRefusesNonsense() {
        let suite = UserDefaults.test(suiteName: "player-window-\(UUID().uuidString)")!
        let store = PlayerWindowFrameStore(defaults: suite)
        #expect(store.frame == nil)
        store.save(NSRect(x: 10, y: 20, width: 900, height: 600))
        #expect(store.frame == NSRect(x: 10, y: 20, width: 900, height: 600))
        store.save(NSRect(x: 0, y: 0, width: 5, height: 5))
        #expect(store.frame == NSRect(x: 10, y: 20, width: 900, height: 600), "a collapsed or zero frame never replaces a good one")
    }
}

@Suite("Player window lifecycle") @MainActor struct PlayerWindowLifecycleTests {
    struct Rig {
        let c: AppContainer
        let w: PlayerWindowController
        let windows: () -> [FakePlayerWindow]
        let store: PlayerWindowFrameStore
        let movie: Movie, other: Movie
        let src: PlaylistSource
    }
    let screen = NSRect(x: 0, y: 0, width: 1440, height: 875)

    func rig(screens: @escaping () -> [NSRect]? = { nil }) throws -> Rig {
        let c = try AppContainer(databasePath: FileManager.default.temporaryDirectory.appendingPathComponent("reddy-pw-\(UUID().uuidString).sqlite").path, credentials: InMemoryCredentialStore())
        let src = try c.sources.addM3U(name: "Local", url: "http://127.0.0.1:9/list.m3u")
        var m1 = TestSupport.movie(src, "m1", "One", year: 2024); m1.streamRef = "http://127.0.0.1:9/one.mp4"
        var m2 = TestSupport.movie(src, "m2", "Two", year: 2024); m2.streamRef = "http://127.0.0.1:9/two.mp4"
        try c.indexer.commitMovies(source: src, categories: [], movies: [m1, m2])
        let all = try c.catalog.movies(VODQuery(sourceID: src.id))
        let one = try #require(all.first { $0.providerID == "m1" }), two = try #require(all.first { $0.providerID == "m2" })
        let store = PlayerWindowFrameStore(defaults: UserDefaults.test(suiteName: "player-window-\(UUID().uuidString)")!)
        var made: [FakePlayerWindow] = []
        let scr = screen
        let w = PlayerWindowController(playback: c.playback, store: store, screens: { screens() ?? [scr] }, preferredScreen: { scr }, makeWindow: { let f = FakePlayerWindow(); made.append(f); return f })
        return Rig(c: c, w: w, windows: { made }, store: store, movie: one, other: two, src: src)
    }

    func episode(_ r: Rig, _ n: Int) -> (Episode, Series) {
        let s = TestSupport.series(r.src, "s1", "Show")
        return (Episode(id: "\(s.id)-e\(n)", seriesID: s.id, seasonID: "s1", seasonNumber: 1, providerEpisodeID: "e\(n)", episodeNumber: n, title: "Ep \(n)", overview: nil, imageURL: nil, durationSeconds: 2700, streamRef: "http://127.0.0.1:9/e\(n).mp4"), s)
    }

    @Test func playingAMovieOpensTheWindowOnceAndNotTheDialog() throws {
        let r = try rig(), p = r.c.playback
        #expect(p.presentsVideoInWindow, "the container turns the native window on for movies and episodes")
        p.play(movie: r.movie); r.w.sync()
        #expect(p.isExpanded && p.wantsPlayerWindow && p.surfaceOwner == .expanded)
        #expect(r.windows().count == 1 && r.w.isShown)
        #expect(r.windows()[0].frame == PlayerWindowGeometry.initial(in: screen), "the first opening is centred at about 80% of the display")
        p.play(movie: r.movie); r.w.sync()          // rapid repeated Play
        p.play(movie: r.movie); r.w.sync()
        #expect(r.windows().count == 1 && r.windows()[0].shows == 1, "no second window and no re-show for the same session")
        p.stop()
    }

    @Test func anEpisodeOpensTheSameWindow() throws {
        let r = try rig(), p = r.c.playback
        let (e, s) = episode(r, 1)
        p.play(episode: e, series: s); r.w.sync()
        #expect(p.wantsPlayerWindow && r.windows().count == 1 && r.w.isShown)
        p.stop()
    }

    @Test func collapseHidesTheWindowKeepsTheSessionAndRestoreShowsItAgainAtTheSameFrame() throws {
        let r = try rig(), p = r.c.playback
        p.play(movie: r.movie); r.w.sync()
        let session = p.current, loads = p.loadCount, player = p.avPlayer
        let moved = NSRect(x: 120, y: 90, width: 1000, height: 640)
        r.windows()[0].userMoves(to: moved)
        for i in 1...10 {
            r.w.collapse(); r.w.sync()
            #expect(!r.w.isShown && p.surfaceOwner == .bar && p.current == session, "collapse \(i): the session stays, the bottom bar has the video")
            #expect(PlayerSurfaceModel.showsBar(p.primarySurface) && !p.wantsPlayerWindow)
            p.isExpanded = true; r.w.sync()                       // the bar's expand button
            #expect(r.w.isShown && r.windows()[0].frame == moved, "restore \(i): the same window at the same place")
            #expect(p.loadCount == loads && p.avPlayer === player && p.current == session, "nothing restarted (cycle \(i))")
        }
        #expect(r.windows().count == 1, "ten collapses and restores made no new window")
        p.stop()
    }

    @Test func pausedStaysPausedAndPositionIsUntouchedByPresentationChanges() throws {
        let r = try rig(), p = r.c.playback
        p.play(movie: r.movie); r.w.sync()
        let state = p.state, position = p.position
        r.w.collapse(); r.w.sync(); p.isExpanded = true; r.w.sync()
        #expect(p.state == state && p.position == position)
        p.stop()
    }

    @Test func closeEndsTheSessionSavesTheFrameAndDismissesTheWindowOnce() throws {
        let r = try rig(), p = r.c.playback
        p.play(movie: r.movie); r.w.sync()
        let win = r.windows()[0]
        let placed = NSRect(x: 50, y: 60, width: 960, height: 600)
        win.userMoves(to: placed)
        win.userCloses(); win.userCloses()                     // a doubled callback does nothing
        #expect(p.current == nil && p.state == .idle && !p.isExpanded, "the red button stops the session")
        #expect(win.dismissals == 1 && !r.w.isShown)
        #expect(r.store.frame == placed, "the last normal frame is kept for the next time")
        r.w.sync()
        #expect(r.windows().count == 1, "nothing reopens by itself")
    }

    @Test func aCloseFromAReplacedWindowCannotEndTheNewerSession() throws {
        let r = try rig(), p = r.c.playback
        p.play(movie: r.movie); r.w.sync()
        let old = r.windows()[0]
        old.userCloses()                                       // closes session one
        p.play(movie: r.other); r.w.sync()
        #expect(r.windows().count == 2 && r.w.isShown)
        let newer = p.current
        old.userCloses()                                       // a late callback from the first window
        #expect(p.current == newer && r.w.isShown, "the stale window cannot stop or hide the new session")
        p.stop()
    }

    @Test func dockMinimiseIsNotACollapseAndNotAClose() throws {
        let r = try rig(), p = r.c.playback
        p.play(movie: r.movie); r.w.sync()
        let win = r.windows()[0], session = p.current
        win.userMiniaturizes()
        r.w.sync()
        #expect(r.w.isShown && p.isExpanded && p.current == session && win.hides == 0 && win.dismissals == 0)
        win.userMoves(to: NSRect(x: 0, y: 0, width: 100, height: 100))
        #expect(r.store.frame != NSRect(x: 0, y: 0, width: 100, height: 100), "a minimised window's frame is never saved as the normal one")
        p.stop()
    }

    @Test func fullScreenStepsTheWindowAsideAndTheSameFrameComesBack() throws {
        let r = try rig(), p = r.c.playback
        p.play(movie: r.movie); r.w.sync()
        let moved = NSRect(x: 200, y: 120, width: 1100, height: 700)
        r.windows()[0].userMoves(to: moved)
        let loads = p.loadCount
        p.isFullscreen = true; r.w.sync()
        #expect(!r.w.isShown && p.restoreExpandedAfterFullscreen, "full screen replaces the window; leaving it returns here")
        p.isFullscreen = false; p.finishFullscreen(); r.w.sync()
        #expect(r.w.isShown && r.windows()[0].frame == moved && p.loadCount == loads)
        #expect(r.windows().count == 1)
        p.stop()
    }

    @Test func theGreenButtonUsesTheExistingFullScreenPlayer() throws {
        let r = try rig(), p = r.c.playback
        p.play(movie: r.movie); r.w.sync()
        r.windows()[0].onFullscreenRequest?()
        #expect(p.isFullscreen)
        p.stop()
    }

    @Test func nextEpisodeKeepsThePresentationThePersonHas() throws {
        let r = try rig(), p = r.c.playback
        let (e1, s) = episode(r, 1), (e2, _) = episode(r, 2)
        p.play(episode: e1, series: s); r.w.sync()
        let frame = r.windows()[0].frame
        // the follow-on episode while the window is up: same window, same frame
        p.play(episode: e2, series: s, resume: nil, privately: false); r.w.sync()
        #expect(r.windows().count == 1 && r.windows()[0].frame == frame && r.w.isShown)
        // collapsed to the bar: an episode that follows on by itself does not pull the window back
        r.w.collapse(); r.w.sync()
        p.playNextEpisode(); r.w.sync()
        #expect(!r.w.isShown, "the person collapsed it: autoplay keeps it collapsed")
        p.stop()
    }

    @Test func switchingMoviesReusesTheWindow() throws {
        let r = try rig(), p = r.c.playback
        p.play(movie: r.movie); r.w.sync()
        p.play(movie: r.other); r.w.sync()
        #expect(r.windows().count == 1 && r.w.isShown && p.current?.itemID == r.other.id)
        p.stop()
    }

    @Test func liveTVAndFilesNeverUseTheMovieWindow() throws {
        let r = try rig(), p = r.c.playback
        var ch = TestSupport.channel(r.src, "a", "Channel A"); ch.streamRef = "http://127.0.0.1:9/live/a.ts"
        try r.c.indexer.commitChannels(source: r.src, categories: [], channels: [ch])
        let live = try #require(try r.c.catalog.channels(ChannelQuery(collapseVariants: false)).first)
        p.play(channel: live); r.w.sync()
        #expect(!p.wantsPlayerWindow && r.windows().isEmpty && !p.isExpanded, "Live TV is exactly as before")
        p.play(file: URL(fileURLWithPath: "/tmp/none.mp4"), title: "File"); r.w.sync()
        #expect(!p.wantsPlayerWindow && r.windows().isEmpty, "a plain file keeps its own presentation")
        // a movie window gives way to Live TV without stopping anything it should not
        p.play(movie: r.movie); r.w.sync()
        #expect(r.w.isShown)
        p.play(channel: live); r.w.sync()
        #expect(!r.w.isShown && !p.isExpanded, "the window steps aside for a channel")
        p.stop()
    }

    @Test func displayChangesBringAFrameBackOntoAConnectedScreen() throws {
        var screens = [screen, NSRect(x: 1440, y: 0, width: 1920, height: 1055)]
        let r = try rig(screens: { screens })
        let p = r.c.playback
        p.play(movie: r.movie); r.w.sync()
        r.windows()[0].userMoves(to: NSRect(x: 1700, y: 100, width: 1000, height: 700))
        screens = [screen]                                      // the external display is unplugged
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        #expect(screen.contains(r.windows()[0].frame), "the window is moved back inside the display that is left")
        #expect(r.windows()[0].maximum.width == 1440)
        p.stop()
    }

    @Test func movingAndResizingNeverTouchesPlayback() throws {
        let r = try rig(), p = r.c.playback
        p.play(movie: r.movie); r.w.sync()
        let session = p.current, loads = p.loadCount, player = p.avPlayer, state = p.state
        for i in 0..<50 { r.windows()[0].userMoves(to: NSRect(x: 10 + i, y: 10, width: 600 + i * 10, height: 400 + i * 4)) }
        #expect(p.current == session && p.loadCount == loads && p.avPlayer === player && p.state == state)
        p.stop()
    }

    @Test func titleFollowsTheSession() throws {
        let r = try rig(), p = r.c.playback
        p.play(movie: r.movie); r.w.sync()
        p.play(movie: r.other); r.w.sync()
        #expect(r.windows()[0].lastTitle == r.other.title)
        p.stop()
    }

    @Test func theDialogIsStillTheWayLiveAndFilesExpand() throws {
        let r = try rig(), p = r.c.playback
        p.presentsVideoInWindow = false                       // the iPhone and iPad behaviour, and the test default
        p.play(movie: r.movie)
        #expect(!p.isExpanded && !p.wantsPlayerWindow, "with the window off nothing changes")
        p.stop()
    }
}

/// Closing the player while the media is still being prepared. The stream here is a loopback server that accepts connections and never answers, so the session stays "loading"
/// for as long as the test needs, with no timing guess and no network.
@Suite("Player window: close while loading") @MainActor struct PlayerWindowLoadingTests {
    struct Rig {
        let c: AppContainer
        let w: PlayerWindowController
        let windows: () -> [FakePlayerWindow]
        let one: Movie, two: Movie
        let server: HoldingServer
    }
    let screen = NSRect(x: 0, y: 0, width: 1440, height: 875)

    func rig() async throws -> Rig {
        let server = try HoldingServer(); await server.start()
        let c = try AppContainer(databasePath: FileManager.default.temporaryDirectory.appendingPathComponent("reddy-pwl-\(UUID().uuidString).sqlite").path, credentials: InMemoryCredentialStore())
        let src = try c.sources.addM3U(name: "Local", url: "http://127.0.0.1:9/list.m3u")
        var m1 = TestSupport.movie(src, "m1", "One", year: 2024); m1.streamRef = "http://127.0.0.1:\(server.port)/one.mp4"
        var m2 = TestSupport.movie(src, "m2", "Two", year: 2024); m2.streamRef = "http://127.0.0.1:\(server.port)/two.mp4"
        try c.indexer.commitMovies(source: src, categories: [], movies: [m1, m2])
        let all = try c.catalog.movies(VODQuery(sourceID: src.id))
        var made: [FakePlayerWindow] = []
        let scr = screen
        let store = PlayerWindowFrameStore(defaults: UserDefaults.test(suiteName: "player-window-\(UUID().uuidString)")!)
        let w = PlayerWindowController(playback: c.playback, store: store, screens: { [scr] }, preferredScreen: { scr }, makeWindow: { let f = FakePlayerWindow(); made.append(f); return f })
        return Rig(c: c, w: w, windows: { made }, one: try #require(all.first { $0.providerID == "m1" }), two: try #require(all.first { $0.providerID == "m2" }), server: server)
    }

    /// Waits until the session is really busy preparing (a condition, not a delay).
    func untilLoading(_ p: PlaybackCoordinator) async {
        for _ in 0..<400 where !p.state.isBusy { try? await Task.sleep(nanoseconds: 5_000_000) }
    }

    @Test func closingWhileLoadingCancelsTheWorkAndNothingStartsAfterwards() async throws {
        let r = try await rig(); defer { r.server.stop() }
        let p = r.c.playback
        p.play(movie: r.one); r.w.sync()
        await untilLoading(p)
        #expect(p.state.isBusy && p.current != nil, "the stream is still being prepared")
        let win = r.windows()[0]
        win.userCloses(); win.userCloses()                     // a doubled Close is harmless
        #expect(p.current == nil && p.state == .idle && !p.isExpanded && !p.wantsPlayerWindow)
        #expect(p.startTask?.isCancelled ?? true, "the pending preparation was cancelled")
        #expect(win.dismissals == 1 && !r.w.isShown)
        #expect(p.avPlayer.rate == 0 && p.avPlayer.currentItem == nil, "nothing is left that could play: no orphaned audio")
        // later callbacks cannot start playback or bring the window back
        for _ in 0..<20 { await Task.yield(); try? await Task.sleep(nanoseconds: 5_000_000); r.w.sync() }
        #expect(p.state == .idle && p.current == nil && r.windows().count == 1 && !r.w.isShown)
    }

    @Test func aSavedResumePointSurvivesClosingWhileLoading() async throws {
        let r = try await rig(); defer { r.server.stop() }
        let p = r.c.playback
        let saved = WatchProgress(itemID: r.one.id, kind: .movie, seriesID: nil, positionSeconds: 120, durationSeconds: 3600, updatedAt: Date(), completed: false)
        try r.c.historyRepo.saveProgress(saved)
        p.play(movie: r.one, resume: true); r.w.sync()
        await untilLoading(p)
        r.windows()[0].userCloses()
        let after = try #require(try r.c.historyRepo.progress(for: r.one.id))
        #expect(after.positionSeconds == 120 && !after.completed, "closing before anything played must not overwrite the saved position with zero")
    }

    @Test func startingAnotherMovieWhileOneIsLoadingLeavesOnlyTheNewSession() async throws {
        let r = try await rig(); defer { r.server.stop() }
        let p = r.c.playback
        p.play(movie: r.one); r.w.sync()
        await untilLoading(p)
        p.play(movie: r.two); r.w.sync()
        #expect(p.current?.itemID == r.two.id && r.windows().count == 1 && r.w.isShown, "one session, one window")
        for _ in 0..<20 { await Task.yield(); try? await Task.sleep(nanoseconds: 5_000_000) }
        #expect(p.current?.itemID == r.two.id, "the replaced session's late callbacks cannot change the new one")
        p.stop()
    }

    @Test func aCloseFromTheOldWindowAfterTheSessionWasReplacedDoesNotStopTheNewOne() async throws {
        let r = try await rig(); defer { r.server.stop() }
        let p = r.c.playback
        p.play(movie: r.one); r.w.sync()
        await untilLoading(p)
        let old = r.windows()[0]
        old.userCloses()                                       // session one ends while loading
        p.play(movie: r.two); r.w.sync()
        await untilLoading(p)
        let newer = p.current
        old.userCloses()                                       // a callback arriving late from the first window
        #expect(p.current == newer && p.current?.itemID == r.two.id && r.w.isShown)
        p.stop()
    }
}
