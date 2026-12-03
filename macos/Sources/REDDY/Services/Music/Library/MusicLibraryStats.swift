import Foundation

// What Your Library knows about each artist and album, worked out from data the app already keeps: the saved songs (favorites, downloads, imported files), the saved albums and the play
// history. Likes, saved albums, follows, plays, downloads and pins stay separate facts: nothing here turns one into another. An artist or album is only counted from an id the song carries
// (provider plus id), never from a name alone.

/// The person's pins, one list in their own order. A key is "kind|key" (see `MusicAdditionKind`).
enum MusicLibraryPins {
    static func key(_ kind: MusicAdditionKind, _ key: String) -> String { kind.rawValue + "|" + key }
    static func split(_ pin: String) -> (kind: MusicAdditionKind, key: String)? {
        guard let bar = pin.firstIndex(of: "|"), let k = MusicAdditionKind(rawValue: String(pin[..<bar])) else { return nil }
        return (k, String(pin[pin.index(after: bar)...]))
    }
    /// Which pin an album, artist or playlist card stands for (a song is not pinned).
    static func target(_ e: MusicEntity) -> (kind: MusicAdditionKind, key: String)? {
        switch e {
        case .album(let a): (.album, a.uid)
        case .artist(let a): (.artist, a.uid)
        case .playlist(let p): (.playlist, p.uid)
        case .track: nil
        }
    }
    /// The pinned items of one kind, in the order they were pinned (and reordered). An item that no longer exists is skipped, never invented.
    static func pinned<T>(_ items: [T], kind: MusicAdditionKind, pins: [String], key: (T) -> String) -> [T] {
        let by = Dictionary(items.map { (key($0), $0) }, uniquingKeysWith: { a, _ in a })
        return pins.compactMap { p in split(p).flatMap { $0.kind == kind ? by[$0.key] : nil } }
    }
}

struct MusicLibraryStat: Sendable, Equatable {
    /// Songs in the library (favorites, downloads, imported files) credited to this artist, or on this album.
    var songs = 0
    var favorites = 0
    var downloaded = 0
    var imported = 0
    /// Saved albums by this artist (artists only).
    var albums = 0
    var plays = 0
    /// Seconds since 1970 of the last play, 0 when never played.
    var lastPlayed: Double = 0
}

enum MusicLibraryStats {
    /// A song's place in the library: where it is saved. The sets hold song uids.
    struct Membership: Sendable {
        var favorites: Set<String> = []
        var downloaded: Set<String> = []
        var imported: Set<String> = []
    }

    /// The identity of an artist credit: the graph's canonical entity when it has verified that this provider id and another are the same artist, else the provider id itself. A credit with no id has none.
    static func artistKey(_ ref: MusicArtistRef, provider: String) -> String? { ref.id.isEmpty ? nil : MusicLibraryIdentity.shared.canonical(provider + ":" + ref.id) }
    static func albumKey(_ t: MusicTrack) -> String? { t.album.flatMap { $0.id.isEmpty ? nil : MusicLibraryIdentity.shared.canonical(t.providerID + ":" + $0.id) } }

    /// The library's songs, each once (by uid): favorites, downloads and imported files together.
    static func librarySongs(liked: [MusicTrack], downloaded: [MusicTrack], local: [MusicTrack]) -> [MusicTrack] {
        var seen = Set<String>(), out: [MusicTrack] = []
        for t in liked + downloaded + local where t.isPodcast != true && seen.insert(t.uid).inserted { out.append(t) }
        return out
    }

