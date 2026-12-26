import Testing
import Foundation
@testable import REDDY

/// Section 1.2: Featured Collections. Identity, merging, dynamic categories, filters, actions, the Deezer editorial parsing, and the model's independence from country and language.
@MainActor @Suite("Explore: Featured collections", .serialized)
struct ExploreFeaturedCollectionsTests {
    private static func collection(_ key: String, _ title: String, _ cat: ExploreCollectionCategory = .genres, provider: String = "p1", types: [DiscoveryContentType] = [.albums], language: String? = nil, updated: Date? = nil) -> ExploreCollection {
        ExploreCollection(id: ExploreCollectionID(provider: provider, kind: "editorial", key: key), title: title, summary: nil, category: cat, providerID: provider, providerName: provider.uppercased(), artworkURL: nil,
                          contentTypes: types, itemCount: nil, updatedAt: updated, retrievedAt: Date(timeIntervalSince1970: 0), languageRaw: language, externalURL: nil)
    }

    private struct StubLoader: ExploreCollectionLoading {
        var list: [ExploreCollection]
        var content: [MusicBrowseItem] = []
        var fail = false
        func directory() async throws -> [ExploreCollection] { if fail { throw MusicError.network("down") }; return list }
        func items(of collection: ExploreCollection) async throws -> [MusicBrowseItem] { if content.isEmpty { throw MusicError.notFound }; return content }
    }

