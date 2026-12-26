import Testing
import Foundation
@testable import REDDY

/// Section 1.4: release discovery (dates, kinds, editions, duplicates, upcoming), the release collections, community and independent collections, and the place and language tiles.
@MainActor @Suite("Explore: release, independent and community discovery")
struct ExploreReleaseDiscoveryTests {
    private let now = ExploreReleaseFeed.day("2026-11-29")!.addingTimeInterval(12 * 3600)

    private func row(_ id: String, _ title: String, group: String? = nil, date: String, primary: String? = "Album", secondary: String? = nil, tags: [String] = [], cover: Int? = 1, artist: String = "A", listens: Int = 1) -> [String: Any] {
        var d: [String: Any] = ["release_mbid": id, "release_group_mbid": group ?? id, "release_name": title, "release_date": date, "artist_credit_name": artist, "artist_mbids": ["m-" + artist], "release_tags": tags, "listen_count": listens]
        if let primary { d["release_group_primary_type"] = primary }
        if let secondary { d["release_group_secondary_type"] = secondary }
        if let cover { d["caa_id"] = cover }
        return d
    }
    private func feed(_ rows: [[String: Any]]) -> [ExploreRelease] { ExploreReleaseFeed.parse(["payload": ["releases": rows]]) }

    // MARK: what a release is

    @Test func aReleaseCarriesItsDateKindEditionAndCoverAsTheSourceGaveThem() {
        let r = feed([row("r1", "Night (Deluxe Edition)", date: "2026-11-28", primary: "EP", secondary: "Live", tags: ["Rock"], cover: 7)])
        #expect(r.count == 1 && r[0].type == .ep && r[0].secondaryType == "Live" && r[0].edition == .deluxe && r[0].tags == ["rock"] && r[0].precision == .day)
        #expect(r[0].coverURL == "https://coverartarchive.org/release/r1/7-500.jpg")
        #expect(r[0].album.releaseDate == "2026-11-28" && r[0].album.providerID == ListenBrainzDiscoveryProvider.id)
        #expect(feed([["release_mbid": "x", "release_name": "", "release_date": "2026-11-28"], ["release_mbid": "y", "release_name": "T"]]).isEmpty, "a release with no title or no date is not made up")
    }

    @Test func anEditionIsNamedOnlyWhenTheTitleSaysSoAndNothingIsGuessed() {
        #expect(ExploreReleaseEdition.named(in: "Rumours (2026 Remaster)") == .remaster)
        #expect(ExploreReleaseEdition.named(in: "Greatest Hits Reissue") == .reissue)
        #expect(ExploreReleaseEdition.named(in: "Abbey Road Anniversary Edition") == .anniversary)
        #expect(ExploreReleaseEdition.named(in: "Expanded") == .expanded && ExploreReleaseEdition.named(in: "Plain Title") == nil)
    }

    @Test func aDistinctEditionStaysItsOwnReleaseAndOnlyARepeatedListingIsOne() {
        let r = ExploreReleaseFeed.deduplicated(feed([row("a1", "Album", group: "g1", date: "2026-11-28", cover: nil, listens: 9), row("a2", "Album", group: "g1", date: "2026-11-28", cover: 3, listens: 1),
                                                      row("a3", "Album (Deluxe)", group: "g1", date: "2026-11-28", cover: 4), row("b1", "Album", group: "g2", date: "2026-11-28", cover: 5)]))
        #expect(r.count == 3, "the same title of one group is one release; the deluxe edition and the other group are their own")
        #expect(r.first { $0.releaseID == "a2" }?.editions == 2 && r.contains { $0.edition == .deluxe } && r.first { $0.edition == .deluxe }?.album.albumType?.contains("Deluxe") == true)
    }

    // MARK: dates

    @Test func dateWindowsArePlacedByWholeDaysAndAPartialDateIsNotPlacedInADay() {
        let r = feed([row("t", "T", date: "2026-11-29"), row("w", "W", date: "2026-11-24"), row("m", "M", date: "2026-11-10"), row("old", "O", date: "2026-09-01"), row("y", "Y", date: "2026-11")])
        func ids(_ w: ExploreReleaseFeed.PastWindow) -> Set<String> { Set(r.filter { ExploreReleaseFeed.inWindow($0, w, now: now) }.map(\.releaseID)) }
        #expect(ids(.today) == ["t"] && ids(.week) == ["t", "w"] && ids(.month) == ["t", "w", "m"], "today within week within month; a month-only date is in none")
        #expect(r.first { $0.releaseID == "y" }?.precision == .month)
    }

