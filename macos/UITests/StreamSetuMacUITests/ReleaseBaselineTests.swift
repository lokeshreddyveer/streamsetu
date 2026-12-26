import XCTest
import CoreGraphics

/// A baseline for a RELEASE build on a large library that is already in a throwaway data folder (STREAMSETU_TEST_DATA). Frame timing comes from Instruments
/// (Animation Hitches attached from outside); this test only drives the app and writes marker lines (`name uptime epoch`) to hitch-marks.txt in the output folder.
/// The grid is scrolled with scroll-wheel events posted from this runner into the app's window, so no accessibility query touches the grid while it is measured
/// (the runner's own element queries over tens of thousands of tiles distort the numbers).
final class ReleaseBaselineTests: PerfCase {
    /// This run records a baseline; it reports every window and does not fail on the usual budgets.
    override var hitchBudget: Double { 10_000 }
    override var longestStallBudgetMs: Double { 10_000 }
    private var marks: URL { Self.outDir.appendingPathComponent("hitch-marks.txt") }

    private func mark(_ name: String) {
        let line = "\(name) \(ProcessInfo.processInfo.systemUptime) \(Date().timeIntervalSince1970)\n"
        if let h = try? FileHandle(forWritingTo: marks) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
        else { try? line.write(to: marks, atomically: true, encoding: .utf8) }
    }

    private func wait(_ seconds: Double) {
        let e = expectation(description: "wait"); e.isInverted = true
        wait(for: [e], timeout: seconds)
    }

    private func scrollWindow(_ frame: CGRect, rounds: Int) {
        let p = CGPoint(x: frame.minX + frame.width * 0.6, y: frame.minY + frame.height * 0.6)
        CGWarpMouseCursorPosition(p)
        for _ in 0..<rounds {
            for dir in [-1, 1] {
                for _ in 0..<80 {
                    let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(dir * 45), wheel2: 0, wheel3: 0)
                    e?.location = p; e?.post(tap: .cghidEventTap)
                    usleep(8000)
                }
            }
        }
    }

    func testHomeIdleThenMoviesScroll() throws {
        try? "".write(to: marks, atomically: true, encoding: .utf8)
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 30))
        wait(Double(Self.env["STREAMSETU_UITEST_SETTLE_SECONDS"] ?? "30") ?? 30)
        openTab("Home")
        scenario("home idle 30 s") { wait(30) }
        openTab("Movies")
        wait(3)
        let frame = window.frame
        scenario("movies scroll") { scrollWindow(frame, rounds: 4) }
        wait(2)
        openTab("Series"); wait(3)
        scenario("series scroll") { scrollWindow(frame, rounds: 4) }
        wait(2)
        assertAlive("baseline")
    }
}
