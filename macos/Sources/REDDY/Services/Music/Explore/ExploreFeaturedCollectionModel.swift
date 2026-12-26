import Foundation

// Featured collections (Section 1.2). A collection is a named, source-curated group of music: a source's editor picks, a source's own list for a language, a genre's selection. This file holds the shared
// model, its stable identity, the merge of what several sources give (the "repository"), the filters, and the live loader. Discover, Browse and Worldwide all open the same Collection Detail from the same
// identity; nothing is copied. Later sections (playlists, moods, eras, independent, soundtracks, traditions, cultures) add a source to `ExploreCollectionLoading` and a category here; no screen changes.

/// What a collection is about. Only a category some source really fills is ever shown (see `ExploreCollectionCatalog.populatedCategories`).
enum ExploreCollectionCategory: String, CaseIterable, Sendable, Hashable {
    case editorial, genres, languages, moods, activities, eras, cultures, soundtracks, classicalTraditional, independent, seasonal
    /// A source's list of its most played playlists.
    case popular
    /// A source's own themed mixes.
    case themed
    /// A source's own ranked list of artists (worldwide, or in a genre).
    case topArtists
    /// Songs a source itself calls trending, by its own measure.
    case trending
    /// Artists ranked by how much they were actually listened to.
    case mostListened
    /// Artists taken from the entries of a song chart: they appear on it; this is not an artist ranking.
    case onTheCharts
    /// Artists a source itself marks as emerging.
    case emerging
    /// Releases by the date they came out (today, this week, this month).
    case releasedByDate
    /// New releases by kind: albums, singles, EPs, soundtracks.
    case newAlbums, newSingles, newEPs, newSoundtracks
    /// Releases a source lists with a future date.
    case upcoming
    /// New releases from artists a list names (popular artists).
    case fromArtists
    /// Releases of a place.
    case countries
    /// Editions the title itself says are remastered, deluxe, reissued or anniversary editions.
    case reissues
}

/// A collection that is a place or a language to open rather than a cover: its content is read when it is opened.
enum ExploreCollectionTile: Hashable, Sendable { case language(String), country(String) }

/// What a collection's claim rests on. A language collection is the source's own; a playlist whose title names a language is only a search result for that name; neither says what is sung.
enum ExploreCollectionEvidence: String, CaseIterable, Sendable, Hashable {
    /// The source published this list itself for a language (Spotify, JioSaavn): a language collection.
    case providerLanguageCollection
    /// A source's editors chose it (Deezer editorial).
    case providerEditorial
    /// A source's own chart or popularity list for a genre or for everything.
    case providerChart
    /// A source's own themed mix.
    case providerMix
    /// The source's own trending measure (its algorithm; not an industry chart).
    case providerTrending
    /// Releases on the dates the source lists for them (an actual release date, or an announced one).
    case releaseFeed
    /// The release's language as its metadata records it: the language of its titles, not of what is sung.
    case releaseLanguage
    /// Released in this market; music newly available in a country is not necessarily from it.
    case marketRelease
    /// An edition the title itself names (remastered, deluxe, reissue); no source here says which releases are reissues.
    case titleNamedEdition
    /// The artists behind a ranked list of songs (underground trending): derived from the songs' ranking, not an artist ranking.
    case derivedFromTracks
    /// Counted from what listeners actually played (ListenBrainz): a listening statistic, not an industry chart.
    case communityListening
    /// The source's own measure of emerging music (Audius's underground trending).
    case providerEmerging
    /// Taken from the entries of another list (the artists on a song chart): not a ranking of its own.
    case derivedFromChart
    /// The playlist's title contains a language name. A language-associated search result: the recordings' language is not verified.
    case titleMatch

    /// Whether the label changes how a person should read the list (a name match, a derived list, a release language, a market, an edition named by its title). The others only say where a list comes from, which
    /// the interface leaves to the hover text and the About the sources sheet.
    var isCaveat: Bool {
        switch self { case .titleMatch, .derivedFromChart, .derivedFromTracks, .releaseLanguage, .marketRelease, .titleNamedEdition: true; default: false }
    }

    var label: String {
        switch self {
        case .providerLanguageCollection: Localized.string("Language collection from the source")
        case .providerEditorial: Localized.string("Chosen by the source's editors")
        case .providerChart: Localized.string("The source's own popularity list")
        case .providerMix: Localized.string("A mix built by the source")
        case .derivedFromTracks: Localized.string("Artists behind a ranked list of songs; not an artist ranking")
        case .releaseFeed: Localized.string("Listed with the dates the source gives")
        case .releaseLanguage: Localized.string("Tagged with this language as the release's language; it does not say what is sung")
        case .marketRelease: Localized.string("Released in this market; not necessarily from it")
        case .titleNamedEdition: Localized.string("Editions the title names; the source does not say which are reissues")
        case .providerTrending: Localized.string("The source's own trending measure, not an industry chart")
        case .communityListening: Localized.string("Counted from what listeners played")
        case .providerEmerging: Localized.string("The source's own measure of emerging music")
        case .derivedFromChart: Localized.string("Artists on a song chart; not an artist ranking")
        case .titleMatch: Localized.string("Matched by the language's name in the title; the language of the recordings is not verified")
        }
    }

    /// The Chinese entry of the registry is Mandarin by name only: no source here says which Chinese is sung, so it is shown as Chinese and Mandarin is not claimed.
    static func languageNote(_ languageRaw: String?) -> String? {
        guard let raw = languageRaw, let l = MusicLanguage(rawValue: raw), l.code == "zh" else { return nil }
        return Localized.string("Chinese; Mandarin is not verified.")
    }
}

/// Which Discover shelf (and which directory) a collection belongs to. A collection is in exactly one: nothing is shown on two shelves.
enum ExploreCollectionShelf: String, CaseIterable, Sendable, Hashable {
    case featured, playlists, more, popularArtists, emergingArtists, trending, newReleases, independent, community
    /// Collections made for a category's own page; no Discover shelf or directory lists them.
    case category
    var sectionID: String {
        switch self { case .featured: "featuredCollections"; case .playlists: "featuredPlaylists"; case .more: "moreCollections"; case .popularArtists: "popularArtists"; case .emergingArtists: "emergingArtists"; case .trending: "trendingNow"; case .newReleases: "newReleases"; case .independent: "independentMusic"; case .community: "communityFavorites"; case .category: "" }
    }
}

/// The stable identity of a collection: the same collection has the same id on every screen and in every session, whichever screen opened it.
struct ExploreCollectionID: Hashable, Sendable, Codable {
    let raw: String
    init(raw: String) { self.raw = raw }
    /// `kind` says what the key names ("editorial" with a genre id, "language" with a language). The provider is not part of a language collection's id: the person's collection is the language's,
    /// whichever source fills it.
    init(provider: String, kind: String, key: String) { raw = [provider, kind, key].joined(separator: "|") }
    static func language(_ rawValue: String) -> ExploreCollectionID { ExploreCollectionID(provider: "any", kind: "language", key: rawValue) }
}

struct ExploreCollection: Hashable, Sendable, Identifiable {
    var id: ExploreCollectionID
    var title: String
    var summary: String?
    var category: ExploreCollectionCategory
    var providerID: String
    var providerName: String
    var artworkURL: String?
    /// The kinds of content the collection holds (songs, albums, artists, playlists).
    var contentTypes: [DiscoveryContentType]
    /// Known only once the content has been read; a source that does not say never has a number invented for it.
    var itemCount: Int?
    /// The date the source says the collection changed; nil when the source gives none.
    var updatedAt: Date?
    /// When this app read it.
    var retrievedAt: Date
    /// The language the collection is for (a language collection), `MusicLanguage.rawValue`.
    var languageRaw: String?
    var externalURL: String?
    var shelf: ExploreCollectionShelf = .featured
    var evidence: ExploreCollectionEvidence = .providerEditorial
    /// True when the source's order is a rank (a chart or a listening count): the page shows 1, 2, 3 ... Mixes, picks and derived lists are in the source's order but not ranked.
    var isRanked: Bool = false
    /// The most this app reads of a list the source pages (a list that reaches it says so on its page: the source may have more).
    var listCap: Int? = nil
    /// Content already read with the directory (a source that has to be asked to know a collection exists gives it here, so it is not asked twice).
    var inlineItems: [MusicBrowseItem]? = nil
    /// Other directories this same collection belongs to (one identity, shown in each): Audius's trending songs are Trending and Independent music, most-listened artists are Popular artists and Community favorites.
    var alsoIn: [ExploreCollectionShelf] = []
    /// The statistics period key of a listening collection ("this_week", "all_time"), for the period filter.
    var period: String? = nil
    /// The kind of release ("album", "single", "ep") and the date window ("today", "week", "month", "next", "later") a release collection is about, for the filters.
    var releaseType: String? = nil
    var dateWindow: String? = nil
    var genreName: String? = nil
    /// A place or a language shown as a tile rather than a cover.
    var tile: ExploreCollectionTile? = nil
    /// The genres, moods, activities and decades the collection is about (from the source's own naming). A collection with none is in no category.
    var tags: [ExploreCategoryTag] = []
}

