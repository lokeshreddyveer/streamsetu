import Testing
import Foundation
@testable import REDDY

/// The song rows of Listen Now, as the page draws them: which rows exist for a listener of each size, in what order, holding only what they say, with no song twice, and what is left when songs are blocked, the Mac is offline
/// or the profile is locked. The order comes from `MusicHomeRowPlan`, the same function the page draws from, so these tests read the page's own rule.
@Suite("Listen Now: the song rows")
struct HomeSongRowsTests {
    private func listener(songs: Int, artists: Int = 6, plays: Int = 1, span: Double = 20) -> HomeSignals {
        var s = HomeSignals()
        let tracks = (0..<songs).map { HomePersona.track("t\($0)", "Song \($0)", artist: "Artist \($0 % max(artists, 1))", album: "Album \($0 % max(artists, 1))") }
        for (i, t) in tracks.enumerated() { for k in 0..<plays { s.history.append(HomePersona.play(t, daysAgo: Double(i) * span / Double(max(songs, 1)) + Double(k) * 0.3)) } }
        s.history.sort { $0.at > $1.at }
        return s
    }
    private func compose(_ s: HomeSignals, seed: UInt64 = 5, offline: Bool = false, gated: Bool = false) -> HomeFeed {
        var c = HomePersona.ctx(seed: seed); c.offline = offline; c.gated = gated
        return HomeEngine.compose(s, ctx: c)
    }
    private func rows(_ f: HomeFeed) -> [MusicHomeRow] { MusicHomeRowPlan.rows(for: f, continueCount: f.continueItems.count) }
    private let songKinds: Set<HomeSectionKind> = [.quickPicks, .recentlyPlayed, .timeOfDay, .onRepeat, .rediscover, .yourDecade, .genrePicks, .localMusic]
    private func songsOf(_ s: HomeSection) -> [MusicTrack] { s.items.compactMap(\.track) }

    // MARK: the order of the page

