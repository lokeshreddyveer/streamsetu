import Testing
import Foundation
@testable import REDDY

/// Global charts (Section 2.2): the shelves a page has, what a movement view shows, how rows are kept in the source's places, which genres and periods a source really has.
@Suite struct ExploreGlobalChartsTests {
    private func album(_ id: String, type: String?) -> MusicBrowseItem { .album(MusicAlbum(id: id, providerID: "p", title: "Album " + id, artists: [MusicArtistRef(id: "", name: "Artist")], thumbnails: [], albumType: type)) }
    private func list(_ items: [MusicBrowseItem], moves: [Int: ExploreChartMovement] = [:]) -> ExploreRankedList<MusicBrowseItem> {
        var l = ExploreRankedList(providerID: "p", title: "t", scope: .region(""), items: items)
        for (i, m) in moves { l.movements[ExploreItemKey.key(items[i])] = m }
        return l
    }
    private let registry = ExploreCapabilityRegistry.builtIn(spotifyCountries: [], learned: ExploreLearnedTables(deezerCharts: ["us": "1"]))

    // MARK: structure

    @Test func everyShelfIsOneChartAndNoRankingIsListedTwice() {
        for section in ExploreGlobalSection.allCases {
            let shelves = ExploreGlobalShelf.shelves(for: section, registry: registry)
            #expect(Set(shelves.map(\.id)).count == shelves.count, "a shelf appears once on \(section)")
            // two shelves never read the same chart AND show it the same way
            let shown = shelves.map { $0.selection().routeKey + "|" + $0.detail.only.rawValue + "|" + $0.detail.order.rawValue }
            #expect(Set(shown).count == shown.count)
        }
    }