/// Where collections come from. One implementation per kind of source; the repository merges them.
protocol ExploreCollectionLoading: Sendable {
    /// What the sources offer now. A source that fails is left out; it throws only when none answered.
    func directory() async throws -> [ExploreCollection]
    /// The same, handing over what the quick sources already gave (no pictures yet) before the slow ones finish, so a page can show its first collections without waiting for the slowest source.
    func directory(early: @escaping @Sendable ([ExploreCollection]) async -> Void) async throws -> [ExploreCollection]
    /// The content of one collection, in the source's order.
    func items(of collection: ExploreCollection) async throws -> [MusicBrowseItem]
}

extension ExploreCollectionLoading {
    func directory(early: @escaping @Sendable ([ExploreCollection]) async -> Void) async throws -> [ExploreCollection] { try await directory() }
}

/// The loader of a model that was handed its own fetcher (a test or a snapshot): it never reaches the network, and finds no collections.
struct ExploreNoCollectionLoader: ExploreCollectionLoading {
    func directory() async throws -> [ExploreCollection] { throw MusicError.network("no collection source") }
    func items(of collection: ExploreCollection) async throws -> [MusicBrowseItem] { throw MusicError.notFound }
}

/// The pure rules over a list of collections: merge, de-duplicate, filter, sort, search, relate.
enum ExploreCollectionCatalog {
    /// One list from several: the same id once (the first source's wins), and the same title in the same category of the same shelf once.
    static func merged(_ lists: [[ExploreCollection]]) -> [ExploreCollection] {
        var ids = Set<ExploreCollectionID>(), names = Set<String>(), out: [ExploreCollection] = []
        for c in lists.joined() {
            let name = c.shelf.rawValue + "|" + c.category.rawValue + "|" + c.evidence.rawValue + "|" + c.title.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            guard ids.insert(c.id).inserted, names.insert(name).inserted else { continue }
            out.append(c)
        }
        return out
    }

    /// The categories at least one collection is in, in the canonical order.
    static func populatedCategories(_ all: [ExploreCollection]) -> [ExploreCollectionCategory] {
        let have = Set(all.map(\.category))
        return ExploreCollectionCategory.allCases.filter(have.contains)
    }

    /// The content types at least one collection holds.
    static func populatedContentTypes(_ all: [ExploreCollection]) -> [DiscoveryContentType] {
        let have = Set(all.flatMap(\.contentTypes))
        return [DiscoveryContentType.songs, .albums, .artists, .playlists].filter(have.contains)
    }

    static func populatedPeriods(_ all: [ExploreCollection]) -> [String] { var seen = Set<String>(); return all.compactMap(\.period).filter { seen.insert($0).inserted } }
    static func populatedReleaseTypes(_ all: [ExploreCollection]) -> [String] { var seen = Set<String>(); return all.compactMap(\.releaseType).filter { seen.insert($0).inserted } }
    static func populatedDateWindows(_ all: [ExploreCollection]) -> [String] { var seen = Set<String>(); return all.compactMap(\.dateWindow).filter { seen.insert($0).inserted } }
    static func populatedGenres(_ all: [ExploreCollection]) -> [String] { var seen = Set<String>(); return all.compactMap(\.genreName).filter { seen.insert($0).inserted }.sorted() }

    static func providers(_ all: [ExploreCollection]) -> [(id: String, name: String)] {
        var seen = Set<String>(), out: [(String, String)] = []
        for c in all where seen.insert(c.providerID).inserted { out.append((c.providerID, c.providerName)) }
        return out.sorted { $0.1 < $1.1 }
    }

    enum Sort: String, CaseIterable, Sendable { case featured, title, recentlyUpdated }

    struct Filter: Equatable, Sendable {
        var category: ExploreCollectionCategory?
        var contentType: DiscoveryContentType?
        var providerID: String?
        var period: String?
        var releaseType: String?
        var dateWindow: String?
        var genre: String?
        var query = ""
        var sort: Sort = .featured
    }

    static func apply(_ f: Filter, to all: [ExploreCollection]) -> [ExploreCollection] {
        let q = f.query.trimmingCharacters(in: .whitespaces).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        let kept = all.filter { c in
            (f.category == nil || c.category == f.category) && (f.contentType == nil || c.contentTypes.contains(f.contentType!)) && (f.providerID == nil || c.providerID == f.providerID) && (f.period == nil || c.period == f.period) && (f.releaseType == nil || c.releaseType == f.releaseType)
                && (f.dateWindow == nil || c.dateWindow == f.dateWindow) && (f.genre == nil || c.genreName == f.genre)
                && (q.isEmpty || c.title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).contains(q) || (c.summary ?? "").folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).contains(q))
        }
        switch f.sort {
        case .featured: return kept
        case .title: return kept.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        // a collection with no date from its source goes last, never first
        case .recentlyUpdated: return kept.enumerated().sorted { ($0.element.updatedAt ?? .distantPast, $1.offset) > ($1.element.updatedAt ?? .distantPast, $0.offset) }.map(\.element)
        }
    }

    /// Other collections of the same category, then of the same provider, never the collection itself.
    static func related(to c: ExploreCollection, in all: [ExploreCollection], limit: Int = 8) -> [ExploreCollection] {
        let others = all.filter { $0.id != c.id }
        return Array((others.filter { $0.category == c.category } + others.filter { $0.category != c.category && $0.providerID == c.providerID }).prefix(limit))
    }

    /// Artists and albums named by a collection's content (the "associated" lists of the detail page), each once, in first-seen order.
    static func associated(_ items: [MusicBrowseItem]) -> (artists: [MusicArtist], albums: [MusicAlbum]) {
        var seenArtists = Set<String>(), seenAlbums = Set<String>(), artists: [MusicArtist] = [], albums: [MusicAlbum] = []
        func add(_ refs: [MusicArtistRef], _ provider: String) {
            for r in refs where !r.id.isEmpty && !r.name.isEmpty && seenArtists.insert(provider + ":" + r.id).inserted { artists.append(MusicArtist(id: r.id, providerID: provider, name: r.name, thumbnails: r.thumbnails)) }
        }
        for item in items {
            switch item {
            case .album(let a): add(a.artists, a.providerID); if seenAlbums.insert(a.uid).inserted { albums.append(a) }
            case .track(let t): add(t.artists, t.providerID)
                if let ref = t.album, seenAlbums.insert(t.providerID + ":" + ref.id).inserted { albums.append(MusicAlbum(id: ref.id, providerID: t.providerID, title: ref.title, artists: ref.artists, thumbnails: ref.thumbnails)) }
            case .artist(let a): if seenArtists.insert(a.providerID + ":" + a.id).inserted { artists.append(a) }
            case .playlist: break
            }
        }
        return (artists, albums)
    }

    /// What can be done with a collection of this content. Play, Shuffle and the queue need songs; Share needs an address from the source.
    struct Actions: Equatable, Sendable { var play: Bool; var shuffle: Bool; var queue: Bool; var share: Bool }
    static func actions(for c: ExploreCollection, items: [MusicBrowseItem]) -> Actions {
        let hasSongs = items.contains { if case .track = $0 { true } else { false } }
        return Actions(play: hasSongs, shuffle: hasSongs, queue: hasSongs, share: c.externalURL != nil)
    }

    static func tracks(_ items: [MusicBrowseItem]) -> [MusicTrack] { items.compactMap { if case .track(let t) = $0 { t } else { nil } } }
}

