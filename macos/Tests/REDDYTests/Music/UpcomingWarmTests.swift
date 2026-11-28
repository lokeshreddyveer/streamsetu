import Testing
import Foundation
@testable import REDDY

/// The songs after the playing one are looked up before their turn, so an album, a playlist or the queue moves from one song to the next without a wait.
struct UpcomingWarmTests {
    private func songs(_ n: Int) -> [MusicTrack] { (0..<n).map { MusicTrack(id: "t\($0)", providerID: "ytmusic", title: "Song \($0)", durationMs: 200_000, artists: []) } }

    @Test func warmsTheSongsAfterTheNextOne() {
        let q = songs(8)
        // Playing song 0: song 1 is loaded for the gapless change, so 2, 3 and 4 are warmed.
        #expect(MusicUpcomingWarm.targets(queue: q, index: 0).map(\.id) == ["t2", "t3", "t4"])
        #expect(MusicUpcomingWarm.targets(queue: q, index: 3).map(\.id) == ["t5", "t6", "t7"])
    }

    @Test func nearTheEndOfTheQueueItWarmsWhatIsLeft() {
        let q = songs(5)
        #expect(MusicUpcomingWarm.targets(queue: q, index: 2).map(\.id) == ["t4"])
        #expect(MusicUpcomingWarm.targets(queue: q, index: 3).isEmpty)
        #expect(MusicUpcomingWarm.targets(queue: q, index: 4).isEmpty)
    }

    @Test func nothingIsWarmedWithoutAPlayingSongOrWithAZeroLimit() {
        #expect(MusicUpcomingWarm.targets(queue: songs(6), index: nil).isEmpty)
        #expect(MusicUpcomingWarm.targets(queue: songs(6), index: 0, limit: 0).isEmpty)
        #expect(MusicUpcomingWarm.targets(queue: [], index: 0).isEmpty)
    }

    @Test func blockedSongsAreSkippedAndTheNextOnesTakeTheirPlace() {
        let q = songs(8)
        let got = MusicUpcomingWarm.targets(queue: q, index: 0, isBlocked: { $0.id == "t3" }).map(\.id)
        #expect(got == ["t2", "t4", "t5"])
    }
}
