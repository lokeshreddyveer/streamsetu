import Foundation
import Testing
@testable import REDDY

/// Listen Now from recent listens, recent artists, the languages played, new releases in those languages: for a long history and for a short one, and the wait that bounds the page.
@Suite("Listen Now: recent artists, languages, short histories")
struct HomeListenNowRebuildTests {
    private func listener(songs: Int, artists: Int, daysSpan: Double = 20, language: MusicLanguage? = nil) -> HomeSignals {
        var s = HomeSignals()
        let tracks = (0..<songs).map { HomePersona.track("t\($0)", "Song \($0)", artist: "Artist \($0 % artists)", album: "Album \($0 % artists)") }
        s.history = tracks.enumerated().map { HomePersona.play($1, daysAgo: Double($0) * daysSpan / Double(max(songs, 1))) }
        if let language { for t in tracks { s.trackLanguages[t.uid] = language.rawValue } }
        return s
    }

    // MARK: recent artists

    @Test func artistsPlayedInTheLastTwoWeeksHaveAShelfNewestFirst() {
        let f = HomeEngine.compose(listener(songs: 90, artists: 40), ctx: HomePersona.ctx(seed: 2))
        let shelf = f.sections.first { $0.id == "recentArtists" }
        #expect(shelf != nil && shelf!.items.count >= 3 && shelf!.items.count <= HomeEngine.recentArtistsShown)
        #expect(shelf!.items.allSatisfy { $0.kind == .artist })
        #expect(Set(shelf!.items.map(\.id)).count == shelf!.items.count)
    }

    @Test func anArtistNotPlayedForMonthsIsNotRecent() {
        var s = HomeSignals()
        let old = (0..<40).map { HomePersona.track("o\($0)", "Old \($0)", artist: "Old Artist \($0 % 10)") }
        s.history = old.map { HomePersona.play($0, daysAgo: 90) }
        let f = HomeEngine.compose(s, ctx: HomePersona.ctx(seed: 2))
        #expect(!f.sections.contains { $0.id == "recentArtists" })
    }

    // MARK: short histories

    @Test func aShortHistoryStillGetsShelvesNotAnEmptyPage() {
        for plays in [6, 10, 15, 25] {
            let f = HomeEngine.compose(listener(songs: plays, artists: 4, daysSpan: 6), ctx: HomePersona.ctx(seed: 4))
            #expect(f.mode == .light, "\(plays) plays")
            #expect(!f.continueItems.isEmpty && f.hero != nil, "\(plays) plays")
            #expect(!f.sections.isEmpty, "\(plays) plays: only \(f.hidden.joined(separator: "; "))")
        }
    }

    @Test func theSameShelvesAskForMoreFromALongHistory() {
        #expect(HomeEngine.Needs.forPlays(5).quickPicks < HomeEngine.Needs.forPlays(500).quickPicks)
        #expect(HomeEngine.Needs.forPlays(HomeEngine.lightListenerPlays - 1).language < HomeEngine.Needs.forPlays(HomeEngine.lightListenerPlays).language)
        let l = HomeEngine.Needs.light, f = HomeEngine.Needs.full
        #expect(l.repeatPlays <= f.repeatPlays && l.albumSongs <= f.albumSongs && l.albumPlays <= f.albumPlays && l.lovedPlays <= f.lovedPlays && l.decade <= f.decade && l.daypart <= f.daypart)
    }

    // MARK: languages, any language

    @Test(arguments: ["telugu", "hindi", "korean", "th", "ru", "ar", "fil", "bho"])
    func newReleasesInThePersonsLanguageAreOneShelfEachLanguageAlike(_ raw: String) throws {
        let lang = try #require(MusicLanguage(rawValue: raw))
        var s = listener(songs: 80, artists: 16, language: lang)
        let albums = (0..<10).map { HomeItem.make(HomePersona.album("a\($0)", artist: "New Artist \($0)", daysAgo: Double($0))) }.map { var i = $0; i.bucket = raw; return i }
        s.languageFresh[raw] = albums
        let f = HomeEngine.compose(s, ctx: HomePersona.ctx(seed: 6))
        let shelf = f.sections.first { $0.id == "languageFresh-" + raw }
        #expect(shelf != nil, "\(raw)")
        #expect(shelf?.title == "New in " + lang.englishName && (shelf?.items.count ?? 0) >= 3)
        #expect(shelf?.items.allSatisfy { $0.kind == .album } ?? false)
    }