    static func artists(songs: [MusicTrack], member: Membership, plays: [PlayRecord], savedAlbums: [MusicAlbum]) -> [String: MusicLibraryStat] {
        var out: [String: MusicLibraryStat] = [:]
        for t in songs {
            for ref in t.artists {
                guard let k = artistKey(ref, provider: t.providerID) else { continue }
                var s = out[k, default: MusicLibraryStat()]
                s.songs += 1
                if member.favorites.contains(t.uid) { s.favorites += 1 }
                if member.downloaded.contains(t.uid) { s.downloaded += 1 }
                if member.imported.contains(t.uid) { s.imported += 1 }
                out[k] = s
            }
        }
        for a in savedAlbums {
            for ref in a.artists { if let k = artistKey(ref, provider: a.providerID) { out[k, default: MusicLibraryStat()].albums += 1 } }
        }
        for r in plays where r.track.isPodcast != true {
            let at = r.at.timeIntervalSince1970
            for ref in r.track.artists {
                guard let k = artistKey(ref, provider: r.track.providerID) else { continue }
                out[k, default: MusicLibraryStat()].plays += 1
                if at > out[k]!.lastPlayed { out[k]!.lastPlayed = at }
            }
        }
        return out
    }

    static func albums(songs: [MusicTrack], member: Membership, plays: [PlayRecord]) -> [String: MusicLibraryStat] {
        var out: [String: MusicLibraryStat] = [:]
        for t in songs {
            guard let k = albumKey(t) else { continue }
            var s = out[k, default: MusicLibraryStat()]
            s.songs += 1
            if member.favorites.contains(t.uid) { s.favorites += 1 }
            if member.downloaded.contains(t.uid) { s.downloaded += 1 }
            if member.imported.contains(t.uid) { s.imported += 1 }
            out[k] = s
        }
        for r in plays where r.track.isPodcast != true {
            guard let k = albumKey(r.track) else { continue }
            out[k, default: MusicLibraryStat()].plays += 1
            let at = r.at.timeIntervalSince1970
            if at > out[k]!.lastPlayed { out[k]!.lastPlayed = at }
        }
        return out
    }

    /// Whether the person holds part of an album: some of its songs are saved but not all (only when the album says how many songs it has).
    static func isPartial(saved: Int, total: Int?) -> Bool { saved > 0 && (total ?? 0) > saved }
}

/// The Artists filter. None of these ever lists an artist that only Search or Explore showed.
enum MusicArtistScope: String, CaseIterable, Identifiable, Sendable, Codable {
    case all, following, fromLibrary, favorites
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: Localized.string("All")
        case .following: Localized.string("Following")
        case .fromLibrary: Localized.string("From Your Library")
        case .favorites: Localized.string("Favorites")
        }
    }
    /// `followed`: the artist is followed (saved). `stat`: what the library holds by them. Favorites are artists with at least one favorite song.
    func includes(followed: Bool, stat: MusicLibraryStat?) -> Bool {
        switch self {
        case .all: true
        case .following: followed
        case .fromLibrary: (stat?.songs ?? 0) > 0 || (stat?.albums ?? 0) > 0
        case .favorites: (stat?.favorites ?? 0) > 0
        }
    }
}

/// The Albums filter. "Saved" albums are the ones saved by hand; the others come from saved or imported songs.
enum MusicAlbumScope: String, CaseIterable, Identifiable, Sendable, Codable {
    case all, favorites, downloaded, imported, partial
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: Localized.string("All")
        case .favorites: Localized.string("Favorites")
        case .downloaded: Localized.string("Downloaded")
        case .imported: Localized.string("Imported")
        case .partial: Localized.string("Partly saved")
        }
    }
    func includes(stat: MusicLibraryStat?, total: Int?) -> Bool {
        let s = stat ?? MusicLibraryStat()
        switch self {
        case .all: return true
        case .favorites: return s.favorites > 0
        case .downloaded: return s.downloaded > 0
        case .imported: return s.imported > 0
        case .partial: return MusicLibraryStats.isPartial(saved: s.songs, total: total)
        }
    }
}

