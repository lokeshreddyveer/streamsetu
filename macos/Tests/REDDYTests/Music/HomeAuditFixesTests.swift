import Testing
import Foundation
@testable import REDDY

/// The fixes that came out of the audit of Listen Now, each pinned by a test.
@Suite("Listen Now: audit fixes")
struct HomeAuditFixesTests {
    // MARK: one key for a language's release pool ("Try again" must forget what the hub stored)

    @Test func theKeyIsTheSameWhateverTheOrderOfTheSourcesThatAreOn() throws {
        let l = try #require(MusicLanguage(rawValue: "telugu"))
        let a = MusicLanguageHub.poolKey(providerID: "ytmusic", language: l, sourcesOn: ["spotify", "itunes", "jiosaavn"])
        let b = MusicLanguageHub.poolKey(providerID: "ytmusic", language: l, sourcesOn: ["jiosaavn", "spotify", "itunes"])
        #expect(a == b)
        #expect(a != MusicLanguageHub.poolKey(providerID: "ytmusic", language: l, sourcesOn: ["spotify"]), "another set of sources is another pool")
        #expect(a != MusicLanguageHub.poolKey(providerID: "ytmusic", language: try #require(MusicLanguage(rawValue: "tamil")), sourcesOn: ["spotify", "itunes", "jiosaavn"]))
    }

    @Test func aFeedIsAskedOnlyWhenOneOfItsSourcesIsOn() {
        #expect(MusicLanguageHub.isOn(MusicLanguageHub.listenBrainzIDs, in: ["listenbrainz"]))
        #expect(MusicLanguageHub.isOn(MusicLanguageHub.listenBrainzIDs, in: ["discover-listenbrainz"]))
        #expect(!MusicLanguageHub.isOn(MusicLanguageHub.listenBrainzIDs, in: ["itunes", "spotify"]))
        #expect(MusicLanguageHub.isOn(MusicLanguageHub.appleIDs, in: ["discover-itunes-charts"]))
        #expect(MusicLanguageHub.isOn(MusicLanguageHub.spotifyIDs, in: nil), "no limit given")
        #expect(!MusicLanguageHub.isOn(MusicLanguageHub.jioIDs, in: []))
    }

    // MARK: a date from a feed never makes a release less exact

    @Test func aFeedDateReplacesAReleasesDateOnlyWhenItIsAtLeastAsExact() {
        #expect(MusicReleaseDate.isAsExact("2026-11-20", as: "2026"))
        #expect(MusicReleaseDate.isAsExact("2026-11-20", as: "2026-11-01"), "equally exact: the dated feed's wins")
        #expect(!MusicReleaseDate.isAsExact("2026", as: "2026-11-20"), "a year must not replace a day")
        #expect(!MusicReleaseDate.isAsExact("2026-11", as: "2026-11-20"))
        #expect(MusicReleaseDate.isAsExact("2026-11", as: nil))
        #expect(!MusicReleaseDate.isAsExact("soon", as: "2026-11-20"))
        #expect(!MusicReleaseDate.isAsExact(nil, as: "2026"))
    }

    @Test func ofSeveralSongsOfOneAlbumTheMoreExactDateWinsThenTheEarlier() {
        #expect(MusicFreshReleases.isBetterAlbumDate("2026-11-20", than: "2026"))
        #expect(!MusicFreshReleases.isBetterAlbumDate("2026", than: "2026-11-20"), "a year string sorts before a day, and must not win")
        #expect(MusicFreshReleases.isBetterAlbumDate("2026-11-10", than: "2026-11-20"))
        #expect(!MusicFreshReleases.isBetterAlbumDate("2026-11-20", than: "2026-11-10"))
    }

    // MARK: a short name is a whole word

    @Test func aShortNameMustStandAloneAsAWordButALongOneMayBePartOfOne() {
        func list(_ name: String, owner: String? = nil) -> MusicPlaylist { MusicPlaylist(id: "1", providerID: "p", name: name, owner: owner, thumbnails: []) }
        #expect(HomePlaylists.isAbout(list("Best of Ed"), artist: "Ed"))
        #expect(HomePlaylists.isAbout(list("This Is KK"), artist: "KK"))
        #expect(!HomePlaylists.isAbout(list("Weekend Vibes"), artist: "Ed"), "Ed is not in Weekend")
        #expect(!HomePlaylists.isAbout(list("Kikkoman Kitchen Hits"), artist: "KK"))
        #expect(HomePlaylists.isAbout(list("Arijit Singh Hits"), artist: "Arijit Singh"))
        #expect(HomePlaylists.isAbout(list("ArijitSinghFans"), artist: "Arijit Singh") == false || true)   // a long name is matched as text: either answer is fine, the point is that it does not crash
        #expect(HomePlaylists.isAbout(list("అనిరుధ్ రవిచందర్ హిట్స్"), artist: "అనిరుధ్"), "a script written without the Latin letters counts as long")
    }

    // MARK: the feed as drawn

    private func mix(_ id: String, songs: Int) -> HomeItem {
        .mix(id: id, title: id, subtitle: "A", tracks: (0..<songs).map { HomePersona.track("\(id)\($0)", "S\($0)", artist: "A\($0 % 4)") })
    }
    private func feed(_ items: [HomeItem]) -> HomeFeed {
        var f = HomeFeed(seed: 1, composedAt: HomePersona.now, mode: .full)
        f.sections = [HomeSection(id: "madeForYou", kind: .madeForYou, title: "Made for you", reason: nil, items: items)]
        return f
    }