    @Test func theRowsComeInTheOrderOfThePage() {
        let f = compose(HomePersona.heavy())
        let r = rows(f)
        #expect(r.first?.kind == .continueListening && r.last?.kind == .exploreMore && r.filter { $0.kind == .exploreMore }.count == 1)
        let kinds = r.map(\.kind)
        let hero = kinds.firstIndex(of: .hero), firstShelf = kinds.firstIndex { [.quickPicks, .shelf, .graph].contains($0) }, top = kinds.firstIndex(of: .topTracks)
        if let hero, let firstShelf { #expect(hero < firstShelf, "the hero is above the shelves") }
        if let top, let lastShelf = kinds.lastIndex(where: { [.quickPicks, .shelf, .graph].contains($0) }) { #expect(top > lastShelf, "the most played list is below the shelves") }
        #expect(Set(r.map(\.id)).count == r.count, "every row has its own id")
        #expect(r.filter { $0.kind.isLead }.map(\.kind) == Array(kinds.prefix { $0.isLead }), "the lead rows are first")
        // the shelves are the feed's, in the engine's order; the page keeps at most twenty rows, so a crowded feed drops its least personal shelves (never reorders the rest)
        let kept = r.compactMap(\.sectionID)
        #expect(kept == f.sections.map(\.id).filter(kept.contains), "the shelves are the feed's, in the engine's order")
        #expect(r.reduce(0) { $0 + MusicHomeRowPlan.weight($1) } <= MusicHomeRowPlan.maxRows)
    }

    @Test func eachModeHasItsOwnLeadRows() {
        let fresh = compose(HomeSignals())
        #expect(fresh.mode == .newUser && rows(fresh).map(\.kind) == [.welcome, .exploreMore], "a new listener: the welcome and the way to explore")
        #expect(!MusicHomeRowPlan.rows(for: fresh, continueCount: 6).contains { $0.kind == .continueListening }, "a new listener has no continue row, whatever the player says")
        let off = compose(HomePersona.heavy(), offline: true), locked = compose(HomePersona.heavy(), gated: true)
        #expect(rows(off).first?.kind == .note && off.mode == .offline && rows(locked).first?.kind == .note && locked.mode == .gated)
        #expect(!rows(compose(HomePersona.heavy())).contains { $0.kind == .note || $0.kind == .welcome })
    }

    // MARK: a listener of each size

    @Test(arguments: [1, 2, 3, 5, 6, 8, 12, 20, 40, 120])
    func aListenerOfAnySizeHasASongsRowAsSoonAsThereAreSongs(_ n: Int) {
        let f = compose(listener(songs: n))
        let r = rows(f)
        let songRows = f.sections.filter { $0.holdsSongs }
        print("LIVE songrows \(n) songs: \(r.map { $0.kind == .shelf || $0.kind == .quickPicks ? ($0.sectionID ?? "") : $0.kind.rawValue })")
        #expect(r.contains { $0.kind == .continueListening } || !songRows.isEmpty, "\(n) songs and no row to play them from")
        if n >= 6 { #expect(!songRows.isEmpty, "\(n) songs played, and no shelf of songs: only \(r.map(\.kind))") }
        // Quick picks means songs you like or have played again, so a listener who played each song once has Recently played instead.
        if n >= 40 { #expect(f.sections.contains { $0.id == "recentlyPlayed" }, "\(n) songs played once: no Recently played") }
    }

    @Test(arguments: [40, 120])
    func songsPlayedMoreThanOnceGiveQuickPicks(_ n: Int) {
        let f = compose(listener(songs: n, plays: 3))
        #expect(f.sections.contains { $0.kind == .quickPicks }, "\(n) songs played 3 times: no Quick picks")
    }

    @Test func theMostPlayedListOnlyHoldsSongsNoShelfHasAndEnoughOfThem() {
        for n in [4, 8, 30, 100, 400] {
            let f = compose(listener(songs: n, plays: 3))
            if f.topTracks.isEmpty { continue }
            let onShelves = Set(f.sections.filter { $0.kind != .because }.flatMap(\.items).compactMap(\.track).map(\.uid))
            #expect(f.topTracks.count >= HomeEngine.topTracksMin && f.topTracks.count <= HomeEngine.topTracksShown, "\(n)")
            #expect(f.topTracks.allSatisfy { !onShelves.contains($0.uid) }, "\(n): a song on a shelf is also in the list")
            #expect(Set(f.topTracks.map(\.uid)).count == f.topTracks.count)
        }
    }

    // MARK: every song row holds what it says

    @Test func theSongShelvesHoldOnlySongsAndEveryOtherKindHoldsItsKind() {
        for seed in [1, 2, 3, 4, 5] as [UInt64] {
            let f = compose(HomePersona.heavy(), seed: seed)
            for s in f.sections where s.kind != .graph && s.kind != .because && s.kind != .madeForYou {
                switch s.kind {
                case _ where songKinds.contains(s.kind): #expect(s.items.allSatisfy { $0.kind == .track }, "\(s.id): \(s.items.map(\.kind.rawValue))")
                case .albumsMostPlayed, .newForYou: #expect(s.items.allSatisfy { $0.kind == .album || $0.kind == .track }, "\(s.id)")
                case .artistsYouLove: #expect(s.items.allSatisfy { $0.kind == .artist }, "\(s.id)")
                case .yourPlaylists: #expect(s.items.allSatisfy { $0.kind == .mix || $0.kind == .playlist }, "\(s.id)")
                default: break
                }
            }
        }
    }

    @Test func everySongInEveryRowCarriesWhatASongNeeds() {
        let f = compose(HomePersona.heavy())
        let all = f.sections.flatMap { songsOf($0) } + f.topTracks + f.continueItems.compactMap(\.track)
        #expect(all.count > 20)
        for t in all { #expect(!t.title.isEmpty && !t.artists.isEmpty && t.durationMs > 0 && !t.thumbnails.isEmpty && !t.uid.isEmpty, "\(t.title)") }
    }

    @Test func noSongIsOnTwoRowsAndContinueListeningIsNotRepeatedBelow() {
        for seed in 1...12 as ClosedRange<UInt64> {
            let f = compose(HomePersona.heavy(), seed: seed)
            var seen: [String: String] = [:]
            for s in f.sections where s.kind != .because && s.kind != .graph { for i in s.items where i.kind == .track { if let o = seen[i.id], o != s.id { Issue.record("seed \(seed): \(i.id) on both \(o) and \(s.id)") }; seen[i.id] = s.id } }
            let cont = Set(f.continueItems.map(\.id))
            #expect(f.sections.filter { $0.kind == .recentlyPlayed }.allSatisfy { $0.items.allSatisfy { !cont.contains($0.id) } }, "seed \(seed): recently played repeats the continue row")
        }
    }

    // MARK: what is left when songs go

    @Test func blockingAnArtistRemovesTheirSongsFromEveryRowAndKeepsTheOthers() {
        let f = compose(HomePersona.heavy())
        let top = f.sections.flatMap { songsOf($0) }.first!.artists.first!
        let shown = HomeFeed.rendered(f, trackBlocked: { $0.artists.contains { $0.id == top.id } }, artistBlocked: { $0.id == top.id })
        for s in shown.sections where s.kind != .graph { for t in songsOf(s) { #expect(!t.artists.contains { $0.id == top.id }, "\(s.id) still holds a blocked artist's song") } }
        #expect(shown.topTracks.allSatisfy { !$0.artists.contains { $0.id == top.id } })
        #expect(shown.sections.contains { $0.holdsSongs }, "the page still has songs rows")
        for s in shown.sections where s.kind != .graph { #expect(s.items.count >= HomeEngine.minItems, "\(s.id) was left with \(s.items.count)") }
        let r = MusicHomeRowPlan.rows(for: shown, continueCount: shown.continueItems.count)
        #expect(Set(r.map(\.id)).count == r.count && r.last?.kind == .exploreMore)
    }

    @Test func blockingEverySongLeavesAPageThatStillDrawsAndNeverCrashes() {
        let f = compose(HomePersona.heavy())
        let shown = HomeFeed.rendered(f, trackBlocked: { _ in true }, artistBlocked: { _ in true })
        #expect(shown.sections.filter { $0.kind != .graph }.allSatisfy { $0.items.isEmpty == false } && shown.topTracks.isEmpty)
        let r = MusicHomeRowPlan.rows(for: shown, continueCount: 0)
        #expect(r.last?.kind == .exploreMore && !r.contains { $0.kind == .topTracks } && !r.contains { $0.kind == .quickPicks })
        #expect(HomeFeed.rendered(shown, trackBlocked: { _ in true }, artistBlocked: { _ in true }).sections.map(\.id) == shown.sections.map(\.id), "rendering twice changes nothing")
    }

    @Test func aShortTopListAfterBlockingIsDroppedNotShownWithAFewSongs() {
        let f = compose(listener(songs: 30, plays: 4))
        guard f.topTracks.count >= HomeEngine.topTracksMin else { return }
        let drop = Set(f.topTracks.prefix(f.topTracks.count - 2).map(\.uid))
        let shown = HomeFeed.rendered(f, trackBlocked: { drop.contains($0.uid) }, artistBlocked: { _ in false })
        #expect(shown.topTracks.isEmpty, "two songs left is not a list")
    }

    // MARK: offline and locked

    @Test func offlineShowsOnlyWhatIsOnThisMacAndKeepsASongsRowWhenThereAreSome() {
        var s = HomePersona.heavy()
        let all = Set(s.history.map(\.track.uid))
        s.downloaded = Set(all.sorted().prefix(all.count / 2))
        let f = compose(s, offline: true)
        for sec in f.sections where sec.kind != .graph { for t in songsOf(sec) { #expect(s.downloaded.contains(t.uid), "\(sec.id): \(t.title) is not downloaded") } }
        for t in f.topTracks { #expect(s.downloaded.contains(t.uid)) }
        #expect(f.sections.contains { $0.holdsSongs } && f.mode == .offline)
        var none = HomePersona.heavy(); none.downloaded = []
        let empty = compose(none, offline: true)
        #expect(!empty.sections.contains { $0.holdsSongs && $0.kind != .graph } || empty.sections.filter { $0.holdsSongs }.allSatisfy { songsOf($0).isEmpty }, "nothing downloaded: no song to offer")
    }

    @Test func aLockedProfileDrawsOnlyWhatIsOnThisMac() {
        let f = compose(HomePersona.heavy(), gated: true)
        #expect(f.mode == .gated && f.hero == nil || f.hero != nil)
        #expect(rows(f).first?.kind == .note)
        for sec in f.sections { #expect(sec.kind != .newForYou && sec.kind != .because, "\(sec.id): a shelf that needs the network on a locked profile") }
    }

    // MARK: languages

    @Test func aLanguageRowHoldsThatLanguagesSongsAndNewSongsFromTheSources() throws {
        var s = listener(songs: 90, artists: 15, plays: 2)
        let telugu = try #require(MusicLanguage(rawValue: "telugu"))
        for r in s.history { s.trackLanguages[r.track.uid] = telugu.rawValue }
        let fresh = (0..<12).map { var i = HomeItem.make(HomePersona.track("new\($0)", "New Song \($0)", artist: "Newcomer \($0)")); i.bucket = telugu.rawValue; return i }
        s.languageSongs[telugu.rawValue] = fresh
        let f = compose(s)
        let row = try #require(f.sections.first { $0.id == "languageMix-telugu" })
        #expect(row.holdsSongs && row.items.allSatisfy { $0.kind == .track } && row.title == "More Telugu" && row.items.count >= 5)
        #expect(row.items.contains { $0.id.contains("new") }, "songs the sources found are mixed in, not only what was played")
        #expect(rows(f).contains { $0.sectionID == "languageMix-telugu" && $0.kind == .shelf })
    }

    // MARK: many listeners

    @Test func theRowsAreSoundForManyShapesOfListener() {
        var checked = 0
        for songs in [1, 3, 7, 15, 40, 90] { for artists in [1, 3, 12] { for plays in [1, 2, 5] { for seed in [1, 9] as [UInt64] {
            let f = compose(listener(songs: songs, artists: artists, plays: plays), seed: seed)
            let r = rows(f)
            checked += 1
            #expect(Set(r.map(\.id)).count == r.count, "\(songs)/\(artists)/\(plays): duplicate row ids")
            #expect(r.last?.kind == .exploreMore, "explore is always last")
            #expect(r.drop(while: { $0.kind.isLead }).allSatisfy { !$0.kind.isLead }, "lead rows only at the top")
            for s in f.sections where s.kind != .graph { #expect(!s.items.isEmpty && s.items.count >= (s.kind == .madeForYou ? 1 : HomeEngine.minItems), "\(songs)/\(artists)/\(plays): \(s.id) has \(s.items.count)") }
            #expect(f.sections.map(\.id).count == Set(f.sections.map(\.id)).count)
        } } } }
        #expect(checked == 108)
    }

    @Test func theSameSeedGivesTheSameRowsAndAnotherSeedDrawsAgain() {
        let s = HomePersona.heavy()
        #expect(rows(compose(s, seed: 3)) == rows(compose(s, seed: 3)))
        let picks = (1...6).map { compose(s, seed: UInt64($0)).sections.first { $0.kind == .quickPicks }?.items.map(\.id) ?? [] }
        #expect(Set(picks.map { $0.joined(separator: ",") }).count >= 2, "every visit is a different draw of the same songs")
    }
}
