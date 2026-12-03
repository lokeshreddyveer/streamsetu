import Testing
import Foundation
@testable import REDDY

/// Final Charts integration (2.5): Audius's trending playlists as an independent, pinned-only shelf; independent music inside Global; list layout; nothing from a slow source holds up another chart.
@Suite struct ExploreFinalChartsTests {
    private let registry = ExploreCapabilityRegistry.builtIn(spotifyCountries: [], learned: ExploreLearnedTables(deezerCharts: ["us": "1"], deezerGenres: [ExploreGenre(id: "deezer:152", name: "Rock", parent: nil)]))
    private let audius = AudiusTrendingDiscoveryProvider.id

    @Test func audiusPlaylistsAreOnlyGivenWhenAudiusIsTheSourceAskedFor() {
        let plain = ExploreResolver.plan(for: ExploreSelection(tab: .charts, type: .playlists), registry: registry)
        #expect(plain.plans.map(\.providerID) == [DeezerDiscoveryProvider.id], "a slow source is never part of, or a wait for, another source's chart")
        let pinned = ExploreResolver.plan(for: ExploreSelection(tab: .charts, type: .playlists, provider: audius), registry: registry)
        #expect(pinned.plans.map(\.providerID) == [audius])
        #expect(ExploreResolver.plan(for: ExploreSelection(tab: .charts, region: "us", type: .playlists, provider: audius), registry: registry).plans.isEmpty, "a country has no Audius chart")
        #expect(ExploreGlobalShelf.available(registry: registry, kinds: [.playlists]).allSatisfy { $0.provider != audius })
    }

    @Test func globalPagesCarryIndependentMusicInsideTheExistingPages() {
        let songs = ExploreGlobalShelf.shelves(for: .songs, registry: registry)
        #expect(songs.contains { $0.kind == .trending && $0.type == .songs && $0.selection().provider == audius })
        let playlists = ExploreGlobalShelf.shelves(for: .playlists, registry: registry)
        #expect(playlists.contains { $0.kind == .trending && $0.type == .playlists })
        #expect(playlists.first?.kind == .top, "the main chart comes first")
        #expect(ExploreGlobalShelf.shelves(for: .overview, registry: registry).contains { $0.kind == .trending && $0.type == .songs })
        #expect(!ExploreGlobalShelf.shelves(for: .albums, registry: registry).contains { $0.kind == .trending })
        let rock = ExploreGlobalShelf.shelves(for: .playlists, registry: registry, genre: "g:rock", contextName: "Rock")
        #expect(!rock.contains { $0.kind == .trending }, "no Audius genre playlists")
    }

    @Test func audiusTrendingPlaylistsAreReadFromTheirOwnList() async throws {
        let body = #"{"data":[{"id":"p1","playlist_name":"Fresh","user":{"name":"Someone"},"track_count":12},{"id":"p2","playlist_name":"Hidden","is_private":true},{"id":"p3","playlist_name":"Gone","is_delete":true}]}"#
        let log = ScriptedURLLog()
        let http = MusicHTTP(transport: ScriptedHTTP { url in log.add(url.absoluteString); return (200, Data(body.utf8)) })
        let fetcher = ExploreLiveFetcher(http: http)
        let plan = ExploreSourcePlan(providerID: audius, region: "", languageMode: .none, type: .playlists, window: .week, genre: nil, genreNotApplied: false, limit: 50, scope: .region(""))
        let rows = try await fetcher.rows(for: plan)
        #expect(rows.count == 1 && log.all.allSatisfy { $0.contains("/v1/playlists/trending") })
        if case .playlist(let p)? = rows.first { #expect(p.name == "Fresh" && p.providerID == "audius") } else { Issue.record("a playlist row") }
    }

    @Test func listenBrainzKeepsItsPeriodsAndIsWorldwideOnly() {
        let lb = registry.capability(ListenBrainzDiscoveryProvider.id)!
        #expect(lb.windows == [.week, .month, .quarter, .halfYear, .year, .allTime] && !lb.serves(region: "us") && lb.types == [.songs, .albums, .artists])
        for w in ExploreTimeWindow.allCases where w != .today {
            let p = ExploreResolver.plan(for: ExploreSelection(tab: .charts, window: w, type: .songs, provider: ListenBrainzDiscoveryProvider.id), registry: registry)
            #expect(p.plans.first?.window == (lb.windows.contains(w) ? w : nil))
        }
    }

    @Test func chartLayoutHasTwoChoicesWithNamesAndAKey() {
        #expect(ExploreChartLayout.allCases == [.grid, .list] && ExploreChartLayout.key.hasPrefix("music.explore."))
    }
}