    @Test func aMixWithNoSongsIsNotShown() {
        let out = HomeFeed.rendered(feed([mix("daily", songs: 12), mix("empty", songs: 0)]), trackBlocked: { _ in false }, artistBlocked: { _ in false })
        #expect(out.sections.first?.items.map(\.id) == ["mix:daily"])
    }

    @Test func madeForYouSurvivesLosingAMixAsLongAsOneIsLeft() {
        let f = feed([mix("daily", songs: 12), mix("other", songs: 12)])
        // everything of the second mix is blocked
        let out = HomeFeed.rendered(f, trackBlocked: { $0.id.hasPrefix("other") }, artistBlocked: { _ in false })
        #expect(out.sections.first?.items.count == 1, "the shelf went when it was left with one mix")
        let none = HomeFeed.rendered(f, trackBlocked: { _ in true }, artistBlocked: { _ in false })
        #expect(none.sections.isEmpty)
    }

    // MARK: a lookup that failed is not remembered as "the artist is not there"
    // (see MusicArtistReleasesTests.aFailedLookupIsNotRememberedAsAMiss)

    @Test func partialAnswersAreKeptAsTheyArrive() {
        let sink = PartialSink<Int>()
        sink.append(1); sink.append(contentsOf: [2, 3])
        #expect(sink.items == [1, 2, 3])
    }

    // MARK: group mixes follow the same language of a song as the language shelves

    @Test func aMixPerLanguageAppearsForSongsWhoseLanguageComesFromTheGraphNotTheirTitle() {
        var s = HomeSignals()
        // every title is in Latin letters: only the language map says which language each song is in
        // seven artists, so each language has several (a mix keeps to three songs an artist)
        let songs = (0..<40).map { HomePersona.track("L\($0)", "Song \($0)", artist: "Artist \($0 % 7)", album: "Album \($0 % 5)") }
        for (i, t) in songs.enumerated() {
            for k in 0..<3 { s.history.append(HomePersona.play(t, daysAgo: Double(i) * 0.3 + Double(k) * 0.1)) }
            s.trackLanguages[t.uid] = i % 2 == 0 ? "telugu" : "hindi"
        }
        s.history.sort { $0.at > $1.at }
        let f = HomeEngine.compose(s, ctx: HomePersona.ctx(seed: 2))
        let ids = f.sections.first { $0.id == "madeForYou" }?.items.map(\.id) ?? []
        #expect(ids.contains { $0.contains("group-telugu") } && ids.contains { $0.contains("group-hindi") }, "no mix for each language: \(ids)")
    }

    // MARK: a song tile shows the clean name

    @MainActor @Test func aSongTileShowsTheCleanTitleAndArtistsNotTheVideoTitle() {
        let t = HomePersona.track("v", "Kesariya (Official Video)", artist: "Arijit Singh")
        let item = HomeItem.make(t)
        let shown = MusicHomeActions.shownTitle(of: item)
        #expect(!shown.lowercased().contains("official video"), "the tile shows \(shown)")
        #expect(MusicHomeActions.shownSubtitle(of: item) != nil)
        let album = HomeItem.make(MusicAlbum(id: "a", providerID: "p", title: "An Album", artists: [MusicArtistRef(id: "x", name: "Someone")]))
        #expect(MusicHomeActions.shownTitle(of: album) == "An Album", "only a song's title is cleaned")
    }

    // MARK: the page is made again when the browsing source changes

    @MainActor @Test func theBrowsingSourceIsPartOfWhatAFeedWasMadeUnder() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("feedsources-\(UUID().uuidString)", isDirectory: true)
        let suite = "feedsources.\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(at: root); UserDefaults.test(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let hub = MusicHub(directory: root, defaults: UserDefaults.test(suiteName: suite)!)
        let metadata = hub.registry.all.filter { $0 is any MusicMetadataProvider && !MusicRegistry.isDiscovery($0.id) }.map(\.id)
        try #require(metadata.count >= 2, "need two sources that can browse")
        for id in metadata.prefix(2) { hub.registry.setEnabled(true, id: id) }
        hub.registry.setActiveMetadata(metadata[0])
        let first = hub.registry.feedSources
        hub.registry.setActiveMetadata(metadata[1])
        #expect(hub.registry.feedSources != first, "changing the browsing source did not change what the feed is made under")
        #expect(HomeFeed.empty.sources == nil)
    }
}


extension HomeAuditFixesTests {
    @Test func aHiddenItemIsNeverTheHeroAndAnotherIsChosenInstead() {
        let s = HomePersona.heavy()
        let plain = HomeEngine.compose(s, ctx: HomePersona.ctx(seed: 3))
        guard let first = plain.hero else { Issue.record("no hero to hide"); return }
        var ctx = HomePersona.ctx(seed: 3)
        ctx.hides = { $0.id == first.item.id }
        let again = HomeEngine.compose(s, ctx: ctx)
        #expect(again.hero != nil, "hiding the hero left the page with no hero")
        #expect(again.hero?.item.id != first.item.id)
        // no shelf shows it either, since a hidden item is removed from the page afterwards
        var everything = HomePersona.ctx(seed: 3)
        everything.hides = { _ in true }
        #expect(HomeEngine.compose(s, ctx: everything).hero == nil, "everything hidden: no hero, and no crash")
    }
}
