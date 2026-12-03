import Foundation

// Genre charts (Section 2.4). One genre identity for Charts, Browse and Discover: the key of the MusicBrainz genre registry (1.5) written "g:<key>" (`ExploreGenreID`). A source's own genres are mapped onto it by name,
// so a chart of "Rock" has one identity (one stored answer, one history) whichever source answers it, and a genre only a source names (a Deezer "Films/Games") is still a genre, with that source's name.
//  - `ExploreProviderGenres`: what each source calls its genres (data; Deezer's are learned from Deezer, Audius publishes no list, so its names are a table).
//  - `ExploreGenreGraph`: the registry's Wikidata-verified relationships, as a graph that is safe to walk: several parents, no cycles, one node per genre key, no fixed depth, and only the genres that have a chart
//    (or a descendant that has) are navigable from Charts. A parent's chart is never taken for a subgenre's.
// Nothing here fetches: it is built from the registry, the capability table and the learned tables.

enum ExploreGenreID {
    static let prefix = "g:"
    static func id(key: String) -> String { prefix + key }
    /// The registry key of a chart genre id; nil for a source's own id ("deezer:132") or none.
    static func key(of id: String?) -> String? {
        guard let id, id.hasPrefix(prefix), id.count > prefix.count else { return nil }
        return String(id.dropFirst(prefix.count))
    }
}

/// A source's genres in the form the registry knows them by. Names that mean the same genre in different words are listed once, in `aliases` (provider-name key to registry key); every other name maps by its own key.
enum ExploreProviderGenres {
    /// The genres Audius cuts its trending tracks and its top artists to (its own list; the service publishes none).
    static let audius: [String] = [
        "Electronic", "Rock", "Metal", "Alternative", "Hip-Hop/Rap", "Experimental", "Punk", "Folk", "Pop", "Ambient", "Soundtrack", "World", "Jazz", "Acoustic", "Funk", "R&B/Soul", "Devotional", "Classical", "Reggae",
        "Country", "Blues", "Latin", "Lo-Fi", "Hyperpop", "Dancehall", "Techno", "Trap", "House", "Tech House", "Deep House", "Disco", "Electro", "Jungle", "Progressive House", "Hardstyle", "Glitch Hop", "Trance",
        "Future Bass", "Future House", "Tropical House", "Downtempo", "Drum & Bass", "Dubstep", "Jersey Club", "Vaporwave", "Moombahton",
    ]
    static let audiusPrefix = "audius:"

    /// Provider-name key to registry key, where the registry words the same genre differently.
    static let aliases: [String: String] = ["hiphoprap": "hiphop", "raphiphop": "hiphop", "latinmusic": "latin", "drumbass": "drumandbass"]

    /// The registry key a provider's genre name stands for.
    static func key(of name: String) -> String {
        let k = ExploreCategoryCatalog.key(name)
        return aliases[k] ?? k
    }

    /// Provider genre tables: canonical key to the source's own id and to its name.
    static func table(deezer: [ExploreGenre], audius names: [String] = audius) -> (ids: [String: [String: String]], labels: [String: String]) {
        var ids: [String: [String: String]] = [:], labels: [String: String] = [:]
        for g in deezer { let k = key(of: g.name); ids[DeezerDiscoveryProvider.id, default: [:]][k] = g.id; labels[k] = labels[k] ?? g.name }
        for n in names { let k = key(of: n); ids[AudiusTrendingDiscoveryProvider.id, default: [:]][k] = audiusPrefix + n; labels[k] = labels[k] ?? n }
        return (ids, labels)
    }
}

/// The navigable genre hierarchy for Charts. Pure: built once from the registry and the keys that have a chart, then asked.
struct ExploreGenreGraph: Sendable {
    private var names: [String: String] = [:]
    private var parentKeys: [String: [String]] = [:]
    private var childKeys: [String: [String]] = [:]
    /// The keys some source cuts a chart to.
    let chartKeys: Set<String>
    private var bearing: [String: Bool] = [:]

