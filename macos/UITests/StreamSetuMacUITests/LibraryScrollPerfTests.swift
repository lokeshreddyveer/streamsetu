import XCTest

/// Scrolling the Movies grid and the Live TV list over a large fixture library (start the run with STREAMSETU_FIXTURE_MOVIES=6000 so the playlist has thousands of movies).
/// Run: STREAMSETU_FIXTURE_MOVIES=6000 UITests/run-mac-uitests.sh -only-testing:StreamSetuMacUITests/LibraryScrollPerfTests
final class LibraryScrollPerfTests: PerfCase {
    /// STREAMSETU_UITEST_SETTLE_SECONDS: with a real provider, how long to let the first import and background work finish before measuring (0 measures during the import).
    private func settle() {
        guard let n = Double(Self.env["STREAMSETU_UITEST_SETTLE_SECONDS"] ?? ""), n > 0 else { return }
        let e = expectation(description: "settle"); e.isInverted = true
        wait(for: [e], timeout: n)
    }

    private func scrollArea() throws -> XCUIElement {
        let area = app.scrollViews.firstMatch
        guard area.waitForExistence(timeout: 10) else { throw XCTSkip("no scroll area found") }
        return area
    }

    func testScrollMoviesGridDownAndUp() throws {
        openTab("Movies")
        settle()
        let area = try scrollArea()
        scenario("scroll movies grid") {
            for _ in 0..<10 { area.scroll(byDeltaX: 0, deltaY: -600) }
            for _ in 0..<10 { area.scroll(byDeltaX: 0, deltaY: 600) }
        }
    }

    func testScrollLiveTVListDownAndUp() throws {
        openTab("Live TV")
        settle()
        let area = try scrollArea()
        scenario("scroll live list") {
            for _ in 0..<10 { area.scroll(byDeltaX: 0, deltaY: -600) }
            for _ in 0..<10 { area.scroll(byDeltaX: 0, deltaY: 600) }
        }
    }
}
