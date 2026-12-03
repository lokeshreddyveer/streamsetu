import Foundation

// Narrowing a search that has already answered. Every filter works on what is on screen: nothing here asks a service again, and a filter never changes what the sources returned, only what is shown.
// An item whose own data does not say (no genre, no release year) does not pass a filter that asks for one: a filter is a promise about what is shown.

struct MusicSearchFilters: Codable, Equatable, Sendable {
    var language: String?        // MusicLanguage.rawValue
    var genre: String?
    var releaseType: String?     // "album", "single", "ep", "compilation", "live", "soundtrack"
    var yearFrom: Int?
    var yearTo: Int?
    var favorites = false
    var downloaded = false
    var inLibrary = false
    var explicit = false

    var isActive: Bool { !chips.isEmpty }

    /// One removable chip per active filter, in a fixed order.
    enum Chip: Hashable, Identifiable, Sendable {
        case language(String), genre(String), releaseType(String), years(Int, Int), favorites, downloaded, inLibrary, explicit
        var id: String {
            switch self {
            case .language(let v): "language:\(v)"; case .genre(let v): "genre:\(v)"; case .releaseType(let v): "type:\(v)"
            case .years(let a, let b): "years:\(a)-\(b)"; case .favorites: "favorites"; case .downloaded: "downloaded"; case .inLibrary: "inLibrary"; case .explicit: "explicit"
            }
        }
    }

    var chips: [Chip] {
        var out: [Chip] = []
        if let l = language { out.append(.language(l)) }
        if let g = genre { out.append(.genre(g)) }
        if let r = releaseType { out.append(.releaseType(r)) }
        if let a = yearFrom ?? yearTo { out.append(.years(a, yearTo ?? a)) }
        if favorites { out.append(.favorites) }
        if downloaded { out.append(.downloaded) }
        if inLibrary { out.append(.inLibrary) }
        if explicit { out.append(.explicit) }
        return out
    }

    mutating func remove(_ chip: Chip) {
        switch chip {
        case .language: language = nil
        case .genre: genre = nil
        case .releaseType: releaseType = nil
        case .years: yearFrom = nil; yearTo = nil
        case .favorites: favorites = false
        case .downloaded: downloaded = false
        case .inLibrary: inLibrary = false
        case .explicit: explicit = false
        }
    }
    mutating func clear() { self = MusicSearchFilters() }

    var years: ClosedRange<Int>? {
        guard let a = yearFrom ?? yearTo else { return nil }
        let b = yearTo ?? a
        return min(a, b)...max(a, b)
    }

    static let releaseTypes = ["album", "single", "ep", "compilation", "live", "soundtrack"]

    /// What a source's own album-type text means here ("Album", "Single", "EP", "Compilation", "Live", "Soundtrack"); "album" when the source says nothing at all, since that is what an album with no stated type is.
    static func releaseKind(_ type: String?, title: String = "") -> String {
        let t = (type ?? "").lowercased(), n = title.lowercased()
        if t.contains("single") { return "single" }
        if t == "ep" || t.contains(" ep") || t.hasSuffix(" ep") || n.hasSuffix(" - ep") { return "ep" }
        if t.contains("compil") { return "compilation" }
        if t.contains("live") { return "live" }
        if t.contains("soundtrack") || t == "ost" { return "soundtrack" }
        return "album"
    }

    // MARK: applying

    /// What the filters need to know about the library and the device; closures so a test can say anything and the page passes its real lookups.
    struct Context {
        var isFavorite: (MusicTrack) -> Bool = { _ in false }
        var isDownloaded: (MusicTrack) -> Bool = { _ in false }
        var isInLibrary: (MusicTrack) -> Bool = { _ in false }
        var albumInLibrary: (MusicAlbum) -> Bool = { _ in false }
        var artistInLibrary: (MusicArtist) -> Bool = { _ in false }
        var genres: (MusicTrack) -> [String] = { _ in [] }
        var language: (MusicTrack) -> String? = { MusicLanguageDetector.language(of: $0)?.rawValue }
    }

    func accepts(_ t: MusicTrack, _ c: Context) -> Bool {
        if let l = language, c.language(t) != l { return false }
        if let g = genre, !c.genres(t).contains(where: { MusicSearchRanker.normalise($0) == MusicSearchRanker.normalise(g) }) { return false }
        if let r = releaseType, Self.releaseKind(t.album?.albumType, title: t.album?.title ?? "") != r { return false }
        if let y = years { guard let yr = MusicSearchYear.of(t.album?.releaseDate), y.contains(yr) else { return false } }
        if favorites, !c.isFavorite(t) { return false }
        if downloaded, !c.isDownloaded(t) { return false }
        if inLibrary, !(c.isInLibrary(t) || c.isFavorite(t) || c.isDownloaded(t)) { return false }
        if explicit, !t.explicit { return false }
        return true
    }