    init(registry: ExploreGenreRegistry?, labels: [String: String], chartKeys: Set<String>) {
        self.chartKeys = chartKeys
        for (k, n) in labels { names[k] = n }
        if let registry {
            var keyOf: [String: String] = [:]
            for g in registry.genres { let k = ExploreCategoryCatalog.key(g.name); keyOf[g.id] = k; if names[k] == nil { names[k] = g.name == g.name.lowercased() ? g.name.localizedCapitalized : g.name } }   // a source's own capitalised name is kept; the registry's lower-case ones are capitalised; one key is one genre
            var p: [String: Set<String>] = [:], c: [String: Set<String>] = [:]
            for pair in registry.pairs where pair.count == 2 {
                guard let child = keyOf[pair[0]], let parent = keyOf[pair[1]], child != parent else { continue }
                p[child, default: []].insert(parent); c[parent, default: []].insert(child)
            }
            parentKeys = p.mapValues { $0.sorted() }; childKeys = c.mapValues { $0.sorted() }
        }
        // a genre is navigable when it has a chart or a descendant that has; a cycle in the relationships ends the walk where it closes
        var memo: [String: Bool] = [:]
        func walk(_ k: String, _ seen: inout Set<String>) -> Bool {
            if let m = memo[k] { return m }
            if chartKeys.contains(k) { memo[k] = true; return true }
            guard seen.insert(k).inserted else { return false }
            var found = false
            for child in childKeys[k] ?? [] where walk(child, &seen) { found = true; break }
            seen.remove(k)
            memo[k] = found
            return found
        }
        for k in Set(chartKeys).union(parentKeys.keys).union(childKeys.keys) { var seen = Set<String>(); bearing[k] = walk(k, &seen) }
    }

    func name(_ key: String) -> String { names[key] ?? key }
    func hasOwnChart(_ key: String) -> Bool { chartKeys.contains(key) }
    func isNavigable(_ key: String) -> Bool { bearing[key] ?? false }
    private func byName(_ keys: [String]) -> [String] { keys.sorted { name($0).localizedCaseInsensitiveCompare(name($1)) == .orderedAscending } }

    /// Every genre a person can open from Charts, by name.
    var all: [String] { byName(bearing.filter { $0.value }.map(\.key)) }
    /// The genres with no verified parent.
    var parents: [String] { byName(all.filter { (parentKeys[$0] ?? []).isEmpty }) }
    /// The navigable subgenres of a genre (those with a chart or a descendant with one).
    func children(of key: String) -> [String] { byName((childKeys[key] ?? []).filter { isNavigable($0) }) }
    /// Every verified parent of a genre, navigable or not.
    func parents(of key: String) -> [String] { byName(parentKeys[key] ?? []) }
    /// Genres that share a verified parent with this one: related, never the same chart.
    func related(to key: String) -> [String] {
        var out = Set<String>()
        for p in parentKeys[key] ?? [] { for c in childKeys[p] ?? [] where c != key && isNavigable(c) { out.insert(c) } }
        return byName(Array(out))
    }
    /// Genres with at least one subgenre that is navigable.
    var withSubgenres: [String] { byName(all.filter { !children(of: $0).isEmpty }) }
    /// Genres that are subgenres of something.
    var subgenres: [String] { byName(all.filter { !(parentKeys[$0] ?? []).isEmpty }) }
    /// How many navigable subgenres sit below a genre at any depth, each counted once; walking stops where a cycle would close.
    func descendantCount(of key: String) -> Int {
        var seen = Set<String>([key]), stack = children(of: key)
        while let k = stack.popLast() { if seen.insert(k).inserted { stack += children(of: k) } }
        return seen.count - 1
    }
    /// True when pushing `key` above a trail of keys would walk in a circle.
    static func closesACycle(_ key: String, trail: [String]) -> Bool { trail.contains(key) }
}

/// A chart genre's name where only the learned tables are at hand (a list's title): a source's own name for it, or the key's registry-less form.
enum ExploreGenreNames {
    static func name(_ id: String, learned: ExploreLearnedTables) -> String? {
        if let key = ExploreGenreID.key(of: id) {
            if let g = learned.deezerGenres.first(where: { ExploreProviderGenres.key(of: $0.name) == key }) { return g.name }
            return ExploreProviderGenres.audius.first { ExploreProviderGenres.key(of: $0) == key }
        }
        return learned.allGenres.first { $0.id == id }?.name
    }
}

// MARK: genre pages and directories (pure)



