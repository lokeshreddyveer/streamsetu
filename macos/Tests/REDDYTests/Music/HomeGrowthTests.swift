import Testing
import Foundation
@testable import REDDY

/// Listen Now is made only from what the person plays: as the history grows, shelves and auto playlists (the "Made for you" mixes) appear, and every one of them is built from their own plays.
@Suite("Listen Now: it grows with the listening history")
struct HomeGrowthTests {
    /// A made-up listener: 60 songs by 12 artists in two writing systems, played with a taste (a few songs far more than the rest), one play every few hours, the newest first.
    private func listener(plays n: Int, likes: Int = 0, seed: UInt64 = 11) -> HomeSignals {
        var rng = HomeRandom.child(of: seed, "growth")
        // two writing systems; a real artist has many songs, so a few artists carry the listening
        let songs: [MusicTrack] = (0..<72).map { i in
            let latin = i % 3 != 0
            let title = latin ? "Song \(i)" : "పాట \(i)"
            return HomePersona.track("g\(i)", title, artist: latin ? "Artist \(i % 4)" : "కళాకారుడు \(i % 2)", album: "Album \(i % 9)")
        }
        // a taste: weight falls with the song's place, so a few songs are played most
        let weights = songs.indices.map { 1.0 / Double($0 + 3) }
        var s = HomeSignals()
        for k in 0..<n {
            let t = HomeRandom.sample(Array(zip(songs, weights)), count: 1, weight: { $0.1 }, using: &rng).first?.0 ?? songs[0]
            s.history.append(HomePersona.play(t, daysAgo: Double(n - k) * 0.15))
        }
        s.history.sort { $0.at > $1.at }
        s.liked = Array(songs.prefix(likes))
        return s
    }
    private func compose(_ s: HomeSignals) -> HomeFeed { HomeEngine.compose(s, ctx: HomePersona.ctx(seed: 5)) }
    private func mixes(_ f: HomeFeed) -> [HomeItem] { f.sections.first { $0.id == "madeForYou" }?.items ?? [] }
    private let sizes = [0, 1, 3, 6, 10, 20, 40, 80, 150, 300, 600, 1200]

    @Test func aNewListenerHasNoAutoPlaylistsAndTheyAppearAsTheyListen() {
        var firstMix: Int?
        for n in sizes {
            let f = compose(listener(plays: n))
            print("LIVE growth \(n) plays: mode \(f.mode), \(f.sections.count) shelves, mixes \(mixes(f).map(\.title))")
            if !mixes(f).isEmpty, firstMix == nil { firstMix = n }
        }
        #expect(mixes(compose(listener(plays: 0))).isEmpty, "a mix for someone who has played nothing")
        #expect(firstMix != nil, "no auto playlist even after 1200 plays")
        #expect((firstMix ?? 9999) <= 20, "the first auto playlist waited until \(firstMix ?? -1) plays")
    }

    @Test func theNumberOfAutoPlaylistsGrowsWithTheHistory() {
        let counts = sizes.map { mixes(compose(listener(plays: $0))).count }
        print("LIVE growth mixes by plays \(sizes): \(counts)")
        #expect(counts.last! > counts[sizes.firstIndex(of: 10)!], "1200 plays gave no more auto playlists than 10")
        // never fewer than the step before, except by one (a new mix can make an older one too alike to keep)
        for (a, b) in zip(counts, counts.dropFirst()) { #expect(b >= a - 1, "auto playlists fell from \(a) to \(b) as the history grew: \(counts)") }
        #expect(counts.allSatisfy { $0 <= HomeMixes.limit })
    }

    @Test func theNumberOfDifferentShelvesGrowsWithTheHistory() {
        let kinds = sizes.map { Set(compose(listener(plays: $0)).sections.map(\.kind)).count }
        print("LIVE growth distinct shelf kinds by plays \(sizes): \(kinds)")
        #expect(kinds.last! > kinds[sizes.firstIndex(of: 6)!], "a listener of 1200 plays sees no more kinds of shelf than one of 6")
        for (a, b) in zip(kinds, kinds.dropFirst()) { #expect(b >= a - 2, "shelf kinds fell from \(a) to \(b): \(kinds)") }
    }

    @Test(arguments: [20, 80, 300, 1200])
    func everyAutoPlaylistIsBuiltFromWhatThePersonPlayed(_ n: Int) {
        let s = listener(plays: n, likes: 12)
        // what the person played or liked: a liked song counts even if it was never played
        let played = Set(s.history.map { HomeKeys.recording($0.track) } + s.liked.map { HomeKeys.recording($0) })
        for m in mixes(compose(s)) {
            let tracks = m.mixTracks
            #expect(tracks.count >= HomeMixes.minTracks && tracks.count <= HomeMixes.size, "\(m.title): \(tracks.count) songs")
            #expect(tracks.allSatisfy { played.contains(HomeKeys.recording($0)) }, "\(m.title): a song the person never played")
            #expect(Set(tracks.map { HomeKeys.recording($0) }).count == tracks.count, "\(m.title): a song twice")
            // a mix by one artist (an "<artist> mix", or a listener of one artist) is all that artist's; every other mix keeps to the per-artist limit
            let byArtist = Dictionary(grouping: tracks, by: { HomeKeys.firstArtist($0) })
            if byArtist.count > 1 { #expect((byArtist.values.map(\.count).max() ?? 0) <= HomeDiversity.mixMaxPerArtist, "\(m.title): \(byArtist.values.map(\.count).max() ?? 0) songs by one artist") }
            #expect(!m.title.isEmpty && !m.subtitle.isEmpty)
        }
    }

    @Test func aMixPerStrongArtistAndOnePerLanguageAppearOnceThereIsEnoughOfThem() {
        let f = compose(listener(plays: 600))
        let ids = mixes(f).map(\.id)
        print("LIVE growth mixes at 600 plays: \(ids)")
        #expect(ids.contains { $0.contains("daily") })
        #expect(ids.contains { $0.contains("artist-") }, "no mix for a favourite artist: \(ids)")
        #expect(ids.contains { $0.contains("group-") }, "no mix for the second writing system: \(ids)")
    }

    @Test func theFavouritesMixAppearsWhenEnoughSongsAreLiked() {
        #expect(!mixes(compose(listener(plays: 300, likes: 3))).contains { $0.id.contains("favourites") }, "a favourites mix of three songs")
        #expect(mixes(compose(listener(plays: 300, likes: 20))).contains { $0.id.contains("favourites") })
    }

    @Test func theSameHistoryGivesTheSamePlaylistsAndAnotherVisitDrawsAgain() {
        let s = listener(plays: 300)
        #expect(mixes(compose(s)).map(\.id) == mixes(compose(s)).map(\.id))
        let a = mixes(HomeEngine.compose(s, ctx: HomePersona.ctx(seed: 1))).first?.mixTracks.map(\.uid)
        let b = mixes(HomeEngine.compose(s, ctx: HomePersona.ctx(seed: 2))).first?.mixTracks.map(\.uid)
        #expect(a != nil && a != b, "a new visit drew the same songs")
    }
}