// MARK: the real sources

/// Deezer's editorial genres and their editor-selected albums (public, no key), and each source's own list for a language from the capability table.
struct ExploreLiveCollectionLoader: ExploreCollectionLoading {
    var http: MusicHTTP = MusicHTTP()
    var registry: ExploreCapabilityRegistry = .builtIn()
    var fetcher: any ExploreFetching
    var now: @Sendable () -> Date = { Date() }
    /// Releases of a place or a language from MusicBrainz, on the app's own rate-limited path (the model hands in its release loader).
    var releaseSearch: ExploreReleaseLoader? = nil
    /// The app's request governor: every ListenBrainz request goes through it (paced per host, one answer shared by callers asking the same thing, a stale answer served when the service is down), never around it.
    var governor: MusicRequestGovernor? = nil

    static let deezerEditorial = URL(string: "https://api.deezer.com/editorial")!

    /// Runs `work` and gives up on it after `seconds`: one slow source never keeps the rest of the directory waiting.
    static func within<T: Sendable>(_ seconds: TimeInterval, default fallback: T, _ work: @escaping @Sendable () async -> T) async -> T {
        await withTaskGroup(of: T?.self) { group in
            group.addTask { await work() }
            group.addTask { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first ?? fallback
        }
    }

    /// Every source is asked at the same time and each has its own time limit (the covers of what answered are then resolved, also within a limit).
    func directory() async throws -> [ExploreCollection] { try await directory(early: { _ in }) }

    func directory(early: @escaping @Sendable ([ExploreCollection]) async -> Void) async throws -> [ExploreCollection] {
        let me = self
        async let genresTask = Self.within(25, default: [ExploreCollection]()) { (try? await me.deezerGenres()) ?? [] }
        async let mixesTask = Self.within(25, default: [ExploreCollection]()) { (try? await me.deezerMixes()) ?? [] }
        async let langTask = Self.within(40, default: [ExploreCollection]()) { await me.languagePlaylistCollections() }
        async let jioTask = Self.within(40, default: [ExploreCollection]()) { await me.jioSaavnCollections() }
        async let spotifyTask = Self.within(60, default: [ExploreCollection]()) { await me.spotifyEditorialCollections() }
        async let lbTask = Self.within(40, default: [ExploreCollection]()) { await me.listenBrainzCollections() }
        async let audiusTask = Self.within(40, default: [ExploreCollection]()) { await me.audiusCollections() }
        async let releasesTask = Self.within(40, default: [ExploreCollection]()) { await me.newReleaseCollections() }
        let genres = await genresTask
        // the quick part (Deezer's genre list, the languages, the tiles) is enough for a first page: it is handed over now, the slow sources follow
        await early(ExploreCollectionCatalog.merged([genres, languageCollections(), deezerArtistCollections(genres: genres), tileCollections()]).map(Self.withGenreTags).filter { $0.artworkURL != nil || $0.tile != nil })   // only what already has a picture: a collection is never drawn without one
        async let deezerListsTask = Self.within(40, default: [ExploreCollection]()) { await me.deezerPlaylistCollections(genres: genres) }
        let lists = [genres, languageCollections(), deezerArtistCollections(genres: genres), await lbTask, await audiusTask, await releasesTask, tileCollections(), await spotifyTask, await deezerListsTask, await langTask, await jioTask, await mixesTask]
        let merged = ExploreCollectionCatalog.merged(lists).map(Self.withGenreTags)
        let all = await Self.within(40, default: merged) { await me.withCovers(merged) }
        if all.isEmpty { throw MusicError.network("no source answered") }
        return all
    }

    /// Genres the source's own naming gives a collection: the id says what the key names (a Deezer genre, an Audius genre, a release tag), so nothing is guessed from a title.
    static func withGenreTags(_ c: ExploreCollection) -> ExploreCollection {
        guard c.tags.isEmpty else { return c }
        let parts = c.id.raw.split(separator: "|").map(String.init)
        guard parts.count == 3 else { return c }
        var out = c
        switch parts[1] {
        case "editorial" where parts[2] != "0" && c.category == .genres: out.tags = [ExploreCategoryTag(kind: .genre, name: c.title)]
        case "playlists" where parts[2].hasPrefix("chart-") && parts[2] != "chart-0" && c.category == .genres: out.tags = [ExploreCategoryTag(kind: .genre, name: c.title)]
        case "chart-artists" where parts[2] != "0" && c.category == .onTheCharts: out.tags = [ExploreCategoryTag(kind: .genre, name: c.title)]
        case "search-mood": out.tags = [ExploreCategoryTag(kind: .mood, name: parts[2])]
        case "search-genre", "trending-genre", "genre-top-artists", "new-independent-genre": out.tags = [ExploreCategoryTag(kind: .genre, name: parts[2])]
        case "new-genre": if let g = c.genreName { out.tags = [ExploreCategoryTag(kind: .genre, name: g)] }
        default: break
        }
        return out
    }

    // MARK: covers (no placeholder: a collection is listed with a real picture)

    /// The largest picture an item carries.
    static func firstArt(_ items: [MusicBrowseItem]) -> String? {
        func best(_ t: [MusicThumbnail]) -> String? { t.max { $0.width < $1.width }?.url }
        for item in items {
            switch item {
            case .track(let t): if let u = best(t.thumbnails) ?? t.album.flatMap({ best($0.thumbnails) }) { return u }
            case .album(let a): if let u = best(a.thumbnails) { return u }
            case .artist(let a): if let u = best(a.thumbnails) { return u }
            case .playlist(let p): if let u = best(p.thumbnails) { return u }
            }
        }
        return nil
    }

    /// A picture of an artist the source gave only a name for: the first match of Deezer's public artist search (the same lookup the app's artwork finder uses for people).
    func deezerArtistPicture(_ name: String) async -> String? {
        guard let obj = try? await http.getObject(URL(string: "https://api.deezer.com/search/artist")!, query: ["q": name, "limit": "1"]), let d = obj as? [String: Any],
              let first = (d["data"] as? [[String: Any]])?.first, (first["name"] as? String)?.localizedCaseInsensitiveCompare(name) == .orderedSame else { return nil }
        return (first["picture_xl"] as? String) ?? (first["picture_big"] as? String)
    }

    /// Gives every collection that has no picture of its own the picture of its first item (its content is read once, here, and kept with it so it is not asked for again). A collection that still has none is left out
    /// rather than drawn as an empty tile.
    func withCovers(_ all: [ExploreCollection]) async -> [ExploreCollection] {
        let need = all.enumerated().filter { $0.element.artworkURL == nil && $0.element.tile == nil }
        // What was read for a collection a short while ago is used again (a second visit asks nobody).
        var resolved: [Int: ExploreCollection] = [:]
        var toAsk: [(offset: Int, element: ExploreCollection)] = []
        for (i, c) in need {
            if let hit = Self.coverMemo.get(c.id.raw) { var d = c; d.artworkURL = hit.art; d.inlineItems = hit.items; d.itemCount = hit.items.count; resolved[i] = d }
            else { toAsk.append((i, c)) }
        }
        // At most `coverConcurrency` collections are read at once, not all of them (a build has 100 to 250 collections without a picture).
        let fresh: [Int: ExploreCollection] = await withTaskGroup(of: (Int, ExploreCollection?).self) { group in
            var next = 0, out: [Int: ExploreCollection] = [:]
            func launch() {
                guard next < toAsk.count else { return }
                let (i, c) = toAsk[next]; next += 1
                group.addTask {
                    var c = c
                    guard !Task.isCancelled, let items = try? await self.items(of: c), !items.isEmpty else { return (i, nil) }
                    var art = Self.firstArt(items)
                    if art == nil, case .artist(let a)? = items.first { art = await self.deezerArtistPicture(a.name) }
                    guard let art else { return (i, nil) }
                    Self.coverMemo.put(c.id.raw, (art, items))
                    c.artworkURL = art; c.inlineItems = items; c.itemCount = items.count
                    return (i, c)
                }
            }
            for _ in 0..<min(Self.coverConcurrency, toAsk.count) { launch() }
            for await (i, c) in group { if let c { out[i] = c }; launch() }
            return out
        }
        resolved.merge(fresh) { a, _ in a }
        let needed = Set(need.map(\.offset))
        return all.enumerated().compactMap { i, c in needed.contains(i) ? resolved[i] : c }
    }

    static let coverConcurrency = 6
    /// Covers found for collections, kept for an hour (at most 400).
    static let coverMemo = CoverMemo(limit: 400, ttl: 3600)
    final class CoverMemo: @unchecked Sendable {
        private let lock = NSLock(); private var store: [String: (at: Date, art: String, items: [MusicBrowseItem])] = [:]
        private let limit: Int, ttl: TimeInterval
        init(limit: Int, ttl: TimeInterval) { self.limit = limit; self.ttl = ttl }
        func get(_ key: String, now: Date = Date()) -> (art: String, items: [MusicBrowseItem])? {
            lock.withLock { guard let v = store[key], now.timeIntervalSince(v.at) < ttl else { return nil }; return (v.art, v.items) }
        }
        func put(_ key: String, _ v: (art: String, items: [MusicBrowseItem]), now: Date = Date()) {
            lock.withLock {
                if store.count >= limit, let oldest = store.min(by: { $0.value.at < $1.value.at })?.key { store[oldest] = nil }
                store[key] = (now, v.art, v.items)
            }
        }
        func clear() { lock.withLock { store = [:] } }
    }

    /// Deezer's editorial genre list: "All" is the general selection; every other genre is a genre's selection.
    func deezerGenres() async throws -> [ExploreCollection] {
        let obj = try await http.getObject(Self.deezerEditorial)
        return Self.parseEditorial(obj as? [String: Any] ?? [:], retrieved: now())
    }

    static func parseEditorial(_ d: [String: Any], retrieved: Date) -> [ExploreCollection] {
        (d["data"] as? [[String: Any]] ?? []).compactMap { row in
            guard let id = (row["id"] as? Int).map(String.init) ?? (row["id"] as? String), let name = row["name"] as? String, !name.isEmpty else { return nil }
            let art = (row["picture_big"] as? String) ?? (row["picture_medium"] as? String)
            let general = id == "0"
            return ExploreCollection(id: ExploreCollectionID(provider: DeezerDiscoveryProvider.id, kind: "editorial", key: id),
                                     title: general ? Localized.string("Editor's picks") : name,
                                     summary: general ? Localized.string("Albums the editors chose this week.") : Localized.string("Albums the editors chose in %@.", name),
                                     category: general ? .editorial : .genres, providerID: DeezerDiscoveryProvider.id, providerName: "Deezer",
                                     artworkURL: !general && art?.hasPrefix("http") == true ? art : nil, contentTypes: [.albums], itemCount: nil, updatedAt: nil, retrievedAt: retrieved,
                                     languageRaw: nil, externalURL: nil, shelf: .featured, evidence: .providerEditorial)
        }
    }

    // MARK: playlists (the Featured Playlists shelf)

    static func playlistCollection(key: String, title: String, summary: String, category: ExploreCollectionCategory, evidence: ExploreCollectionEvidence = .providerChart, provider: String = DeezerDiscoveryProvider.id, providerName: String = "Deezer", art: String? = nil, language: String? = nil, inline: [MusicBrowseItem]? = nil, retrieved: Date) -> ExploreCollection {
        ExploreCollection(id: ExploreCollectionID(provider: provider, kind: "playlists", key: key), title: title, summary: summary, category: category, providerID: provider,
                          providerName: providerName, artworkURL: art ?? inline.flatMap { Self.firstArt($0) }, contentTypes: [.playlists], itemCount: inline?.count, updatedAt: nil, retrievedAt: retrieved, languageRaw: language, shelf: .playlists, evidence: evidence, inlineItems: inline)
    }

    /// Deezer's most played playlists, then each genre's. A playlist is placed in the first of these it appears in and nowhere else (one playlist is never shown under several collections), and a genre that is left
    /// with none is not listed. The answers are read with the directory, so every listed collection has its content.
    func deezerPlaylistCollections(genres: [ExploreCollection]) async -> [ExploreCollection] {
        let when = now(), http = self.http
        let wanted: [(key: String, title: String, art: String?)] = [("0", Localized.string("Popular playlists"), nil)] + genres.filter { $0.category == .genres }.compactMap { g in
            g.id.raw.split(separator: "|").last.map { (String($0), g.title, g.artworkURL) }
        }
        // four at a time, each through the shared quota pause
        var fetched: [String: [MusicPlaylist]] = [:]
        for batch in stride(from: 0, to: wanted.count, by: 4) {
            let part = Array(wanted[batch..<min(batch + 4, wanted.count)])
            let got: [(String, [MusicPlaylist])] = await withTaskGroup(of: (String, [MusicPlaylist]).self) { group in
                for w in part {
                    group.addTask {
                        guard let url = URL(string: "https://api.deezer.com/chart/\(w.key)/playlists"), let obj = try? await self.deezerObject(url, query: ["limit": "50"]) else { return (w.key, []) }
                        return (w.key, DeezerDiscoveryProvider.playlists(obj))
                    }
                }
                var out: [(String, [MusicPlaylist])] = []
                for await r in group { out.append(r) }
                return out
            }
            for (k, v) in got { fetched[k] = v }
        }
        var seen = Set<String>(), out: [ExploreCollection] = []
        for w in wanted {
            let fresh = (fetched[w.key] ?? []).filter { seen.insert($0.uid).inserted }
            guard !fresh.isEmpty else { continue }
            let popular = w.key == "0"
            out.append(Self.playlistCollection(key: "chart-" + w.key, title: w.title, summary: popular ? Localized.string("The playlists listeners play most.") : Localized.string("The %@ playlists listeners play most.", w.title),
                                               category: popular ? .popular : .genres, evidence: .providerChart, art: w.art, inline: fresh.map { .playlist($0) }, retrieved: when))
        }
        return out
    }

    /// Public Deezer playlists whose own title names the language (the app's existing language-playlist search, at least 20 songs each). A language with none is not listed.
    func languagePlaylistCollections() async -> [ExploreCollection] {
        let provider = DeezerDiscoveryProvider(http: http), when = now()
        return await withTaskGroup(of: (Int, ExploreCollection?).self) { group in
            for (i, l) in ExploreScope.languages.enumerated() {
                group.addTask {
                    guard let found = try? await provider.languagePlaylists(l), case let lists = Self.distinctPlaylists(found), !lists.isEmpty else { return (i, nil) }
                    return (i, Self.playlistCollection(key: "language-" + l.rawValue, title: l.displayName, summary: Localized.string("Playlists whose title names this language."), category: .languages, evidence: .titleMatch,
                                                       language: l.rawValue, inline: lists.map { .playlist($0) }, retrieved: when))
                }
            }
            var out: [(Int, ExploreCollection)] = []
            for await (i, c) in group { if let c { out.append((i, c)) } }
            return out.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    /// Listeners copy playlists, so a search finds the same list under many owners: the same title with the same number of songs is one playlist, the first found.
    static func distinctPlaylists(_ lists: [MusicPlaylist]) -> [MusicPlaylist] {
        var seen = Set<String>()
        return lists.filter { seen.insert($0.name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).trimmingCharacters(in: .whitespaces) + "|" + String($0.trackCount ?? -1)).inserted }
    }

    static func parseJioSaavnPlaylists(_ launch: [String: Any]) -> [MusicPlaylist] {
        (launch["top_playlists"] as? [[String: Any]] ?? []).filter { ($0["type"] as? String) == "playlist" }.compactMap(JioSaavnProvider.mapPlaylist)
    }

    // MARK: artists (Popular artists and Emerging artists)

    static func artistCollection(provider: String, providerName: String, kind: String, key: String, title: String, summary: String, category: ExploreCollectionCategory, evidence: ExploreCollectionEvidence,
                                 shelf: ExploreCollectionShelf, ranked: Bool, art: String? = nil, retrieved: Date) -> ExploreCollection {
        ExploreCollection(id: ExploreCollectionID(provider: provider, kind: kind, key: key), title: title, summary: summary, category: category, providerID: provider, providerName: providerName,
                          artworkURL: art, contentTypes: [.artists], itemCount: nil, updatedAt: nil, retrievedAt: retrieved, languageRaw: nil, externalURL: nil, shelf: shelf, evidence: evidence, isRanked: ranked, listCap: providerName == "ListenBrainz" ? Self.listenBrainzCap : nil)
    }

    /// The artist lists each source really has: Deezer's artist charts (worldwide and per genre) and the artists on its song chart; ListenBrainz's counts of what listeners played; Audius's underground trending
    /// as the one source-defined list of emerging artists. A source that is off is not listed.
    func deezerArtistCollections(genres: [ExploreCollection]) -> [ExploreCollection] {
        let when = now(), dz = DeezerDiscoveryProvider.id
        var out: [ExploreCollection] = []
        if registry.capability(dz) != nil {
            out.append(Self.artistCollection(provider: dz, providerName: "Deezer", kind: "artists-chart", key: "0", title: Localized.string("Top artists"), summary: Localized.string("The artists listeners play most."),
                                             category: .topArtists, evidence: .providerChart, shelf: .popularArtists, ranked: true, retrieved: when))
            // Deezer's artist chart ignores the genre (every genre answers the same worldwide list, measured), so a genre's artists are never taken from it: they are the artists on that genre's own song chart,
            // which does differ by genre, and are labelled as derived from it.
            for g in genres where g.category == .genres {
                guard let key = g.id.raw.split(separator: "|").last.map(String.init) else { continue }
                out.append(Self.artistCollection(provider: dz, providerName: "Deezer", kind: "chart-artists", key: key, title: g.title, summary: Localized.string("The artists with songs on the %@ song chart.", g.title),
                                                 category: .onTheCharts, evidence: .derivedFromChart, shelf: .popularArtists, ranked: false, art: g.artworkURL, retrieved: when))
            }
            out.append(Self.artistCollection(provider: dz, providerName: "Deezer", kind: "chart-artists", key: "0", title: Localized.string("Artists on the worldwide song chart"), summary: Localized.string("The artists with songs on the worldwide song chart, in the order of their best entry."),
                                             category: .onTheCharts, evidence: .derivedFromChart, shelf: .popularArtists, ranked: false, retrieved: when))
        }
        return out
    }

    /// An answer from a MetaBrainz host (ListenBrainz): through the governor when there is one, so a burst of requests cannot get the app refused.
    func metaObject(_ url: URL, query: [String: String] = [:], background: Bool = true) async throws -> Any {
        guard let governor else { return try await http.getObject(url, query: query) }
        let data = try await MusicGovernedTransport(governor: governor, background: background, priority: background ? .background : .foreground).get(url, query: query, headers: MusicSourceKit.headers)
        return try JSONSerialization.jsonObject(with: data)
    }

    /// A Deezer answer. Deezer says "quota exceeded" inside a normal reply; that is a failure to try again, never "nothing here". One retry after a short pause.
    func deezerObject(_ url: URL, query: [String: String] = [:]) async throws -> [String: Any] {
        for attempt in 0..<2 {
            let obj = try await http.getObject(url, query: query)
            if let d = obj as? [String: Any], let err = d["error"] as? [String: Any] {
                if (err["code"] as? Int) == 4 { await DeezerRequestGate.shared.trip(); if attempt == 0 { continue } }
                throw (err["code"] as? Int) == 800 ? MusicError.notFound : MusicError.network("Deezer: " + ((err["message"] as? String) ?? "error"))
            }
            return obj as? [String: Any] ?? [:]
        }
        throw MusicError.network("Deezer is busy")
    }

    /// Reads a source's list a page at a time until the source runs out or `cap` is reached. A page is full when the source gave `size` rows, whatever of them could be shown: rows that cannot be
    /// listed (a deleted track, an entry with no title) do not end the list early. A failure on the first page is a failure; a failure on a later page keeps what was read.
    static func paged(size: Int, cap: Int, _ fetch: @Sendable (Int) async throws -> (items: [MusicBrowseItem], raw: Int)) async throws -> [MusicBrowseItem] {
        var all: [MusicBrowseItem] = []
        var offset = 0
        while offset < cap {
            let page: (items: [MusicBrowseItem], raw: Int)
            do { page = try await fetch(offset) } catch { if offset == 0 { throw error } else { break } }
            all += page.items
            if page.raw < size { break }
            offset += size
        }
        return Array(all.prefix(cap))
    }

    /// How many rows a source's answer holds under `keys` (`data` for Audius; the statistics key under `payload` for ListenBrainz).
    static func rawCount(_ obj: Any?, _ keys: [String]) -> Int {
        var node: Any? = obj
        for k in keys { node = (node as? [String: Any])?[k] }
        return (node as? [Any])?.count ?? 0
    }

    static let audiusCap = 500, listenBrainzCap = 300

    // MARK: ListenBrainz (listening counts)

    static let listenBrainzStats = URL(string: "https://api.listenbrainz.org/1/stats/sitewide/artists")!

    /// What a period's page says about itself: the dates it covers and, when the service's statistics are old, when they were last made (the service warns its statistics can lag).
    static func listenBrainzSummary(from: Date?, to: Date?, updated: Date?, now: Date, allTime: Bool) -> String {
        var parts = [Localized.string("Artists ranked by how often listeners played them.")]
        if !allTime, let from, let to { parts.append(from.formatted(.dateTime.day().month(.abbreviated)) + " – " + to.formatted(.dateTime.day().month(.abbreviated).year())) }
        if let updated, now.timeIntervalSince(updated) > 7 * 86_400 { parts.append(Localized.string("Statistics last updated %@.", updated.formatted(date: .abbreviated, time: .omitted))) }
        return parts.joined(separator: " ")
    }

    /// Every period the service gives (the week, month and year so far, the last quarter and half-year, all time). A period it has no statistics for is not listed.
    func listenBrainzCollections() async -> [ExploreCollection] {
        let lb = ListenBrainzDiscoveryProvider.id, http = self.http, when = now()
        guard registry.capability(lb) != nil else { return [] }
        let periods = Self.listenBrainzPeriods
        let found: [Int: [ExploreCollection]] = await withTaskGroup(of: (Int, [ExploreCollection]).self) { group in
            for (i, p) in periods.enumerated() {
                group.addTask {
                    guard let obj = try? await self.metaObject(Self.listenBrainzStats, query: ["range": p.0, "count": "1"]), let payload = (obj as? [String: Any])?["payload"] as? [String: Any],
                          !((payload["artists"] as? [[String: Any]]) ?? []).isEmpty else { return (i, []) }
                    func date(_ k: String) -> Date? { (payload[k] as? Double ?? (payload[k] as? Int).map(Double.init)).map { Date(timeIntervalSince1970: $0) } }
                    let summary = Self.listenBrainzSummary(from: date("from_ts"), to: date("to_ts"), updated: date("last_updated"), now: when, allTime: p.0 == "all_time")
                    func collection(_ kind: String, _ title: String, _ type: DiscoveryContentType, _ shelf: ExploreCollectionShelf, _ also: [ExploreCollectionShelf]) -> ExploreCollection {
                        var c = Self.artistCollection(provider: lb, providerName: "ListenBrainz", kind: kind, key: p.0, title: title, summary: summary, category: .mostListened, evidence: .communityListening, shelf: shelf, ranked: true, retrieved: when)
                        c.contentTypes = [type]; c.updatedAt = date("last_updated"); c.period = p.0; c.alsoIn = also
                        return c
                    }
                    return (i, [collection("lb-artists", Localized.string("Most-listened artists: %@", p.1), .artists, .popularArtists, [.community]),
                                collection("lb-recordings", Localized.string("Most-listened recordings: %@", p.1), .songs, .community, []),
                                collection("lb-release-groups", Localized.string("Most-listened releases: %@", p.1), .albums, .community, [])])
                }
            }
            var out: [Int: [ExploreCollection]] = [:]
            for await (i, c) in group { out[i] = c }
            return out
        }
        return found.keys.sorted().flatMap { found[$0] ?? [] }
    }

    /// The periods the listening statistics come in, the one definition: the service's key and the label (the week, month and year so far; the last complete quarter and half-year; all time).
    static var listenBrainzPeriods: [(String, String)] {
        [("this_week", Localized.string("This week")), ("this_month", Localized.string("This month")), ("quarter", Localized.string("Last quarter")),
         ("half_yearly", Localized.string("Last six months")), ("this_year", Localized.string("This year")), ("all_time", Localized.string("All time"))]
    }

    /// Listening statistics as songs, releases or artists, with the play counts the service gives. Page by page (the shared paging).
    static func parseListenBrainz(_ obj: Any?, kind: String) -> [MusicBrowseItem] {
        let payload = (obj as? [String: Any])?["payload"] as? [String: Any]
        func cover(_ d: [String: Any]) -> [MusicThumbnail] {
            guard let release = d["caa_release_mbid"] as? String, let id = d["caa_id"] as? Int else { return [] }
            return [MusicThumbnail(url: "https://coverartarchive.org/release/\(release)/\(id)-500.jpg", width: 500, height: 500)]
        }
        switch kind {
        case "lb-recordings":
            return ((payload?["recordings"] as? [[String: Any]]) ?? []).compactMap { d in
                guard let mbid = d["recording_mbid"] as? String, let title = d["track_name"] as? String, !title.isEmpty else { return nil }
                let artist = MusicArtistRef(id: (d["artist_mbids"] as? [String])?.first ?? "", name: (d["artist_name"] as? String) ?? "")
                let album = (d["release_name"] as? String).map { MusicAlbumRef(id: (d["release_mbid"] as? String) ?? "", title: $0, thumbnails: cover(d)) }
                return .track(MusicTrack(id: mbid, providerID: ListenBrainzDiscoveryProvider.id, title: title, durationMs: 0, artists: artist.name.isEmpty ? [] : [artist], album: album, thumbnails: cover(d), popularity: d["listen_count"] as? Int))
            }
        case "lb-release-groups":
            return ((payload?["release_groups"] as? [[String: Any]]) ?? []).compactMap { d in
                guard let release = d["caa_release_mbid"] as? String ?? d["release_mbid"] as? String, let title = d["release_group_name"] as? String, !title.isEmpty else { return nil }
                let artist = MusicArtistRef(id: (d["artist_mbids"] as? [String])?.first ?? "", name: (d["artist_name"] as? String) ?? "")
                var a = MusicAlbum(id: release, providerID: ListenBrainzDiscoveryProvider.id, title: title, artists: artist.name.isEmpty ? [] : [artist], thumbnails: cover(d))
                a.listens = d["listen_count"] as? Int
                return .album(a)
            }
        default:
            return ((payload?["artists"] as? [[String: Any]]) ?? []).compactMap { d in
                guard let name = (d["artist_name"] as? String)?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return nil }
                var a = MusicArtist(id: "", providerID: "", name: name)
                a.listens = d["listen_count"] as? Int
                return .artist(a)
            }
        }
    }

    // MARK: Audius (its own trend, genre and underground measures)

    static let audiusBase = "https://api.audius.co/v1"

    /// The genres Audius's own trending songs are in, most common first: read from its answer, not listed here.
    func audiusGenres() async -> [String] {
        guard let obj = try? await http.getObject(URL(string: Self.audiusBase + "/tracks/trending")!, query: ["time": "allTime", "limit": "100"]) as? [String: Any] else { return [] }
        return Self.genreCounts(obj).prefix(10).map(\.key)
    }

    /// The moods Audius's own songs carry (the `mood` field of its all-time trending songs), most common first: read from its answer, not listed here.
    func audiusMoods() async -> [String] {
        guard let obj = try? await http.getObject(URL(string: Self.audiusBase + "/tracks/trending")!, query: ["time": "allTime", "limit": "100"]) as? [String: Any] else { return [] }
        var counts: [String: Int] = [:]
        for t in obj["data"] as? [[String: Any]] ?? [] { if let m = (t["mood"] as? String)?.trimmingCharacters(in: .whitespaces), !m.isEmpty { counts[m, default: 0] += 1 } }
        return counts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(14).map(\.key)
    }

    static func genreCounts(_ obj: [String: Any]) -> [(key: String, value: Int)] {
        var counts: [String: Int] = [:]
        for t in obj["data"] as? [[String: Any]] ?? [] { if let g = (t["genre"] as? String)?.trimmingCharacters(in: .whitespaces), !g.isEmpty { counts[g, default: 0] += 1 } }
        return counts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
    }

    /// Audius's trending songs (week, month, all time: the periods its service accepts for tracks; a year is accepted only for playlists, measured), trending songs in each genre, trending playlists (week, month, year),
    /// underground trending songs and the genre top artists. Each is the source's own list in the source's own order.
    func audiusCollections() async -> [ExploreCollection] {
        let au = AudiusTrendingDiscoveryProvider.id, when = now()
        guard registry.capability(au) != nil else { return [] }
        let genres = await audiusGenres()
        func make(_ kind: String, _ key: String, _ title: String, _ summary: String, _ category: ExploreCollectionCategory, _ evidence: ExploreCollectionEvidence, types: [DiscoveryContentType], shelf: ExploreCollectionShelf = .trending, ranked: Bool = true) -> ExploreCollection {
            ExploreCollection(id: ExploreCollectionID(provider: au, kind: kind, key: key), title: title, summary: summary, category: category, providerID: au, providerName: "Audius", artworkURL: nil,
                              contentTypes: types, itemCount: nil, updatedAt: nil, retrievedAt: when, languageRaw: nil, externalURL: nil, shelf: shelf, evidence: evidence, isRanked: ranked, listCap: Self.audiusCap, alsoIn: [.independent])
        }
        var out: [ExploreCollection] = []
        for (key, name) in [("week", Localized.string("This week")), ("month", Localized.string("This month")), ("allTime", Localized.string("All time"))] {
            out.append(make("trending-songs", key, Localized.string("Trending songs: %@", name), Localized.string("The songs trending most in this period."), .trending, .providerTrending, types: [.songs]))
        }
        for (key, name) in [("week", Localized.string("This week")), ("month", Localized.string("This month")), ("year", Localized.string("This year"))] {
            out.append(make("trending-playlists", key, Localized.string("Trending playlists: %@", name), Localized.string("The playlists trending most in this period."), .trending, .providerTrending, types: [.playlists]))
        }
        for g in genres {
            out.append(make("trending-genre", g, Localized.string("Trending in %@", g), Localized.string("The songs trending most this week in %@.", g), .genres, .providerTrending, types: [.songs]))
        }
        // search beyond trending: the songs Audius's own search ranks as most popular in a genre, and in a mood (the source's two filters), each a page of its own
        for g in genres {
            out.append(make("search-genre", g, Localized.string("Most popular in %@", g), Localized.string("The songs the source's search ranks as most popular in %@, of any age.", g), .genres, .providerChart, types: [.songs], ranked: true))
        }
        for m in await audiusMoods() {
            out.append(make("search-mood", m, Localized.string("%@ songs", m), Localized.string("The songs the source's search ranks as most popular with the %@ mood.", m), .moods, .providerChart, types: [.songs], ranked: true))
        }
        out.append(make("underground-songs", "week", Localized.string("Underground trending songs"), Localized.string("Songs by smaller artists that the source marks as trending this week."), .independent, .providerEmerging, types: [.songs]))
        out.append(make("underground", "week", Localized.string("Artists behind underground trending songs"), Localized.string("The artists of the songs the source marks as underground trending this week, in the order of their best song."),
                        .emerging, .derivedFromTracks, types: [.artists], shelf: .emergingArtists, ranked: false))
        // music published directly on the source: albums and playlists it ranks as top, and its underground songs by the date they were released
        out.append(make("top-albums", "all", Localized.string("Top albums"), Localized.string("The albums the source ranks highest."), .independent, .providerChart, types: [.albums], shelf: .independent))
        out.append(make("top-playlists", "all", Localized.string("Top playlists"), Localized.string("The playlists the source ranks highest."), .independent, .providerChart, types: [.playlists], shelf: .independent))
        for (key, name, window) in [("week", Localized.string("Released this week"), "week"), ("month", Localized.string("Released this month"), "month")] {
            var c = make("new-independent", key, Localized.string("New independent songs: %@", name), Localized.string("Songs from the underground trending list that are dated in this period."), .releasedByDate, .releaseFeed, types: [.songs], shelf: .independent, ranked: false)
            c.alsoIn = [.newReleases]; c.dateWindow = window
            out.append(c)
        }
        // new independent songs by genre: the underground songs dated this month whose own genre field says so (genres read from Audius's answer)
        for g in genres {
            var c = make("new-independent-genre", g, Localized.string("New independent songs in %@", g), Localized.string("Songs from the underground trending list that are dated this month and tagged %@.", g), .releasedByDate, .releaseFeed, types: [.songs], shelf: .independent, ranked: false)
            c.alsoIn = [.newReleases]; c.dateWindow = "month"; c.genreName = g
            out.append(c)
        }
        for g in genres {
            out.append(make("genre-top-artists", g, g, Localized.string("The artists ranked highest in %@ by the source's own measure.", g), .genres, .providerChart, types: [.artists], shelf: .popularArtists))
        }
        return out
    }

    /// The date Audius gives a track as released (its release date, else its creation date).
    static func audiusReleaseDate(_ d: [String: Any]) -> Date? {
        guard let raw = (d["release_date"] as? String) ?? (d["created_at"] as? String) else { return nil }
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let g = ISO8601DateFormatter(); g.formatOptions = [.withInternetDateTime]
        return f.date(from: raw) ?? g.date(from: raw)
    }

    /// The songs on Audius's underground trending list that are dated in the last `days` days (and, for a genre, tagged with it), newest first. Explore's "new independent songs" collections read it here. The list is in
    /// trend order, not date order, so every page is read.
    static func newIndependentTracks(http: MusicHTTP, now nowDate: Date, days: Int, genre: String? = nil) async throws -> [MusicTrack] {
        let base = Self.audiusBase, cutoff = nowDate.addingTimeInterval(-Double(days) * 86_400)
        let wanted = genre?.lowercased()
        var kept: [(Date, MusicTrack)] = []
        for offset in stride(from: 0, to: 300, by: 100) {
            guard let obj = try? await http.getObject(URL(string: base + "/tracks/trending/underground")!, query: ["limit": "100", "offset": String(offset), "time": "week"]) as? [String: Any] else { if offset == 0 { throw MusicError.network("no answer") } else { break } }
            let rows = obj["data"] as? [[String: Any]] ?? []
            for row in rows {
                if let wanted, (row["genre"] as? String)?.lowercased() != wanted { continue }
                if let d = Self.audiusReleaseDate(row), d >= cutoff, d <= nowDate, let t = AudiusTrendingDiscoveryProvider.tracks(["data": [row]]).first { kept.append((d, t)) }
            }
            if rows.count < 100 { break }
        }
        return kept.sorted { $0.0 > $1.0 }.map(\.1)
    }

    private func audiusItems(kind: String, key: String) async throws -> [MusicBrowseItem] {
        let base = Self.audiusBase, http = self.http
        let items: [MusicBrowseItem]
        switch kind {
        case "trending-songs", "trending-genre":
            items = try await Self.paged(size: 100, cap: Self.audiusCap) { offset in
                var q = ["limit": "100", "offset": String(offset), "time": kind == "trending-genre" ? "week" : key]
                if kind == "trending-genre" { q["genre"] = key }
                let obj = try await http.getObject(URL(string: base + "/tracks/trending")!, query: q)
                return (AudiusTrendingDiscoveryProvider.tracks(obj).map { .track($0) }, Self.rawCount(obj, ["data"]))
            }
        case "search-genre", "search-mood":
            items = try await Self.paged(size: 100, cap: Self.audiusCap) { offset in
                let obj = try await http.getObject(URL(string: base + "/tracks/search")!, query: ["query": "", kind == "search-mood" ? "mood" : "genre": key, "sort_method": "popular", "limit": "100", "offset": String(offset)])
                return (AudiusTrendingDiscoveryProvider.tracks(obj).map { .track($0) }, Self.rawCount(obj, ["data"]))
            }
        case "underground-songs":
            items = try await Self.paged(size: 100, cap: Self.audiusCap) { offset in
                let obj = try await http.getObject(URL(string: base + "/tracks/trending/underground")!, query: ["limit": "100", "offset": String(offset), "time": key])
                return (AudiusTrendingDiscoveryProvider.tracks(obj).map { .track($0) }, Self.rawCount(obj, ["data"]))
            }
        case "trending-playlists":
            items = try await Self.paged(size: 50, cap: Self.audiusCap) { offset in
                let obj = try await http.getObject(URL(string: base + "/playlists/trending")!, query: ["limit": "50", "offset": String(offset), "time": key])
                return (Self.parseAudiusPlaylists(obj as? [String: Any] ?? [:]), Self.rawCount(obj, ["data"]))
            }
        case "top-albums":
            items = try await Self.paged(size: 50, cap: Self.audiusCap) { offset in
                let obj = try await http.getObject(URL(string: base + "/playlists/top")!, query: ["type": "album", "limit": "50", "offset": String(offset)])
                let rows = (obj as? [String: Any])?["data"] as? [[String: Any]] ?? []
                return (rows.compactMap { AudiusProvider.mapAlbum($0) }.map { .album($0) }, rows.count)
            }
        case "top-playlists":
            items = try await Self.paged(size: 50, cap: Self.audiusCap) { offset in
                let obj = try await http.getObject(URL(string: base + "/playlists/top")!, query: ["type": "playlist", "limit": "50", "offset": String(offset)])
                return (Self.parseAudiusPlaylists(obj as? [String: Any] ?? [:]), Self.rawCount(obj, ["data"]))
            }
        case "new-independent", "new-independent-genre":
            // the underground list is in trend order, not date order: every page is read and the songs dated in the period (and, for a genre, tagged with it) are kept, newest first
            let days = (kind == "new-independent-genre" || key == "month") ? 30 : 7
            items = try await Self.newIndependentTracks(http: http, now: now(), days: days, genre: kind == "new-independent-genre" ? key : nil).map { .track($0) }
        case "genre-top-artists":
            items = try await Self.paged(size: 50, cap: Self.audiusCap) { offset in
                let obj = try await http.getObject(URL(string: base + "/users/genre/top")!, query: ["limit": "50", "offset": String(offset), "genre": key])
                return (Self.parseAudiusUsers(obj as? [String: Any] ?? [:]), Self.rawCount(obj, ["data"]))
            }
        default: throw MusicError.notFound
        }
        if items.isEmpty { throw MusicError.notFound }
        return items
    }

    /// Audius's trending playlists as playlists that open in the existing Playlist page (the Audius adapter reads a playlist and its tracks by this id).
    static func parseAudiusPlaylists(_ obj: [String: Any]) -> [MusicBrowseItem] {
        (obj["data"] as? [[String: Any]] ?? []).compactMap { AudiusProvider.mapPlaylist($0) }.map { .playlist($0) }
    }

    static func audiusPictures(_ dict: [String: Any]?) -> [MusicThumbnail] {
        (dict ?? [:]).compactMap { k, v -> MusicThumbnail? in
            guard let url = v as? String, let w = Int(k.split(separator: "x").first ?? "") else { return nil }
            return MusicThumbnail(url: url, width: w, height: w)
        }
    }

    /// Users as artists, in the source's order, opened by name.
    static func parseAudiusUsers(_ obj: [String: Any]) -> [MusicBrowseItem] {
        (obj["data"] as? [[String: Any]] ?? []).compactMap { u in
            guard let name = (u["name"] as? String)?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return nil }
            return .artist(MusicArtist(id: "", providerID: "", name: name, thumbnails: audiusPictures(u["profile_picture"] as? [String: Any]), followers: u["follower_count"] as? Int))
        }
    }