enum ExploreGenreCharts {
    /// The kinds of chart some source gives for the genre itself (a parent's chart is never counted for a child).
    static func types(forKey key: String, registry: ExploreCapabilityRegistry) -> [ExploreChartType] {
        let id = ExploreGenreID.id(key: key)
        return [ExploreChartType.songs, .albums, .artists, .playlists].filter { t in
            !ExploreResolver.plan(for: ExploreSelection(tab: .charts, type: t, genre: id), registry: registry).plans.isEmpty
        }
    }

    enum Level: String, CaseIterable, Sendable { case all, parents, subgenres }

    /// The genres a directory lists: by name, level and the kind of chart; a kind filter keeps the genres with a chart of that kind of their own.
    static func directory(graph: ExploreGenreGraph, query: String = "", level: Level = .all, type: ExploreChartType? = nil, registry: ExploreCapabilityRegistry) -> [String] {
        let q = ExploreCategoryCatalog.key(query)
        var keys: [String]
        switch level { case .all: keys = graph.all; case .parents: keys = graph.parents; case .subgenres: keys = graph.subgenres }
        if !q.isEmpty { keys = keys.filter { ExploreCategoryCatalog.key(graph.name($0)).contains(q) } }
        if let type { keys = keys.filter { types(forKey: $0, registry: registry).contains(type) } }
        return keys
    }

    /// The genres that have a chart of this kind of their own (for the overview's "Top songs by genre" and the like), by name.
    static func genres(with type: ExploreChartType, graph: ExploreGenreGraph, registry: ExploreCapabilityRegistry) -> [String] {
        graph.chartKeys.filter { key in !ExploreResolver.plan(for: ExploreSelection(tab: .charts, type: type, genre: ExploreGenreID.id(key: key)), registry: registry).plans.isEmpty }
            .sorted { graph.name($0).localizedCaseInsensitiveCompare(graph.name($1)) == .orderedAscending }
    }
}

// MARK: language pages and directories (pure)




enum ExploreLanguageCharts {
    /// Where a language's chart comes from: a source's own list for the language, or the songs of a chart that are verified to be in it (a filtered subset, with the chart's ranks).
    enum Basis: String, Sendable { case ownList, checked }

    static func plan(_ raw: String, type: ExploreChartType, registry: ExploreCapabilityRegistry) -> ExplorePlan {
        ExploreResolver.plan(for: ExploreSelection(tab: .charts, languages: [raw], type: type), registry: registry)
    }

    /// The kinds of chart the language has, from what the sources can answer for it (no request is made).
    static func types(_ raw: String, registry: ExploreCapabilityRegistry) -> [ExploreChartType] {
        [ExploreChartType.songs, .albums, .artists, .playlists].filter { !plan(raw, type: $0, registry: registry).plans.isEmpty }
    }

    static func basis(_ raw: String, type: ExploreChartType, registry: ExploreCapabilityRegistry) -> Basis? {
        guard let first = plan(raw, type: type, registry: registry).plans.first else { return nil }
        if case .collection = first.languageMode { return .ownList }
        return .checked
    }

    enum Order: String, CaseIterable, Sendable { case registry, alphabetical }
    enum Availability: String, CaseIterable, Sendable { case any, ownList, checked }

    /// The approved languages that match the directory's controls, by the registry's order or A to Z. Pure.
    static func directory(query: String = "", type: ExploreChartType? = nil, availability: Availability = .any, order: Order = .registry, registry: ExploreCapabilityRegistry) -> [MusicLanguage] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        var list = ExploreScope.languages
        if !q.isEmpty { list = list.filter { $0.displayName.lowercased().contains(q) || $0.englishName.lowercased().contains(q) || ($0.code ?? "") == q } }
        list = list.filter { l in
            let kinds = types(l.rawValue, registry: registry)
            if let type, !kinds.contains(type) { return false }
            switch availability {
            case .any: return true
            case .ownList: return kinds.contains { basis(l.rawValue, type: $0, registry: registry) == .ownList }
            case .checked: return !kinds.isEmpty && !kinds.contains { basis(l.rawValue, type: $0, registry: registry) == .ownList }
            }
        }
        if order == .alphabetical { list.sort { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending } }
        return list
    }
}