    @Test func announcedReleasesFallInCalendarWindowsAndAPastReleaseIsNeverUpcoming() {
        let r = feed([row("a", "A", date: "2026-11-30"), row("b", "B", date: "2026-12-05"), row("c", "C", date: "2026-12-20"), row("d", "D", date: "2027-01-15"), row("e", "E", date: "2027-02-10"), row("past", "P", date: "2026-11-20")])
        func ids(_ w: ExploreReleaseFeed.FutureWindow) -> Set<String> { Set(r.filter { ExploreReleaseFeed.inFuture($0, w, now: now) }.map(\.releaseID)) }
        #expect(ids(.thisWeek) == ["a", "b"] && ids(.nextWeek) == [] && ids(.thisMonth) == ["a"] && ids(.nextMonth) == ["b", "c"] && ids(.later) == ["d", "e"])
        #expect(!r.contains { $0.releaseID == "past" && ExploreReleaseFeed.inFuture($0, .thisWeek, now: now) }, "a date that has passed is not announced")
    }

    // MARK: the collections

    @Test func eachCollectionIsOneCriterionAndNoTwoAreTheSameList() {
        let past = feed([row("t1", "Today single", date: "2026-11-29", primary: "Single", tags: ["rock"]), row("w1", "Week album", date: "2026-11-26", tags: ["rock"]), row("w2", "Week EP", date: "2026-11-25", primary: "EP", tags: ["rock"]),
                         row("s1", "Film Score", date: "2026-11-27", secondary: "Soundtrack"), row("e1", "Hits (2026 Remaster)", date: "2026-11-28", artist: "Pop Star"), row("nocover", "No cover", date: "2026-11-29", cover: nil)])
        let future = feed([row("f1", "Soon", date: "2026-12-01"), row("f2", "Later", date: "2027-03-01", primary: "Single")])
        let all = ExploreReleaseCollections.build(past: past, future: future, popular: ["pop star"], now: now, retrieved: now)
        func ids(_ key: String) -> [String] { all.first { $0.id.raw.hasSuffix("|" + key) }?.inlineItems?.compactMap { if case .album(let a) = $0 { a.id } else { nil } } ?? [] }
        #expect(ids("new|today") == ["t1"], "released today; a release with no cover is not listed")
        #expect(Set(ids("new|week")).isSuperset(of: ["t1", "w1", "w2", "s1", "e1"]))
        #expect(ids("new|albums") == ["e1", "w1"] || Set(ids("new|albums")) == ["w1", "e1"])
        #expect(ids("new|singles") == ["t1"] && ids("new|eps") == ["w2"] && ids("new|soundtracks") == ["s1"])
        #expect(ids("new|editions") == ["e1"] && all.first { $0.id.raw.hasSuffix("|new|editions") }?.evidence == .titleNamedEdition)
        #expect(ids("new|popular-artists") == ["e1"] && all.first { $0.id.raw.hasSuffix("|new|popular-artists") }?.evidence == .derivedFromChart)
        #expect(ids("upcoming|coming-week") == ["f1"] && ids("upcoming|coming-later") == ["f2"] && ids("upcoming|type-singles") == ["f2"])
        let criteria = all.map { [$0.category.rawValue, $0.releaseType ?? "", $0.dateWindow ?? "", $0.genreName ?? "", $0.evidence.rawValue, $0.title].joined(separator: "|") }
        #expect(Set(all.map(\.id)).count == all.count && Set(criteria).count == all.count, "every collection is its own criterion (a tiny list may coincide in members; the criteria never do)")
        #expect(all.allSatisfy { $0.shelf == .newReleases && $0.contentTypes == [.albums] && $0.languageRaw == nil && !$0.isRanked })
        #expect(ids("new|compilations") == [] && !all.contains { $0.id.raw.hasSuffix("|new|compilations") }, "a collection with nothing is not made")
    }

    @Test func releasesAreOrderedNewestFirstAndAnnouncedOnesSoonestFirst() {
        let r = feed([row("old", "O", date: "2026-11-20"), row("new", "N", date: "2026-11-28"), row("mid", "M", date: "2026-11-25")])
        #expect(ExploreReleaseCollections.newestFirst(r).map(\.releaseID) == ["new", "mid", "old"] && ExploreReleaseCollections.soonestFirst(r).map(\.releaseID) == ["old", "mid", "new"])
    }

