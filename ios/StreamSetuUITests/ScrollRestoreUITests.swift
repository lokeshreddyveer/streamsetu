import XCTest

/// Batch 2: the Movies and Series grids keep the title that was at the top across every way of leaving and coming back, and across rotation.
/// Everything is done as a person does it (flicks, taps on the sidebar or bottom bar, the Sort and filter menu, the folder column or Folders menu, the
/// title page, the player, the Home button, turning the device), on the performance-test copy with the synthetic test library loaded (300 movies and
/// 300 series in five folders each, from the fixture server). No test link is sent while a test runs: a link from a UI test relaunches the app.
/// The title at the top is read from the screen (the topmost, leftmost poster whose top edge is below the top bar), never from the app's own memory or a
/// pixel offset. SS_PERF_AT_LAUNCH keeps the app's timeline from launch, for the run to read afterwards.
@MainActor final class ScrollRestoreUITests: XCTestCase {
    private var app: XCUIApplication!
    /// The top title read every half second while the list settled (for a failure message).
    private var trace: [String] = []
    private var pad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchEnvironment["SS_SKIP_INTRO"] = "1"
        app.launchEnvironment["SS_PERF_AT_LAUNCH"] = "1"
        app.launch()
        if app.buttons["Not Now"].waitForExistence(timeout: 4) { app.buttons["Not Now"].tap() }
        XCTAssertTrue(app.staticTexts["Movies"].waitForExistence(timeout: 30) || app.buttons["Movies"].waitForExistence(timeout: 5), "the app did not open its library")
    }

    override func tearDown() async throws {
        XCUIDevice.shared.orientation = .portrait
        try await super.tearDown()
    }

    // MARK: evidence

    /// A marker in the fixture server's request log (FIXTURE, default the Mac's test server), so the requests made between two moments can be counted.
    private func mark(_ what: String) {
        let base = ProcessInfo.processInfo.environment["FIXTURE"] ?? "http://192.168.1.67:8766"
        guard let url = URL(string: "\(base)/mark/\(name.filter { $0.isLetter || $0.isNumber })-\(what)") else { return }
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: url) { _, _, _ in done.signal() }.resume()
        _ = done.wait(timeout: .now() + 3)
    }

    /// A picture of the app: on the Simulator into the Mac's /tmp, and always attached to the test result.
    private func shot(_ what: String) {
        let png = app.screenshot().pngRepresentation
        let a = XCTAttachment(data: png, uniformTypeIdentifier: "public.png"); a.name = what; a.lifetime = .keepAlways; add(a)
        #if targetEnvironment(simulator)
        let dir = "/tmp/streamsetu-live/b2-shots"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? png.write(to: URL(fileURLWithPath: "\(dir)/\(name.filter { $0.isLetter || $0.isNumber })-\(what).png"))
        #endif
    }

    // MARK: reading the screen

    /// One consistent picture of the screen (element type, label, frame), so nothing changes between finding an element and reading it.
    private func screen() -> [XCUIElementSnapshot] {
        func all(_ s: XCUIElementSnapshot) -> [XCUIElementSnapshot] { [s] + s.children.flatMap(all) }
        return (try? app.snapshot()).map(all) ?? []
    }

    private func tap(_ f: CGRect) { app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: f.midX, dy: f.midY)).tap() }

    /// The posters on screen: buttons labelled with a test title, poster-sized (the banner above the grid is a wide button with a title too).
    private func posters(_ kind: String) -> [(title: String, frame: CGRect)] {
        let window = app.windows.firstMatch.frame
        let word = kind == "series" ? "Perf Series " : "Perf Movie "
        return screen().compactMap { e in
            let f = e.frame
            guard e.elementType == .button, f.height > 60, f.width < 260, f.intersects(window), let r = e.label.range(of: word + "[0-9]{3}", options: .regularExpression) else { return nil }
            return (String(e.label[r]), f)
        }
    }

    /// Just below the top bar (the navigation bar, read from the screen).
    private func topEdge() -> CGFloat {
        let bars = screen().filter { $0.elementType == .navigationBar && $0.frame.height > 0 }
        return (bars.map { $0.frame.maxY }.max() ?? app.windows.firstMatch.frame.minY) + 4
    }

    private func topTitle(_ kind: String) -> String? {
        let edge = topEdge()
        return posters(kind).filter { $0.frame.minY >= edge }.min { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }?.title
    }

    /// The titles in the top row (the posters whose top edge is level with the first one under the bar).
    private func topRow(_ kind: String) -> [String] {
        let edge = topEdge(), below = posters(kind).filter { $0.frame.minY >= edge }
        guard let first = below.map(\.frame.minY).min() else { return [] }
        return below.filter { abs($0.frame.minY - first) < 8 }.map(\.title)
    }

    /// Waits until the top title stops changing (read every half second, at most `limit` seconds): the list has settled after a flick or a return.
    @discardableResult private func settledTop(_ kind: String, limit: TimeInterval = 15) -> String? {
        var last = topTitle(kind), same = 0
        trace = ["\(last ?? "-")"]
        let end = Date().addingTimeInterval(limit)
        while Date() < end {
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            let now = topTitle(kind)
            trace.append(now.map { String($0.suffix(3)) } ?? "-")
            if now == last, now != nil { same += 1; if same >= 2 { return now } } else { same = 0; last = now }
        }
        return last
    }

    // MARK: doing things as a person does

    /// A screen by name: the sidebar row on iPad, the bottom bar's button on iPhone.
    private func go(_ name: String) {
        var s = screen()
        if pad, let row = s.first(where: { ($0.elementType == .staticText || $0.elementType == .cell) && $0.label == name && $0.frame.minX < 300 && $0.frame.width > 0 }) {
            return tap(row.frame)
        }
        // iPhone: after a scroll the bottom bar is one "Show the tab bar" button; open it first, as a person does.
        if !pad, let small = s.first(where: { $0.elementType == .button && $0.label.hasPrefix("Show the tab bar") }) {
            tap(small.frame); RunLoop.current.run(until: Date().addingTimeInterval(1)); s = screen()
        }
        guard let bar = s.filter({ $0.elementType == .button && ($0.identifier == name || $0.label == name) && $0.frame.width > 0 }).max(by: { $0.frame.minY < $1.frame.minY })
        else { return XCTFail("no \(name) button\n\(app.debugDescription)") }
        tap(bar.frame)
    }

    /// A choice in the Sort and filter menu ("Grid", "Title", "Recently Added").
    private func sortMenu(_ choice: String) {
        let menu = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Sort and filter")).firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 10), "no Sort and filter menu"); menu.tap()
        let item = app.buttons[choice]
        XCTAssertTrue(item.waitForExistence(timeout: 5), "no \(choice) in the menu"); item.tap()
    }

    /// A folder (or "All"): the folder column on iPad, the Folders menu on iPhone.
    private func folder(_ name: String) {
        // On iPad the folder column is left of the grid (no fixed x: it moves with the sidebar); the leftmost match, since "All" is also a shelf chip
        // over the grid.
        if pad, let row = screen().filter({ ($0.elementType == .staticText || $0.elementType == .button || $0.elementType == .cell) && $0.label == name && $0.frame.width > 0 }).min(by: { $0.frame.minX < $1.frame.minX }) {
            return tap(row.frame)
        }
        let menu = app.buttons["Folders"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10), "no Folders menu"); menu.tap()
        // The page behind the menu can have a button with the same name (the "All" chip): the menu's row is the wide one.
        let rows = app.buttons.matching(NSPredicate(format: "label == %@", name))
        var row: XCUIElement?
        let end = Date().addingTimeInterval(5)
        while row == nil, Date() < end { row = rows.allElementsBoundByIndex.first { $0.frame.width > 200 } }
        guard let item = row else { return XCTFail("no folder \(name) in the menu") }
        item.tap()
    }

    /// Real flicks up on the grid itself (on iPad the grid is the right-hand part of the screen, beside the folder column).
    private func flick(_ kind: String, times: Int) {
        guard let card = posters(kind).first else { return XCTFail("no \(kind) poster on screen\n\(app.debugDescription)") }
        let x = card.frame.midX / app.windows.firstMatch.frame.width
        for _ in 0..<times {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.78)), to = app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.25))
            from.press(forDuration: 0.02, thenDragTo: to, withVelocity: .fast, thenHoldForDuration: 0)
        }
    }

    /// The grid for this kind, all titles, with the library loaded.
    private func openGrid(_ kind: String) {
        go(kind == "series" ? "Series" : "Movies")
        let word = kind == "series" ? "Perf Series " : "Perf Movie "
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", word)).firstMatch.waitForExistence(timeout: 60),
                      "the test library is not loaded (seed it with the fixture server first)")
        sortMenu("Grid")
        if pad || app.buttons["Folders"].exists { folder("All") }
        XCTAssertNotNil(settledTop(kind), "no \(kind) grid on screen")
    }

    /// Down the grid to a title well below the first screen, and what is at the top there.
    private func scrolledTop(_ kind: String, flicks: Int = 3) throws -> String {
        flick(kind, times: flicks)
        return try XCTUnwrap(settledTop(kind), "no title at the top after scrolling")
    }

    private func number(_ title: String) -> Int { Int(title.suffix(3)) ?? -1 }

    // MARK: leaving and coming back

    func testMoviesKeepTheirTitleAcrossHomeAndBack() throws { try awayAndBack("movie") }
    func testSeriesKeepTheirTitleAcrossHomeAndBack() throws { try awayAndBack("series") }

    private func awayAndBack(_ kind: String) throws {
        openGrid(kind)
        let first = settledTop(kind)
        let before = try scrolledTop(kind)
        XCTAssertNotEqual(before, first, "the flicks did not move the grid")
        shot("1-before"); mark("leave")
        go("Home"); XCTAssertTrue(app.staticTexts["Home"].waitForExistence(timeout: 10) || app.buttons["Home"].exists)
        go(kind == "series" ? "Series" : "Movies"); mark("back")
        let after = settledTop(kind); mark("settled"); shot("2-after")
        XCTAssertEqual(after, before, "\(kind): the title at the top changed after Home and back; reads while settling: \(trace)")
    }

    func testRapidLeavingWhileLoadingKeepsTheTitle() throws {
        openGrid("movie")
        let before = try scrolledTop("movie")
        for _ in 0..<5 { go("Home"); go("Movies") }          // no waiting between: a return while the last one is still settling
        let after = settledTop("movie"); shot("2-after")
        XCTAssertEqual(after, before, "rapid leaving and returning moved the grid")
    }

    func testTitlePageAndBackKeepsTheTitle() throws { try titlePage("movie") }
    func testSeriesPageAndBackKeepsTheTitle() throws { try titlePage("series") }

    /// The system Back button of a pushed page. Not "the first button in a navigation bar": on iPad that is the sidebar's own button, and tapping
    /// it hid the sidebar (the grid then had another width) instead of closing the page.
    private var backButton: XCUIElement {
        app.navigationBars.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", "BackButton", "Back")).firstMatch
    }

    private func openTitle(_ kind: String, _ title: String) throws {
        let card = try XCTUnwrap(posters(kind).first { $0.title == title }, "\(title) is not on screen")
        tap(card.frame)
        XCTAssertTrue(backButton.waitForExistence(timeout: 10), "the title page did not open")
    }

    private func titlePage(_ kind: String) throws {
        openGrid(kind)
        let before = try scrolledTop(kind)
        try openTitle(kind, before)
        // On iPad the page stays open across a trip to Home (the list keeps its open pages); on iPhone the tab is kept alive anyway.
        go("Home"); go(kind == "series" ? "Series" : "Movies")
        XCTAssertTrue(backButton.waitForExistence(timeout: 10), "the open title page was lost on the way back")
        backButton.tap()
        XCTAssertTrue(backButton.waitForNonExistence(timeout: 10), "the title page did not close")
        let after = settledTop(kind); shot("2-after")
        XCTAssertEqual(after, before, "\(kind): the title at the top changed after its page was opened and closed")
    }

    func testPlaybackFromATitleAndBackKeepsTheTitle() throws {
        openGrid("movie")
        let before = try scrolledTop("movie"); shot("1-before")
        try openTitle("movie", before)
        let play = app.buttons.matching(NSPredicate(format: "label == %@", "Play")).firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 10), "no Play on the title page"); play.tap()
        let close = app.buttons["Close player"]
        if !close.waitForExistence(timeout: 8) { app.tap() }          // the controls show on a tap once they have hidden
        XCTAssertTrue(close.waitForExistence(timeout: 8), "the player did not open"); close.tap()
        XCTAssertTrue(backButton.waitForExistence(timeout: 10), "the title page was lost after playback"); backButton.tap()
        XCTAssertTrue(backButton.waitForNonExistence(timeout: 10), "the title page did not close")
        let after = settledTop("movie"); shot("2-after")
        XCTAssertEqual(after, before, "playback from the title page moved the grid")
    }

    func testBackgroundAndForegroundKeepTheTitle() throws {
        openGrid("movie")
        let before = try scrolledTop("movie")
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackgroundSuspended, timeout: 10) || app.wait(for: .runningBackground, timeout: 1))
        app.activate()
        let after = settledTop("movie"); shot("2-after")
        XCTAssertEqual(after, before, "going to the background and back moved the grid")
    }

    // MARK: lists of their own

    func testAFolderAndBackToAllKeepsTheTitle() throws {
        openGrid("movie")
        let before = try scrolledTop("movie"); shot("1-before")
        folder("Perf Films B"); settledTop("movie")
        folder("All")
        let after = settledTop("movie"); shot("2-after")
        XCTAssertEqual(after, before, "back from a folder to all titles did not come back to the same title")
    }

    func testAnotherSortAndBackKeepsTheTitle() throws {
        openGrid("movie")
        let before = try scrolledTop("movie"); shot("1-before")
        sortMenu("Title"); settledTop("movie")
        sortMenu("Recently Added")
        let after = settledTop("movie"); shot("2-after")
        XCTAssertEqual(after, before, "back to the first order did not come back to the same title")
    }

    func testEachFolderKeepsItsOwnPlace() throws {
        openGrid("movie")
        folder("Perf Films B"); settledTop("movie")
        let inB = try scrolledTop("movie", flicks: 2); shot("1-inB")
        folder("Perf Films C"); settledTop("movie")
        let inC = try scrolledTop("movie", flicks: 1)
        folder("Perf Films B")
        let backB = settledTop("movie"); shot("2-backInB")
        XCTAssertEqual(backB, inB, "folder B did not keep its own place")
        folder("Perf Films C")
        XCTAssertEqual(settledTop("movie"), inC, "folder C did not keep its own place")
    }

    func testPagesLoadedWhileScrollingAreKeptOnReturn() throws {
        openGrid("movie")
        flick("movie", times: pad ? 30 : 22)          // past the first page (60 titles)
        let before = try XCTUnwrap(settledTop("movie"))
        XCTAssertLessThan(number(before), 300 - 60, "did not get past the first page (top \(before))")          // newest first: titles 300…241 are page one
        go("Home"); go("Movies")
        let after = settledTop("movie"); shot("2-after")
        XCTAssertEqual(after, before, "the place past the first page was lost")
    }

    // MARK: rotation

    func testRotationKeepsTheTitle() throws {
        openGrid("movie")
        let before = try scrolledTop("movie"); shot("1-portrait")
        let portraitWidth = app.windows.firstMatch.frame.width
        XCUIDevice.shared.orientation = .landscapeLeft
        let turned = expectation(for: NSPredicate { _, _ in self.app.windows.firstMatch.frame.width > self.app.windows.firstMatch.frame.height }, evaluatedWith: nil)
        wait(for: [turned], timeout: 10)
        XCTAssertNotEqual(app.windows.firstMatch.frame.width, portraitWidth, "the window did not turn")
        // The number of columns changes, so the title may sit elsewhere in its row; it must be in the top row.
        settledTop("movie"); shot("2-landscape")
        XCTAssertTrue(topRow("movie").contains(before), "landscape: \(before) is not in the top row \(topRow("movie")); edge \(topEdge()), posters \(posters("movie").prefix(8).map { "\($0.title.suffix(3))@\(Int($0.frame.minY))" }), bars \(screen().filter { $0.elementType == .navigationBar }.map(\.frame))")
        XCUIDevice.shared.orientation = .portrait
        let back = expectation(for: NSPredicate { _, _ in self.app.windows.firstMatch.frame.height > self.app.windows.firstMatch.frame.width }, evaluatedWith: nil)
        wait(for: [back], timeout: 10)
        settledTop("movie"); shot("3-portrait")
        XCTAssertTrue(topRow("movie").contains(before), "back in portrait: \(before) is not in the top row \(topRow("movie"))")
    }
}