    static func parseListenBrainzArtists(_ obj: [String: Any]) -> [MusicBrowseItem] {
        ((obj["payload"] as? [String: Any])?["artists"] as? [[String: Any]] ?? []).compactMap { row in
            guard let name = (row["artist_name"] as? String)?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return nil }
            // the source gives a name and a MusicBrainz id, not a page of its own: the artist opens by name
            return .artist(MusicArtist(id: "", providerID: "", name: name))
        }
    }

    static func parseAudiusUnderground(_ obj: [String: Any]) -> [MusicBrowseItem] {
        var seen = Set<String>(), out: [MusicBrowseItem] = []
        for row in obj["data"] as? [[String: Any]] ?? [] {
            guard let user = row["user"] as? [String: Any], let name = (user["name"] as? String)?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { continue }
            guard seen.insert((user["id"] as? String) ?? name).inserted else { continue }
            out.append(.artist(MusicArtist(id: "", providerID: "", name: name, thumbnails: audiusPictures(user["profile_picture"] as? [String: Any]), followers: user["follower_count"] as? Int)))
        }
        return out
    }

    /// The artists of a song chart's entries, each once, in the order of their best entry.
    static func artistsOnChart(_ tracks: [MusicTrack]) -> [MusicBrowseItem] {
        var seen = Set<String>(), out: [MusicBrowseItem] = []
        for t in tracks { for a in t.artists where !a.name.isEmpty && seen.insert(a.id.isEmpty ? a.name : t.providerID + ":" + a.id).inserted { out.append(.artist(MusicArtist(id: a.id, providerID: t.providerID, name: a.name, thumbnails: a.thumbnails))) } }
        return out
    }

    private func artistItems(kind: String, key: String) async throws -> [MusicBrowseItem] {
        var items: [MusicBrowseItem]
        switch kind {
        case "artists-chart":
            let obj = try await deezerObject(URL(string: "https://api.deezer.com/chart/\(key)/artists")!, query: ["limit": "50"])
            items = DeezerDiscoveryProvider.artists(obj).map { .artist($0) }
        case "chart-artists":
            let obj = try await deezerObject(URL(string: "https://api.deezer.com/chart/\(key)/tracks")!, query: ["limit": "100"])
            items = Self.artistsOnChart(DeezerDiscoveryProvider.tracks(obj))
        case "lb-artists":
            let me = self
            items = try await Self.paged(size: 100, cap: Self.listenBrainzCap) { offset in
                let obj = try await me.metaObject(Self.listenBrainzStats, query: ["range": key, "count": "100", "offset": String(offset)], background: false)
                return (Self.parseListenBrainz(obj, kind: "lb-artists"), Self.rawCount(obj, ["payload", "artists"]))
            }
        case "underground":
            let http = self.http
            items = try await Self.paged(size: 100, cap: Self.audiusCap) { offset in
                let obj = try await http.getObject(URL(string: "https://api.audius.co/v1/tracks/trending/underground")!, query: ["limit": "100", "offset": String(offset), "time": key])
                return (Self.parseAudiusUnderground(obj as? [String: Any] ?? [:]), Self.rawCount(obj, ["data"]))
            }
            var seen = Set<String>()
            items = items.filter { if case .artist(let a) = $0 { seen.insert(a.name).inserted } else { true } }
        default: throw MusicError.notFound
        }
        if items.isEmpty { throw MusicError.notFound }
        return items
    }

    // MARK: mixes (the More Collections shelf)

    /// Deezer's own themed mixes (its "radios"): each is a stream of songs the source built, not an app-made list.
    func deezerMixes() async throws -> [ExploreCollection] {
        let obj = try await http.getObject(URL(string: "https://api.deezer.com/radio/lists")!, query: ["limit": "100"])
        return Self.parseMixes(obj as? [String: Any] ?? [:], retrieved: now())
    }

    static func parseMixes(_ d: [String: Any], retrieved: Date) -> [ExploreCollection] {
        (d["data"] as? [[String: Any]] ?? []).compactMap { row in
            guard let id = (row["id"] as? Int).map(String.init) ?? (row["id"] as? String), let title = (row["title"] as? String)?.trimmingCharacters(in: .whitespaces), !title.isEmpty else { return nil }
            let art = (row["picture_big"] as? String) ?? (row["picture_medium"] as? String)
            return ExploreCollection(id: ExploreCollectionID(provider: DeezerDiscoveryProvider.id, kind: "mix", key: id), title: title, summary: Localized.string("A themed mix of songs built by the source."), category: .themed,
                                     providerID: DeezerDiscoveryProvider.id, providerName: "Deezer", artworkURL: art?.hasPrefix("http") == true ? art : nil, contentTypes: [.songs], itemCount: nil,
                                     updatedAt: nil, retrievedAt: retrieved, languageRaw: nil, externalURL: nil, shelf: .more, evidence: .providerMix, tags: ExploreMixTopics.tag(for: title).map { [$0] } ?? [])
        }
    }

    /// One collection per language of the approved scope that some source has a list of its own for. No country is involved.
    func languageCollections() -> [ExploreCollection] {
        ExploreScope.languages.compactMap { l in
            guard let source = registry.collections(for: l.rawValue).first else { return nil }
            return ExploreCollection(id: .language(l.rawValue), title: l.displayName,
                                     summary: Localized.string("Songs published for this language."),
                                     category: .languages, providerID: source.providerID, providerName: source.name, artworkURL: nil, contentTypes: [.songs], itemCount: nil,
                                     updatedAt: nil, retrievedAt: now(), languageRaw: l.rawValue, externalURL: nil, evidence: .providerLanguageCollection)
        }
    }

    func items(of c: ExploreCollection) async throws -> [MusicBrowseItem] {
        if let inline = c.inlineItems { return inline }
        let kindParts = c.id.raw.split(separator: "|").map(String.init)
        if kindParts.count == 3, kindParts[1] == "new-month" { return try await monthItems() }
        if kindParts.count == 3, kindParts[1] == "mb-language" || kindParts[1] == "mb-country" { return try await tileItems(kind: kindParts[1], key: kindParts[2]) }
        if c.shelf == .featured, let raw = c.languageRaw { return try await languageItems(raw) }
        let parts = c.id.raw.split(separator: "|").map(String.init)
        if parts.count == 3, ["trending-songs", "trending-genre", "search-genre", "search-mood", "trending-playlists", "underground-songs", "genre-top-artists", "top-albums", "top-playlists", "new-independent", "new-independent-genre"].contains(parts[1]) { return try await audiusItems(kind: parts[1], key: parts[2]) }
        if parts.count == 3, ["lb-recordings", "lb-release-groups"].contains(parts[1]) {
            let me = self, kind = parts[1], key = parts[2], endpoint = kind == "lb-recordings" ? "recordings" : "release-groups"
            let items = try await Self.paged(size: 100, cap: Self.listenBrainzCap) { offset in
                let obj = try await me.metaObject(URL(string: "https://api.listenbrainz.org/1/stats/sitewide/" + endpoint)!, query: ["range": key, "count": "100", "offset": String(offset)], background: false)
                return (Self.parseListenBrainz(obj, kind: kind), Self.rawCount(obj, ["payload", kind == "lb-recordings" ? "recordings" : "release_groups"]))
            }
            if items.isEmpty { throw MusicError.notFound }
            return items
        }
        if parts.count == 3, parts[1] == "underground" { return try await artistItems(kind: parts[1], key: parts[2]) }
        if parts.count == 3, ["artists-chart", "chart-artists", "lb-artists"].contains(parts[1]) { return try await artistItems(kind: parts[1], key: parts[2]) }
        if parts.count == 3, parts[0] == DeezerDiscoveryProvider.id, parts[1] == "mix" { return try await mixTracks(parts[2]) }
        guard parts.count == 3, parts[0] == DeezerDiscoveryProvider.id, parts[1] == "editorial", let url = URL(string: "https://api.deezer.com/editorial/\(parts[2])/selection") else { throw MusicError.notFound }
        let obj = try await deezerObject(url)
        let albums = DeezerDiscoveryProvider.albums(obj).map { MusicBrowseItem.album($0) }
        if albums.isEmpty { throw MusicError.notFound }
        return albums
    }

    private func mixTracks(_ id: String) async throws -> [MusicBrowseItem] {
        let obj = try await deezerObject(URL(string: "https://api.deezer.com/radio/\(id)/tracks")!, query: ["limit": "100"])
        let tracks = DeezerDiscoveryProvider.tracks(obj).map { MusicBrowseItem.track($0) }
        if tracks.isEmpty { throw MusicError.notFound }
        return tracks
    }

    /// Each source that has a list for the language is asked in the registry's order; the first that gives songs is the answer.
    private func languageItems(_ raw: String) async throws -> [MusicBrowseItem] {
        var last: Error = MusicError.notFound
        for source in registry.collections(for: raw) {
            let plan = ExploreSourcePlan(providerID: source.providerID, region: MusicDiscoveryRegion.worldwide, languageMode: .collection(raw), type: .songs, window: nil, genre: nil,
                                         genreNotApplied: false, limit: ExploreResolver.defaultLimit, scope: .languageCollection(raw))
            do { let rows = try await fetcher.rows(for: plan); if !rows.isEmpty { return rows } } catch { last = error }
        }
        throw last
    }
}
