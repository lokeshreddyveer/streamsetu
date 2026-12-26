import XCTest

/// Live TV, TV Guide, Favourites, Watch Later and Collections keep what was on screen across leaving and coming back: scroll position, open pages,
/// the sort, the filter and the folder, and pages loaded while scrolling. The test copy is filled from the fixture server (700 channels with a guide)
/// and the driver's `seedmarks` command before these run.
@MainActor final class FiveScreensUITests: XCTestCase {
    private var app: XCUIApplication!
    private var pad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    /// The same launch as the other suites (intro skipped, a first-run question dismissed, the library shown): a tap before that does nothing.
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

    // MARK: doing things as a person does

    private func screen() -> [XCUIElementSnapshot] {
        func all(_ s: XCUIElementSnapshot) -> [XCUIElementSnapshot] { [s] + s.children.flatMap(all) }
        return (try? app.snapshot()).map(all) ?? []
    }
    private func tap(_ f: CGRect) { app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: f.midX, dy: f.midY)).tap() }
    private func pause(_ s: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(s)) }

    /// A destination: the sidebar row on iPad; on iPhone the bottom bar, or its row under More.
    private func go(_ name: String) {
        var s = screen()
        if pad {
            guard let row = s.first(where: { ($0.elementType == .staticText || $0.elementType == .cell) && $0.label == name && $0.frame.minX < 300 && $0.frame.width > 0 })
            else { return XCTFail("no \(name) in the sidebar") }
            return tap(row.frame)
        }
        if let small = s.first(where: { $0.elementType == .button && $0.label.hasPrefix("Show the tab bar") }) { tap(small.frame); pause(1); s = screen() }
        if name == "Library" {          // a row of the More tab; a return shows whatever More still holds
            go("More"); pause(1)
            if app.navigationBars["More"].exists { open(row: name) }
            return
        }
        guard let bar = s.filter({ $0.elementType == .button && ($0.identifier == name || $0.label == name) && $0.frame.width > 0 }).max(by: { $0.frame.minY < $1.frame.minY })
        else { return XCTFail("no \(name) button\n\(app.debugDescription)") }
        tap(bar.frame)
    }

    private func open(row name: String) {
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15), "no \(name) row")
        row.tap()
    }

    private func press(_ label: String) {
        let b = app.buttons[label].firstMatch
        XCTAssertTrue(b.waitForExistence(timeout: 10), "no \(label) button")
        b.tap()
    }

    /// A row of an open menu: the wide button with that name (the page behind may have a button with the same name).
    private func choose(_ name: String) {
        let rows = app.buttons.matching(NSPredicate(format: "label == %@", name))
        var row: XCUIElement?
        let end = Date().addingTimeInterval(5)
        while row == nil, Date() < end { row = rows.allElementsBoundByIndex.first { $0.frame.width > 200 } }
        guard let item = row else { return XCTFail("no \(name) in the menu") }
        item.tap()
    }

    private var back: XCUIElement { app.navigationBars.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", "BackButton", "Back")).firstMatch }

    /// Home and back to the same destination.
    private func trip(to name: String) { go("Home"); pause(1.5); go(name) }

    private func flick(_ times: Int) {
        for _ in 0..<times {
            let x: CGFloat = pad ? 0.65 : 0.5
            app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.75)).press(forDuration: 0.02, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.3)), withVelocity: .fast, thenHoldForDuration: 0)
        }
    }

    // MARK: what is on screen

    /// The items a finger can reach, with where they sit, in reading order. Items are buttons or text naming a fixture title, channel or collection.
    private func items() -> [(name: String, at: String)] {
        let window = app.windows.firstMatch.frame
        let left: CGFloat = pad ? 261 : 0          // the sidebar is at most 260 wide; the Guide's channel column begins at 261.5
        // One reading of the whole screen: asking element by element took too long on the Guide's grid (the test was killed). The iPhone keeps hidden
        // tabs alive and lists them, so there each candidate is also asked whether a finger can reach it.
        var found = screen().compactMap { e -> (String, CGRect)? in
            let f = e.frame
            guard e.elementType == .button || e.elementType == .staticText, f.width > 20, f.height > 8, f.minX >= left, f.maxX <= window.maxX + 1,
                  f.minY > window.minY + 90, f.maxY < window.maxY - 90,
                  let r = e.label.range(of: "Perf (Movie|Series|Live|Collection) [0-9]+", options: .regularExpression) else { return nil }
            return (String(e.label[r]), f)
        }.sorted { ($0.1.minY, $0.1.minX) < ($1.1.minY, $1.1.minX) }
        if !pad {
            found = Array(found.lazy.filter { c in
                self.app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", c.0)).allElementsBoundByIndex.contains { $0.frame == c.1 && $0.isHittable }
            }.prefix(8))
        }
        return found.prefix(8).map { ($0.0, "\(Int($0.1.minX.rounded())),\(Int($0.1.minY.rounded()))") }
    }

    /// The view once it has stopped changing (two equal reads in a row).
    private func view(limit: TimeInterval = 25) -> [String] {
        func read() -> [String] { items().map { "\($0.name) at \($0.at)" } }
        var last = read(), same = 0
        let end = Date().addingTimeInterval(limit)
        while Date() < end {
            pause(0.5)
            let now = read()
            if now == last, !now.isEmpty { same += 1; if same >= 2 { return now } } else { same = 0; last = now }
        }
        return last
    }

    /// The same items at the same places. One point is allowed: a position is a fraction of a point rounded to a whole one on each reading.
    private func assertSame(_ after: [String], _ before: [String], _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        func parts(_ v: String) -> (String, Int, Int) {
            let p = v.components(separatedBy: " at "); let xy = (p.last ?? "").split(separator: ",").compactMap { Int($0) }
            return (p[0], xy.first ?? -999, xy.last ?? -999)
        }
        let same = after.count == before.count && zip(after, before).allSatisfy { a, b in let x = parts(a), y = parts(b); return x.0 == y.0 && abs(x.1 - y.1) <= 1 && abs(x.2 - y.2) <= 1 }
        XCTAssertTrue(same, "\(message): now \(after), was \(before)", file: file, line: line)
    }

    private func names(_ view: [String]) -> [String] { view.map { String($0.prefix(while: { $0 != "@" }).components(separatedBy: " at ")[0]) } }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }

    /// Scrolls, leaves for Home, comes back: the same items at the same places.
    private func scrollAndReturn(_ destination: String, flicks: Int, what: String, file: StaticString = #filePath, line: UInt = #line) {
        let top = view()
        flick(flicks)
        let before = view(); shot("\(what)-before")
        XCTAssertFalse(before.isEmpty, "\(what): nothing on screen", file: file, line: line)
        XCTAssertNotEqual(before, top, "\(what): the flicks did not move the list", file: file, line: line)
        trip(to: destination)
        let after = view(); shot("\(what)-after")
        assertSame(after, before, "\(what): not where it was left after a trip to Home", file: file, line: line)
    }

    private func openLibraryPage(_ name: String) {
        go("Library")
        open(row: name)
        XCTAssertFalse(view().isEmpty, "\(name) is empty: seed the marks first")
    }

    /// A title opened from the list and closed again leaves the list where it was.
    private func openAndClose(what: String) {
        let before = view()
        guard let first = items().first else { return XCTFail("\(what): nothing to open") }
        let xy = first.at.split(separator: ",").compactMap { Double($0) }
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: xy[0] + 30, dy: xy[1] + 30)).tap()
        let pageBack = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Play")).firstMatch
        XCTAssertTrue(pageBack.waitForExistence(timeout: 20), "\(what): the title page did not open")
        back.tap()
        assertSame(view(), before, "\(what): the list moved after opening a title and going back")
    }

    private func sortAndReturn(_ destination: String, what: String) {
        press("Sort"); choose("Title A–Z")
        let sorted = view()
        var seenNames = Set<String>()          // a card is listed twice (its button and its caption): once each, in reading order
        let order = names(sorted).filter { $0.hasPrefix("Perf Movie") && seenNames.insert($0).inserted }
        XCTAssertEqual(order, order.sorted(), "\(what): not in title order")
        flick(2)
        let before = view()
        trip(to: destination)
        assertSame(view(), before, "\(what): the sorted list was not kept")
    }

    // MARK: Favourites, Watch Later

    func testFavouritesKeepTheirPlace() throws {
        openLibraryPage("Favourites")
        scrollAndReturn("Library", flicks: 3, what: "favourites")
        openAndClose(what: "favourites")
    }

    func testFavouritesKeepTheirSort() throws {
        openLibraryPage("Favourites")
        sortAndReturn("Library", what: "favourites")
    }

    func testWatchLaterKeepsItsPlace() throws {
        openLibraryPage("Watch Later")
        scrollAndReturn("Library", flicks: 3, what: "watch-later")
        openAndClose(what: "watch-later")
    }

    func testWatchLaterKeepsItsSort() throws {
        openLibraryPage("Watch Later")
        sortAndReturn("Library", what: "watch-later")
    }

    // MARK: Collections

    func testCollectionListKeepsItsPlace() throws {
        openLibraryPage("Collections")
        scrollAndReturn("Library", flicks: 1, what: "collections")
    }

    func testAnOpenCollectionKeepsItsPlace() throws {
        openLibraryPage("Collections")
        open(row: "Perf Collection 01")
        XCTAssertFalse(view().isEmpty, "the collection is empty")
        scrollAndReturn("Library", flicks: 3, what: "collection")
        back.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Perf Collection")).firstMatch.waitForExistence(timeout: 10), "Back did not return to the collections")
    }

    // MARK: Live TV

    /// Every channel as tiles (a phone remembers both choices between launches, so they are set, not assumed).
    private func openAllChannels() {
        go("Live TV")
        XCTAssertTrue(app.buttons["TV Guide"].waitForExistence(timeout: 20), "Live TV did not open")
        if app.buttons["Show all channels"].exists { press("Show all channels") }
        if app.buttons["Show as tiles"].exists { press("Show as tiles") }
        XCTAssertFalse(view().isEmpty, "no channels: seed the fixture library first")
    }

    func testLiveKeepsItsPlace() throws {
        openAllChannels()
        scrollAndReturn("Live TV", flicks: 3, what: "live")
    }

    /// Scrolled past the first page of 300 (the next pages load while scrolling), then away and back.
    func testLiveKeepsPagesLoadedWhileScrolling() throws {
        openAllChannels()
        func highest() -> Int { items().compactMap { Int($0.name.split(separator: " ").last ?? "") }.max() ?? 0 }
        var tries = 0
        while highest() <= 320, tries < 30 { flick(4); tries += 1 }
        XCTAssertGreaterThan(highest(), 320, "the second page never arrived")
        let before = view(); shot("live-page2-before")
        trip(to: "Live TV")
        let after = view(); shot("live-page2-after")
        assertSame(after, before, "live: a place beyond the first page was not kept")
    }

    func testLiveKeepsTheFavouritesFilter() throws {
        openAllChannels()
        press("Favourites only")
        let filtered = view()
        XCTAssertTrue(names(filtered).allSatisfy { Int($0.split(separator: " ").last ?? "") ?? 999 <= 700 }, "unexpected rows")
        flick(1)
        let before = view()
        trip(to: "Live TV")
        assertSame(view(), before, "live: the favourites filter or its place was not kept")
        press("Favourites only")          // leave the screen as it was found
    }

    func testLiveKeepsTheChosenFolder() throws {
        openAllChannels()
        if pad {
            guard let row = screen().filter({ ($0.elementType == .staticText || $0.elementType == .button || $0.elementType == .cell) && $0.label == "Perf Channels B" && $0.frame.width > 0 }).min(by: { $0.frame.minX < $1.frame.minX })
            else { return XCTFail("no folder column") }
            tap(row.frame)
        } else {
            press("Folders"); choose("Perf Channels B")
        }
        func inFolderB(_ v: [String]) -> Bool { !v.isEmpty && names(v).allSatisfy { (Int($0.split(separator: " ").last ?? "") ?? 0) % 5 == 1 } }
        XCTAssertTrue(inFolderB(view()), "the folder was not applied: \(view())")
        flick(2)
        let before = view()
        trip(to: "Live TV")
        let after = view()
        XCTAssertTrue(inFolderB(after), "live: the folder was lost: \(after)")
        assertSame(after, before, "live: the folder's place was not kept")
    }

    // MARK: TV Guide

    private func openGuide() {
        if pad { go("Guide") } else { go("Live TV"); press("TV Guide") }
        XCTAssertTrue(app.buttons["Which channels"].waitForExistence(timeout: 20), "the guide did not open")
        XCTAssertFalse(view().isEmpty, "the guide shows no channel; elements read \(screen().count), named: \(screen().filter { $0.label.contains("Perf Live") }.prefix(5).map { "\($0.elementType.rawValue) \($0.label.prefix(40)) \($0.frame)" })")
    }
    private var guideTab: String { pad ? "Guide" : "Live TV" }

    func testGuideKeepsItsPlace() throws {
        openGuide()
        scrollAndReturn(guideTab, flicks: 3, what: "guide")
    }

    func testGuideKeepsTheChosenChannels() throws {
        openGuide()
        press("Which channels"); choose("Favourites")
        XCTAssertFalse(view().isEmpty, "no favourite channels in the guide")
        flick(1)
        let before = view()
        trip(to: guideTab)
        assertSame(view(), before, "guide: the chosen channels or the place was not kept")
    }
}