    @Test func overviewHasTheFourTopChartsAndEachKindHasItsOwnPage() {
        let overview = ExploreGlobalShelf.shelves(for: .overview, registry: registry)
        for t in [ExploreChartType.songs, .albums, .artists, .playlists] { #expect(overview.contains { $0.kind == .top && $0.type == t }) }
        for s in [ExploreGlobalSection.songs, .albums, .artists, .playlists] {
            let shelves = ExploreGlobalShelf.shelves(for: s, registry: registry)
            #expect(shelves.first?.kind == .top && shelves.allSatisfy { $0.type == s.type })
        }
        // only songs have the biggest climbers and fallers
        #expect(ExploreGlobalShelf.shelves(for: .songs, registry: registry).contains { $0.kind == .climbers } && !ExploreGlobalShelf.shelves(for: .albums, registry: registry).contains { $0.kind == .climbers })
    }

    @Test func mostListenedIsListenBrainzAndTrendingPlaylistsAreAudiusAlone() {
        let songs = ExploreGlobalShelf.shelves(for: .songs, registry: registry)
        #expect(songs.first { $0.kind == .mostListened }?.selection().provider == ListenBrainzDiscoveryProvider.id)
        let playlists = ExploreGlobalShelf.shelves(for: .playlists, registry: registry)
        #expect(playlists.filter { $0.kind == .trending }.allSatisfy { $0.selection().provider == AudiusTrendingDiscoveryProvider.id }, "Audius's trending playlists are their own shelf, pinned to Audius")
        #expect(!playlists.contains { $0.kind == .mostListened }, "no source gives a most-listened playlist list")
    }

    @Test func aSourceThatIsOffLeavesNoShelf() {
        var off = registry
        off.capabilities.removeAll { $0.providerID == ListenBrainzDiscoveryProvider.id }
        #expect(!ExploreGlobalShelf.shelves(for: .albums, registry: off).contains { $0.kind == .mostListened })
        off.capabilities.removeAll { $0.providerID == DeezerDiscoveryProvider.id }
        #expect(ExploreGlobalShelf.shelves(for: .playlists, registry: off).isEmpty, "no source serves a playlist chart")
    }

    @Test func availableChartsListEveryWorldwideSourceOncePerKind() {
        let all = ExploreGlobalShelf.available(registry: registry, kinds: [.songs, .playlists])
        #expect(Set(all.map(\.id)).count == all.count)
        #expect(all.contains { $0.type == .playlists && $0.provider == DeezerDiscoveryProvider.id } && all.contains { $0.type == .songs && $0.provider == ListenBrainzDiscoveryProvider.id })
        #expect(!all.contains { $0.type == .playlists && $0.provider == ListenBrainzDiscoveryProvider.id })
    }

    // MARK: movement views keep the source's places

    @Test func movementViewsHideAndReorderButNeverRenumber() {
        let items = ["a", "b", "c", "d", "e"].map { album($0, type: "album") }
        let l = list(items, moves: [0: .down(2), 1: .up(1), 2: .up(4), 3: .same, 4: .new])
        let rising = ExploreChartPresentation.apply(l, query: "", only: .rising, order: .biggestClimbers)
        #expect(rising.rows.map(\.rank) == [3, 2], "the biggest climber first, each with its own place")
        let falling = ExploreChartPresentation.apply(l, query: "", only: .falling)
        #expect(falling.rows.map(\.rank) == [1])
        #expect(ExploreChartPresentation.apply(l, query: "", only: .unchanged).rows.map(\.rank) == [4])
        #expect(ExploreChartPresentation.apply(l, query: "", only: .new).rows.map(\.rank) == [5])
        let fallers = ExploreChartPresentation.apply(l, query: "", only: .all, order: .biggestFallers)
        #expect(fallers.rows.map(\.rank) == [1], "only entries that actually fell are listed as fallers")
        let climbers = ExploreChartPresentation.apply(l, query: "", only: .all, order: .biggestClimbers)
        #expect(climbers.rows.map(\.rank) == [3, 2], "an unchanged or new entry is not a climber")
    }

    @Test func withNoHistoryNoMovementShelfHasAnything() {
        let l = list(["a", "b"].map { album($0, type: nil) })
        for kind in [ExploreGlobalShelf.Kind.newEntries, .rising, .climbers, .fallers] {
            #expect(ExploreGlobalShelf(kind: kind, type: .albums).rows(from: l) == nil, "\(kind) says nothing without an earlier reading")
        }
        #expect(ExploreGlobalShelf(kind: .top, type: .albums).rows(from: l)?.count == 2)
    }

    @Test func sortingIsStableForEqualMovement() {
        let items = ["a", "b", "c"].map { album($0, type: nil) }
        let l = list(items, moves: [0: .up(1), 1: .up(1), 2: .up(1)])
        #expect(ExploreChartPresentation.apply(l, query: "", only: .all, order: .biggestClimbers).rows.map(\.rank) == [1, 2, 3])
    }

    // MARK: release types

    @Test func releaseTypesNarrowARankingAndOnlyWhatTheSourceSaid() {
        let items = [album("a", type: "album"), album("b", type: "single"), album("c", type: nil), album("d", type: "Compile"), album("e", type: "ep")]
        let l = list(items)
        #expect(ExploreChartPresentation.releaseTypes(in: l) == [.album, .single, .ep, .compilation])
        let singles = ExploreChartPresentation.apply(l, query: "", only: .all, releaseType: .single)
        #expect(singles.rows.map(\.rank) == [2], "the single keeps its place in the album chart")
        #expect(ExploreChartPresentation.apply(l, query: "", only: .all, releaseType: .live).isEmpty, "a type no row has shows nothing, never a guess")
        #expect(ExploreAlbumKind.from("Studio") == .album && ExploreAlbumKind.from("Soundtrack") == .soundtrack && ExploreAlbumKind.from("mixtape") == nil)
    }

    // MARK: sources, genres and periods

    @Test func playlistsComeFromDeezerOnly() {
        let sources = registry.sources(for: .playlists, region: "").map(\.providerID)
        #expect(Set(sources) == [DeezerDiscoveryProvider.id])
        #expect(ExploreResolver.plan(for: ExploreSelection(tab: .charts, region: "us", type: .playlists), registry: registry).plans.isEmpty, "Deezer's national charts are songs only")
    }

    @Test func aGenreIsCutOnlyWhereTheSourceReallyAppliesIt() {
        let dz = registry.capability(DeezerDiscoveryProvider.id)!
        #expect(dz.appliesGenre("deezer:132", type: .songs) && dz.appliesGenre("deezer:132", type: .albums) && dz.appliesGenre("deezer:132", type: .playlists))
        #expect(!dz.appliesGenre("deezer:132", type: .artists), "Deezer answers every genre with the same artist chart")
        #expect(!dz.appliesGenre("apple:1", type: .songs), "another source's genre is never applied")
        var s = ExploreSelection(tab: .charts, type: .artists, genre: "deezer:132")
        #expect(ExploreResolver.plan(for: s, registry: registry).unavailable == .noSourceForGenre)
        s.type = .songs
        let plan = ExploreResolver.plan(for: s, registry: registry)
        #expect(plan.plans.map(\.providerID) == [DeezerDiscoveryProvider.id] && plan.plans.first?.genre == "deezer:132", "the chart is Deezer's own, cut to the genre")
    }

    @Test func deezerGenresAreParsedWithoutTheAllEntry() {
        let json = #"{"data":[{"id":0,"name":"All"},{"id":132,"name":"Pop"},{"id":116,"name":"Rap/Hip Hop"}]}"#.data(using: .utf8)!
        #expect(ExploreLearning.parseDeezerGenres(json).map(\.id) == ["deezer:132", "deezer:116"])
        let old = #"{"deezerCharts":{"us":"1"},"youTubeCountries":[],"appleGenres":[],"updated":0}"#.data(using: .utf8)!
        #expect((try? JSONDecoder().decode(ExploreLearnedTables.self, from: old))?.deezerGenres.isEmpty == true, "a table learned before Deezer's genres were read still loads")
    }

    @Test func longPeriodsAreListenBrainzsAndAreComparedMonthToMonth() {
        let lb = registry.capability(ListenBrainzDiscoveryProvider.id)!
        #expect(lb.windows.isSuperset(of: [.week, .month, .quarter, .halfYear, .year, .allTime]))
        func plan(_ w: ExploreTimeWindow) -> ExploreSourcePlan {
            ExploreResolver.plan(for: ExploreSelection(tab: .charts, window: w, type: .albums, provider: ListenBrainzDiscoveryProvider.id), registry: registry).plans[0]
        }
        #expect(plan(.allTime).window == .allTime && plan(.year).window == .year)
        #expect(ExploreOrchestrator.period(for: plan(.week)) == .weekly && ExploreOrchestrator.period(for: plan(.allTime)) == .monthly && ExploreOrchestrator.period(for: plan(.quarter)) == .monthly)
        // each period is its own chart: its stored answer and history are never shared with another period
        #expect(ExploreOrchestrator.key(for: plan(.year)) != ExploreOrchestrator.key(for: plan(.allTime)))
        // a source with one list is not given a period it does not have
        let dz = ExploreResolver.plan(for: ExploreSelection(tab: .charts, window: .year, type: .albums, provider: DeezerDiscoveryProvider.id), registry: registry).plans[0]
        #expect(dz.window == nil)
    }

    @Test func aPlaylistChartIsRankedAndStoredLikeAnyOther() async {
        struct Fake: ExploreFetching {
            func rows(for plan: ExploreSourcePlan) async throws -> [MusicBrowseItem] {
                (1...3).map { .playlist(MusicPlaylist(id: "\($0)", providerID: plan.providerID, name: "List \($0)", trackCount: 10 * $0)) }
            }
            func sourceName(_ providerID: String) -> String { providerID }
        }
        let o = ExploreOrchestrator(fetcher: Fake(), cache: ExploreChartCache(), capabilities: registry)
        let plan = ExploreResolver.plan(for: ExploreSelection(tab: .charts, type: .playlists), registry: registry)
        let r = await o.load(plan)
        #expect(r.primary?.rows.map(\.rank) == [1, 2, 3] && r.primary?.providerID == DeezerDiscoveryProvider.id)
        #expect(ExploreChartPresentation.apply(r.primary!, query: "list 2", only: .all).rows.map(\.rank) == [2])
    }
}
