import Testing
import Foundation
@testable import REDDY

/// Listen Now never has more than twenty rows, however much the listener has, and the rows that go first are the ones least built from what they play.
@Suite("Listen Now: at most twenty rows")
struct HomeRowCapTests {
    private func item(_ n: Int) -> HomeItem { HomeItem.make(HomePersona.track("c\(n)", "Song \(n)", artist: "Artist \(n)")) }
    private func section(_ id: String, _ kind: HomeSectionKind) -> HomeSection { HomeSection(id: id, kind: kind, title: id, reason: nil, items: (0..<6).map(item)) }

    /// The most crowded feed the engine can make: three languages with two shelves each, "like" shelves for two lead artists, genre shelves, playlists, local music and the films and people block.
    private func crowded() -> HomeFeed {
        var f = HomeFeed(seed: 1, composedAt: HomePersona.now, mode: .full)
        f.hero = HomeHero(kind: .radioIdea, item: item(900), reason: "r")
        f.continueItems = (0..<6).map(item)
        f.topTracks = (0..<7).map { HomePersona.track("t\($0)", "Top \($0)", artist: "A\($0)") }
        f.sections = [section("quickPicks", .quickPicks), section("recentlyPlayed", .recentlyPlayed), section("timeOfDay", .timeOfDay), section("madeForYou", .madeForYou), section("newForYou", .newForYou),
                      section("languageMix-a", .languageMix), section("languageFresh-a", .languageMix), section("languageMix-b", .languageMix), section("languageFresh-b", .languageMix),
                      section("languageMix-c", .languageMix), section("languageFresh-c", .languageMix), section("albumsMostPlayed", .albumsMostPlayed), section("rediscover", .rediscover),
                      section("yourDecade", .yourDecade), section("artistsYouLove", .artistsYouLove), section("recentArtists", .artistsYouLove), section("yourPlaylists", .yourPlaylists),
                      section("localMusic", .localMusic), section("playlistsForYou", .because), section("similarArtists-x", .because), section("similarSongs-x", .because), section("similarAlbums-x", .because),
                      section("similarArtists-y", .because), section("similarSongs-y", .because), section("similarAlbums-y", .because), section("genre-1", .genrePicks), section("genre-2", .genrePicks),
                      section("onRepeat", .onRepeat), section("graph", .graph)]
        return f
    }
    private func weight(_ rows: [MusicHomeRow]) -> Int { rows.reduce(0) { $0 + MusicHomeRowPlan.weight($1) } }

    @Test func theMostCrowdedFeedStillHasAtMostTwentyRows() {
        let rows = MusicHomeRowPlan.rows(for: crowded(), continueCount: 6)
        #expect(weight(rows) <= MusicHomeRowPlan.maxRows, "\(weight(rows)) rows: \(rows.map(\.id))")
        #expect(MusicHomeRowPlan.maxRows == 20)
    }

