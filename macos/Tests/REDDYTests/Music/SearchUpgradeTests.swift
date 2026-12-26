import Foundation
import Testing
@testable import REDDY

private func ref(_ id: String, _ name: String, genres: [String] = []) -> MusicArtistRef { MusicArtistRef(id: id, name: name) }
private func song(_ id: String, _ title: String, artist: String = "A", year: String? = nil, albumType: String? = nil, explicit: Bool = false, provider: String = "p") -> MusicTrack {
    var t = MusicTrack(id: id, providerID: provider, title: title, durationMs: 200_000, artists: [MusicArtistRef(id: "ar-" + artist, name: artist)])
    t.explicit = explicit
    if year != nil || albumType != nil { t.album = MusicAlbumRef(id: "al-" + id, title: "Alb " + id, releaseDate: year, albumType: albumType) }
    return t
}

struct SearchQuerySyntaxTests {
    @Test func plainWordsStayPlain() {
        let q = MusicSearchQuery.parse("  hello   world ")
        #expect(q.text == "hello world" && !q.hasFields)
    }
    @Test func fieldsAreTakenOutAndTheRestStays() {
        let q = MusicSearchQuery.parse("night artist:Adele year:2015-2011 track:\"Hello Again\" colon:value")
        #expect(q.artist == "Adele" && q.track == "Hello Again" && q.years == 2011...2015)
        #expect(q.text == "night colon:value")
        #expect(q.remoteText.contains("Adele") && q.remoteText.contains("Hello Again"))
    }
    @Test func emptyOrBadFieldsNarrowNothing() {
        let q = MusicSearchQuery.parse("artist: year:abc album:")
        #expect(!q.hasFields)
        #expect(MusicSearchQuery.yearRange("1999") == 1999...1999)
        #expect(MusicSearchQuery.yearRange("99") == nil)
    }
    @Test func fieldsMatchOnFoldedText() {
        let q = MusicSearchQuery.parse("artist:beyonce year:2016")
        #expect(q.accepts(song("1", "X", artist: "Beyoncé", year: "2016-04-23")))
        #expect(!q.accepts(song("2", "X", artist: "Beyoncé", year: "2020")))
        #expect(!q.accepts(song("3", "X", artist: "Other", year: "2016")))
    }
    @Test func genreFieldUsesTheGenresGiven() {
        let q = MusicSearchQuery.parse("genre:jazz")
        #expect(q.accepts(song("1", "X"), genres: ["Jazz"]))
        #expect(!q.accepts(song("1", "X"), genres: ["Rock"]))
    }
}

struct SearchFilterTests {
    @Test func chipsAreRemovedOneAtATimeAndClearedTogether() {
        var f = MusicSearchFilters(language: "telugu", genre: "pop", releaseType: "single", yearFrom: 2010, yearTo: 2019, favorites: true)
        #expect(f.chips.count == 5 && f.isActive)
        f.remove(.genre("pop")); #expect(f.genre == nil && f.chips.count == 4)
        f.remove(.years(2010, 2019)); #expect(f.years == nil)
        f.clear(); #expect(!f.isActive && f.chips.isEmpty)
    }
    @Test func filtersNarrowWithoutAskingAnyone() {
        var ctx = MusicSearchFilters.Context()
        ctx.isFavorite = { $0.id == "1" }
        ctx.isDownloaded = { $0.id == "2" }
        let a = song("1", "A", year: "2019"), b = song("2", "B", year: "2020", explicit: true), c = song("3", "C")
        var f = MusicSearchFilters(); f.favorites = true
        #expect(f.apply([a, b, c], ctx).map(\.id) == ["1"])
        f = MusicSearchFilters(); f.downloaded = true; #expect(f.apply([a, b, c], ctx).map(\.id) == ["2"])
        f = MusicSearchFilters(); f.explicit = true; #expect(f.apply([a, b, c], ctx).map(\.id) == ["2"])
        f = MusicSearchFilters(); f.yearFrom = 2019; f.yearTo = 2019
        #expect(f.apply([a, b, c], ctx).map(\.id) == ["1"], "a song with no release year does not pass a year filter")
        f = MusicSearchFilters(); f.inLibrary = true; #expect(f.apply([a, b, c], ctx).map(\.id) == ["1", "2"])
    }
    @Test func releaseTypesKeepEditionsApart() {
        #expect(MusicSearchFilters.releaseKind("Single") == "single")
        #expect(MusicSearchFilters.releaseKind("EP") == "ep")
        #expect(MusicSearchFilters.releaseKind(nil, title: "Night - EP") == "ep")
        #expect(MusicSearchFilters.releaseKind("Compilation") == "compilation")
        #expect(MusicSearchFilters.releaseKind(nil, title: "Night (Deluxe)") == "album")
        let a = MusicAlbum(id: "1", providerID: "p", title: "Night", albumType: "Album"), b = MusicAlbum(id: "2", providerID: "p", title: "Night (Deluxe)", albumType: "Album")
        var f = MusicSearchFilters(); f.releaseType = "album"
        #expect(f.apply([a, b], .init()).count == 2)
    }
    @Test func optionsOnlyOfferWhatTheResultsHold() {
        var ctx = MusicSearchFilters.Context(); ctx.language = { _ in "hindi" }
        let o = MusicSearchFilters.options(tracks: [song("1", "A", year: "2001", explicit: true), song("2", "B", year: "2010")], albums: [MusicAlbum(id: "1", providerID: "p", title: "T", albumType: "Single")], artists: [], ctx)
        #expect(o.languages == ["hindi"] && o.releaseTypes == ["single"] && o.years == 2001...2010 && o.hasExplicit)
    }
    @Test func filtersSurviveRestartAndOldSavesStillLoad() throws {
        var f = MusicSearchFilters(); f.language = "telugu"; f.explicit = true
        let s = MusicSearchPersistence.state(query: "q", kind: "songs", scope: "music", now: Date(), filters: f, podcastKind: "episodes")
        let data = try JSONEncoder().encode(s)
        let back = try JSONDecoder().decode(MusicSearchPersistence.State.self, from: data)
        #expect(back.filters == f && back.podcastKind == "episodes")
        let old = #"{"query":"q","kind":"all","scope":"everything","savedAt":0}"#.data(using: .utf8)!
        #expect((try? JSONDecoder().decode(MusicSearchPersistence.State.self, from: old))?.filters == nil)
    }
}

