import Foundation

/// The real requests behind Explore's plans: each source's own public endpoint with the limit Explore needs, no key, mapped to the app's browse items. Nothing here decides what a list is;
/// the plan did, and the orchestrator keeps, shares and limits what these return.
struct ExploreLiveFetcher: ExploreFetching {
    var http: MusicHTTP = MusicHTTP()
    private let registry: ExploreCapabilityRegistry

    init(http: MusicHTTP = MusicHTTP(), registry: ExploreCapabilityRegistry = .builtIn()) { self.http = http; self.registry = registry }

    func sourceName(_ providerID: String) -> String { registry.capability(providerID)?.name ?? providerID }

    func rows(for plan: ExploreSourcePlan) async throws -> [MusicBrowseItem] {
        let rows: [MusicBrowseItem]
        switch plan.providerID {
        case ITunesChartsDiscoveryProvider.id: rows = try await apple(plan)
        case ExploreCapabilityRegistry.spotifyEmbedID: rows = try await spotify(plan)
        case JioSaavnDiscoveryProvider.id: rows = try await jioSaavn(plan)
        case DeezerDiscoveryProvider.id: rows = try await deezer(plan)
        case ListenBrainzDiscoveryProvider.id: rows = try await listenBrainz(plan)
        case AudiusTrendingDiscoveryProvider.id: rows = try await audius(plan)
        default: throw MusicError.notFound
        }
        return Array(Self.withoutRepeats(rows).prefix(plan.limit))
    }

    /// A list never holds one thing twice: the first place is kept.
    static func withoutRepeats(_ rows: [MusicBrowseItem]) -> [MusicBrowseItem] {
        var seen = Set<String>()
        return rows.filter { seen.insert(ExploreItemKey.key($0)).inserted }
    }

    /// How long Apple's newer feed is waited for before the older one is asked.
    static let newerFeedWait: TimeInterval = 3

    // MARK: Apple

    private func apple(_ plan: ExploreSourcePlan) async throws -> [MusicBrowseItem] {
        guard let cc = ITunesChartsDiscoveryProvider.validRegion(plan.region) else { throw MusicError.notFound }
        let kind: String
        switch plan.type { case .songs: kind = "songs"; case .albums: kind = "albums"; case .videos: kind = "music-videos"; case .artists: throw MusicError.notFound }
        // The newer feed first (it names the order Apple's listeners play in; at most 50). A country it fails for is asked of the older feed (up to 100 of what is bought most).
        let n = min(plan.limit, 50)
        // The newer feed gets a short time: it is sometimes slow (a live run saw twenty seconds), and the older feed must still have time to answer inside the page's own limit.
        let type = plan.type, http = self.http
        if let url = URL(string: "https://rss.marketingtools.apple.com/api/v2/\(cc)/music/most-played/\(n)/\(kind).json"),
           let rows = try? await MusicStreamResolver.withDeadline(Self.newerFeedWait, { Self.appleMarketing(try await http.getObject(url), type: type) }), !rows.isEmpty {
            return rows
        }
        let legacy: String
        switch plan.type { case .songs: legacy = "topsongs"; case .albums: legacy = "topalbums"; default: throw MusicError.notFound }
        guard let url = URL(string: "https://itunes.apple.com/\(cc)/rss/\(legacy)/limit=\(min(plan.limit, 100))/json") else { throw MusicError.network("bad address") }
        let obj = try await http.getObject(url)
        return plan.type == .albums ? ITunesChartsDiscoveryProvider.albums(obj).map { .album($0) } : ITunesChartsDiscoveryProvider.songs(obj).map { .track($0) }
    }

    /// `feed.results[]` of the marketing feed: id, name, artistName, artworkUrl100, releaseDate, contentAdvisoryRating. The order is the rank.
    static func appleMarketing(_ obj: Any?, type: ExploreChartType) -> [MusicBrowseItem] {
        let rows = (((obj as? [String: Any])?["feed"] as? [String: Any])?["results"] as? [[String: Any]]) ?? []
        return rows.compactMap { d in
            guard let id = d["id"] as? String, let title = d["name"] as? String, !title.isEmpty else { return nil }
            let art = (d["artworkUrl100"] as? String).map { u in [MusicThumbnail(url: u, width: 100, height: 100), MusicThumbnail(url: u.replacingOccurrences(of: "100x100bb", with: "600x600bb"), width: 600, height: 600)] } ?? []
            let artist = MusicArtistRef(id: (d["artistId"] as? String) ?? "", name: (d["artistName"] as? String) ?? "")
            let explicit = ((d["contentAdvisoryRating"] as? String) ?? "").lowercased() == "explicit"
            switch type {
            case .albums:
                return .album(MusicAlbum(id: id, providerID: ExploreCapabilityRegistry.appleCatalogueID, title: title, artists: artist.name.isEmpty ? [] : [artist], thumbnails: art, releaseDate: (d["releaseDate"] as? String).map { String($0.prefix(10)) }))
            default:
                var t = MusicTrack(id: id, providerID: ExploreCapabilityRegistry.appleCatalogueID, title: title, durationMs: 0, artists: artist.name.isEmpty ? [] : [artist], thumbnails: art)
                t.explicit = explicit
                return .track(t)
            }
        }
    }

    // MARK: Spotify (public embed pages)

