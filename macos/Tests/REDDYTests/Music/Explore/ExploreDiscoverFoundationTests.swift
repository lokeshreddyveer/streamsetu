import Testing
import Foundation
@testable import REDDY

/// Section 1.1: Discover's shared contracts. The registry, the per-section states and refresh, the one navigation entry, and Discover's independence from country and language.
@MainActor @Suite("Explore: Discover foundation", .serialized)
struct ExploreDiscoverFoundationTests {
    private struct Rig { let model: ExploreModel; let hub: MusicHub; let defaults: UserDefaults; let cleanup: () -> Void }
    private func rig(region: String = "us", enable: [String] = [ITunesChartsDiscoveryProvider.id, DeezerDiscoveryProvider.id, ListenBrainzDiscoveryProvider.id, AudiusTrendingDiscoveryProvider.id], fetcher: (any ExploreFetching)? = nil) -> Rig {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("d11-\(UUID().uuidString)", isDirectory: true)
        let suite = "d11.\(UUID().uuidString)"; let defaults = UserDefaults.test(suiteName: suite)!
        defaults.set(region, forKey: MusicDiscoveryRegion.defaultsKey)
        let hub = MusicHub(directory: root, defaults: defaults)
        for id in enable { hub.registry.setEnabled(true, id: id) }
        let model = ExploreModel(hub: hub, defaults: defaults, choice: MusicRegionChoice(defaults: defaults), fetcher: fetcher ?? StubFetcher(songs: 8), retryPause: 0)
        return Rig(model: model, hub: hub, defaults: defaults) { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
    }

    // MARK: the registry

    @Test func theNineteenSectionsHaveStableUniqueIdsAndAFixedDefaultOrder() {
        let all = DiscoverRegistry.all
        #expect(all.count == 19 && Set(all.map(\.id)).count == 19)
        #expect(Set(all.map(\.defaultOrder)).count == 19 && all.map(\.defaultOrder).sorted() == Array(0..<19))
        #expect(DiscoverRegistry.defaultOrder.first == "featuredCollections" && DiscoverRegistry.defaultOrder.last == "moreCollections")
        let planned = ["featuredCollections", "trendingNow", "topSongsWorldwide", "topAlbumsWorldwide", "popularArtists", "newReleases", "featuredPlaylists", "chartsAroundTheWorld", "exploreByLanguage", "exploreByGenre",
                       "moodsAndActivities", "emergingArtists", "independentMusic", "musicThroughTheYears", "soundtracksAndScores", "classicalAndTraditional", "communityFavorites", "musicCultures", "moreCollections"]
        #expect(DiscoverRegistry.defaultOrder == planned)
        #expect(all.allSatisfy { !$0.title.isEmpty && $0.isCustomizable })
    }

    @Test func aSectionThatIsNotBuiltIsNeverDrawnOrOfferedNotEvenWithEverySourceOn() {
        let r = rig(enable: [ITunesChartsDiscoveryProvider.id, DeezerDiscoveryProvider.id, ListenBrainzDiscoveryProvider.id, AudiusTrendingDiscoveryProvider.id, ExploreCapabilityRegistry.spotifyRegistryID, JioSaavnDiscoveryProvider.id]); defer { r.cleanup() }
        let unbuilt = DiscoverRegistry.all.filter { !$0.isBuilt }.map(\.id)
        for id in unbuilt { #expect(!r.model.isAvailable(id), Comment(rawValue: id)); #expect(!r.model.visibleShelves.contains(id), Comment(rawValue: id)); #expect(r.model.sectionState(id) == .unavailable, Comment(rawValue: id)) }
        #expect(DiscoverRegistry.descriptor("classicalAndTraditional")?.isBuilt == true && DiscoverRegistry.descriptor("musicCultures")?.isBuilt == true, "section 1.6 built these")
        #expect(r.model.visibleShelves.allSatisfy { DiscoverRegistry.descriptor($0)?.isBuilt == true })
    }

    @Test func everyShowAllDestinationIsOneOfTheSharedOnes() {
        let routes = DiscoverRegistry.all.compactMap(\.destination)
        #expect(!routes.isEmpty)
        let byID = Dictionary(uniqueKeysWithValues: DiscoverRegistry.all.map { ($0.id, $0.destination) })
        #expect(byID["topSongsWorldwide"] == .globalCharts(.songs) && byID["topAlbumsWorldwide"] == .globalCharts(.albums) && byID["popularArtists"] == .globalCharts(.artists)  /* 2.2.11: Popular artists opens the Global Artist Chart; the artists-on-the-charts collections are one tap on from it */ && byID["emergingArtists"] == .collectionDirectory(.emergingArtists, "overview"))
        #expect(byID["exploreByLanguage"] == .route(.languages) && byID["exploreByGenre"] == .route(.genres) && byID["moodsAndActivities"] == .route(.moods))
        #expect(byID["newReleases"] == .collectionDirectory(.newReleases, "overview") && byID["trendingNow"] == .collection("discover-audius|trending-songs|week") && byID["communityFavorites"] == .collectionDirectory(.community, "overview"))
    }

    // MARK: saved order

    @Test func anOrderSavedBeforeSectionsHadIdsIsCarriedOver() {
        let suite = "d11m.\(UUID().uuidString)"; let d = UserDefaults.test(suiteName: suite)!; defer { d.removePersistentDomain(forName: suite) }
        let old = #"{"order":["songs","featured","languages","releases","albums","artists","genres","independent","community","soundtracks"],"hidden":["community","albums"]}"#
        d.set(Data(old.utf8), forKey: ExploreDiscoverLayout.key)
        let l = ExploreDiscoverLayout.load(d)
        #expect(l.order.prefix(4) == ["topSongsWorldwide", "chartsAroundTheWorld", "exploreByLanguage", "newReleases"])
        #expect(l.hidden == ["communityFavorites", "topAlbumsWorldwide"], "what was hidden stays hidden")
        #expect(Set(l.order) == Set(DiscoverRegistry.defaultOrder) && l.order.count == 19, "every section is there once, new ones included")
    }

    // MARK: Discover has no country and no language

    @Test func discoverIsWorldwideWhateverCountryAndLanguageOtherScreensHold() {
        let r = rig(region: "us"); defer { r.cleanup() }
        #expect(r.model.selection.tab == .discover && r.model.selection.region.isEmpty && r.model.selection.languages.isEmpty)
        r.model.choose(tab: .charts); r.model.choose(region: "jp")
        r.model.choose(tab: .browse); r.model.push(.language("telugu"))
        r.model.choose(tab: .discover)
        #expect(r.model.selection.region.isEmpty && r.model.selection.languages.isEmpty && r.model.selection.genre == nil && r.model.routes.isEmpty, "nothing reached Discover")
    }

    // MARK: one navigation entry

    @Test func aLanguageOpensTheSamePageFromDiscoverAndFromBrowseWithNoCountry() {
        let r = rig(); defer { r.cleanup() }
        r.model.navigate(.language("english"))
        let fromDiscover = (r.model.routes, r.model.selection.languages, r.model.selection.region)
        r.model.choose(tab: .browse); r.model.navigate(.language("english"))
        let fromBrowse = (r.model.routes, r.model.selection.languages, r.model.selection.region)
        #expect(fromDiscover.0 == fromBrowse.0 && fromDiscover.1 == fromBrowse.1 && fromDiscover.2 == fromBrowse.2)
        #expect(fromBrowse.0 == [.language("english")] && fromBrowse.2.isEmpty, "the same page, with no country")
    }

    @Test func aCountryChartOpensTheSameChartFromEveryEntryAndKeepsNoLanguage() {
        let r = rig(); defer { r.cleanup() }
        r.model.navigate(.countryCharts("jp"))
        let first = r.model.selection
        #expect(first.tab == .charts && r.model.chartMode == .country && first.region == "jp" && first.languages.isEmpty)
        r.model.choose(tab: .discover); r.model.navigate(.countryCharts("jp"))
        #expect(r.model.selection == first, "the same destination however it is reached")
    }

    @Test func globalChartsOpenWithNeitherCountryNorLanguageForTheContentTypeAsked() {
        let r = rig(); defer { r.cleanup() }
        r.model.navigate(.globalCharts(.albums))
        // Phase 2.1: a worldwide chart opens the shared Chart Detail (the chart's own identity), with no country and no language and the kind asked
        guard case .chart(let chosen)? = r.model.routes.last else { Issue.record("the worldwide chart opens the shared Chart Detail"); return }
        #expect(chosen.region.isEmpty && chosen.languages.isEmpty && chosen.type == .albums)
        #expect(ExploreChartID(chosen) == ExploreChartID(ExploreSelection(tab: .discover, region: "", window: chosen.window, type: .albums)), "the same chart whichever tab it came from")
    }

    // MARK: states and refresh are per section

    @Test func eachSectionHasItsOwnStateAndOneLoadingDoesNotMarkAnother() {
        let r = rig(); defer { r.cleanup() }
        #expect(r.model.sectionState("popularArtists") == .idle || r.model.sectionState("popularArtists") == .loading || r.model.sectionState("popularArtists") == .content)
        r.model.reload()
        #expect(r.model.sectionState("topSongsWorldwide") == .loading, "asked at once")
        #expect(r.model.sectionState("popularArtists") != .loading, "asked only when in view")
        #expect(r.model.sectionState("communityFavorites") != .loading)
    }

    /// Remembers which source and kind of list each ask was for.
    private final class Counting: ExploreFetching, @unchecked Sendable {
        private let lock = NSLock(); private var asked: [String] = []
        func rows(for plan: ExploreSourcePlan) async throws -> [MusicBrowseItem] {
            lock.withLock { asked.append("\(plan.providerID)|\(plan.type.rawValue)|\(plan.region)") }
            return (0..<6).map { .track(MusicTrack(id: "\($0)", providerID: plan.providerID, title: "S\($0)", durationMs: 0, artists: [MusicArtistRef(id: "a", name: "A")])) }
        }
        func sourceName(_ providerID: String) -> String { providerID }
        var log: [String] { lock.withLock { asked } }
        func clear() { lock.withLock { asked = [] } }
    }

    @Test func refreshingOneSectionAsksOnlyForThatSection() async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("d11c-\(UUID().uuidString)", isDirectory: true)
        let suite = "d11c.\(UUID().uuidString)"; let defaults = UserDefaults.test(suiteName: suite)!
        defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
        defaults.set("us", forKey: MusicDiscoveryRegion.defaultsKey)
        let hub = MusicHub(directory: root, defaults: defaults)
        for id in [DeezerDiscoveryProvider.id, ListenBrainzDiscoveryProvider.id, AudiusTrendingDiscoveryProvider.id] { hub.registry.setEnabled(true, id: id) }
        let fetcher = Counting()
        let model = ExploreModel(hub: hub, defaults: defaults, choice: MusicRegionChoice(defaults: defaults), fetcher: fetcher, retryPause: 0)
        model.reload(); model.ensureLoaded(.asides); model.ensureLoaded(.community)
        let end = Date().addingTimeInterval(5)
        while Date() < end, model.preview.isLoading || model.community.isLoading || model.albums.isLoading || model.artists.isLoading { try? await Task.sleep(nanoseconds: 3_000_000) }
        fetcher.clear()
        model.refresh(section: "communityFavorites")
        for _ in 0..<400 where fetcher.log.isEmpty { try? await Task.sleep(nanoseconds: 2_000_000) }
        try? await Task.sleep(nanoseconds: 60_000_000)   // the same answer settled, so a source asked by mistake would show
        let asked = fetcher.log
        #expect(!asked.isEmpty && asked.allSatisfy { $0.hasPrefix(ListenBrainzDiscoveryProvider.id) }, "only the community source was asked: \(asked)")
        fetcher.clear()
        model.refresh(section: "topAlbumsWorldwide")
        for _ in 0..<400 where fetcher.log.isEmpty { try? await Task.sleep(nanoseconds: 2_000_000) }
        try? await Task.sleep(nanoseconds: 60_000_000)
        let albums = fetcher.log
        #expect(!albums.isEmpty && albums.allSatisfy { $0.contains("|albums|") }, "only album lists were asked: \(albums)")
    }

    @Test func aFailedSourceIsFailedForItsSectionAloneAndEmptyIsNotFailed() async {
        let none = ExploreResolver.Result<MusicBrowseItem>(primary: nil, additional: [], noData: .sourcesFailed, alternatives: [], unknownLanguage: 0)
        let empty = ExploreResolver.Result<MusicBrowseItem>(primary: nil, additional: [], noData: .noSourceForRegion, alternatives: [], unknownLanguage: 0)
        #expect(ExploreChartState.loaded(none).result?.noData == .sourcesFailed && ExploreChartState.loaded(empty).result?.noData == .noSourceForRegion)
        #expect(DiscoverSectionState.partial.shelfBody == .content && DiscoverSectionState.idle.shelfBody == .content, "a partial answer is shown while it completes")
        #expect(DiscoverSectionState.failed.shelfBody == .failed && DiscoverSectionState.empty.shelfBody == .empty && DiscoverSectionState.loading.shelfBody == .loading)
    }

    @Test func everyContentTypeOfTheContractExistsOnce() {
        #expect(DiscoveryContentType.allCases.count == 13)
        let types = Set(DiscoverRegistry.all.map(\.contentType))
        #expect(types.isSuperset(of: [.songs, .albums, .artists, .playlists, .charts, .languages, .genres, .moods, .eras, .cultures, .collections]))
    }

    /// A source that is down for the songs but answers for everything else.
    private final class DownForSongs: ExploreFetching, @unchecked Sendable {
        func rows(for plan: ExploreSourcePlan) async throws -> [MusicBrowseItem] {
            if plan.type == .songs && plan.providerID == DeezerDiscoveryProvider.id { throw MusicError.network("down") }
            return (0..<6).map { .track(MusicTrack(id: "\($0)", providerID: plan.providerID, title: "S\($0)", durationMs: 0, artists: [MusicArtistRef(id: "a", name: "A")])) }
        }
        func sourceName(_ providerID: String) -> String { providerID }
    }

    @Test func aSourceThatIsDownFailsItsOwnSectionAndNoOtherOne() async {
        let r = rig(enable: [DeezerDiscoveryProvider.id], fetcher: DownForSongs()); defer { r.cleanup() }
        r.model.reload(); r.model.ensureLoaded(.asides)
        let end = Date().addingTimeInterval(6)
        while Date() < end, r.model.preview.isLoading || r.model.albums.isLoading || r.model.artists.isLoading { try? await Task.sleep(nanoseconds: 3_000_000) }
        #expect(r.model.sectionState("topSongsWorldwide") == .failed, "the songs source is down")
        #expect(r.model.sectionState("topAlbumsWorldwide") == .content && r.model.sectionState("popularArtists") == .content, "the other sections are untouched")
        let p = r.model.discoverPresentation
        #expect(p.sectionStates["topSongsWorldwide"] == .failed && p.sectionStates["topAlbumsWorldwide"] == .content)
        #expect(p.sectionOrder == DiscoverRegistry.defaultOrder && p.hiddenSections.isEmpty)
        #expect(p.sectionStates["classicalAndTraditional"] == nil, "an unbuilt section has no state at all")
    }

    @Test func aSectionBeingAskedAgainKeepsShowingItsAnswerAsPartial() async {
        let r = rig(enable: [DeezerDiscoveryProvider.id]); defer { r.cleanup() }
        r.model.reload()
        let end = Date().addingTimeInterval(6)
        while Date() < end, r.model.preview.isLoading { try? await Task.sleep(nanoseconds: 3_000_000) }
        #expect(r.model.sectionState("topSongsWorldwide") == .content)
        r.model.reload()
        #expect(r.model.sectionState("topSongsWorldwide") == .partial, "the earlier answer stays on screen while the new one comes")
        #expect(r.model.sectionState("topSongsWorldwide").shelfBody == .content)
    }

    @Test func everySectionIsWorldwideAndCarriesNoCountryOrLanguage() {
        #expect(DiscoverRegistry.all.allSatisfy { $0.context == .worldwide })
    }

    @Test func soundtracksHasItsRouteButIsNotShownUntilItHasWorldwideContent() {
        let d = DiscoverRegistry.descriptor("soundtracksAndScores")
        #expect(d?.destination == .route(.specialty("soundtracks", "")) && d?.isBuilt == true)
        let r = rig(); defer { r.cleanup() }
        #expect(!r.model.visibleShelves.contains("soundtracksAndScores") && r.model.sectionState("soundtracksAndScores") == .unavailable)
    }
}