    @Test func whatIsDroppedFirstIsWhatIsLeastBuiltFromTheListening() {
        let f = crowded()
        let rows = MusicHomeRowPlan.rows(for: f, continueCount: 6)
        let kept = Set(rows.compactMap(\.sectionID))
        // the films and people block and the "found next to what you play" shelves go before anything the person plays
        #expect(!kept.contains("graph"), "the block of five shelves was kept while personal shelves were dropped: \(rows.map(\.id))")
        for personal in ["quickPicks", "recentlyPlayed", "madeForYou", "timeOfDay", "onRepeat", "albumsMostPlayed"] { #expect(kept.contains(personal), "\(personal) was dropped: \(rows.map(\.id))") }
        let dropped = Set(f.sections.map(\.id)).subtracting(kept)
        let reachOfDropped = f.sections.filter { dropped.contains($0.id) }.map { MusicHomeRowPlan.reach(of: MusicHomeRow(kind: $0.kind == .graph ? .graph : .shelf, id: "x", sectionID: $0.id), in: f) }
        let reachOfKept = f.sections.filter { kept.contains($0.id) }.map { MusicHomeRowPlan.reach(of: MusicHomeRow(kind: $0.kind == .graph ? .graph : .shelf, id: "x", sectionID: $0.id), in: f) }
        #expect((reachOfDropped.min() ?? 9) >= (reachOfKept.max() ?? 0) - 1 || reachOfDropped.isEmpty, "a more personal shelf was dropped while a less personal one stayed: dropped \(reachOfDropped), kept \(reachOfKept)")
    }

    @Test func theLeadRowsTheListAndExploreMoreAreNeverDropped() {
        let rows = MusicHomeRowPlan.rows(for: crowded(), continueCount: 6)
        let kinds = Set(rows.map(\.kind))
        for k in [MusicHomeRow.Kind.continueListening, .hero, .quickPicks, .topTracks, .exploreMore] { #expect(kinds.contains(k), "\(k) was dropped") }
    }

    @Test func theOrderOfTheRowsThatStayIsTheOrderTheEngineGave() {
        let f = crowded()
        let full = MusicHomeRowPlan.rows(for: f, continueCount: 6)
        let order = f.sections.map(\.id)
        let kept = full.compactMap(\.sectionID)
        #expect(kept == order.filter(kept.contains), "the order changed: \(kept)")
    }

    @Test func aFeedUnderTheLimitIsLeftAlone() {
        var f = crowded()
        f.sections = Array(f.sections.prefix(8))
        let rows = MusicHomeRowPlan.rows(for: f, continueCount: 6)
        #expect(rows.compactMap(\.sectionID) == f.sections.map(\.id))
    }

    @Test func noMatterWhichShelvesThereAreTheTotalIsAtMostTwentyOrOnlyTheNeverDroppedRowsRemain() {
        var rng = HomeRandom.child(of: 3, "cap")
        let all = crowded().sections
        for _ in 0..<200 {
            var f = crowded()
            f.sections = all.filter { _ in HomeRandom.sample([true, false], count: 1, weight: { _ in 1 }, using: &rng).first ?? false }
            let rows = MusicHomeRowPlan.rows(for: f, continueCount: Int.random(in: 0...6, using: &rng))
            let fixed = rows.filter { [.note, .welcome, .continueListening, .hero, .quickPicks, .topTracks, .exploreMore].contains($0.kind) }
            #expect(weight(rows) <= max(MusicHomeRowPlan.maxRows, weight(fixed)), "\(weight(rows)) rows")
        }
    }

    @Test func aRealListenerWithEverythingStaysUnderTwentyRows() {
        var s = HomePersona.heavy()
        s.languageSongs = ["telugu": (0..<12).map { var i = item(100 + $0); i.bucket = "telugu"; return i }]
        s.languageFresh = ["telugu": (0..<8).map { var i = item(200 + $0); i.bucket = "telugu"; return i }]
        s.playlistsForYou = (0..<6).map { HomeItem.make(MusicPlaylist(id: "p\($0)", providerID: "p", name: "Playlist \($0)", thumbnails: [MusicThumbnail(url: "https://art.example/p\($0).jpg")])) }
        s.adjacent = (0..<10).map { HomeItem.make(MusicArtist(id: "ra\($0)", providerID: "p", name: "Related \($0)", thumbnails: [MusicThumbnail(url: "https://art.example/ra\($0).jpg")])).adjacent(to: "Artist 0") }
        for seed in [1, 2, 3, 4, 5] as [UInt64] {
            let f = HomeEngine.compose(s, ctx: HomePersona.ctx(seed: seed))
            let rows = MusicHomeRowPlan.rows(for: f, continueCount: f.continueItems.count)
            #expect(weight(rows) <= MusicHomeRowPlan.maxRows, "seed \(seed): \(weight(rows)) rows")
        }
    }

    @Test func theGraphBlockWeighsTheShelvesItReallyDraws() {
        let f = crowded()
        let few = MusicHomeRowPlan.rows(for: f, continueCount: 6, graphShelves: 1)
        let many = MusicHomeRowPlan.rows(for: f, continueCount: 6, graphShelves: 5)
        let none = MusicHomeRowPlan.rows(for: f, continueCount: 6, graphShelves: 0)
        func w(_ r: [MusicHomeRow], _ g: Int) -> Int { r.reduce(0) { $0 + MusicHomeRowPlan.weight($1, graphShelves: g) } }
        #expect(w(few, 1) <= 20 && w(many, 5) <= 20 && w(none, 0) <= 20)
        #expect(none.compactMap(\.sectionID).count >= many.compactMap(\.sectionID).count, "a block that draws nothing took space from the shelves")
        #expect(few.compactMap(\.sectionID).count >= many.compactMap(\.sectionID).count)
        #expect(MusicHomeRowPlan.weight(MusicHomeRow(kind: .graph, id: "g"), graphShelves: nil) == MusicHomeRowPlan.graphWeight, "unknown: the most it can draw")
    }
}

