import Foundation

// MARK: - Result model

/// What a result is. The order here is the order of the groups on the results page.
enum SearchResultKind: String, CaseIterable, Sendable, Hashable {
    case channel, movie, series, episode, programme, folder, collection, podcast, music

    var groupTitle: String {
        switch self {
        case .channel: "Live TV"
        case .movie: "Movies"
        case .series: "Series"
        case .episode: "Episodes"
        case .programme: "TV Guide"
        case .folder: "Folders"
        case .collection: "Collections"
        case .music: "Music"
        case .podcast: "Podcasts"
        }
    }
    var typeLabel: String {
        switch self {
        case .channel: "Live TV"
        case .movie: "Movie"
        case .series: "Series"
        case .episode: "Episode"
        case .programme: "Programme"
        case .folder: "Folder"
        case .collection: "Collection"
        case .music: "Music"
        case .podcast: "Podcast"
        }
    }
    var symbol: String {
        switch self {
        case .channel: "dot.radiowaves.left.and.right"
        case .movie: "film"
        case .series: "rectangle.stack"
        case .episode: "play.rectangle"
        case .programme: "calendar"
        case .folder: "folder"
        case .collection: "square.stack"
        case .music: "music.note"
        case .podcast: "mic"
        }
    }
}

/// The result tabs. "All Results" is the default; a type is only filtered when the user picks one of these.
enum SearchTab: String, CaseIterable, Identifiable, Sendable {
    case all = "All Results", liveTV = "Live TV", movies = "Movies", series = "Series", episodes = "Episodes", tvGuide = "TV Guide"
    var id: String { rawValue }
    var kinds: Set<SearchResultKind> {
        switch self {
        case .all: Set(SearchResultKind.allCases)
        case .liveTV: [.channel]
        case .movies: [.movie]
        case .series: [.series]
        case .episodes: [.episode]
        case .tvGuide: [.programme]
        }
    }
}

/// Where choosing a result goes.
enum SearchDestination: Hashable, Sendable {
    case playChannel(channelID: String)
    case movie(id: String)
    case series(id: String)
    case episode(id: String, seriesID: String)
    case programme(channelID: String)
    case folder(categoryID: String, kind: ContentKind)
    case collection(id: String)
    #if os(macOS)
    /// A track, album or artist from Music (only present when Music is switched on and consented). Music is a Mac feature.
    case music(MusicSearchTarget)
    #endif
    /// A podcast show from the public directory; choosing it opens the show in Podcasts.
    case podcast(feedURL: URL, title: String, author: String, artwork: URL?)
}

struct SearchResult: Identifiable, Hashable, Sendable {
    /// Stable catalog identity ("<kind>:<item id>"). The item id already embeds the playlist, so the same title in two
    /// playlists stays two results.
    let id: String
    let kind: SearchResultKind
    let title: String
    let subtitle: String
    let sourceID: UUID?
    let sourceName: String?
    let artworkURL: String?
    let destination: SearchDestination
    /// Higher is more relevant. See `GlobalSearchService.score`.
    let score: Double
    /// The rating worth showing for a film or series (nil when there is none).
    var rating: Double? = nil
}

/// The stages a search publishes, in order. Each update carries everything found so far, so a screen replaces its list with it and a row that is already shown never moves or
/// disappears when a later stage arrives (the groups have a fixed order and each group is ranked on its own). A stage that would add nothing is not published again.
enum SearchStage: Int, Sendable, Comparable {
    /// Channels, movies and series from the title index.
    case titles = 1
    /// Downloaded episodes, folders and collections.
    case episodesFoldersCollections = 2
    /// Everything, the guide included. The guide is the last and slowest lookup, so its results arrive with this final update.
    case done = 3
    static func < (a: SearchStage, b: SearchStage) -> Bool { a.rawValue < b.rawValue }
}

/// One published step of a search.
struct SearchUpdate: Sendable {
    let results: GlobalSearchResults
    let stage: SearchStage
    var isFinal: Bool { stage == .done }
}

struct GlobalSearchResults: Sendable {
    var query = ""
    /// Per kind, best first, at most the requested limit.
    var byKind: [SearchResultKind: [SearchResult]] = [:]
    /// Whether more results exist beyond what was returned for that kind.
    var hasMore: Set<SearchResultKind> = []

    func results(for tab: SearchTab) -> [SearchResult] {
        SearchResultKind.allCases.filter { tab.kinds.contains($0) }.flatMap { byKind[$0] ?? [] }
    }
    func count(for tab: SearchTab) -> Int { tab.kinds.reduce(0) { $0 + (byKind[$1]?.count ?? 0) } }
    var isEmpty: Bool { byKind.values.allSatisfy(\.isEmpty) }