    @Test func threeLanguagesGetShelvesNotTwo() throws {
        var s = HomeSignals()
        let langs = ["telugu", "hindi", "tamil"].compactMap { MusicLanguage(rawValue: $0) }
        var tracks: [MusicTrack] = []
        for (li, l) in langs.enumerated() {
            for i in 0..<40 { let t = HomePersona.track("\(l.rawValue)\(i)", "Song \(l.rawValue) \(i)", artist: "A\(li)-\(i % 8)", album: "Al\(li)-\(i % 8)"); s.trackLanguages[t.uid] = l.rawValue; tracks.append(t) }
        }
        s.history = tracks.enumerated().map { HomePersona.play($1, daysAgo: Double($0 % 25)) }
        for l in langs { s.languageSongs[l.rawValue] = (0..<10).map { var i = HomeItem.make(HomePersona.track("new\(l.rawValue)\($0)", "Fresh \($0)", artist: "N\($0)")); i.bucket = l.rawValue; return i } }
        let f = HomeEngine.compose(s, ctx: HomePersona.ctx(seed: 8))
        #expect(f.sections.filter { $0.id.hasPrefix("languageMix-") }.count == HomeEngine.languageShelves)
    }

    @Test func releasesTheListenerHasAlreadyHeardAreNotCalledNew() {
        let lang = MusicLanguage(rawValue: "telugu")!
        var s = listener(songs: 80, artists: 16, language: lang)
        let heardAlbum = s.history[0].track.album!
        let heard = MusicAlbum(id: heardAlbum.id, providerID: "p", title: heardAlbum.title, artists: s.history[0].track.artists, thumbnails: heardAlbum.thumbnails, releaseDate: HomePersona.dateText(daysAgo: 2))
        var items = (0..<8).map { var i = HomeItem.make(HomePersona.album("x\($0)", artist: "Z\($0)", daysAgo: 1)); i.bucket = lang.rawValue; return i }
        var h = HomeItem.make(heard); h.bucket = lang.rawValue; items.append(h)
        s.languageFresh[lang.rawValue] = items
        let feed = HomeEngine.compose(s, ctx: HomePersona.ctx(seed: 9))
        let shelf = feed.sections.first { $0.id == "languageFresh-telugu" }
        #expect(shelf != nil, "hidden: \(feed.hidden.filter { $0.contains("anguage") })")
        #expect(!(shelf?.items.contains { $0.id == h.id } ?? false))
    }

    @Test func aDeterministicSeedGivesTheSamePage() {
        let s = listener(songs: 70, artists: 14, language: MusicLanguage(rawValue: "kannada"))
        let a = HomeEngine.compose(s, ctx: HomePersona.ctx(seed: 11)), b = HomeEngine.compose(s, ctx: HomePersona.ctx(seed: 11))
        #expect(a.sections.map(\.id) == b.sections.map(\.id) && a.sections.map { $0.items.map(\.id) } == b.sections.map { $0.items.map(\.id) })
    }

    @Test func noShelfIsEverEmptyOrRepeatsAnItem() {
        for songs in [4, 12, 30, 90, 400] {
            let f = HomeEngine.compose(listener(songs: songs, artists: max(2, songs / 6)), ctx: HomePersona.ctx(seed: UInt64(songs)))
            for sec in f.sections where sec.kind != .graph {
                #expect(!sec.items.isEmpty, "\(songs): \(sec.id)")
                #expect(Set(sec.items.map(\.id)).count == sec.items.count, "\(songs): \(sec.id) repeats")
            }
            let ids = f.sections.filter { $0.kind != .graph }.map(\.id)
            #expect(Set(ids).count == ids.count, "\(songs): a shelf twice")
        }
    }

