import Testing
import Foundation
import CoreFoundation
@testable import REDDY

@Suite("Music perf probe: the meter") struct MusicPerfMeterTests {
    @Test func aLongPassIsASlowMomentAndAMarkFinishesWhenTheThreadGoesIdle() {
        let m = MusicPerfMeter()
        m.mark(.pageOpen, "Library", now: 100.000)
        m.tick(afterWaiting: true, now: 100.010)
        m.tick(afterWaiting: false, now: 100.090)                       // an 80 ms pass: over the 50 ms line
        let done = m.takeCompleted()
        #expect(done.map(\.kind) == [.slowMoment, .pageOpen])
        #expect(done[0].label == "Library" && abs(done[0].ms - 80) < 0.001)
        #expect(abs(done[1].ms - 90) < 0.001, "the page opened 90 ms after it was asked for")
        #expect(m.takeCompleted().isEmpty, "samples are handed over once")
    }

    @Test func aShortPassIsNotRecordedAndAMarkOnlyFinishesAtIdle() {
        let m = MusicPerfMeter()
        m.tick(afterWaiting: true, now: 10.000)
        m.mark(.playPress, "Song", now: 10.001)
        m.tick(afterWaiting: false, now: 10.020)
        let done = m.takeCompleted()
        #expect(done.map(\.kind) == [.playPress])
    }

    @Test func slowMomentMarksAreIgnoredAndPendingIsCapped() {
        let m = MusicPerfMeter()
        m.mark(.slowMoment, "x", now: 1)
        for i in 0..<20 { m.mark(.pageOpen, "p\(i)", now: 1) }
        m.tick(afterWaiting: false, now: 1.01)
        #expect(m.takeCompleted().count == 8, "eight pending at most, and a slow-moment mark is not a mark")
    }

    @Test func theFinishedBufferNeverGrowsWithoutAReader() {
        let m = MusicPerfMeter()
        for i in 0..<(MusicPerfProbe.capacity + 100) {
            m.mark(.pageOpen, "p\(i)", now: Double(i))
            m.tick(afterWaiting: false, now: Double(i) + 0.001)
        }
        #expect(m.takeCompleted().count == MusicPerfProbe.capacity)
    }

    @Test func resetDropsWhatWasInFlight() {
        let m = MusicPerfMeter()
        m.mark(.pageOpen, "x", now: 1); m.tick(afterWaiting: true, now: 1)
        m.reset()
        m.tick(afterWaiting: false, now: 2)
        #expect(m.takeCompleted().isEmpty)
    }

    @Test func theCallbackCostIsMeasuredAndSmall() {
        let m = MusicPerfMeter()
        let n = 200_000
        let t0 = CFAbsoluteTimeGetCurrent()
        for i in 0..<n { m.tick(afterWaiting: i % 2 == 0, now: CFAbsoluteTimeGetCurrent()) }
        let perCallMicros = (CFAbsoluteTimeGetCurrent() - t0) / Double(n) * 1_000_000
        print("MusicPerfMeter.tick: \(String(format: "%.3f", perCallMicros)) microseconds per call (Debug build, \(n) calls)")
        #expect(perCallMicros < 50, "a Debug-build callback stays far below a frame (16,700 microseconds)")
    }

    @Test func theMeterIsUsableFromManyThreadsAtOnce() async {
        let m = MusicPerfMeter()
        await withTaskGroup(of: Void.self) { g in
            for t in 0..<8 { g.addTask { for i in 0..<2000 { m.tick(afterWaiting: i % 2 == 0, now: Double(i)); if i % 50 == 0 { m.mark(.pageOpen, "t\(t)", now: Double(i)) } } } }
        }
        #expect(m.passCount == 8 * 2000)
    }
}

/// These use the real main run loop. The crash this guards against happened only inside a real run-loop callout, so a mocked observer could not have caught it.
@Suite("Music perf probe: the real run loop") @MainActor struct MusicPerfProbeRunLoopTests {
    /// Lets the main run loop turn until `condition` holds (or three seconds pass): a condition, not a guessed delay.
    func spin(until condition: () -> Bool) async {
        let end = Date().addingTimeInterval(3)
        while !condition(), Date() < end { try? await Task.sleep(nanoseconds: 5_000_000) }
    }