struct SearchScopeAndTabsTests {
    @Test func scopesAndTabs() {
        #expect(MusicSearchScope.available(localFilesOn: false).map(\.title) == ["All", "Music", "Your Library", "Podcasts"])
        #expect(MusicSearchKind.tabs(for: .podcasts).isEmpty)
        #expect(MusicSearchKind.tabs(for: .library) == [.all, .songs, .artists, .albums, .playlists])
        #expect(MusicSearchKind.tabs(for: .everything).contains(.films) && MusicSearchKind.tabs(for: .everything).contains(.podcasts))
    }
    @Test func filmsAndPodcastsTabsNeverSearchTheMusicSourcesAgain() {
        #expect(MusicSearchKind.films.fetchKind == .all && MusicSearchKind.podcasts.fetchKind == .all && MusicSearchKind.songs.fetchKind == .songs)
        #expect(!MusicSearchScope.podcasts.asksMusicSources && !MusicSearchScope.library.asksMusicSources && MusicSearchScope.music.asksMusicSources)
    }
}

struct SearchRecentlyViewedTests {
    private func item(_ id: String, kind: MusicRecentlyViewed.Item.Kind = .album) -> MusicRecentlyViewed.Item { .init(kind: kind, id: id, title: id, subtitle: "", thumbnail: nil, at: Date()) }

    @Test func newestFirstDedupedAndCapped() {
        var v = MusicRecentlyViewed()
        for i in 0..<20 { v.add(item("p:\(i)"), recording: true) }
        #expect(v.items.count == MusicRecentlyViewed.limit && v.items.first?.id == "p:19")
        v.add(item("p:10"), recording: true); #expect(v.items.first?.id == "p:10" && v.items.filter { $0.id == "p:10" }.count == 1)
    }
    @Test func nothingIsRecordedWhenPrivateOrGated() {
        var v = MusicRecentlyViewed()
        v.add(item("p:1"), recording: false)
        #expect(v.items.isEmpty)
    }
    @Test func removeClearAndPersist() {
        let d = UserDefaults.test(suiteName: "search.viewed.\(UUID())")!
        var v = MusicRecentlyViewed(); v.add(item("p:1"), recording: true); v.add(item("p:2"), recording: true)
        v.save(to: d)
        #expect(MusicRecentlyViewed(defaults: d).items.count == 2)
        v.remove(item("p:1")); #expect(v.items.map(\.id) == ["p:2"])
        v.clear(); v.save(to: d); #expect(MusicRecentlyViewed(defaults: d).items.isEmpty)
    }
    @Test func routesBecomeItems() {
        let a = MusicAlbum(id: "9", providerID: "p", title: "Night", artists: [MusicArtistRef(id: "1", name: "X")])
        let i = MusicRecentlyViewed.Item.make(.album(a))
        #expect(i?.id == "p:9" && i?.subtitle == "X")
        #expect(MusicRecentlyViewed.Item.make(.blacklist) == nil)
    }
}

struct SearchPodcastParsingTests {
    @Test func episodesAreParsedAndKeptApartFromShows() {
        let json = #"{"results":[{"trackId":5,"trackName":"Ep One","collectionName":"The Show","artistName":"Host","feedUrl":"https://x.test/feed","artworkUrl600":"https://x.test/a.jpg","releaseDate":"2024-05-01T10:00:00Z","trackTimeMillis":1800000},{"trackName":"No id"}]}"#
        let eps = PodcastService.parseEpisodeSearch(Data(json.utf8))
        #expect(eps.count == 1 && eps[0].title == "Ep One" && eps[0].show.title == "The Show" && eps[0].durationMs == 1_800_000)
        #expect(PodcastService.parseEpisodeSearch(Data("nope".utf8)).isEmpty)
    }
}

struct SearchRankingGuaranteeTests {
    @Test func anExactTitleIsNeverHiddenByAFieldFreeQueryOrRankedBelowACover() {
        let exact = song("1", "Hello", artist: "Adele")
        let cover = song("2", "Hello (Cover)", artist: "Someone")
        let live = song("3", "Hello (Live)", artist: "Adele")
        let ranked = MusicSearchModel.rank([[.track(cover), .track(live), .track(exact)]], query: "Hello", into: nil)
        #expect(ranked.tracks.first?.id == "1")
        #expect(Set(ranked.tracks.map(\.id)) == ["1", "2", "3"], "remixes, live versions and covers are kept")
    }
}