    private func model(_ loader: any ExploreCollectionLoading) -> (ExploreModel, () -> Void) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("c12-\(UUID().uuidString)", isDirectory: true)
        let suite = "c12.\(UUID().uuidString)"; let defaults = UserDefaults.test(suiteName: suite)!
        defaults.set("us", forKey: MusicDiscoveryRegion.defaultsKey)
        let hub = MusicHub(directory: root, defaults: defaults)
        for id in [ITunesChartsDiscoveryProvider.id, DeezerDiscoveryProvider.id, ListenBrainzDiscoveryProvider.id] { hub.registry.setEnabled(true, id: id) }
        let m = ExploreModel(hub: hub, defaults: defaults, choice: MusicRegionChoice(defaults: defaults), fetcher: StubFetcher(songs: 4), collectionLoader: loader, retryPause: 0)
        return (m, { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) })
    }
    private func settle(_ m: ExploreModel, until: @MainActor () -> Bool) async { for _ in 0..<200 where !until() { try? await Task.sleep(nanoseconds: 2_000_000) } }

    // MARK: identity and merge

    @Test func anIdentityIsStableAndTheSameWhicheverScreenBuildsIt() {
        let a = ExploreCollectionID(provider: "discover-deezer", kind: "editorial", key: "132")
        #expect(a == ExploreCollectionID(raw: "discover-deezer|editorial|132") && a.raw == "discover-deezer|editorial|132")
        #expect(ExploreCollectionID.language("te") == ExploreCollectionID.language("te") && ExploreCollectionID.language("te") != ExploreCollectionID.language("ta"))
        #expect(ExploreCollectionID.language("te").raw.contains("any"), "a language collection's identity does not depend on the source that fills it")
    }

    @Test func mergingKeepsOneOfTheSameIdAndOneOfTheSameNameInACategory() {
        let c1 = Self.collection("1", "Pop"), same = Self.collection("1", "Pop (again)"), twin = Self.collection("2", "  pop ", provider: "p2"), other = Self.collection("3", "Pop", .editorial)
        let out = ExploreCollectionCatalog.merged([[c1], [same, twin, other]])
        #expect(out.map(\.id.raw) == [c1.id.raw, other.id.raw], "the first source's collection wins; the same name in another category is a different collection")
    }

    @Test func categoriesAndContentTypesAreOnlyThoseSomeCollectionFills() {
        let list = [Self.collection("1", "Pop"), Self.collection("2", "Picks", .editorial, types: [.albums, .songs])]
        #expect(ExploreCollectionCatalog.populatedCategories(list) == [.editorial, .genres])
        #expect(ExploreCollectionCatalog.populatedContentTypes(list) == [.songs, .albums])
        #expect(ExploreCollectionFacet.available(in: list) == [.overview, .contentType(.songs), .contentType(.albums), .category(.editorial), .category(.genres)])
        #expect(ExploreCollectionFacet.available(in: []) == [.overview])
        for f in ExploreCollectionFacet.available(in: list) { #expect(ExploreCollectionFacet(key: f.key) == f) }
    }

    @Test func filtersSortAndSearchAreAppliedTogether() {
        let d1 = Date(timeIntervalSince1970: 100), d2 = Date(timeIntervalSince1970: 200)
        let list = [Self.collection("1", "Rock", provider: "a", updated: d1), Self.collection("2", "Jazz", .editorial, provider: "b", types: [.songs], updated: d2), Self.collection("3", "Álbum de pop", provider: "a")]
        #expect(ExploreCollectionCatalog.apply(.init(providerID: "a"), to: list).map(\.title) == ["Rock", "Álbum de pop"])
        #expect(ExploreCollectionCatalog.apply(.init(contentType: .songs), to: list).map(\.title) == ["Jazz"])
        #expect(ExploreCollectionCatalog.apply(.init(category: .genres, query: "album"), to: list).map(\.title) == ["Álbum de pop"], "search ignores case and accents")
        #expect(ExploreCollectionCatalog.apply(.init(sort: .title), to: list).map(\.title) == ["Álbum de pop", "Jazz", "Rock"])
        #expect(ExploreCollectionCatalog.apply(.init(sort: .recentlyUpdated), to: list).map(\.title) == ["Jazz", "Rock", "Álbum de pop"], "a collection with no date from its source goes last")
    }

    @Test func relatedCollectionsAreOfTheSameCategoryFirstAndNeverItself() {
        let a = Self.collection("1", "A"), b = Self.collection("2", "B"), c = Self.collection("3", "C", .editorial), d = Self.collection("4", "D", .languages, provider: "z")
        let r = ExploreCollectionCatalog.related(to: a, in: [a, b, c, d])
        #expect(r.map(\.title) == ["B", "C"] && !r.contains(a))
    }

    // MARK: actions and associated content

    @Test func actionsExistOnlyWhereTheyApply() {
        var c = Self.collection("1", "X")
        let album = MusicBrowseItem.album(MusicAlbum(id: "a", providerID: "p", title: "T", artists: [MusicArtistRef(id: "1", name: "N")]))
        let song = MusicBrowseItem.track(MusicTrack(id: "t", providerID: "p", title: "S", durationMs: 1000, artists: [MusicArtistRef(id: "1", name: "N")]))
        #expect(ExploreCollectionCatalog.actions(for: c, items: [album]) == .init(play: false, shuffle: false, queue: false, share: false), "albums alone cannot be played from here")
        #expect(ExploreCollectionCatalog.actions(for: c, items: [song, album]) == .init(play: true, shuffle: true, queue: true, share: false))
        c.externalURL = "https://example.com/c"
        #expect(ExploreCollectionCatalog.actions(for: c, items: []).share)
        let assoc = ExploreCollectionCatalog.associated([album, song])
        #expect(assoc.artists.count == 1 && assoc.artists.first?.providerID == "p", "one artist once, under the provider that named it"); #expect(assoc.albums.count == 1)
    }

    // MARK: provider parsing

    @Test func deezerEditorialListBecomesGenreCollectionsWithTheGeneralOneAsEditorial() {
        let fixture: [String: Any] = ["data": [["id": 0, "name": "All", "picture_big": "https://x/0.jpg"], ["id": 132, "name": "Pop", "picture_big": "https://x/132.jpg"], ["id": 5, "name": ""], ["name": "NoID"]]]
        let out = ExploreLiveCollectionLoader.parseEditorial(fixture, retrieved: Date(timeIntervalSince1970: 5))
        #expect(out.count == 2)
        #expect(out[0].artworkURL == nil, "Deezer's picture for All is a generic placeholder; the designed card is used")
        #expect(out[0].category == .editorial && out[0].id.raw == "discover-deezer|editorial|0")
        #expect(out[1].category == .genres && out[1].title == "Pop" && out[1].contentTypes == [.albums] && out[1].artworkURL == "https://x/132.jpg")
        #expect(out.allSatisfy { $0.updatedAt == nil && $0.itemCount == nil }, "nothing the source did not say is invented")
    }

    @Test func languageCollectionsCoverOnlyApprovedLanguagesWithASourceListAndHaveNoCountry() {
        let loader = ExploreLiveCollectionLoader(registry: .builtIn(), fetcher: StubFetcher(songs: 3))
        let list = loader.languageCollections()
        #expect(!list.isEmpty)
        let approved = Set(ExploreScope.languages.map(\.rawValue))
        #expect(list.allSatisfy { $0.category == .languages && approved.contains($0.languageRaw ?? "") && $0.id == .language($0.languageRaw ?? "") && $0.contentTypes == [.songs] })
        #expect(Set(list.map(\.languageRaw)).count == list.count, "one collection per language")
    }

    @Test func aLanguageCollectionReadsItsSongsFromTheSourcesOwnList() async throws {
        let loader = ExploreLiveCollectionLoader(registry: .builtIn(), fetcher: StubFetcher(songs: 3))
        let c = try #require(loader.languageCollections().first)
        let items = try await loader.items(of: c)
        #expect(items.count == 3 && items.allSatisfy { if case .track = $0 { true } else { false } })
    }

    // MARK: the model

    @Test func theShelfIsRegisteredBuiltAndOpensTheDirectory() {
        let d = DiscoverRegistry.descriptor("featuredCollections")
        #expect(d?.isBuilt == true && d?.destination == .collectionDirectory(.featured, "overview") && d?.contentType == .collections)
    }

    @Test func theDirectoryLoadsAndTheShelfStateFollowsIt() async {
        let (m, done) = model(StubLoader(list: [Self.collection("1", "Pop")])); defer { done() }
        #expect(m.visibleShelves.contains("featuredCollections") && m.sectionState("featuredCollections") == .idle)
        m.loadCollections()
        await settle(m) { m.sectionState("featuredCollections") == .content }
        #expect(m.sectionState("featuredCollections") == .content && m.collections.count == 1)
    }

    @Test func aFailingSourceShowsFailedAndOtherSectionsAreUntouched() async {
        let (m, done) = model(StubLoader(list: [], fail: true)); defer { done() }
        m.loadCollections()
        await settle(m) { m.sectionState("featuredCollections") == .failed }
        #expect(m.sectionState("featuredCollections") == .failed)
        #expect(m.sectionState("topSongsWorldwide") != .failed)
    }

    @Test func anOutageKeepsWhatWasShownAndRefreshAsksAgainForThisSectionOnly() async {
        let (m, done) = model(StubLoader(list: [Self.collection("1", "Pop")])); defer { done() }
        m.loadCollections(); await settle(m) { m.collections.count == 1 }
        m.refresh(section: "featuredCollections")
        await settle(m) { if case .loaded = m.collectionsDirectory { true } else { false } }
        #expect(m.collections.count == 1)
    }

    @Test func contentIsReadOnceAndAnEmptyCollectionSaysSo() async {
        let c = Self.collection("1", "Pop")
        let (m, done) = model(StubLoader(list: [c], content: [])); defer { done() }
        m.loadCollections(); await settle(m) { m.collections.count == 1 }
        m.loadContent(of: c.id)
        await settle(m) { m.collectionContent[c.id] == ExploreModel.CollectionContent.none }
        #expect(m.collectionContent[c.id] == ExploreModel.CollectionContent.none)
        let (m2, done2) = model(StubLoader(list: [c], content: [.album(MusicAlbum(id: "a", providerID: "p", title: "T"))])); defer { done2() }
        m2.loadCollections(); await settle(m2) { m2.collections.count == 1 }
        m2.loadContent(of: c.id)
        await settle(m2) { if case .loaded? = m2.collectionContent[c.id] { true } else { false } }
        if case .loaded(let items, _)? = m2.collectionContent[c.id] { #expect(items.count == 1) } else { Issue.record("not loaded") }
    }

    @Test func openingACollectionFromAnyScreenPushesTheSamePageAndKeepsCountryAndLanguageUntouched() {
        let (m, done) = model(StubLoader(list: [Self.collection("1", "Pop")])); defer { done() }
        let before = m.selection
        m.navigate(.collection("p1|editorial|1"))
        #expect(m.routes.last == .collection("p1|editorial|1"))
        #expect(m.selection.region == before.region && m.selection.languages == before.languages, "a collection page neither takes nor gives a country or a language")
        m.pop()
        m.navigate(.collectionDirectory(.featured, "category:genres"))
        #expect(m.routes.last == .collectionDirectory(.featured, "category:genres") && m.selection.languages.isEmpty)
    }

    @Test func aLanguageCollectionDoesNotCarryACountryIntoALanguagePage() {
        let l = ExploreLiveCollectionLoader(registry: .builtIn(), fetcher: StubFetcher(songs: 1)).languageCollections().first!
        #expect(l.id == .language(l.languageRaw!))
        #expect(!l.id.raw.lowercased().contains("us|"))
    }

    // MARK: playlists and mixes (shelves two and three)

    @Test func eachCollectionBelongsToOneShelfAndTheSameNameOnTwoShelvesIsNotADuplicate() {
        var pl = Self.collection("9", "Pop", .genres, types: [.playlists]); pl.shelf = .playlists
        let out = ExploreCollectionCatalog.merged([[Self.collection("1", "Pop")], [pl]])
        #expect(out.count == 2 && Set(out.map(\.shelf)) == [.featured, .playlists])
        #expect(ExploreCollectionShelf.allCases.map(\.sectionID) == ["featuredCollections", "featuredPlaylists", "moreCollections", "popularArtists", "emergingArtists", "trendingNow", "newReleases", "independentMusic", "communityFavorites", ""])
    }

    @Test func deezerMixesBecomeSongCollectionsOnTheMoreShelfAndNothingIsInvented() {
        let fixture: [String: Any] = ["data": [["id": 36801, "title": "Country", "picture_big": "https://x/1.jpg"], ["id": 5, "title": "  "], ["title": "NoID"]]]
        let out = ExploreLiveCollectionLoader.parseMixes(fixture, retrieved: Date(timeIntervalSince1970: 1))
        #expect(out.count == 1 && out[0].shelf == .more && out[0].category == .themed && out[0].contentTypes == [.songs] && out[0].id.raw == "discover-deezer|mix|36801")
        #expect(out[0].updatedAt == nil && out[0].itemCount == nil)
    }

    @Test func playlistCollectionsAreOfPlaylistsHaveNoPlayActionsAndCarryTheirContentWhenItWasAlreadyRead() async throws {
        let l = MusicPlaylist(id: "1", providerID: "p", name: "Telugu Hits", trackCount: 30)
        let c = ExploreLiveCollectionLoader.playlistCollection(key: "language-te", title: "Telugu", summary: "s", category: .languages, language: "te", inline: [.playlist(l)], retrieved: Date())
        #expect(c.shelf == .playlists && c.contentTypes == [.playlists] && c.itemCount == 1 && c.languageRaw == "te")
        let loader = ExploreLiveCollectionLoader(registry: .builtIn(), fetcher: StubFetcher(songs: 1))
        let items = try await loader.items(of: c)
        #expect(items == [.playlist(l)], "read once with the directory, not asked again")
        #expect(ExploreCollectionCatalog.actions(for: c, items: items) == .init(play: false, shuffle: false, queue: false, share: false))
    }

    @Test func eachShelfIsAvailableOnlyWhenItHasCollectionsAndHasItsOwnState() async {
        var pl = Self.collection("9", "Popular", .popular, types: [.playlists]); pl.shelf = .playlists
        let (m, done) = model(StubLoader(list: [Self.collection("1", "Pop"), pl])); defer { done() }
        #expect(m.isAvailable("moreCollections"), "while loading every built shelf is there")
        m.loadCollections(); await settle(m) { m.collections.count == 2 }
        #expect(m.isAvailable("featuredCollections") && m.isAvailable("featuredPlaylists") && !m.isAvailable("moreCollections"))
        #expect(m.sectionState("featuredPlaylists") == .content && m.collections(in: .playlists).count == 1)
        m.navigate(.collectionDirectory(.playlists, "category:popular"))
        #expect(m.routes.last == .collectionDirectory(.playlists, "category:popular"))
    }

    // MARK: evidence (what a language claim rests on)

    @Test func aLanguageClaimIsKeptApartByItsEvidence() {
        let loader = ExploreLiveCollectionLoader(registry: .builtIn(), fetcher: StubFetcher(songs: 1))
        #expect(loader.languageCollections().allSatisfy { $0.evidence == .providerLanguageCollection }, "a source's own language list is a language collection")
        let byName = ExploreLiveCollectionLoader.playlistCollection(key: "language-te", title: "Telugu", summary: "s", category: .languages, evidence: .titleMatch, language: "telugu", retrieved: Date())
        let own = ExploreLiveCollectionLoader.playlistCollection(key: "language-te", title: "Telugu", summary: "s", category: .languages, evidence: .providerLanguageCollection, provider: "jio", providerName: "JioSaavn", language: "telugu", retrieved: Date())
        #expect(ExploreCollectionCatalog.merged([[own], [byName]]).count == 2, "the same language by two kinds of evidence is two collections, never one")
        #expect(ExploreCollectionEvidence.titleMatch.label.contains("not verified"), "a title match says it is not verified")
        #expect(ExploreCollectionEvidence.providerLanguageCollection.label != ExploreCollectionEvidence.titleMatch.label)
    }

    @Test func chineseIsNeverPresentedAsVerifiedMandarin() {
        let chinese = ExploreScope.languages.first { $0.code == "zh" }
        #expect(chinese != nil)
        let note = ExploreCollectionEvidence.languageNote(chinese?.rawValue)
        #expect(note?.contains("Mandarin is not verified") == true)
        #expect(ExploreCollectionEvidence.languageNote("telugu") == nil)
    }

    @Test func jioSaavnEditorialPlaylistsAreParsedAsPlaylists() {
        let launch: [String: Any] = ["top_playlists": [["id": "1", "title": "Telugu Folk Songs", "type": "playlist", "image": "https://x/a-150x150.jpg"], ["id": "2", "title": "A radio", "type": "radio_station"]]]
        let lists = ExploreLiveCollectionLoader.parseJioSaavnPlaylists(launch)
        #expect(lists.count == 1 && lists[0].name == "Telugu Folk Songs" && lists[0].providerID == "jiosaavn")
    }

    @Test func mixesAreNotPresentedAsRankedAndKeepTheirOriginalOrder() {
        // the detail page numbers by position in the collection (0-based index shown as 1, 2, 3 ...), the source's order
        let songs = (0..<5).map { MusicBrowseItem.track(MusicTrack(id: "\($0)", providerID: "p", title: "S\($0)", durationMs: 1000, artists: [])) }
        #expect(ExploreCollectionCatalog.tracks(songs).map(\.id) == ["0", "1", "2", "3", "4"])
    }

    @Test func copiesOfOnePlaylistUnderManyOwnersAreOnePlaylist() {
        let a = MusicPlaylist(id: "1", providerID: "p", name: "Hindi Hits 2022", trackCount: 30), b = MusicPlaylist(id: "2", providerID: "p", name: "HINDI HITS 2022 ", trackCount: 30)
        let c = MusicPlaylist(id: "3", providerID: "p", name: "Hindi Hits 2022", trackCount: 31)
        #expect(ExploreLiveCollectionLoader.distinctPlaylists([a, b, c]).map(\.id) == ["1", "3"])
    }

    @Test func theThreeShelvesCanBeHiddenAndMovedIndependentlyInCustomize() async {
        var pl = Self.collection("9", "Popular", .popular, types: [.playlists]); pl.shelf = .playlists
        var mix = Self.collection("8", "Country", .themed, types: [.songs]); mix.shelf = .more
        let (m, done) = model(StubLoader(list: [Self.collection("1", "Pop"), pl, mix])); defer { done() }
        m.loadCollections(); await settle(m) { m.collections.count == 3 }
        #expect(["featuredCollections", "featuredPlaylists", "moreCollections"].allSatisfy { m.visibleShelves.contains($0) })
        var layout = m.discoverLayout
        layout.hidden.insert("featuredPlaylists")
        m.commitDiscoverLayout(layout)
        #expect(!m.visibleShelves.contains("featuredPlaylists") && m.visibleShelves.contains("featuredCollections") && m.visibleShelves.contains("moreCollections"))
    }

    @Test func aDirectoryIsRememberedPerShelfForBackNavigation() {
        let (m, done) = model(StubLoader(list: [])); defer { done() }
        m.directoryViews[.playlists] = .init(facet: .category(.languages), provider: "p", sort: .title, query: "hi")
        #expect(m.directoryViews[.playlists]?.facet == .category(.languages) && m.directoryViews[.featured] == nil, "one shelf's view never leaks into another's")
    }

    // MARK: ranking and popularity (1.3)

    @Test func listenBrainzArtistsKeepTheSourcesOrderAndOpenByName() {
        let fixture: [String: Any] = ["payload": ["artists": [["artist_name": "BTS", "listen_count": 5, "artist_mbid": "a"], ["artist_name": "  ", "listen_count": 4], ["artist_name": "Agust D", "listen_count": 3]]]]
        let items = ExploreLiveCollectionLoader.parseListenBrainzArtists(fixture)
        guard items.count == 2, case .artist(let first) = items[0], case .artist(let second) = items[1] else { Issue.record("expected two artists"); return }
        #expect(first.name == "BTS" && second.name == "Agust D" && first.id.isEmpty, "the order is the source's; an artist the source has no page for opens by name")
    }

    @Test func audiusUndergroundArtistsAreEachOnceWithTheirFollowers() {
        let fixture: [String: Any] = ["data": [["user": ["id": "1", "name": "ROBBSZ", "follower_count": 78]], ["user": ["id": "1", "name": "ROBBSZ", "follower_count": 78]], ["user": ["id": "2", "name": "SEBAS", "follower_count": 9]]]]
        let items = ExploreLiveCollectionLoader.parseAudiusUnderground(fixture)
        #expect(items.count == 2)
        if case .artist(let a) = items[1] { #expect(a.name == "SEBAS" && a.followers == 9) } else { Issue.record("expected an artist") }
    }

    @Test func artistsOnAChartAreTakenInChartOrderEachOnceAndAreNotARanking() {
        let a = MusicArtistRef(id: "1", name: "A"), b = MusicArtistRef(id: "2", name: "B")
        let tracks = [MusicTrack(id: "t1", providerID: "p", title: "x", durationMs: 1, artists: [a]), MusicTrack(id: "t2", providerID: "p", title: "y", durationMs: 1, artists: [b, a]), MusicTrack(id: "t3", providerID: "p", title: "z", durationMs: 1, artists: [a])]
        let items = ExploreLiveCollectionLoader.artistsOnChart(tracks)
        #expect(items.count == 2)
        let loader = ExploreLiveCollectionLoader(registry: .builtIn(), fetcher: StubFetcher(songs: 1))
        let derived = loader.deezerArtistCollections(genres: []).first { $0.category == .onTheCharts }
        #expect(derived?.isRanked == false && derived?.evidence == .derivedFromChart, "a list taken from a song chart is not presented as an artist ranking")
    }

    @Test func deezerArtistCollectionsSayWhatTheirOrderMeansAndCarryNoCountryOrLanguage() {
        let loader = ExploreLiveCollectionLoader(registry: .builtIn(), fetcher: StubFetcher(songs: 1))
        let genres = ExploreLiveCollectionLoader.parseEditorial(["data": [["id": 0, "name": "All"], ["id": 132, "name": "Pop"]]], retrieved: Date())
        let all = loader.deezerArtistCollections(genres: genres)
        func one(_ c: ExploreCollectionCategory) -> [ExploreCollection] { all.filter { $0.category == c } }
        #expect(one(.topArtists).count == 1 && one(.topArtists)[0].isRanked && one(.topArtists)[0].evidence == .providerChart)
        #expect(one(.genres).isEmpty, "Deezer's artist chart is the same list for every genre, so no genre artist ranking is offered from it")
        #expect(one(.onTheCharts).count == 2 && one(.onTheCharts).allSatisfy { !$0.isRanked && $0.evidence == .derivedFromChart })
        #expect(all.allSatisfy { $0.contentTypes == [.artists] && $0.languageRaw == nil && $0.providerID == DeezerDiscoveryProvider.id })
        #expect(Set(ExploreCollectionEvidence.allCases.map(\.label)).count == ExploreCollectionEvidence.allCases.count, "every kind of evidence reads differently")
    }

    @Test func artistsBehindUndergroundSongsAreDerivedNotARankingAndSongsKeepTheirOwnEvidence() {
        #expect(ExploreCollectionEvidence.derivedFromTracks.label.contains("not an artist ranking"))
        let fixture: [String: Any] = ["data": [["user": ["id": "1", "name": "A", "follower_count": 3, "profile_picture": ["150x150": "https://x/a.jpg"]]]]]
        let items = ExploreLiveCollectionLoader.parseAudiusUnderground(fixture)
        if case .artist(let a)? = items.first { #expect(a.thumbnails.first?.url == "https://x/a.jpg" && a.followers == 3) } else { Issue.record("expected an artist") }
    }

    @Test func audiusGenresAreReadFromItsAnswerMostCommonFirstAndUsersAndPlaylistsParse() {
        let counts = ExploreLiveCollectionLoader.genreCounts(["data": [["genre": "Rock"], ["genre": "Pop"], ["genre": "Rock"], ["genre": ""], ["title": "x"]]])
        #expect(counts.map(\.key) == ["Rock", "Pop"] && counts[0].value == 2)
        let users = ExploreLiveCollectionLoader.parseAudiusUsers(["data": [["name": "Zedd", "follower_count": 9], ["name": " "], ["name": "Disclosure"]]])
        #expect(users.count == 2)
        let lists = ExploreLiveCollectionLoader.parseAudiusPlaylists(["data": [["id": "p1", "playlist_name": "Hot & New", "user": ["name": "Audius"]]]])
        if case .playlist(let p)? = lists.first { #expect(p.providerID == "audius" && p.id == "p1") } else { Issue.record("expected a playlist") }
    }

    @Test func listenBrainzPeriodsSayWhatDatesTheyCoverAndWhenStaleDataWasLastMade() {
        let now = Date(timeIntervalSince1970: 1_795_000_000)
        let fresh = ExploreLiveCollectionLoader.listenBrainzSummary(from: now.addingTimeInterval(-7 * 86_400), to: now, updated: now.addingTimeInterval(-3_600), now: now, allTime: false)
        let stale = ExploreLiveCollectionLoader.listenBrainzSummary(from: now.addingTimeInterval(-7 * 86_400), to: now, updated: now.addingTimeInterval(-20 * 86_400), now: now, allTime: false)
        let all = ExploreLiveCollectionLoader.listenBrainzSummary(from: nil, to: nil, updated: nil, now: now, allTime: true)
        #expect(fresh.contains("–") && !fresh.contains("last updated"), "a fresh period shows its dates only")
        #expect(stale.contains("last updated"), "an old statistic says when it was made")
        #expect(!all.contains("–"), "all time has no date range")
    }

    @Test func emergingIsOnlyWhatASourceDefinesAsEmergingAndTheShelfAppearsWhenItHasContent() async {
        let (m, done) = model(StubLoader(list: [])); defer { done() }
        #expect(DiscoverRegistry.descriptor("emergingArtists")?.isBuilt == true)
        m.loadCollections(); await settle(m) { m.collectionsDirectory == .failed || m.collectionsDirectory == .loaded([]) }
        #expect(!m.isAvailable("emergingArtists") || m.collections(in: .emergingArtists).isEmpty, "without an emerging list there is nothing to show; no artist is called emerging for being new to the app")
    }

    // MARK: paging and quota (1.3 final)

    @Test func pagedListsReadUntilTheSourceRunsOutOrTheCapAndKeepWhatWasReadWhenALaterPageFails() async throws {
        let items: @Sendable (Int, Int) -> [MusicBrowseItem] = { n, from in (0..<n).map { .artist(MusicArtist(id: "", providerID: "", name: "A\(from + $0)")) } }
        let all = try await ExploreLiveCollectionLoader.paged(size: 100, cap: 500) { offset in let n = offset < 200 ? 100 : 30; return (items(n, offset), n) }
        #expect(all.count == 230, "pages of 100, 100 and a short last page of 30: everything the source had")
        let capped = try await ExploreLiveCollectionLoader.paged(size: 100, cap: 300) { offset in (items(100, offset), 100) }
        #expect(capped.count == 300, "a source that never ends stops at the cap")
        let partial = try await ExploreLiveCollectionLoader.paged(size: 100, cap: 500) { offset in if offset == 0 { return (items(100, 0), 100) }; throw MusicError.network("down") }
        #expect(partial.count == 100, "a later page failing keeps the first")
        do { _ = try await ExploreLiveCollectionLoader.paged(size: 100, cap: 500) { _ in throw MusicError.network("down") }; Issue.record("expected a failure") } catch {}
    }

    @Test func aPageWithUnlistableRowsIsStillAFullPageSoTheListDoesNotEndEarly() async throws {
        let items: @Sendable (Int, Int) -> [MusicBrowseItem] = { n, from in (0..<n).map { .artist(MusicArtist(id: "", providerID: "", name: "A\(from + $0)")) } }
        let all = try await ExploreLiveCollectionLoader.paged(size: 100, cap: 500) { offset in offset < 200 ? (items(92, offset), 100) : (items(10, offset), 10) }
        #expect(all.count == 92 + 92 + 10, "a page of 100 rows of which 92 can be shown is full: the next page is read")
        #expect(ExploreLiveCollectionLoader.rawCount(["payload": ["artists": [1, 2, 3]]], ["payload", "artists"]) == 3 && ExploreLiveCollectionLoader.rawCount(["data": []], ["data"]) == 0)
    }

    @Test func aListThatReachesItsCapIsSaidToHaveMore() {
        let loader = ExploreLiveCollectionLoader(registry: .builtIn(), fetcher: StubFetcher(songs: 1))
        let lb = loader.deezerArtistCollections(genres: []).filter { $0.listCap != nil }
        #expect(lb.isEmpty, "Deezer's chart lists end at the source's own total, so they carry no cap")
        #expect(ExploreLiveCollectionLoader.audiusCap == 500 && ExploreLiveCollectionLoader.listenBrainzCap == 300)
    }

    @Test func deezerQuotaPausesEveryRequestOnceAndDoesNotRetryInABurst() async {
        let gate = DeezerRequestGate()
        await gate.trip(0.05)
        let t0 = Date()
        await gate.wait()
        #expect(Date().timeIntervalSince(t0) >= 0.04, "a request after a quota answer waits for the shared pause")
        let t1 = Date()
        for _ in 0..<5 { await gate.wait() }
        #expect(Date().timeIntervalSince(t1) >= 4 * DeezerRequestGate.spacing - 0.02, "requests are spaced: five need at least four gaps, so a burst cannot pass 8 a second")
    }
}
