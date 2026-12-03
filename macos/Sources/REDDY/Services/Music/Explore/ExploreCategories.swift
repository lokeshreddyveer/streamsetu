import Foundation

// Shared category discovery (Section 1.5). A category is a genre, a mood, an activity or a decade. There is one definition of each and one page for each: Discover, Browse, Charts and Worldwide open the same
// page. Nothing here lists a category: a category exists because some collection (or playlist) a source gave is tagged with it, so no category is ever an empty page, and any genre, mood, activity or decade a
// source gives appears with no limit. Pure: the collections are passed in.

enum ExploreCategoryKind: String, CaseIterable, Sendable, Hashable {
    case genre, mood, activity, decade, year
    var title: String {
        switch self { case .genre: Localized.string("Genres"); case .mood: Localized.string("Moods"); case .activity: Localized.string("Activities"); case .decade: Localized.string("Music through the years"); case .year: Localized.string("Years") }
    }
}

struct ExploreCategoryTag: Hashable, Sendable {
    var kind: ExploreCategoryKind
    var key: String
    var name: String

    init(kind: ExploreCategoryKind, name: String) {
        self.kind = kind; self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.key = ExploreCategoryCatalog.key(name)
    }
    /// A decade by its first year ("1980" is the 1980s).
    init(decade: Int) { kind = .decade; key = String(decade); name = String(decade) + "s" }
}

struct ExploreCategory: Hashable, Sendable, Identifiable {
    var kind: ExploreCategoryKind
    var key: String
    var name: String
    var collections: Int
    var artworkURL: String?
    var id: String { kind.rawValue + "|" + key }
}

enum ExploreCategoryCatalog {
    /// "R&B/Soul" and "r&b soul" are one key; case, accents and punctuation do not make a second genre.
    static func key(_ name: String) -> String {
        name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
    }

    /// The categories of a kind some collection is tagged with, most collections first, then by name. A category's cover is the first cover among its collections.
    static func categories(_ kind: ExploreCategoryKind, in all: [ExploreCollection], registry: ExploreGenreRegistry? = nil, earliestDecade: Int? = nil) -> [ExploreCategory] {
        var order: [String] = [], found: [String: ExploreCategory] = [:]
        for c in all {
            for t in c.tags where t.kind == kind {
                if var e = found[t.key] { e.collections += 1; if e.artworkURL == nil { e.artworkURL = c.artworkURL }; found[t.key] = e }
                else { found[t.key] = ExploreCategory(kind: kind, key: t.key, name: t.name, collections: 1, artworkURL: c.artworkURL); order.append(t.key) }
            }
        }
        // Every genre the registry names is a category too (a page of catalogue), and every decade of the catalogue's own range (found by asking it, never a fixed year): nothing is limited to what a source happened to tag.
        if kind == .genre, let registry { for g in registry.genres { let k = key(g.name); if found[k] == nil { found[k] = ExploreCategory(kind: .genre, key: k, name: g.name, collections: 0, artworkURL: nil); order.append(k) } } }
        if kind == .decade, let earliestDecade { for d in stride(from: earliestDecade, through: currentYear / 10 * 10, by: 10) where found[String(d)] == nil { found[String(d)] = ExploreCategory(kind: .decade, key: String(d), name: String(d) + "s", collections: 0, artworkURL: nil); order.append(String(d)) } }
        let list = order.compactMap { found[$0] }
        if kind == .decade { return list.sorted { (Int($0.key) ?? 0) > (Int($1.key) ?? 0) } }
        return list.enumerated().sorted { a, b in a.element.collections != b.element.collections ? a.element.collections > b.element.collections : a.element.name.localizedStandardCompare(b.element.name) == .orderedAscending }.map(\.element)
    }

    static func category(_ kind: ExploreCategoryKind, key: String, in all: [ExploreCollection], registry: ExploreGenreRegistry? = nil, earliestDecade: Int? = nil) -> ExploreCategory? {
        if let c = categories(kind, in: all, registry: registry, earliestDecade: earliestDecade).first(where: { $0.key == key }) { return c }
        // A decade or a year is a date range, not something a source has to tag: any of them has a page (its content is searched by date).
        if let y = Int(key), y >= 1000, y <= currentYear {
            if kind == .decade, y % 10 == 0 { return ExploreCategory(kind: .decade, key: key, name: key + "s", collections: 0, artworkURL: nil) }
            if kind == .year { return ExploreCategory(kind: .year, key: key, name: key, collections: 0, artworkURL: nil) }
        }
        return nil
    }
    static var currentYear: Int { Calendar(identifier: .gregorian).component(.year, from: Date()) }

    static func collections(of kind: ExploreCategoryKind, key: String, in all: [ExploreCollection]) -> [ExploreCollection] {
        all.filter { $0.tags.contains { $0.kind == kind && $0.key == key } }
    }

    /// What the category's collections already hold (their content was read with the directory): playlists, albums, songs and artists, each once, in the collections' order. Collections whose content is read when
    /// they are opened are not listed here; they appear as collections.
    struct Content: Sendable { var playlists: [MusicPlaylist] = []; var albums: [MusicAlbum] = []; var songs: [MusicTrack] = []; var artists: [MusicArtist] = [] }
    static func content(of collections: [ExploreCollection]) -> Content {
        var out = Content(), seen = Set<String>()
        for c in collections {
            for item in c.inlineItems ?? [] {
                switch item {
                case .playlist(let p): if seen.insert("p:" + p.uid).inserted { out.playlists.append(p) }
                case .album(let a): if seen.insert("a:" + a.uid).inserted { out.albums.append(a) }
                case .track(let t): if seen.insert("t:" + t.uid).inserted { out.songs.append(t) }
                case .artist(let a): if seen.insert("r:" + (a.providerID + a.id + a.name)).inserted { out.artists.append(a) }
                }
            }
        }
        return out
    }

    /// Categories that share collections with this one (a mood a genre's collections are also tagged with), other kinds first, never itself.
    static func related(to c: ExploreCategory, in all: [ExploreCollection], limit: Int = 12) -> [ExploreCategory] {
        var counts: [String: Int] = [:], names: [String: ExploreCategoryTag] = [:]
        for col in collections(of: c.kind, key: c.key, in: all) {
            for t in col.tags where !(t.kind == c.kind && t.key == c.key) { counts[t.kind.rawValue + "|" + t.key, default: 0] += 1; names[t.kind.rawValue + "|" + t.key] = t }
        }
        let cats = ExploreCategoryKind.allCases.flatMap { categories($0, in: all) }
        return cats.filter { counts[$0.id] != nil }.sorted { (counts[$0.id] ?? 0) > (counts[$1.id] ?? 0) }.prefix(limit).map { $0 }
    }
}
