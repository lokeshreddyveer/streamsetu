import Testing
import Foundation
@testable import REDDY

/// The Continue listening row: the song in the player, then the last songs really heard, once each.
@Suite("Listen Now: continue listening")
struct HomeContinueListeningTests {
    private let now = HomePersona.now
    private func t(_ id: String) -> MusicTrack { HomePersona.track(id, "Song \(id)", artist: "Artist \(id)") }
    private func play(_ id: String, hoursAgo: Double, share: Double = 0.9) -> PlayRecord {
        let track = t(id)
        return PlayRecord(track: track, at: now.addingTimeInterval(-hoursAgo * 3600), playedMs: Int64(Double(track.durationMs) * share))
    }
    private func ids(_ h: [PlayRecord], current: MusicTrack? = nil, limit: Int = 12) -> [String] {
        HomeEngine.continueItems(history: h, current: current, now: now, limit: limit).compactMap { $0.track?.id }
    }

    @Test func theLastSongsHeardComeNewestFirstOnceEach() {
        let h = [play("a", hoursAgo: 1), play("b", hoursAgo: 2), play("a", hoursAgo: 3), play("c", hoursAgo: 4)]
        #expect(ids(h) == ["a", "b", "c"])
    }

    @Test func theSongInThePlayerComesFirstAndIsNotRepeated() {
        let h = [play("a", hoursAgo: 1), play("b", hoursAgo: 2)]
        #expect(ids(h, current: t("b")) == ["b", "a"])
    }

    @Test func aSkipIsNotSomethingToContinue() {
        let h = [play("skip", hoursAgo: 1, share: 0.1), play("a", hoursAgo: 2)]
        #expect(ids(h) == ["a"])
    }

    @Test func aPlayDatedInTheFutureNeverLeadsTheRow() {
        let h = [play("future", hoursAgo: -48), play("a", hoursAgo: 1), play("b", hoursAgo: 2)]
        #expect(ids(h) == ["a", "b"], "a play from a wrong clock led the row")
    }

    @Test func aPlayAMinuteAheadIsStillAllowedForSmallClockDrift() {
        #expect(ids([play("drift", hoursAgo: -0.01), play("a", hoursAgo: 1)]) == ["drift", "a"])
    }

    @Test func theRowIsCappedAndEmptyForNoHistory() {
        let h = (0..<40).map { play("s\($0)", hoursAgo: Double($0) + 1) }
        #expect(ids(h, limit: 12).count == 12)
        #expect(ids([]).isEmpty)
    }

    @Test func theComposedPageUsesTheSameRule() {
        var s = HomeSignals()
        s.history = [play("future", hoursAgo: -72), play("a", hoursAgo: 1), play("b", hoursAgo: 2)]
        let f = HomeEngine.compose(s, ctx: HomePersona.ctx())
        #expect(f.continueItems.compactMap { $0.track?.id } == ["a", "b"])
    }
}