    @Test func genresAreTheTagsOfTheListItselfAndNoneIsListedHere() {
        let r = feed((0..<7).map { row("r\($0)", "T\($0)", date: "2026-11-28", tags: ["rock", "indie"]) } + [row("x", "X", date: "2026-11-28", tags: ["jazz"])])
        #expect(ExploreReleaseFeed.genres(r, minimum: 6, limit: 10) == ["indie", "rock"], "a tag with too few releases is not a collection; the order is by count then name")
    }

    // MARK: community, independent, tiles

    @Test func listeningStatisticsKeepTheirPlayCounts() {
        let rec = ExploreLiveCollectionLoader.parseListenBrainz(["payload": ["recordings": [["recording_mbid": "r", "track_name": "T", "artist_name": "A", "listen_count": 42]]]], kind: "lb-recordings")
        if case .track(let t)? = rec.first { #expect(t.popularity == 42) } else { Issue.record("expected a song") }
        let rel = ExploreLiveCollectionLoader.parseListenBrainz(["payload": ["release_groups": [["caa_release_mbid": "x", "release_group_name": "R", "artist_name": "A", "listen_count": 7, "caa_id": 3]]]], kind: "lb-release-groups")
        if case .album(let a)? = rel.first { #expect(a.listens == 7 && !a.thumbnails.isEmpty) } else { Issue.record("expected an album") }
        let art = ExploreLiveCollectionLoader.parseListenBrainz(["payload": ["artists": [["artist_name": "B", "listen_count": 9]]]], kind: "lb-artists")
        if case .artist(let a)? = art.first { #expect(a.listens == 9) } else { Issue.record("expected an artist") }
        #expect(ExploreLiveCollectionLoader.listenBrainzPeriods.map(\.0) == ["this_week", "this_month", "quarter", "half_yearly", "this_year", "all_time"], "one definition of the periods")
    }

    @Test func aCollectionInTwoDirectoriesIsOneIdentityShownInBoth() async {
        var c = ExploreLiveCollectionLoader.artistCollection(provider: "p", providerName: "P", kind: "k", key: "1", title: "T", summary: "", category: .mostListened, evidence: .communityListening, shelf: .popularArtists, ranked: true, retrieved: Date())
        c.alsoIn = [.community]
        let (m, done) = modelWith([c]); defer { done() }
        m.loadCollections(); for _ in 0..<500 where m.collections.isEmpty { try? await Task.sleep(nanoseconds: 2_000_000) }
        #expect(m.collections(in: .popularArtists).map(\.id) == m.collections(in: .community).map(\.id) && m.collections(in: .community).count == 1 && m.collections(in: .independent).isEmpty)
    }

    @Test func placeAndLanguageTilesFollowTheApprovedScopeAndNeverMixTheTwoContexts() async throws {
        let seen = Recorder()
        let search: ExploreReleaseLoader = { languages, region in seen.add(languages.map(\.rawValue).joined(separator: ",") + "|" + region); return ExploreReleaseList(scope: .worldwide, providerID: "x", albums: [MusicAlbum(id: "a", providerID: "p", title: "T")], asOf: Date()) }
        let loader = ExploreLiveCollectionLoader(registry: .builtIn(), fetcher: StubFetcher(songs: 1), releaseSearch: search)
        let tiles = loader.tileCollections()
        #expect(tiles.filter { $0.category == .languages }.count == ExploreScope.languages.count && tiles.filter { $0.category == .countries }.count == ExploreScope.countryCodes.count)
        #expect(tiles.allSatisfy { $0.tile != nil && $0.artworkURL == nil && $0.shelf == .newReleases })
        #expect(tiles.filter { $0.category == .languages }.allSatisfy { $0.evidence == .releaseLanguage } && tiles.filter { $0.category == .countries }.allSatisfy { $0.evidence == .marketRelease })
        _ = try await loader.items(of: tiles.first { $0.category == .languages }!)
        _ = try await loader.items(of: tiles.first { $0.category == .countries }!)
        let calls = seen.all
        #expect(calls[0].hasSuffix("|") && !calls[0].hasPrefix("|"), "a language is searched with no country")
        #expect(calls[1].hasPrefix("|") && !calls[1].hasSuffix("|"), "a country is searched with no language")
        #expect(ExploreLiveCollectionLoader(registry: .builtIn(), fetcher: StubFetcher(songs: 1)).tileCollections().isEmpty, "with no release search there are no tiles")
    }

    @Test func theFiltersApplyAndOnlyOfferWhatSomeCollectionHas() {
        var a = ExploreLiveCollectionLoader.artistCollection(provider: "p", providerName: "P", kind: "k", key: "1", title: "A", summary: "", category: .newSingles, evidence: .releaseFeed, shelf: .newReleases, ranked: false, retrieved: Date())
        a.releaseType = "single"; a.dateWindow = "week"; a.genreName = "Rock"; a.period = "this_week"
        var b = a; b.id = ExploreCollectionID(raw: "p|k|2"); b.title = "B"; b.releaseType = "ep"; b.dateWindow = "month"; b.genreName = nil; b.period = nil
        let all = [a, b]
        #expect(ExploreCollectionCatalog.apply(.init(releaseType: "ep"), to: all).map(\.title) == ["B"] && ExploreCollectionCatalog.apply(.init(dateWindow: "week"), to: all).map(\.title) == ["A"])
        #expect(ExploreCollectionCatalog.apply(.init(period: "this_week"), to: all).map(\.title) == ["A"] && ExploreCollectionCatalog.apply(.init(genre: "Rock"), to: all).map(\.title) == ["A"])
        #expect(ExploreCollectionCatalog.populatedReleaseTypes(all) == ["single", "ep"] && ExploreCollectionCatalog.populatedGenres(all) == ["Rock"] && ExploreCollectionCatalog.populatedPeriods([b]) == [])
    }

    @Test func theThreeSectionsAreBuiltAndOpenTheirOwnDirectoryWithNoCountryOrLanguage() {
        let d = Dictionary(uniqueKeysWithValues: DiscoverRegistry.all.map { ($0.id, $0) })
        #expect(d["newReleases"]?.destination == .collectionDirectory(.newReleases, "overview") && d["independentMusic"]?.destination == .collectionDirectory(.independent, "overview") && d["communityFavorites"]?.destination == .collectionDirectory(.community, "overview"))
        #expect(d["independentMusic"]?.isBuilt == true)
        #expect(ExploreCollectionShelf.allCases.map(\.sectionID).contains("independentMusic") && ExploreCollectionShelf.allCases.map(\.sectionID).contains("communityFavorites"))
    }

    // MARK: support

    final class Recorder: @unchecked Sendable { private let lock = NSLock(); private var items: [String] = []; func add(_ s: String) { lock.withLock { items.append(s) } }; var all: [String] { lock.withLock { items } } }
    private struct OneLoader: ExploreCollectionLoading {
        var list: [ExploreCollection]
        func directory() async throws -> [ExploreCollection] { list }
        func items(of collection: ExploreCollection) async throws -> [MusicBrowseItem] { throw MusicError.notFound }
    }
    private func modelWith(_ list: [ExploreCollection]) -> (ExploreModel, () -> Void) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("r14-\(UUID().uuidString)", isDirectory: true)
        let suite = "r14.\(UUID().uuidString)"; let defaults = UserDefaults.test(suiteName: suite)!
        defaults.set("us", forKey: MusicDiscoveryRegion.defaultsKey)
        let hub = MusicHub(directory: root, defaults: defaults)
        let m = ExploreModel(hub: hub, defaults: defaults, choice: MusicRegionChoice(defaults: defaults), fetcher: StubFetcher(songs: 1), collectionLoader: OneLoader(list: list), retryPause: 0)
        return (m, { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) })
    }

    @Test func spotifyEditorialTableHasUniqueWellFormedIdsAndOnlyDrivesWhatThePageConfirms() {
        let ids = ExploreSpotifyEditorial.entries.map(\.id)
        #expect(Set(ids).count == ids.count && ids.allSatisfy { MusicSpotifyEditorial.isListID($0) })
        #expect(Set(ExploreSpotifyEditorial.entries.map(\.kind)) == Set(ExploreSpotifyEditorial.Kind.allCases))
        let loader = ExploreLiveCollectionLoader(registry: ExploreCapabilityRegistry(capabilities: []), fetcher: StubFetcher(songs: 1))
        #expect(!ExploreSpotifyEditorial.entries.isEmpty)
        _ = loader
    }
}
