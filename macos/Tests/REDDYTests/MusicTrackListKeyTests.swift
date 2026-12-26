import Foundation
import Testing
@testable import REDDY

@MainActor @Suite("Track list cache key") struct MusicTrackListKeyTests {
    private func tracks(_ n: Int) -> [MusicTrack] { (0..<n).map { MusicTrack(id: "s\($0)", providerID: "p", title: "Song \($0)", durationMs: 1000, artists: []) } }
    private func key(_ t: [MusicTrack]) -> String { MusicTrackListCache.key(tracks: t, filter: "", ordering: .init(), presorted: true) }

    @Test func aChangeInTheMiddleOfALongListChangesTheKey() {
        for n in [4_000, 6_000, 30_000] {
            var t = tracks(n)
            let before = key(t)
            t.swapAt(n / 2 + 1, n / 2 + 2)           // a reorder between two sampled places (the old sampling never saw it above 5,000 rows)
            #expect(key(t) != before, "n = \(n)")
            t = tracks(n); t[n / 2 + 3] = MusicTrack(id: "other", providerID: "p", title: "x", durationMs: 1, artists: [])
            #expect(key(t) != before, "n = \(n) replaced")
        }
    }

    @Test func theSameListGivesTheSameKey() { #expect(key(tracks(6_000)) == key(tracks(6_000))) }
}