/// The Songs views.
enum MusicSongScope: String, CaseIterable, Identifiable, Sendable, Codable {
    case all, favorites, downloaded, imported
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: Localized.string("All")
        case .favorites: Localized.string("Favorites")
        case .downloaded: Localized.string("Downloaded")
        case .imported: Localized.string("Imported")
        }
    }
    func includes(_ t: MusicTrack, member: MusicLibraryStats.Membership) -> Bool {
        switch self {
        case .all: true
        case .favorites: member.favorites.contains(t.uid)
        case .downloaded: member.downloaded.contains(t.uid)
        case .imported: member.imported.contains(t.uid)
        }
    }
}

/// Alphabetical grouping for a list sorted by name: the first letter of the folded name, "#" for anything that is not a letter.
enum MusicAlphabet {
    static func letter(_ name: String) -> String {
        let f = name.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        guard let c = f.first else { return "#" }
        return c.isLetter ? String(c).uppercased() : "#"
    }
    /// Where each letter first appears in a list already sorted by name: (letter, first index).
    static func starts(_ names: [String]) -> [(letter: String, index: Int)] {
        var out: [(String, Int)] = []
        for (i, n) in names.enumerated() { let l = letter(n); if out.last?.0 != l { out.append((l, i)) } }
        return out
    }
}

/// The scope choices each tab offers, by stored name (nil is "All", which is never stored).
enum MusicLibraryScopes {
    static func options(_ tab: MusicLibraryTab) -> [(raw: String?, title: String)] {
        switch tab {
        case .artists: MusicArtistScope.allCases.map { ($0 == .all ? nil : $0.rawValue, $0.title) }
        case .albums: MusicAlbumScope.allCases.map { ($0 == .all ? nil : $0.rawValue, $0.title) }
        case .songs: MusicSongScope.allCases.map { ($0 == .all ? nil : $0.rawValue, $0.title) }
        default: []
        }
    }
    static func title(_ tab: MusicLibraryTab, raw: String?) -> String? { options(tab).first { $0.raw == raw }?.title }
}

/// The sections of the Your Library overview. A section exists only while it has something to show (pinned items that no longer exist do not count), in this order.
enum MusicLibraryOverviewSection: String, CaseIterable, Identifiable, Sendable {
    case pinned, recentlySaved, favoriteSongs, favoriteArtists, savedAlbums, playlists, downloaded, imported
    var id: String { rawValue }
    var title: String {
        switch self {
        case .pinned: Localized.string("Pinned")
        case .recentlySaved: Localized.string("Recently Saved")
        case .favoriteSongs: Localized.string("Favorite Songs")
        case .favoriteArtists: Localized.string("Favorite Artists")
        case .savedAlbums: Localized.string("Saved Albums")
        case .playlists: Localized.string("Your Playlists")
        case .downloaded: Localized.string("Downloaded Music")
        case .imported: Localized.string("Imported Music")
        }
    }
    /// The tab "Show all" opens; Pinned has none.
    var tab: MusicLibraryTab? {
        switch self {
        case .pinned: nil
        case .recentlySaved, .favoriteSongs, .downloaded, .imported: .songs
        case .favoriteArtists: .artists
        case .savedAlbums: .albums
        case .playlists: .playlists
        }
    }
    /// The scope "Show all" applies on that tab (nil: All).
    var scope: String? {
        switch self {
        case .favoriteSongs: MusicSongScope.favorites.rawValue
        case .downloaded: MusicSongScope.downloaded.rawValue
        case .imported: MusicSongScope.imported.rawValue
        case .favoriteArtists: MusicArtistScope.favorites.rawValue
        default: nil
        }
    }
    struct Counts: Sendable, Equatable {
        var pinned = 0, saved = 0, favoriteSongs = 0, favoriteArtists = 0, savedAlbums = 0, playlists = 0, downloaded = 0, imported = 0
    }
    static func visible(_ c: Counts) -> [MusicLibraryOverviewSection] {
        allCases.filter { s in
            switch s {
            case .pinned: c.pinned > 0
            case .recentlySaved: c.saved > 0
            case .favoriteSongs: c.favoriteSongs > 0
            case .favoriteArtists: c.favoriteArtists > 0
            case .savedAlbums: c.savedAlbums > 0
            case .playlists: c.playlists > 0
            case .downloaded: c.downloaded > 0
            case .imported: c.imported > 0
            }
        }
    }
    static let previewLimit = 12
}

