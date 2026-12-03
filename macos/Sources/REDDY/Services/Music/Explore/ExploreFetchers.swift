import Foundation

/// The real requests behind Explore's plans: each source's own public endpoint with the limit Explore needs, no key, mapped to the app's browse items. Nothing here decides what a list is;
/// the plan did, and the orchestrator keeps, shares and limits what these return.
struct ExploreLiveFetcher: ExploreFetching {
    var http: MusicHTTP = MusicHTTP()
    private let registry: ExploreCapabilityRegistry
    /// The tables learned from the services (Deezer's national chart ids, ...), read when a plan needs one.
    private let learned: @Sendable () -> ExploreLearnedTables
    /// The app's YouTube Music provider, when it is on; its chart pages are read through it.
    private let youTube: @Sendable () -> YouTubeMusicFullProvider?

    init(http: MusicHTTP = MusicHTTP(), registry: ExploreCapabilityRegistry = .builtIn(), learned: @escaping @Sendable () -> ExploreLearnedTables = { .empty },
         youTube: @escaping @Sendable () -> YouTubeMusicFullProvider? = { nil }) {
        self.http = http; self.registry = registry; self.learned = learned; self.youTube = youTube
    }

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
        case ExploreCapabilityRegistry.youTubeChartsID: rows = try await youTubeArtists(plan)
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
        switch plan.type { case .songs: kind = "songs"; case .albums: kind = "albums"; case .videos: kind = "music-videos"; case .artists, .playlists: throw MusicError.notFound }
        let type = plan.type, http = self.http
        let legacy: String
        switch plan.type { case .songs: legacy = "topsongs"; case .albums: legacy = "topalbums"; case .videos: legacy = "topmusicvideos"; default: throw MusicError.notFound }
        // The older feed is the one that gives more than 50 rows; the newer one gives the plain chart (at most 50) in the order Apple's listeners play in.
        let needsOlder = plan.limit > 50 || plan.type == .videos
        if !needsOlder {
            let n = min(plan.limit, 50)
            // The newer feed gets a short time: it is sometimes slow (a live run saw twenty seconds), and the older feed must still have time to answer inside the page's own limit.
            if let url = URL(string: "https://rss.marketingtools.apple.com/api/v2/\(cc)/music/most-played/\(n)/\(kind).json"),
               let rows = try? await MusicStreamResolver.withDeadline(Self.newerFeedWait, { Self.appleMarketing(try await http.getObject(url), type: type) }), !rows.isEmpty {
                return await Self.withAppleDurations(rows, region: cc, http: http)
            }
        }
        guard let url = URL(string: "https://itunes.apple.com/\(cc)/rss/\(legacy)/limit=\(min(plan.limit, 100))/json") else { throw MusicError.network("bad address") }
        let obj = try await http.getObject(url)
        switch plan.type {
        case .albums: return ITunesChartsDiscoveryProvider.albums(obj).map { .album($0) }
        default: return await Self.withAppleDurations(ITunesChartsDiscoveryProvider.songs(obj).map { .track($0) }, region: cc, http: http)
        }
    }

    /// Apple's chart feeds carry no song length. Apple's own lookup gives it for every song of the chart in ONE request, so the rows show a real length at once instead of
    /// each waiting for its own playable-copy check. Only a length Apple states for that same song id is used; a missing or failed answer leaves the length unknown (never guessed).
    static func withAppleDurations(_ items: [MusicBrowseItem], region: String, http: MusicHTTP) async -> [MusicBrowseItem] {
        let ids = items.compactMap { item -> String? in if case .track(let t) = item, t.durationMs <= 0, Int(t.id) != nil { return t.id } else { return nil } }
        guard !ids.isEmpty, let url = URL(string: "https://itunes.apple.com/lookup") else { return items }
        let ms: [String: Int64] = await (try? MusicStreamResolver.withDeadline(2.5) { () -> [String: Int64] in
            let obj = try await http.getObject(url, query: ["id": ids.prefix(200).joined(separator: ","), "country": region])
            let rows = ((obj as? [String: Any])?["results"] as? [[String: Any]]) ?? []
            var out: [String: Int64] = [:]
            for d in rows { if let id = (d["trackId"] as? Int).map(String.init), let t = (d["trackTimeMillis"] as? Int), t > 0 { out[id] = Int64(t) } }
            return out
        }) ?? [:]
        guard !ms.isEmpty else { return items }
        return items.map { item in
            guard case .track(var t) = item, t.durationMs <= 0, let d = ms[t.id] else { return item }
            t.durationMs = d
            return .track(t)
        }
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
        if !plan.region.isEmpty { return try await deezerNational(plan) }
        let kind: String
        switch plan.type { case .songs: kind = "tracks"; case .albums: kind = "albums"; case .artists: kind = "artists"; case .playlists: kind = "playlists"; case .videos: throw MusicError.notFound }
        let genre = plan.genre.flatMap { $0.hasPrefix("deezer:") ? String($0.dropFirst(7)) : nil }.flatMap { Int($0) } ?? 0
        guard let url = URL(string: "https://api.deezer.com/chart/\(genre)/\(kind)") else { throw MusicError.network("bad address") }
        let obj = try await http.getObject(url, query: ["limit": String(min(plan.limit, 100))])
        switch plan.type {
        case .songs: return DeezerDiscoveryProvider.tracks(obj as? [String: Any]).map { .track($0) }
        case .albums: return DeezerDiscoveryProvider.albums(obj as? [String: Any]).map { .album($0) }
        case .playlists: return DeezerDiscoveryProvider.playlists(obj as? [String: Any]).map { .playlist($0) }
        default: return DeezerDiscoveryProvider.artists(obj as? [String: Any]).map { .artist($0) }
        }
    }

    /// Deezer's own "Top <country>" playlist: 100 songs in chart order, each with its recording code (ISRC), which is kept for the language check.
    private func deezerNational(_ plan: ExploreSourcePlan) async throws -> [MusicBrowseItem] {
        guard plan.type == .songs else { throw MusicError.notFound }
        // The table of Deezer's charts is learned from Deezer; before it is, the chart is not known to exist, which says nothing about whether it does.
        guard let id = learned().deezerCharts[plan.region.lowercased()], let url = URL(string: "https://api.deezer.com/playlist/\(id)/tracks") else { throw MusicError.network("the national charts are not learned yet") }
        let obj = try await http.getObject(url, query: ["limit": String(min(plan.limit, 100))])
        let dict = obj as? [String: Any]
        let isrcs = Dictionary(((dict?["data"] as? [[String: Any]]) ?? []).compactMap { d -> (String, String)? in
            guard let id = (d["id"] as? Int).map(String.init) ?? (d["id"] as? String), let isrc = d["isrc"] as? String, !isrc.isEmpty else { return nil }
            return (id, isrc)
        }, uniquingKeysWith: { a, _ in a })
        return DeezerDiscoveryProvider.tracks(dict).map { t in var t = t; t.isrc = isrcs[t.id]; return .track(t) }
    }

    // MARK: YouTube Music (the country's chart page, read through the app's own provider)

    /// The artists of a country's chart. The page also holds video charts (playlists) and, for some countries, per-language lists; only the artists are Explore's chart of artists.
    private func youTubeArtists(_ plan: ExploreSourcePlan) async throws -> [MusicBrowseItem] {
        guard plan.type == .artists else { throw MusicError.notFound }
        guard let yt = youTube() else { throw MusicError.network("YouTube Music is not available yet") }
        let shelves = try await yt.chartsPage(country: plan.region)
        guard let shelf = shelves.first(where: { !$0.items.isEmpty && $0.items.allSatisfy { if case .artist = $0 { true } else { false } } }) else { throw MusicError.notFound }
        return shelf.items
    }

    // MARK: ListenBrainz (what its community listens to)

    private func listenBrainz(_ plan: ExploreSourcePlan) async throws -> [MusicBrowseItem] {
        let range: String
        switch plan.window { case .month: range = "this_month"; case .quarter: range = "quarter"; case .halfYear: range = "half_yearly"; case .year: range = "this_year"; case .allTime: range = "all_time"; default: range = "this_week" }
        let path: String
        switch plan.type { case .songs: path = "recordings"; case .albums: path = "release-groups"; case .artists: path = "artists"; case .videos, .playlists: throw MusicError.notFound }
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
                guard let group = d["release_group_mbid"] as? String, let title = d["release_group_name"] as? String, !title.isEmpty else { return nil }
                // The album is the release whose cover is shown (its songs are read from the release endpoint); a group id is only the fallback, and the provider resolves it to a release.
                let mbid = (d["caa_release_mbid"] as? String) ?? group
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
        let genre = plan.genre.map { $0.hasPrefix(ExploreProviderGenres.audiusPrefix) ? String($0.dropFirst(ExploreProviderGenres.audiusPrefix.count)) : $0 }
        // Audius's trending playlists (its own list, asked only when chosen: it can be slow, and a slow answer is replaced by the stored one)
        if plan.type == .playlists {
            guard let url = URL(string: "https://api.audius.co/v1/playlists/trending") else { throw MusicError.notFound }
            let t: String
            switch plan.window { case .month: t = "month"; case .year: t = "year"; case .allTime: t = "allTime"; default: t = "week" }
            let obj = try await http.getObject(url, query: ["app_name": AudiusProvider.appName, "limit": String(min(plan.limit, 50)), "time": t])
            let rows = (((obj as? [String: Any])?.array("data")) ?? []).compactMap { AudiusProvider.mapPlaylist($0) }.filter { $0.isPublic }
            if rows.isEmpty { throw MusicError.notFound }
            return rows.map { .playlist($0) }
        }
        // Audius's top artists exist only per genre (its own ranking of the artists of that genre); it has no plain artist chart
        if plan.type == .artists {
            guard let genre, let url = URL(string: "https://api.audius.co/v1/users/genre/top") else { throw MusicError.notFound }
            let obj = try await http.getObject(url, query: ["app_name": AudiusProvider.appName, "genre": genre, "limit": String(min(plan.limit, 100))])
            return AudiusTrendingDiscoveryProvider.artists(obj).map { .artist($0) }
        }
        guard plan.type == .songs else { throw MusicError.notFound }
        let time: String
        switch plan.window { case .month: time = "month"; case .year: time = "year"; case .allTime: time = "allTime"; default: time = "week" }
        var query = ["app_name": AudiusProvider.appName, "limit": String(min(plan.limit, 100)), "time": time]
        if let genre { query["genre"] = genre }
        let obj = try await http.getObject(AudiusTrendingDiscoveryProvider.endpoint, query: query)
        return AudiusTrendingDiscoveryProvider.tracks(obj).map { .track($0) }
    }
}