    func accepts(_ a: MusicAlbum, _ c: Context) -> Bool {
        if let r = releaseType, Self.releaseKind(a.albumType, title: a.title) != r { return false }
        if let y = years { guard let yr = MusicSearchYear.of(a.releaseDate), y.contains(yr) else { return false } }
        if (favorites || inLibrary), !c.albumInLibrary(a) { return false }
        if downloaded { return false }   // an album is not itself downloaded; its songs are, and the Songs tab filters those
        return true
    }

    func accepts(_ a: MusicArtist, _ c: Context) -> Bool {
        if let g = genre, !a.genres.contains(where: { MusicSearchRanker.normalise($0) == MusicSearchRanker.normalise(g) }) { return false }
        if (favorites || inLibrary), !c.artistInLibrary(a) { return false }
        return true
    }

    func apply(_ tracks: [MusicTrack], _ c: Context) -> [MusicTrack] { isActive ? tracks.filter { accepts($0, c) } : tracks }
    func apply(_ albums: [MusicAlbum], _ c: Context) -> [MusicAlbum] { isActive ? albums.filter { accepts($0, c) } : albums }
    func apply(_ artists: [MusicArtist], _ c: Context) -> [MusicArtist] { isActive ? artists.filter { accepts($0, c) } : artists }

    /// The choices a filter menu can offer for what is on screen: only values that exist in the results, so a filter never leads to an empty page by itself.
    struct Options: Equatable, Sendable {
        var languages: [String] = []
        var genres: [String] = []
        var releaseTypes: [String] = []
        var years: ClosedRange<Int>?
        var hasExplicit = false
    }

    static func options(tracks: [MusicTrack], albums: [MusicAlbum], artists: [MusicArtist], _ c: Context) -> Options {
        var o = Options()
        var langs: [String: Int] = [:], genres: [String: Int] = [:], types = Set<String>()
        var lo = Int.max, hi = Int.min
        for t in tracks {
            if let l = c.language(t) { langs[l, default: 0] += 1 }
            for g in c.genres(t) { genres[g, default: 0] += 1 }
            if let y = MusicSearchYear.of(t.album?.releaseDate) { lo = min(lo, y); hi = max(hi, y) }
            if t.explicit { o.hasExplicit = true }
        }
        for a in albums {
            types.insert(releaseKind(a.albumType, title: a.title))
            if let y = MusicSearchYear.of(a.releaseDate) { lo = min(lo, y); hi = max(hi, y) }
        }
        for a in artists { for g in a.genres { genres[g, default: 0] += 1 } }
        o.languages = langs.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
        o.genres = genres.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
        o.releaseTypes = releaseTypes.filter(types.contains)
        if lo <= hi { o.years = lo...hi }
        return o
    }
}

// MARK: recently viewed

/// Results the person opened from Search, newest first, kept on this Mac only. Nothing is stored while private listening is on or the mode is gated, and nothing is ever sent anywhere.
struct MusicRecentlyViewed: Codable, Equatable, Sendable {
    struct Item: Codable, Equatable, Sendable, Identifiable {
        enum Kind: String, Codable, Sendable { case song, artist, album, playlist, film, podcast }
        var kind: Kind
        var id: String          // uid of the entity (provider:id)
        var title: String
        var subtitle: String
        var thumbnail: String?
        var at: Date
    }

    static let limit = 12
    static let key = "music.search.recentlyViewed"
    private(set) var items: [Item] = []

    init(items: [Item] = []) { self.items = Array(items.prefix(Self.limit)) }
    init(defaults: UserDefaults) {
        let decoded = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Item].self, from: $0) } ?? []
        self.init(items: decoded)
    }

    /// Adds one (moving it to the front when it is already there). Does nothing when `recording` is false, so private listening and gated modes leave no trace.
    mutating func add(_ item: Item, recording: Bool) {
        guard recording else { return }
        items.removeAll { $0.kind == item.kind && $0.id == item.id }
        items.insert(item, at: 0)
        if items.count > Self.limit { items.removeLast(items.count - Self.limit) }
    }
    mutating func remove(_ item: Item) { items.removeAll { $0.kind == item.kind && $0.id == item.id } }
    mutating func clear() { items = [] }
    func save(to defaults: UserDefaults) {
        if items.isEmpty { defaults.removeObject(forKey: Self.key) }
        else if let d = try? JSONEncoder().encode(items) { defaults.set(d, forKey: Self.key) }
    }
}