    @Test func recentlyPlayedNeverStarvesTheShelvesAndSitsRightAfterQuickPicks() {
        for songs in [25, 40, 90] {
            let f = HomeEngine.compose(listener(songs: songs, artists: 12), ctx: HomePersona.ctx(seed: UInt64(songs)))
            let ids = f.sections.map(\.id)
            if let q = ids.firstIndex(of: "quickPicks"), let r = ids.firstIndex(of: "recentlyPlayed") { #expect(r == q + 1, "\(songs): \(ids)") }
            var seen = Set<String>(); var clash = 0
            for sec in f.sections where sec.kind != .graph && sec.kind != .because { for i in sec.items where !seen.insert(i.id).inserted { clash += 1 } }
            #expect(clash == 0, "\(songs): \(clash) items on two shelves")
        }
    }

    @Test func anArtistIsOnOneShelfOnly() {
        let f = HomeEngine.compose(listener(songs: 90, artists: 40), ctx: HomePersona.ctx(seed: 3))
        let recent = Set(f.sections.first { $0.id == "recentArtists" }?.items.map(\.id) ?? [])
        let loved = Set(f.sections.first { $0.id == "artistsYouLove" }?.items.map(\.id) ?? [])
        #expect(recent.isDisjoint(with: loved))
        let ids = f.sections.map(\.id)
        if let r = ids.firstIndex(of: "recentArtists"), let l = ids.firstIndex(of: "artistsYouLove") { #expect(r < l, "played lately sits above loved") }
    }

    // MARK: the wait

    @Test func withinGivesTheAnswerWhenItIsReadyInTime() async {
        #expect(await MusicHomeFeedModel.within(2, "none") { "answer" } == "answer")
    }

    @Test func withinGivesTheFallbackAtTheDeadlineWhateverTheWorkIsDoing() async {
        let t = Date()
        let r = await MusicHomeFeedModel.within(0.3, "none") { try? await Task.sleep(nanoseconds: 10_000_000_000); return "late" }
        #expect(r == "none" && Date().timeIntervalSince(t) < 2)
    }

    @Test func withinGivesTheFallbackAtOnceEvenForWorkThatIgnoresCancellation() async {
        let t = Date()
        // Work that never looks at cancellation and does not give up its answer for three seconds, without holding a thread while it waits.
        let r = await MusicHomeFeedModel.within(0.3, 0) { await withCheckedContinuation { (c: CheckedContinuation<Int, Never>) in DispatchQueue.global().asyncAfter(deadline: .now() + 3) { c.resume(returning: 1) } } }
        #expect(r == 0 && Date().timeIntervalSince(t) < 2, "the page does not wait for work that will not stop")
    }

    @Test func workLeftRunningWithoutCancelFinishesByItself() async {
        final class Flag: @unchecked Sendable { let l = NSLock(); var v = false; func set() { l.lock(); v = true; l.unlock() }; var value: Bool { l.lock(); defer { l.unlock() }; return v } }
        let flag = Flag()
        let r = await MusicHomeFeedModel.within(0.1, 0, cancelOnTimeout: false) { try? await Task.sleep(nanoseconds: 2_000_000_000); flag.set(); return 1 }
        #expect(r == 0 && !flag.value)
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        #expect(flag.value, "the graph keeps loading after the page stopped waiting")
    }

    @Test func manyWaitsAtOnceEachGetTheirOwnAnswer() async {
        let results = await withTaskGroup(of: Int.self) { g -> [Int] in
            for i in 0..<40 { g.addTask { await MusicHomeFeedModel.within(i % 2 == 0 ? 2 : 0.05, -1) { try? await Task.sleep(nanoseconds: 200_000_000); return i } } }
            var out: [Int] = []; for await r in g { out.append(r) }; return out
        }
        #expect(results.filter { $0 >= 0 }.count == 20 && results.filter { $0 == -1 }.count == 20)
    }

    @Test func leavingThePageStopsTheWaitAtOnce() async {
        let t = Date()
        let task = Task { await MusicHomeFeedModel.within(30, "none") { try? await Task.sleep(nanoseconds: 30_000_000_000); return "late" } }
        try? await Task.sleep(nanoseconds: 200_000_000)
        task.cancel()
        #expect(await task.value == "none" && Date().timeIntervalSince(t) < 3)
    }
}