    @Test func aProbeThatWasNeverStartedSeesNothing() async {
        let p = MusicPerfProbe()
        #expect(!p.isRunning && p.registrations == 0)
        try? await Task.sleep(nanoseconds: 60_000_000)
        #expect(p.passCount == 0 && p.samples.isEmpty, "disabled means no observer and no callbacks")
    }

    @Test func startRegistersOneObserverEvenWhenCalledAgain() async {
        let p = MusicPerfProbe()
        p.start(); p.start(); p.start()
        defer { p.stop() }
        #expect(p.isRunning && p.registrations == 1)
        await spin { p.passCount >= 3 }
        #expect(p.passCount >= 3, "the callback really ran on the main run loop")
    }

    @Test func aMarkedActionIsMeasuredByTheRealCallbackAndReadBackOutsideIt() async {
        let p = MusicPerfProbe()
        p.start(); defer { p.stop() }
        p.mark(.pageOpen, "Test page")
        await spin { p.passCount >= 2 }
        p.refresh()
        let s = p.samples.first { $0.kind == .pageOpen && $0.label == "Test page" }
        #expect(s != nil && (s?.ms ?? -1) >= 0 && (s?.ms ?? 1e9) < 3000)
        #expect(p.report().contains("Page opens: 1 measured"))
    }

    @Test func manyRunLoopPassesInARowDoNotCrashOrLoseCount() {
        let p = MusicPerfProbe()
        p.start(); defer { p.stop() }
        let before = p.passCount
        // A mode with nothing to wait on returns at once without notifying anyone, so keep one idle timer in it.
        let idle = Timer(timeInterval: 3600, repeats: true) { _ in }
        RunLoop.main.add(idle, forMode: .default)
        defer { idle.invalidate() }
        // Drives the real observer callback hundreds of times, back to back, from the main thread. A pass that really waits (a millisecond here) notifies the observer twice.
        for _ in 0..<400 { _ = CFRunLoopRunInMode(.defaultMode, 0.001, false) }
        #expect(p.passCount >= before + 400, "every wait notified the observer (before and after waiting)")
    }

    @Test func stopRemovesTheObserverAndNothingMoreArrives() async {
        let p = MusicPerfProbe()
        p.start()
        p.mark(.playPress, "before stop")
        p.stop()
        p.stop()                                                 // twice is fine
        let after = p.passCount
        #expect(!p.isRunning)
        try? await Task.sleep(nanoseconds: 120_000_000)
        #expect(p.passCount == after, "no callback reaches the meter once stopped")
        p.refresh()
        #expect(p.samples.isEmpty, "what was in flight when it stopped is dropped")
    }

    @Test func startAfterStopRegistersAgainAndWorks() async {
        let p = MusicPerfProbe()
        p.start(); p.stop(); p.start()
        defer { p.stop() }
        #expect(p.registrations == 2 && p.isRunning)
        let before = p.passCount
        await spin { p.passCount > before + 1 }
        #expect(p.passCount > before)
    }

    @Test func stoppingWhileCallbacksAreBusyIsSafe() async {
        let p = MusicPerfProbe()
        p.start()
        let spinner = Task { @MainActor in for _ in 0..<500 { p.mark(.pageOpen, "busy"); try? await Task.sleep(nanoseconds: 200_000) } }
        try? await Task.sleep(nanoseconds: 20_000_000)
        p.stop()
        await spinner.value
        p.refresh()
        #expect(!p.isRunning)
    }

    @Test func clearEmptiesEverything() async {
        let p = MusicPerfProbe()
        p.start(); defer { p.stop() }
        p.mark(.pageOpen, "x")
        await spin { p.passCount >= 2 }
        p.refresh()
        p.clear()
        #expect(p.samples.isEmpty)
        #expect(p.report().contains("Page opens: 0 measured"))
    }
}
