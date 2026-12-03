#if DEBUG
import Foundation

/// Deterministic library data for tests and for the Debug app on an isolated profile: songs, artists (two share one name with different ids), albums with a known track count (so some
/// are only partly saved), a listening history spread over the last year, followed artists, saved albums and playlists. Built from a size and nothing else, so two runs give the same library.
enum MusicLibraryFixture {
    struct Backup: Encodable {
        var liked: [MusicTrack] = []
        var history: [PlayRecord] = []
        var followedArtists: [MusicArtist] = []
        var savedAlbums: [MusicAlbum] = []
        var playlists: [LocalPlaylist] = []
    }

    static func artist(_ k: Int) -> MusicArtistRef { MusicArtistRef(id: "a\(k)", name: k == 1 ? "Echo" : (k == 2 ? "Echo" : "Artist \(k)")) }
    static func album(_ k: Int, _ j: Int) -> MusicAlbumRef { MusicAlbumRef(id: "al\(k)_\(j)", title: "Album \(k)-\(j)", artists: [artist(k)], releaseDate: "\(1990 + (k + j) % 35)-01-01", totalTracks: 10) }

    static func song(_ i: Int, artists: Int) -> MusicTrack {
        let k = i % artists + 1, j = (i / artists) % 2
        var t = MusicTrack(id: "s\(i)", providerID: "fixture", title: "Song \(i)", durationMs: Int64(150_000 + (i % 90) * 1000), artists: [artist(k)], album: album(k, j))
        t.trackNumber = i % 10 + 1
        return t
    }

    static func backup(songs n: Int, plays: Int? = nil, now: Date = Date()) -> Backup {
        let artists = max(8, n / 10)
        var b = Backup()
        b.liked = (0..<n).map { song($0, artists: artists) }
        let total = plays ?? n * 3
        b.history = (0..<total).map { p in
            let i = (p * 7) % n
            let day = (p * 13) % 400, minute = (p * 17) % 1440
            return PlayRecord(track: song(i, artists: artists), at: now.addingTimeInterval(-Double(day) * 86_400 - Double(minute) * 60), playedMs: 120_000)
        }
        b.followedArtists = (1...min(25, artists)).map { MusicArtist(id: "a\($0)", providerID: "fixture", name: artist($0).name) }
        b.savedAlbums = (1...min(30, artists)).map { k in
            let a = album(k, 0)
            return MusicAlbum(id: a.id, providerID: "fixture", title: a.title, artists: a.artists, releaseDate: a.releaseDate, totalTracks: 10)
        }
        b.playlists = (0..<12).map { p in LocalPlaylist(id: UUID(), name: "Playlist \(p)", tracks: (0..<20).map { song((p * 20 + $0) % n, artists: artists) }, created: now) }
        return b
    }

    static func data(songs n: Int, plays: Int? = nil, now: Date = Date()) -> Data {
        (try? MusicJSONCoding.makeEncoder().encode(backup(songs: n, plays: plays, now: now))) ?? Data()
    }
}

