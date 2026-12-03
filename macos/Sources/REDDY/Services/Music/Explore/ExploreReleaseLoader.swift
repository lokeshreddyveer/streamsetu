import Foundation

// The network side of the release collections (Section 1.4): the source's lists of new and announced releases, JioSaavn's new albums and songs by language, a place or a language to open, and the month's list read when it is asked for.

extension ExploreLiveCollectionLoader {
    static let freshReleases = ListenBrainzDiscoveryProvider.fresh

    /// Names (lower case) of the artists on Deezer's worldwide artist chart, for "releases from popular artists". One request through the shared pause.
    func popularArtistNames() async -> Set<String> {
        guard registry.capability(DeezerDiscoveryProvider.id) != nil, let obj = try? await deezerObject(URL(string: "https://api.deezer.com/chart/0/artists")!, query: ["limit": "100"]) else { return [] }
        return Set(DeezerDiscoveryProvider.artists(obj).map { $0.name.lowercased() })
    }

    /// The week's releases and the announced ones (30 days ahead), as collections. The month is listed too but read only when it is opened: its list is five megabytes.
    func newReleaseCollections() async -> [ExploreCollection] {
        guard registry.capability(ListenBrainzDiscoveryProvider.id) != nil else { return [] }
        let when = now()
        async let pastObj = try? self.metaObject(Self.freshReleases, query: ["days": "7", "past": "true", "future": "false"])
        async let futureObj = try? self.metaObject(Self.freshReleases, query: ["days": "30", "past": "false", "future": "true"])
        async let names = popularArtistNames()
        let (p, f, popular) = await (pastObj, futureObj, names)
        var out = ExploreReleaseCollections.build(past: ExploreReleaseFeed.parse(p), future: ExploreReleaseFeed.parse(f), popular: popular, now: when, retrieved: when)
        if let week = out.first(where: { $0.id.raw.hasSuffix("|new|week") }) {
            var month = week
            month.id = ExploreCollectionID(provider: ListenBrainzDiscoveryProvider.id, kind: "new-month", key: "month")
            month.title = Localized.string("Released this month"); month.summary = Localized.string("Releases dated in the last thirty days."); month.dateWindow = "month"
            month.inlineItems = nil; month.itemCount = nil
            out.insert(month, at: 2)
        }
        return out
    }

    /// The month's list, read when the collection is opened.
    func monthItems() async throws -> [MusicBrowseItem] {
        let obj = try await metaObject(Self.freshReleases, query: ["days": "30", "past": "true", "future": "false"], background: false)
        let month = ExploreReleaseFeed.deduplicated(ExploreReleaseFeed.parse(obj)).filter { ExploreReleaseFeed.inWindow($0, .month, now: now()) && $0.coverURL != nil }
        let items = ExploreReleaseCollections.newestFirst(month).map { MusicBrowseItem.album($0.album) }
        if items.isEmpty { throw MusicError.notFound }
        return items
    }

    /// A tile for each approved language (the language of the release's metadata) and each approved country (released in that market). Their content is read when a tile is opened.
    func tileCollections() -> [ExploreCollection] {
        guard releaseSearch != nil else { return [] }
        let lb = ListenBrainzDiscoveryProvider.id, when = now()
        let languages: [ExploreCollection] = ExploreScope.languages.map { l in
            ExploreCollection(id: ExploreCollectionID(provider: lb, kind: "mb-language", key: l.rawValue), title: l.displayName, summary: Localized.string("Releases tagged with this language as their release language."), category: .languages,
                              providerID: lb, providerName: "MusicBrainz", artworkURL: nil, contentTypes: [.albums], itemCount: nil, updatedAt: nil, retrievedAt: when, languageRaw: l.rawValue, externalURL: nil,
                              shelf: .newReleases, evidence: .releaseLanguage, isRanked: false, tile: .language(l.rawValue))
        }
        let countries: [ExploreCollection] = ExploreScope.countryCodes.map { code in
            ExploreCollection(id: ExploreCollectionID(provider: lb, kind: "mb-country", key: code), title: MusicDiscoveryRegion.name(code), summary: Localized.string("Releases released in this market."), category: .countries,
                              providerID: lb, providerName: "MusicBrainz", artworkURL: nil, contentTypes: [.albums], itemCount: nil, updatedAt: nil, retrievedAt: when, languageRaw: nil, externalURL: nil,
                              shelf: .newReleases, evidence: .marketRelease, isRanked: false, tile: .country(code))
        }
        return languages + countries
    }