    /// The same results with only the ones that pass `test` (used to narrow by a year typed in the search).
    func keeping(_ test: (SearchResult) -> Bool) -> GlobalSearchResults {
        var copy = self
        for (kind, list) in byKind { copy.byKind[kind] = list.filter(test) }
        return copy
    }
}

// MARK: - Service

/// Searches the whole indexed catalog: every enabled playlist, every content type. It takes no information about the screen
/// the user is on, so the same query returns the same results from Home, Live TV, Movies, Series or the guide. Narrowing
/// to one type is only done when the caller passes a tab the user chose.
///
/// Everything runs against indexed SQLite data (FTS5 for titles, indexed lookups for the rest), in bounded pages, off the
/// main actor. Nothing here calls a provider.
final class GlobalSearchService: Sendable {
    private let searchRepo: SearchRepository
    private let catalog: CatalogRepository
    private let epg: EPGRepository
    private let favorites: FavoritesRepository

    init(searchRepo: SearchRepository, catalog: CatalogRepository, epg: EPGRepository, favorites: FavoritesRepository) {
        self.searchRepo = searchRepo; self.catalog = catalog; self.epg = epg; self.favorites = favorites
    }

    /// Per-kind page size for the first page; `loadMore` raises it.
    static let pageSize = 24

    func search(_ query: String, tab: SearchTab = .all, limit: Int = pageSize) async throws -> GlobalSearchResults {
        let base = try await Task.detached(priority: .userInitiated) { [self] in try run(query, kinds: tab.kinds, limit: limit) }.value
        return await Self.withExtras(base, query: query, kinds: tab.kinds, limit: limit)
    }

    /// Adds the rows of the other destinations (Music, Podcasts), fetched together so neither waits for the other.
    static func withExtras(_ results: GlobalSearchResults, query: String, kinds: Set<SearchResultKind>, limit: Int) async -> GlobalSearchResults {
        async let music = withMusic(results, query: query, kinds: kinds, limit: limit)
        async let pods = podcastRows(query: query, kinds: kinds, limit: limit)
        var out = await music
        let p = await pods
        if !p.isEmpty { out.byKind[.podcast] = p }
        return out
    }

    private static func podcastRows(query: String, kinds: Set<SearchResultKind>, limit: Int) async -> [SearchResult] {
        guard kinds.contains(.podcast), PodcastGlobalSearch.isInstalled else { return [] }
        return await PodcastGlobalSearch.rows(for: query, limit: min(limit, PodcastGlobalSearch.limit))
    }

    /// Adds Music rows to a finished result when Music is connected and the tab includes them. A search that does not involve Music never calls it.
    static func withMusic(_ results: GlobalSearchResults, query: String, kinds: Set<SearchResultKind>, limit: Int) async -> GlobalSearchResults {
        #if os(macOS)
        guard kinds.contains(.music), MusicGlobalSearch.isInstalled else { return results }
        let rows = await MusicGlobalSearch.rows(for: query, limit: min(limit, MusicGlobalSearch.limit))
        guard !rows.isEmpty else { return results }
        var out = results
        out.byKind[.music] = rows
        return out
        #else
        return results                  // Music is a Mac feature
        #endif
    }