extension ExploreTestDriver {
    /// `libseed <songs>` fills the isolated library from the fixture; `library <tab> [scope]` opens a Your Library tab; `libpin <kind> <key>` pins or unpins.
    static func executeLibrary(_ line: String, hub: MusicHub) -> Bool {
        let w = line.split(separator: " ").map(String.init)
        switch w.first {
        case "tstate":
            var d: [String: Any] = MusicSongsNativeTable.Coordinator.active?.debugState() ?? ["table": "none"]
            d["queue"] = hub.player.queue.count; d["queueUIDs"] = hub.player.queue.prefix(6).map(\.uid)
            d["liked"] = hub.library.liked.count; d["playing"] = hub.player.current?.uid ?? ""; d["playlistPending"] = MusicChromeState.shared.addToPlaylist?.count ?? 0
            d["section"] = hub.nav.section.rawValue
            if let j = try? JSONSerialization.data(withJSONObject: d) { try? j.write(to: URL(fileURLWithPath: "/tmp/streamsetu-table-state.json"), options: .atomic) }
            return true
        case "tmenu": _ = MusicSongsNativeTable.Coordinator.active?.debugMenu(w.dropFirst().joined(separator: " ")); return true
        case "thdr": _ = MusicSongsNativeTable.Coordinator.active?.debugHeader(w.dropFirst().joined(separator: " ")); return true
        case "tresize": if w.count > 2, let x = Double(w[2]) { MusicSongsNativeTable.Coordinator.active?.debugResize(w[1], CGFloat(x)) }; return true
        case "tmove": if w.count > 2, let i = Int(w[2]) { MusicSongsNativeTable.Coordinator.active?.debugMove(w[1], to: i) }; return true
        case "tscroll": MusicSongsNativeTable.Coordinator.active?.debugScroll(toRow: Int(w.dropFirst().first ?? "") ?? 0); return true
        case "probe": if w.dropFirst().first == "off" { MusicPerfProbe.shared.stop() } else { MusicPerfProbe.shared.start() }; return true
        case "tclear": MusicChromeState.shared.addToPlaylist = nil; return true
        case "libseed": _ = try? hub.library.importJSON(MusicLibraryFixture.data(songs: Int(w.dropFirst().first ?? "") ?? 500)); return true
        case "section": if w.count > 1, let sec = MusicSection(rawValue: w[1]) { hub.nav.select(sec) }; return true
        case "search":
            // search <words…>: opens Search and runs the words; searchkind/searchscope/searchfilter/searchpodcast set the chip, the scope, the filters and the podcast tab
            let m = hub.searchModel; hub.nav.select(.search); m.query = w.dropFirst().joined(separator: " "); m.submit(); return true
        case "searchkind": if w.count > 1, let k = MusicSearchKind(rawValue: w[1]) { hub.nav.select(.search); hub.searchModel.kind = k }; return true
        case "searchscope": if w.count > 1, let k = MusicSearchScope(rawValue: w[1]) { hub.nav.select(.search); hub.searchModel.scope = k }; return true
        case "searchfilter":
            // searchfilter clear | language <raw> | genre <name> | type <kind> | years <from> <to> | favorites | downloaded | library | explicit
            var f = hub.searchModel.filters
            switch w.dropFirst().first ?? "" {
            case "clear": f.clear()
            case "language": f.language = w.count > 2 ? w[2] : nil
            case "genre": f.genre = w.dropFirst(2).joined(separator: " ")
            case "type": f.releaseType = w.count > 2 ? w[2] : nil
            case "years": f.yearFrom = w.count > 2 ? Int(w[2]) : nil; f.yearTo = w.count > 3 ? Int(w[3]) : f.yearFrom
            case "favorites": f.favorites.toggle()
            case "downloaded": f.downloaded.toggle()
            case "library": f.inLibrary.toggle()
            case "explicit": f.explicit.toggle()
            default: break
            }
            hub.searchModel.filters = f; return true
        case "searchpodcast": if w.count > 1, let k = MusicPodcastKind(rawValue: w[1]) { hub.searchModel.podcastKind = k }; return true
        case "libpin": if w.count > 2, let k = MusicAdditionKind(rawValue: w[1]) { hub.library.togglePin(k, w.dropFirst(2).joined(separator: " ")) }; return true
        case "library":
            if w.count > 1, let t = MusicLibraryTab(rawValue: w[1]) {
                var f = MusicLibraryPrefs().filter(t); f.scope = w.count > 2 && w[2] != "all" ? w[2] : nil; MusicLibraryPrefs().setFilter(f, for: t)
                if w.count > 3, let m = MusicLibraryViewMode(rawValue: w[3]) { MusicLibraryPrefs().setMode(m, for: t) }
                if w.count > 4, let so = MusicLibrarySort(rawValue: w[4]) { MusicLibraryPrefs().setSort(so, reversed: false, for: t) }
                hub.libraryTabRequest = (t, false); hub.nav.select(.library)
            }
            return true
        default: return false
        }
    }
}
#endif