    private func spotify(_ plan: ExploreSourcePlan) async throws -> [MusicBrowseItem] {
        let ids: [String]
        switch plan.languageMode {
        case .collection(let raw):
            guard let language = MusicLanguage(rawValue: raw) else { throw MusicError.notFound }
            ids = MusicSpotifyEditorial.playlistIDs(for: language)
        default:
            ids = ExploreSpotifyCharts.playlistID(region: plan.region).map { [$0] } ?? []
        }
        guard !ids.isEmpty else { throw MusicError.notFound }
        let client = SpotifyEmbedClient(http: http)
        var out: [MusicBrowseItem] = []
        for id in ids {
            let e = try await client.entity(SpotifyLink(kind: .playlist, id: id))
            // Only a list Spotify itself publishes counts, whatever the table said.
            guard MusicSpotifyEditorial.isEditorial(owner: e.subtitle) else { continue }
            out += e.trackModels.map { .track($0) }
        }
        return out
    }

    // MARK: JioSaavn (its own list for a language)

    private func jioSaavn(_ plan: ExploreSourcePlan) async throws -> [MusicBrowseItem] {
        guard case .collection(let raw) = plan.languageMode, let language = MusicLanguage(rawValue: raw), language.jioSaavnCode != nil else { throw MusicError.notFound }
        let sections = try await JioSaavnDiscoveryProvider(http: http).featured(region: ExploreCapabilityRegistry.jioSaavnRegion, languages: [language])
        return sections.flatMap { $0.items }.filter { if case .track = $0 { plan.type == .songs } else if case .album = $0 { plan.type == .albums } else { false } }
    }

    // MARK: Deezer (the worldwide chart)

    private func deezer(_ plan: ExploreSourcePlan) async throws -> [MusicBrowseItem] {
        let kind: String
        switch plan.type { case .songs: kind = "tracks"; case .albums: kind = "albums"; case .artists: kind = "artists"; case .videos: throw MusicError.notFound }
        guard let url = URL(string: "https://api.deezer.com/chart/0/\(kind)") else { throw MusicError.network("bad address") }
        let obj = try await http.getObject(url, query: ["limit": String(min(plan.limit, 100))])
        switch plan.type {
        case .songs: return DeezerDiscoveryProvider.tracks(obj as? [String: Any]).map { .track($0) }
        case .albums: return DeezerDiscoveryProvider.albums(obj as? [String: Any]).map { .album($0) }
        default: return DeezerDiscoveryProvider.artists(obj as? [String: Any]).map { .artist($0) }
        }
    }

    // MARK: ListenBrainz (what its community listens to)

    private func listenBrainz(_ plan: ExploreSourcePlan) async throws -> [MusicBrowseItem] {
        let range = plan.window == .month ? "this_month" : "this_week"
        let path: String
        switch plan.type { case .songs: path = "recordings"; case .albums: path = "release-groups"; case .artists: path = "artists"; case .videos: throw MusicError.notFound }
        guard let url = URL(string: "https://api.listenbrainz.org/1/stats/sitewide/\(path)") else { throw MusicError.network("bad address") }
        let obj = try await http.getObject(url, query: ["range": range, "count": String(min(plan.limit, 100))])
        return Self.listenBrainz(obj, type: plan.type)
    }

    static func listenBrainz(_ obj: Any?, type: ExploreChartType) -> [MusicBrowseItem] {
        let payload = (obj as? [String: Any])?["payload"] as? [String: Any]
        func cover(_ d: [String: Any]) -> [MusicThumbnail] {
            guard let release = d["caa_release_mbid"] as? String, let id = d["caa_id"] as? Int else { return [] }
            return [MusicThumbnail(url: "https://coverartarchive.org/release/\(release)/\(id)-500.jpg", width: 500, height: 500)]
        }
        switch type {
        case .songs:
            return ((payload?["recordings"] as? [[String: Any]]) ?? []).compactMap { d in
                guard let mbid = d["recording_mbid"] as? String, let title = d["track_name"] as? String, !title.isEmpty else { return nil }
                let artist = MusicArtistRef(id: (d["artist_mbids"] as? [String])?.first ?? "", name: (d["artist_name"] as? String) ?? "")
                let album = (d["release_name"] as? String).map { MusicAlbumRef(id: (d["release_mbid"] as? String) ?? "", title: $0, thumbnails: cover(d)) }
                return .track(MusicTrack(id: mbid, providerID: ListenBrainzDiscoveryProvider.id, title: title, durationMs: 0, artists: artist.name.isEmpty ? [] : [artist], album: album, thumbnails: cover(d)))
            }
        case .albums:
            return ((payload?["release_groups"] as? [[String: Any]]) ?? []).compactMap { d in
                guard let mbid = d["release_group_mbid"] as? String, let title = d["release_group_name"] as? String, !title.isEmpty else { return nil }
                let artist = MusicArtistRef(id: (d["artist_mbids"] as? [String])?.first ?? "", name: (d["artist_name"] as? String) ?? "")
                return .album(MusicAlbum(id: mbid, providerID: ListenBrainzDiscoveryProvider.id, title: title, artists: artist.name.isEmpty ? [] : [artist], thumbnails: cover(d)))
            }
        default:
            return ((payload?["artists"] as? [[String: Any]]) ?? []).compactMap { d in
                guard let mbid = d["artist_mbid"] as? String, let name = d["artist_name"] as? String, !name.isEmpty else { return nil }
                return .artist(MusicArtist(id: mbid, providerID: ListenBrainzDiscoveryProvider.id, name: name))
            }
        }
    }

    // MARK: Audius (trending, its own algorithm)

    private func audius(_ plan: ExploreSourcePlan) async throws -> [MusicBrowseItem] {
        guard plan.type == .songs else { throw MusicError.notFound }
        let time = plan.window == .month ? "month" : "week"
        var query = ["app_name": AudiusProvider.appName, "limit": String(min(plan.limit, 100)), "time": time]
        if let genre = plan.genre { query["genre"] = genre }
        let obj = try await http.getObject(AudiusTrendingDiscoveryProvider.endpoint, query: query)
        return AudiusTrendingDiscoveryProvider.tracks(obj).map { .track($0) }
    }
}