    /// Releases of a language or a market from MusicBrainz (the app's own rate-limited release search).
    func tileItems(kind: String, key: String) async throws -> [MusicBrowseItem] {
        guard let search = releaseSearch else { throw MusicError.notFound }
        let list: ExploreReleaseList
        if kind == "mb-language" { guard let l = MusicLanguage(rawValue: key) else { throw MusicError.notFound }; list = try await search([l], "") }
        else { list = try await search([], key) }
        let items = list.albums.map { MusicBrowseItem.album($0) }
        if items.isEmpty { throw MusicError.notFound }
        return items
    }

    // MARK: JioSaavn: playlists (1.2) and new albums and songs by language (1.4), from one request per language

    func jioSaavnCollections() async -> [ExploreCollection] {
        let saavn = JioSaavnProvider(http: http), when = now()
        typealias Row = (Int, MusicLanguage, [MusicPlaylist], [MusicAlbum], [MusicTrack])
        let rows: [Row] = await withTaskGroup(of: Row?.self) { group in
            for (i, l) in ExploreScope.languages.enumerated() where l.jioSaavnCode != nil {
                group.addTask {
                    guard let code = l.jioSaavnCode, let launch = try? await saavn.launchData(languages: [code]) else { return nil }
                    return (i, l, Self.parseJioSaavnPlaylists(launch), JioSaavnDiscoveryProvider.newAlbums(in: launch, languages: [l]), JioSaavnDiscoveryProvider.newSongs(in: launch, languages: [l]))
                }
            }
            var out: [Row] = []
            for await r in group { if let r { out.append(r) } }
            return out.sorted { $0.0 < $1.0 }
        }
        let playlistLists = rows.map { ($0.0, $0.1, $0.2) }
        var count: [String: Int] = [:]
        for (_, _, lists) in playlistLists { for p in lists { count[p.uid, default: 0] += 1 } }
        var out: [ExploreCollection] = playlistLists.compactMap { _, l, lists in
            let own = lists.filter { (count[$0.uid] ?? 0) == 1 }
            guard !own.isEmpty else { return nil }
            return Self.playlistCollection(key: "language-" + l.rawValue, title: l.displayName, summary: Localized.string("Playlists the editors made for this language."), category: .languages,
                                           evidence: .providerLanguageCollection, provider: JioSaavnDiscoveryProvider.id, providerName: "JioSaavn", language: l.rawValue, inline: own.map { .playlist($0) }, retrieved: when)
        }
        for (_, l, _, albums, songs) in rows {
            func collection(_ kind: String, _ title: String, _ items: [MusicBrowseItem], _ type: DiscoveryContentType, art: String?) -> ExploreCollection? {
                guard let art, !items.isEmpty else { return nil }
                return ExploreCollection(id: ExploreCollectionID(provider: JioSaavnDiscoveryProvider.id, kind: kind, key: l.rawValue), title: title, summary: Localized.string("The newest the source lists for this language."), category: .languages,
                                         providerID: JioSaavnDiscoveryProvider.id, providerName: "JioSaavn", artworkURL: art, contentTypes: [type], itemCount: items.count, updatedAt: nil, retrievedAt: when, languageRaw: l.rawValue, externalURL: nil,
                                         shelf: .newReleases, evidence: .providerLanguageCollection, isRanked: false, inlineItems: items)
            }
            let albumItems = albums.map { MusicBrowseItem.album($0) }, songItems = songs.map { MusicBrowseItem.track($0) }
            if let c = collection("new-albums", Localized.string("New albums in %@", l.displayName), albumItems, .albums, art: Self.firstArt(albumItems)) { out.append(c) }
            if let c = collection("new-songs", Localized.string("New songs in %@", l.displayName), songItems, .songs, art: Self.firstArt(songItems)) { out.append(c) }
        }
        return out
    }
}
