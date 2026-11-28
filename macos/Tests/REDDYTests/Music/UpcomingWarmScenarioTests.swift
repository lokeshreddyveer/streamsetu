import Testing
import Foundation
@testable import REDDY

/// Look-ahead in different listening situations: an album, a long playlist, a short queue, a queue with blocked songs.
struct UpcomingWarmScenarioTests {
    private func songs(_ n: Int) -> [MusicTrack] {
        (0..<n).map { i in MusicTrack(id: "t\(i)", providerID: "ytmusic", title: "Song \(i)", durationMs: 200_000, artists: []) }
    }

    @Test func anAlbumOfTwelveWarmsThreeAtATimeAsItPlays() {
        let album = songs(12)
        var warmed: [[String]] = []
        for playing in 0..<12 { warmed.append(MusicUpcomingWarm.targets(queue: album, index: playing).map(\.id)) }
        #expect(warmed[0] == ["t2", "t3", "t4"])
        #expect(warmed[5] == ["t7", "t8", "t9"])
        #expect(warmed[8] == ["t10", "t11"])
        #expect(warmed[9] == ["t11"])          // playing the 10th song: the 11th is the loaded next one, only the 12th is left to warm
        #expect(warmed[10].isEmpty && warmed[11].isEmpty)
        #expect(warmed.allSatisfy { $0.count <= MusicUpcomingWarm.ahead })
    }

    @Test func aTwoSongQueueWarmsNothingBecauseTheNextIsAlreadyLoaded() {
        #expect(MusicUpcomingWarm.targets(queue: songs(2), index: 0).isEmpty)
        #expect(MusicUpcomingWarm.targets(queue: songs(3), index: 0).map(\.id) == ["t2"])
    }

    @Test func aHugePlaylistStillWarmsOnlyAFew() {
        let big = songs(5_000)
        #expect(MusicUpcomingWarm.targets(queue: big, index: 2_500).count == MusicUpcomingWarm.ahead)
    }

    @Test func aPointerOutsideTheQueueIsHarmless() {
        #expect(MusicUpcomingWarm.targets(queue: songs(4), index: 40).isEmpty)
        #expect(MusicUpcomingWarm.targets(queue: songs(4), index: -1).map(\.id) == ["t1", "t2", "t3"])
    }
}