/// The content-type selector of Your Library: All (the overview) and the four kinds.
extension MusicLibraryTab {
    /// The five content types of the selector, in order; the other tabs (Podcasts, History, Local files) stay reachable beside them.
    static let contentTypes: [MusicLibraryTab] = [.overview, .artists, .albums, .songs, .playlists]
}

/// What the library holds by one artist, for the compact "In Your Library" section of their page: the songs and albums, and whether they are followed or favorites. Matched on the artist's
/// provider id, never on a name.
struct MusicArtistLibrary: Equatable, Sendable {
    var songs: [MusicTrack] = []
    var albums: [MusicAlbum] = []
    var followed = false
    var favorites = 0
    var isEmpty: Bool { songs.isEmpty && albums.isEmpty && !followed }

    static func make(artist: MusicArtist, songs: [MusicTrack], savedAlbums: [MusicAlbum], followed: Bool, favoriteUIDs: Set<String>) -> MusicArtistLibrary {
        let key = MusicLibraryIdentity.shared.canonical(artist.uid)
        let mine = songs.filter { t in t.artists.contains { MusicLibraryStats.artistKey($0, provider: t.providerID) == key } }
        let albums = savedAlbums.filter { a in a.artists.contains { MusicLibraryStats.artistKey($0, provider: a.providerID) == key } }
        return MusicArtistLibrary(songs: mine, albums: albums, followed: followed, favorites: mine.filter { favoriteUIDs.contains($0.uid) }.count)
    }
}


/// Provider ids mapped to the graph's canonical entities, so the same artist or album saved through two providers counts once. It only reads the mappings the app already keeps
/// (`MusicEntityIndex`, never minting): an id the graph does not know stays itself, and nothing is matched by name, so two artists who share a name stay two.
final class MusicLibraryIdentity: @unchecked Sendable {
    static let shared = MusicLibraryIdentity()
    private let lock = NSLock()
    private var map: [String: String] = [:]
    private var tried: Set<String> = []

    func canonical(_ providerUID: String) -> String { lock.withLock { map[providerUID] ?? providerUID } }
    /// For tests and for callers that already hold the mapping.
    func set(_ pairs: [String: String]) { lock.withLock { for (k, v) in pairs { map[k] = v; tried.insert(k) } } }
    func reset() { lock.withLock { map = [:]; tried = [] } }

    /// Looks up the provider ids not asked about yet. True when a mapping was found, so the caller recomputes.
    func warm(_ uids: [String], kinds: [MusicEntityKind]) async -> Bool {
        let fresh = lock.withLock { Array(Set(uids).subtracting(tried)) }
        guard !fresh.isEmpty else { return false }
        var found: [String: String] = [:]
        for uid in fresh {
            if Task.isCancelled { return false }
            for k in kinds { if let id = try? await MusicGraphRuntime.shared.index.lookup(providerUID: uid, kind: k) { found[uid] = id.description; break } }
        }
        return lock.withLock {
            tried.formUnion(fresh)
            let changed = found.contains { map[$0.key] != $0.value }
            for (k, v) in found { map[k] = v }
            return changed
        }
    }

    static func artistUIDs(of tracks: [MusicTrack]) -> [String] { tracks.flatMap { t in t.artists.filter { !$0.id.isEmpty }.map { t.providerID + ":" + $0.id } } }
    static func albumUIDs(of tracks: [MusicTrack]) -> [String] { tracks.compactMap { t in t.album.flatMap { $0.id.isEmpty ? nil : t.providerID + ":" + $0.id } } }
}
