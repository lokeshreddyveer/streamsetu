import XCTest

/// Batch 2: the other destinations keep what the person had on them across a trip to another destination (iPad rebuilds a screen on each sidebar switch;
/// the iPhone keeps its tabs). Done as a person does it: flicks, taps on the sidebar or bottom bar, typing into the search field, opening a page.
/// What is compared is content read from the screen (the titles and headings in view), never pixels or the app's own memory.
@MainActor final class ScreenRetentionUITests: XCTestCase {
    private var app: XCUIApplication!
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

    private func shot(_ what: String) {
        let png = app.screenshot().pngRepresentation
        let a = XCTAttachment(data: png, uniformTypeIdentifier: "public.png"); a.name = what; a.lifetime = .keepAlways; add(a)
        #if targetEnvironment(simulator)
        let dir = "/tmp/streamsetu-live/b2-shots"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? png.write(to: URL(fileURLWithPath: "\(dir)/\(name.filter { $0.isLetter || $0.isNumber })-\(what).png"))
        #endif
    }

    private func screen() -> [XCUIElementSnapshot] {
        func all(_ s: XCUIElementSnapshot) -> [XCUIElementSnapshot] { [s] + s.children.flatMap(all) }
        return (try? app.snapshot()).map(all) ?? []
    }

    private func tap(_ f: CGRect) { app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: f.midX, dy: f.midY)).tap() }

    private func go(_ name: String) {
        var s = screen()
        if pad, let row = s.first(where: { ($0.elementType == .staticText || $0.elementType == .cell) && $0.label == name && $0.frame.minX < 300 && $0.frame.width > 0 }) {
            return tap(row.frame)
        }
        // iPhone: after a scroll the bottom bar is one "Show the tab bar" button; open it first, as a person does.
        if !pad, let small = s.first(where: { $0.elementType == .button && $0.label.hasPrefix("Show the tab bar") }) {
            tap(small.frame); RunLoop.current.run(until: Date().addingTimeInterval(1)); s = screen()
        }
        // iPhone: Library and Playlists are rows of the More tab. A return shows whatever More still holds; only its first page has the row to tap.
        if !pad, name == "Library" || name == "Playlists" {
            go("More"); RunLoop.current.run(until: Date().addingTimeInterval(1))
            if app.navigationBars["More"].exists {
                let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
                XCTAssertTrue(row.waitForExistence(timeout: 5), "no \(name) row in More"); row.tap()
            }
            return
        }
        guard let bar = s.filter({ $0.elementType == .button && ($0.identifier == name || $0.label == name) && $0.frame.width > 0 }).max(by: { $0.frame.minY < $1.frame.minY })
        else { return XCTFail("no \(name) button\n\(app.debugDescription)") }
        tap(bar.frame)
    }

    /// What is in view in the content area (not the sidebar, not the bars): the labels of the buttons and headings, in reading order.
    private func inView() -> [String] {
        let window = app.windows.firstMatch.frame
        let left: CGFloat = pad ? 300 : 0
        return screen().filter { e in
            let f = e.frame
            // iPhone: a wide button is a banner, and the banner of the hidden Movies tab (it changes by itself) is still listed in the element tree.
            if !self.pad, e.elementType == .button, f.width >= 300 { return false }
            return (e.elementType == .button || e.elementType == .staticText) && !e.label.isEmpty && e.label != "Clear text" && f.width > 0 && f.minX >= left && f.minY > window.minY + 90 && f.maxY < window.maxY - 90
        }.sorted { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }.map(\.label)
    }

    /// The shelf headings in view (text with no digits) and where the first one sits: what shows which part of Home is on screen. The poster rows
    /// inside a shelf are built lazily, so their exact set is not compared.
    private func shelves() -> (names: [String], firstY: CGFloat) {
        let window = app.windows.firstMatch.frame
        let left: CGFloat = pad ? 300 : 0
        let heads = screen().filter { e in
            let f = e.frame
            return e.elementType == .staticText && e.label.count > 3 && e.label.rangeOfCharacter(from: .decimalDigits) == nil
                && f.width > 0 && f.minX >= left && f.minY > window.minY + 90 && f.maxY < window.maxY - 90
        }.sorted { $0.frame.minY < $1.frame.minY }
        return (heads.map(\.label), heads.first?.frame.minY ?? -1)
    }

    /// The titles in view (posters and rows named "Perf Movie", "Perf Series" or "Perf Live"), in reading order, as the names alone: what shows which
    /// content is on screen, without ratings, years, or a transient banner (a toast with "Dismiss message") that the app puts over any screen.
    private func titlesInView(_ labels: [String]) -> [String] {
        labels.compactMap { l in l.range(of: "Perf (Movie|Series|Live) [0-9]+", options: .regularExpression).map { String(l[$0]) } }
    }

    /// The view stopped changing (read every half second, two equal reads in a row).
    @discardableResult private func settled(limit: TimeInterval = 15) -> [String] {
        var last = inView(), same = 0
        let end = Date().addingTimeInterval(limit)
        while Date() < end {
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            let now = inView()
            if now == last, !now.isEmpty { same += 1; if same >= 2 { return now } } else { same = 0; last = now }
        }
        return last
    }

    /// The posters in view with where they sit, in reading order: the same titles at the same places is the same view. Poster buttons only (the title
    /// text of a hidden tab's banner is still listed in the element tree).
    private func postersInView() -> [String] {
        settled()
        // The labels settle before the rows stop moving (rows rise in when Home is built): read the places until two readings in a row agree.
        var last = readPosters(), same = 0
        let end = Date().addingTimeInterval(15)
        while Date() < end, same < 2 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
            let now = readPosters()
            if now == last { same += 1 } else { same = 0; last = now }
        }
        return last
    }

    private func readPosters() -> [String] {
        let window = app.windows.firstMatch.frame
        let left: CGFloat = pad ? 300 : 0
        // One accessibility snapshot of the whole tree instead of one query per card; only posters a finger can reach count
        // (a hidden tab's posters are still listed in the element tree).
        guard let root = try? app.snapshot() else { return [] }
        var found: [(String, CGRect)] = []
        func walk(_ n: XCUIElementSnapshot) {
            if n.elementType == .button, n.label.contains("Perf Movie ") || n.label.contains("Perf Series "), let r = n.label.range(of: "Perf (Movie|Series) [0-9]+", options: .regularExpression) {
                let f = n.frame
                // A snapshot reports a card's width out to the scroll area's far edge, so the origin and height decide whether it is in view.
                if f.height > 60, f.minX >= left, f.minX + 100 <= window.maxX, f.minY > window.minY + 90, f.maxY < window.maxY - 90 { found.append((String(n.label[r]), f)) }
            }
            for c in n.children { walk(c) }
        }
        walk(root)
        return found.sorted { ($0.1.minY, $0.1.minX) < ($1.1.minY, $1.1.minX) }.prefix(8).map { "\($0.0) at \(Int($0.1.minX.rounded())),\(Int($0.1.minY.rounded()))" }
    }

    private func flick(times: Int) {
        for _ in 0..<times {
            let x: CGFloat = pad ? 0.62 : 0.5
            app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.78)).press(forDuration: 0.02, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.25)), withVelocity: .fast, thenHoldForDuration: 0)
        }
    }

    private var backButton: XCUIElement {
        app.navigationBars.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", "BackButton", "Back")).firstMatch
    }

    // MARK: Home

    /// Home scrolled down to a lower shelf shows the same shelves after a trip to Movies and back.
    func testHomeKeepsItsShelfAcrossATrip() throws {
        go("Home")
        let top = postersInView()
        flick(times: 2)
        let before = postersInView()
        XCTAssertFalse(before.isEmpty, "nothing in view on Home")
        XCTAssertNotEqual(before, top, "the flicks did not move Home (is the library loaded?)")
        shot("1-before")
        go("Movies"); XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Perf Movie ")).firstMatch.waitForExistence(timeout: 60))
        go("Home")
        let after = postersInView(); shot("2-after")
        // The same posters at the same places; one point is allowed, a position being a fraction of a point rounded to a whole one on each reading.
        let same = after.count == before.count && zip(after, before).allSatisfy { x, y in
            let p = x.components(separatedBy: " at "), q = y.components(separatedBy: " at ")
            let m = (p.last ?? "").split(separator: ",").compactMap { Int($0) }, n = (q.last ?? "").split(separator: ",").compactMap { Int($0) }
            return p[0] == q[0] && m.count == 2 && n.count == 2 && abs(m[0] - n[0]) <= 1 && abs(m[1] - n[1]) <= 1
        }
        XCTAssertTrue(same, "Home showed other content at the top of the view after a trip to Movies and back: now \(after), was \(before)")
    }

    /// A shelf nudged sideways is where it was left after a trip to Movies and back (Home is built again on iPad).
    func testHomeRowKeepsItsSidewaysPlace() throws {
        go("Home")
        let top = postersInView()
        XCTAssertFalse(top.isEmpty, "nothing in view on Home")
        // A horizontal swipe on the first poster in view moves that shelf (and only it) by a few cards.
        let first = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@", "Perf Movie ", "Perf Series ")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 30))
        first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.02, thenDragTo: first.coordinate(withNormalizedOffset: CGVector(dx: -1.6, dy: 0.5)), withVelocity: .slow, thenHoldForDuration: 0.3)
        let before = postersInView()
        XCTAssertNotEqual(before, top, "the swipe did not move a shelf")
        shot("1-before")
        go("Movies"); XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Perf Movie ")).firstMatch.waitForExistence(timeout: 60))
        go("Home")
        let after = postersInView(); shot("2-after")
        XCTAssertEqual(after, before, "a shelf moved sideways did not come back to its place after a trip to Movies and back")
    }

    /// Home stays responsive while it is read, flicked and left idle (its featured banner moves by itself): a main thread that stops idling fails here.
    func testHomeStaysResponsive() throws {
        go("Home")
        XCTAssertFalse(settled().isEmpty, "nothing in view on Home")
        for round in 1...3 {
            let start = Date()
            // Every card's place and reach, as an assistive tool reads them (cards below the screen included): this is what kept the main thread busy.
            _ = postersInView()
            flick(times: 2)
            _ = postersInView()
            for _ in 0..<2 { app.coordinate(withNormalizedOffset: CGVector(dx: 0.62, dy: 0.3)).press(forDuration: 0.02, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.62, dy: 0.85)), withVelocity: .fast, thenHoldForDuration: 0) }
            _ = screen().count
            XCTAssertLessThan(Date().timeIntervalSince(start), 120, "round \(round): the app took too long to answer, its main thread is busy")
        }
    }

    /// A title page opened from Home is still open after a trip away and back.
    func testHomeKeepsAnOpenTitlePage() throws {
        go("Home")
        settled()
        let card = try XCTUnwrap(screen().first { $0.elementType == .button && ($0.label.contains("Perf Movie ") || $0.label.contains("Perf Series ")) && $0.frame.width < 300 && $0.frame.width > 60 }, "no title on Home")
        tap(card.frame)
        XCTAssertTrue(backButton.waitForExistence(timeout: 15), "the title page did not open")
        go("Movies"); XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Perf Movie ")).firstMatch.waitForExistence(timeout: 60))
        go("Home")
        XCTAssertTrue(backButton.waitForExistence(timeout: 15), "the title page was gone after a trip away and back"); shot("page")
        backButton.tap()
        XCTAssertTrue(backButton.waitForNonExistence(timeout: 10), "Back did not close the page")
    }

    // MARK: Search

    /// The typed query, its results and an opened title page stay across a trip to Home and back.
    func testSearchKeepsTheQueryAndAPage() throws {
        go("Search")
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 15), "no search field")
        field.tap(); field.typeText("Perf Movie 1")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Perf Movie 1")).firstMatch.waitForExistence(timeout: 20), "no results")
        let before = settled(); shot("1-results")
        go("Home")
        go("Search")
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 15))
        let value = app.searchFields.firstMatch.value as? String ?? ""
        XCTAssertTrue(value.contains("Perf Movie 1"), "the query was lost: '\(value)'")
        XCTAssertEqual(Array(titlesInView(settled()).prefix(8)), Array(titlesInView(before).prefix(8)), "the results changed after a trip to Home and back"); shot("2-after")
    }

    // MARK: Library pages

    /// A Library page (Favourites) opened from Library is still open after a trip to Home and back.
    func testLibraryKeepsItsOpenPage() throws {
        go("Library")
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Favourites")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15), "no Favourites row")
        row.tap()
        XCTAssertTrue(backButton.waitForExistence(timeout: 15), "the Favourites page did not open")
        go("Home")
        go("Library")
        XCTAssertTrue(backButton.waitForExistence(timeout: 15), "the Favourites page was closed by a trip to Home and back"); shot("page")
        if pad {
            backButton.tap()
            XCTAssertTrue(backButton.waitForNonExistence(timeout: 10), "Back did not close the page")
        } else {
            // iPhone: Library is itself a page over More and keeps its own Back, so the pages are told apart by Library's rows.
            let libraryRow = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Watch Later")).firstMatch
            XCTAssertFalse(libraryRow.exists, "back on Library's own page: the Favourites page was closed by the trip")
            backButton.tap()
            XCTAssertTrue(libraryRow.waitForExistence(timeout: 10), "Back did not return to Library")
        }
    }

    // MARK: Playlists

    func testPlaylistsKeepAnOpenPage() throws {
        go("Playlists"); settled(); shot("playlists")
        let row = app.staticTexts["Perf test library"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15), "no playlist row to open; screen: \(screen().map { "\($0.elementType.rawValue):\($0.label)" }.filter { !$0.hasSuffix(":") })")
        row.tap()
        XCTAssertTrue(backButton.waitForExistence(timeout: 10), "the row opened no page"); shot("opened")
        go("Home"); go("Playlists")
        XCTAssertTrue(backButton.waitForExistence(timeout: 15), "the page was gone after a trip away and back")
    }
}
