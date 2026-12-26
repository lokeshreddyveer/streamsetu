import Foundation
import SwiftUI
@testable import REDDY

/// Explore's screen in the snapshot world: the real screen and model, fed by a source that answers every plan from the world's own songs, albums and artists (their flat-colour artwork, mixed-script titles and
/// the items that have no artwork on purpose), so a render shows the page's layout and states without a network.
final class SnapshotExploreFetcher: ExploreFetching, @unchecked Sendable {
    let data: MusicSnapshotData
    init(data: MusicSnapshotData) { self.data = data }

    func rows(for plan: ExploreSourcePlan) async throws -> [MusicBrowseItem] {
        switch plan.type {
        case .songs: return data.tracks.map { .track($0) }
        case .albums: return data.albums.map { .album($0) }
        case .artists: return data.artists.map { .artist($0) }
        case .playlists: return data.playlists.map { .playlist($0) }
        case .videos: throw MusicError.notFound
        }
    }
    func sourceName(_ providerID: String) -> String { providerID }
}

@MainActor enum MusicSnapshotExplore {
    /// A model on its own defaults, with the sources a person has on and the tables a real run learns (seeded, so the genre and region controls can be seen).
    static func model(_ world: MusicSnapshotWorld, tab: ExploreTab, region: String = "in", languages: [String] = [], learned: ExploreLearnedTables = seeded) -> ExploreModel {
        let defaults = UserDefaults.test(suiteName: "explore.snapshot.\(UUID().uuidString)")!
        defaults.set(region, forKey: MusicDiscoveryRegion.defaultsKey)
        for id in [ITunesChartsDiscoveryProvider.id, DeezerDiscoveryProvider.id, ListenBrainzDiscoveryProvider.id, AudiusTrendingDiscoveryProvider.id, ExploreCapabilityRegistry.spotifyRegistryID] {
            world.hub.registry.setEnabled(true, id: id, reason: .setup)
        }
        let model = ExploreModel(hub: world.hub, defaults: defaults, choice: MusicRegionChoice(defaults: defaults), fetcher: SnapshotExploreFetcher(data: world.data),
                                 releaseLoader: { _, _ in ExploreReleaseList(scope: .worldwide, providerID: ListenBrainzDiscoveryProvider.id, albums: world.data.albums, asOf: Date()) },
                                 retryPause: 0, learned: learned)
        // The chart path in the snapshot world: most songs have a playable copy, one in four has none, the way a real chart mixes them.
        _ = MusicChartBinding.resolver(for: world.hub)
        var deps = MusicChartDependencies()
        deps.twin = { t in
            guard t.uid.utf8.reduce(0, { $0 &+ Int($1) }) % 4 != 0 else { return nil }
            var c = MusicCatalogCanon.make(from: t)
            c.twins = [MusicCanonicalTwin(providerID: "youtube-music", sourceID: "v-" + t.id, title: t.title, artist: t.artistLine + " - Topic", album: "Album", durationMs: t.durationMs, score: 0.9)]
            return c
        }
        deps.twinMissIsDefinite = { _ in false }
        MusicCatalogRuntime.shared.charts.configure(deps)
        if !languages.isEmpty { model.choose(languages: languages) }
        model.choose(tab: tab)
        return model
    }

    static var seeded: ExploreLearnedTables {
        var t = ExploreLearnedTables()
        t.deezerGenres = [ExploreGenre(id: "deezer:1", name: "Pop", parent: nil), ExploreGenre(id: "deezer:2", name: "Rock", parent: nil), ExploreGenre(id: "deezer:3", name: "Dance", parent: nil), ExploreGenre(id: "deezer:4", name: "Folk", parent: nil)]
        t.updated = Date()
        return t
    }
}