    /// The same search, published in stages: the titles (each of channels, movies and series as soon as it is ready), then episodes, folders and collections, then the final update with the
    /// guide. Every update holds all results so far; the last one has `isFinal` set and is exactly what `search` returns. A failure in a late stage after something was found does not discard
    /// what was found: the final update carries it. Cancelling the consuming task (a new query) stops the work between stages and ends the stream without a final update, so a consumer that
    /// needs a complete answer must check `Task.checkCancellation()` after the loop. Nothing here calls a provider.
    func updates(_ query: String, tab: SearchTab = .all, limit: Int = pageSize) -> AsyncThrowingStream<SearchUpdate, Error> {
        AsyncThrowingStream { continuation in
            let work = Task.detached(priority: .userInitiated) { [self] in
                do {
                    let final = try run(query, kinds: tab.kinds, limit: limit) { stage, partial in
                        if !partial.isEmpty { continuation.yield(SearchUpdate(results: partial, stage: stage)) }
                    }
                    let withMusic = await Self.withExtras(final, query: query, kinds: tab.kinds, limit: limit)
                    continuation.yield(SearchUpdate(results: withMusic, stage: .done))
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in work.cancel() }
        }
    }

    // MARK: ranking

    /// 1000 exact title · 800 title starts with the query · 600 a title word starts with it · 400 the title contains it ·
    /// 100 matched through supporting metadata (folder, genre, playlist name). Ties keep the index's own relevance order,
    /// which is why a small bonus for earlier position is added.
    static func score(title: String, query: String, position: Int) -> Double {
        let q = MetadataNormalizer.normalize(query), t = MetadataNormalizer.normalize(title)
        guard !q.isEmpty else { return 0 }
        let bonus = max(0, 9 - Double(position) * 0.01)
        if t == q { return 1000 + bonus }
        if t.hasPrefix(q) { return 800 + bonus }
        let words = t.split(separator: " ")
        if words.contains(where: { $0.hasPrefix(q) }) || q.split(separator: " ").allSatisfy({ w in words.contains { $0.hasPrefix(w) } }) { return 600 + bonus }
        if t.contains(q) { return 400 + bonus }
        return 100 + bonus
    }

    // MARK: query

    private func run(_ rawQuery: String, kinds: Set<SearchResultKind>, limit: Int, publish: (SearchStage, GlobalSearchResults) -> Void = { _, _ in }) throws -> GlobalSearchResults {
        var out = GlobalSearchResults(query: rawQuery)
        let q = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let sp = SmoothSignpost.begin("SearchRun"); defer { SmoothSignpost.end(sp, "SearchRun") }
        guard !MetadataNormalizer.normalize(q).isEmpty else { return out }
        let allSources = (try? catalog.sources()) ?? []
        let sources = Dictionary(allSources.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let multipleSources = allSources.filter(\.enabled).count > 1
        func sourceName(_ id: UUID?) -> String? { id.flatMap { sources[$0] } }
        let over = limit + 1                                     // one extra row tells us whether there is another page
        // A stage is published only when it added results, and never as an empty list.
        var published = 0
        func emit(_ stage: SearchStage) {
            let n = out.byKind.values.reduce(0) { $0 + $1.count }
            if n != published { published = n; publish(stage, out) }
        }
        // The late stages (episodes, folders, collections, guide) may fail without discarding titles that were already found; with nothing found a failure is still an error.
        func late(_ body: () throws -> Void) throws {
            do { try body() } catch is CancellationError { throw CancellationError() } catch { if out.isEmpty { throw error } }
        }

        // Catalog titles (FTS5): channels, movies, series
        let ftsKinds = Set(kinds.compactMap { k -> ContentKind? in k == .channel ? .channel : k == .movie ? .movie : k == .series ? .series : nil })
        if !ftsKinds.isEmpty {
            // One index query per type, so a type with a huge catalog (movies) can't push the others out of a shared limit.
            func take(_ k: ContentKind) throws -> [SearchHit] {
                guard ftsKinds.contains(k) else { return [] }
                defer { _ = try? Task.checkCancellation() }
                return try searchRepo.search(term: q, filters: SearchFilters(kinds: [k], sourceID: nil), limit: over)
            }
            let ch = try take(.channel); try Task.checkCancellation()
            if !ch.isEmpty {
                let by = Dictionary(try catalog.channels(ChannelQuery(collapseVariants: false, ids: ch.map(\.itemID))).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                add(.channel, ch.enumerated().compactMap { i, h in by[h.itemID].map { c in
                    SearchResult(id: "channel:\(c.id)", kind: .channel, title: c.name, subtitle: [c.categoryName, multipleSources ? sourceName(c.sourceID) : nil].compactMap { $0 }.joined(separator: " · "),
                                 sourceID: c.sourceID, sourceName: sourceName(c.sourceID), artworkURL: c.logoURL, destination: .playChannel(channelID: c.id),
                                 score: Self.score(title: c.name, query: q, position: i))
                } }, to: &out, limit: limit)
            }
            emit(.titles)
            try Task.checkCancellation()
            let mv = try take(.movie); try Task.checkCancellation()
            if !mv.isEmpty {
                let by = Dictionary(try catalog.movies(VODQuery(ids: mv.map(\.itemID))).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                add(.movie, mv.enumerated().compactMap { i, h in by[h.itemID].map { m in
                    SearchResult(id: "movie:\(m.id)", kind: .movie, title: m.title, subtitle: [m.releaseYear.map(String.init), m.genre ?? m.categoryName, multipleSources ? sourceName(m.sourceID) : nil].compactMap { $0 }.joined(separator: " · "),
                                 sourceID: m.sourceID, sourceName: sourceName(m.sourceID), artworkURL: m.posterURL, destination: .movie(id: m.id),
                                 score: Self.score(title: m.title, query: q, position: i), rating: RatingRule.credible(m.rating))
                } }, to: &out, limit: limit)
            }
            emit(.titles)
            try Task.checkCancellation()
            let sr = try take(.series)
            if !sr.isEmpty {
                let by = Dictionary(try catalog.series(VODQuery(ids: sr.map(\.itemID))).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                add(.series, sr.enumerated().compactMap { i, h in by[h.itemID].map { s in
                    SearchResult(id: "series:\(s.id)", kind: .series, title: s.title, subtitle: [s.releaseYear.map(String.init), s.genre ?? s.categoryName, multipleSources ? sourceName(s.sourceID) : nil].compactMap { $0 }.joined(separator: " · "),
                                 sourceID: s.sourceID, sourceName: sourceName(s.sourceID), artworkURL: s.posterURL, destination: .series(id: s.id),
                                 score: Self.score(title: s.title, query: q, position: i), rating: RatingRule.credible(s.rating))
                } }, to: &out, limit: limit)
            }
        }
        try Task.checkCancellation()
        emit(.titles)

        // Episodes that have been downloaded (providers list them per series, so only series that were opened have them)
        if kinds.contains(.episode) { try late {
            let eps = try catalog.searchEpisodes(term: q, sourceID: nil, limit: over)
            var rows: [SearchResult] = []
            var shows: [String: Series] = [:]          // many episodes share a series: read each once
            for (i, e) in eps.enumerated() {
                try Task.checkCancellation()
                if shows[e.seriesID] == nil { shows[e.seriesID] = try catalog.seriesItem(id: e.seriesID) }
                guard let s = shows[e.seriesID] else { continue }
                rows.append(SearchResult(id: "episode:\(e.id)", kind: .episode, title: e.title, subtitle: ["\(s.title) · S\(e.seasonNumber)E\(e.episodeNumber)", multipleSources ? sourceName(s.sourceID) : nil].compactMap { $0 }.joined(separator: " · "),
                                         sourceID: s.sourceID, sourceName: sourceName(s.sourceID), artworkURL: e.imageURL ?? s.posterURL, destination: .episode(id: e.id, seriesID: s.id),
                                         score: Self.score(title: e.title, query: q, position: i)))
            }
            add(.episode, rows, to: &out, limit: limit)
        } }
        try Task.checkCancellation()

        // Folders and collections
        if kinds.contains(.folder) { try late {
            let cats = try catalog.searchCategories(term: q, limit: over)
            add(.folder, cats.enumerated().map { i, c in
                SearchResult(id: "folder:\(c.id)", kind: .folder, title: c.name,
                             subtitle: [c.kind == .channel ? "Live TV folder" : c.kind == .movie ? "Movies folder" : "Series folder", multipleSources ? sourceName(c.sourceID) : nil].compactMap { $0 }.joined(separator: " · "),
                             sourceID: c.sourceID, sourceName: sourceName(c.sourceID), artworkURL: nil, destination: .folder(categoryID: c.id, kind: c.kind), score: Self.score(title: c.name, query: q, position: i))
            }, to: &out, limit: limit)
        } }
        if kinds.contains(.collection) { try late {
            let nq = MetadataNormalizer.normalize(q)
            let cols = ((try? favorites.collections()) ?? []).filter { MetadataNormalizer.normalize($0.name).contains(nq) }
            add(.collection, cols.enumerated().map { i, c in
                SearchResult(id: "collection:\(c.id)", kind: .collection, title: c.name, subtitle: "\(Localized.plural(c.itemCount, one: "%@ item", other: "%@ items"))", sourceID: nil, sourceName: nil, artworkURL: nil,
                             destination: .collection(id: c.id), score: Self.score(title: c.name, query: q, position: i))
            }, to: &out, limit: limit)
        } }
        try Task.checkCancellation()
        emit(.episodesFoldersCollections)

        // Programme guide
        if kinds.contains(.programme) { try late {
            let progs = try epg.searchPrograms(term: q, sourceID: nil, from: Date(), limit: over)
            add(.programme, progs.enumerated().map { i, p in
                SearchResult(id: "programme:\(p.program.id)", kind: .programme, title: p.program.title,
                             subtitle: "\(p.channelName) · \(TimeFormatter.dayAndTime(p.program.start))", sourceID: p.program.sourceID, sourceName: sourceName(p.program.sourceID),
                             artworkURL: p.program.imageURL, destination: .programme(channelID: p.channelID), score: Self.score(title: p.program.title, query: q, position: i))
            }, to: &out, limit: limit)
        } }
        return out          // the guide's results are in the final update that `updates` publishes
    }

    /// Dedupes by stable identity, ranks by score (then the index's order), and trims to the page. An extra row beyond the
    /// page means there is more to load.
    private func add(_ kind: SearchResultKind, _ rows: [SearchResult], to out: inout GlobalSearchResults, limit: Int) {
        var seen = Set<String>(), unique: [SearchResult] = []
        for r in rows where seen.insert(r.id).inserted { unique.append(r) }
        let ranked = unique.enumerated().sorted { a, b in a.element.score != b.element.score ? a.element.score > b.element.score : a.offset < b.offset }.map(\.element)
        if ranked.count > limit { out.hasMore.insert(kind) }
        out.byKind[kind] = Array(ranked.prefix(limit))
    }
}
