import Foundation

/// The Library's Albums and Artists, built the way Apple Music and YouTube Music build them: what the person saved or followed, plus the albums and artists of the
/// songs they liked and of their own files. Pure: no screen, no network.
enum MusicLibraryDerived {
    struct Albums: Equatable, Sendable {
        var albums: [MusicAlbum]
        /// uids of the albums that are there only because of songs (not saved by hand).
        var fromSongs: Set<String>
    }
    struct Artists: Equatable, Sendable {
        var artists: [MusicArtist]
        var fromSongs: Set<String>
    }

    /// Plays an album or artist needs before it joins the Library from listening alone.
    static let minPlays = 2

    private static func isUnknown(_ name: String) -> Bool {
        let n = MusicText.normalize(name)
        return n.isEmpty || n == "unknown artist" || n == "various artists" || n == "unknown album" || n == "unknown"
    }

    /// Saved albums first (in their saved order, which is newest first), then the albums of the songs, the one with the most songs first. An album the person saved is
    /// never repeated, and two copies of one album (same title and lead artist, whichever source) count once.
    static func albums(saved: [MusicAlbum], songs: [MusicTrack], played: [MusicTrack] = []) -> Albums {
        func key(_ title: String, _ artist: String?) -> String { MusicText.normalize(title) + "|" + MusicText.normalize(artist ?? "") }
        var seenUID = Set<String>(), seenKey = Set<String>()
        var out: [MusicAlbum] = []
        for a in saved where seenUID.insert(MusicLibraryIdentity.shared.canonical(a.uid)).inserted { seenKey.insert(key(a.title, a.artists.first?.name)); out.append(a) }
        struct Acc { var album: MusicAlbum; var count: Int; var first: Int }
        var acc: [String: Acc] = [:]
        for (i, t) in songs.enumerated() {
            guard let ref = t.album, !isUnknown(ref.title), !ref.id.isEmpty else { continue }
            let uid = MusicLibraryIdentity.shared.canonical(t.providerID + ":" + ref.id)
            if seenUID.contains(uid) { continue }
            let k = key(ref.title, ref.artists.first?.name ?? t.artists.first?.name)
            if seenKey.contains(k) { continue }
            if var a = acc[k] { a.count += 1; acc[k] = a }
            else { acc[k] = Acc(album: MusicAlbum(id: ref.id, providerID: t.providerID, title: ref.title, artists: ref.artists.isEmpty ? t.artists : ref.artists, thumbnails: ref.thumbnails.isEmpty ? t.thumbnails : ref.thumbnails), count: 1, first: i) }
        }
        var derived: [Acc] = []
        for a in acc.values { derived.append(a) }
        derived.sort { (x: Acc, y: Acc) -> Bool in x.count != y.count ? x.count > y.count : (x.first != y.first ? x.first < y.first : x.album.title < y.album.title) }
        var from = Set<String>()
        for a in derived { out.append(a.album); from.insert(a.album.uid) }
        // Albums the person plays: an album with at least `minPlays` counted plays that is not already above. The same rule for everyone, from their own plays only.
        var have = Set(out.map { MusicLibraryIdentity.shared.canonical($0.uid) }), haveKey = Set(out.map { key($0.title, $0.artists.first?.name) })
        var playedAcc: [String: Acc] = [:]
        for (i, t) in played.enumerated() {
            guard let ref = t.album, !isUnknown(ref.title), !ref.id.isEmpty else { continue }
            let k = key(ref.title, ref.artists.first?.name ?? t.artists.first?.name)
            if have.contains(MusicLibraryIdentity.shared.canonical(t.providerID + ":" + ref.id)) || haveKey.contains(k) { continue }
            if var a = playedAcc[k] { a.count += 1; playedAcc[k] = a }
            else { playedAcc[k] = Acc(album: MusicAlbum(id: ref.id, providerID: t.providerID, title: ref.title, artists: ref.artists.isEmpty ? t.artists : ref.artists, thumbnails: ref.thumbnails.isEmpty ? t.thumbnails : ref.thumbnails), count: 1, first: i) }
        }
        let more = playedAcc.values.filter { $0.count >= minPlays }.sorted { (x: Acc, y: Acc) -> Bool in x.count != y.count ? x.count > y.count : (x.first != y.first ? x.first < y.first : x.album.title < y.album.title) }
        for a in more where have.insert(MusicLibraryIdentity.shared.canonical(a.album.uid)).inserted && haveKey.insert(key(a.album.title, a.album.artists.first?.name)).inserted { out.append(a.album); from.insert(a.album.uid) }
        return Albums(albums: out, fromSongs: from)
    }

    /// Followed artists first, then the artists of the songs, the one with the most songs first. An artist is one entry per identity: the graph's canonical entity when it has verified
    /// that two provider ids are the same artist, else the provider id. Names never join two artists, so two people called the same stay two.
    static func artists(followed: [MusicArtist], songs: [MusicTrack], played: [MusicTrack] = []) -> Artists {
        let canon = MusicLibraryIdentity.shared.canonical
        var seen = Set<String>()
        var out: [MusicArtist] = []
        for a in followed where seen.insert(canon(a.uid)).inserted { out.append(a) }
        struct Acc { var artist: MusicArtist; var count: Int; var first: Int }
        var acc: [String: Acc] = [:]
        for (i, t) in songs.enumerated() {
            for ref in t.artists where !isUnknown(ref.name) && !ref.id.isEmpty && !ref.isUploaderChannel(of: t) {
                let key = canon(t.providerID + ":" + ref.id)
                if seen.contains(key) { continue }
                if var a = acc[key] { a.count += 1; acc[key] = a }
                else { acc[key] = Acc(artist: MusicArtist(id: ref.id, providerID: t.providerID, name: ref.name, thumbnails: ref.thumbnails), count: 1, first: i) }
            }
        }
        var derived: [Acc] = []
        for a in acc.values { derived.append(a) }
        derived.sort { (x: Acc, y: Acc) -> Bool in x.count != y.count ? x.count > y.count : (x.first != y.first ? x.first < y.first : x.artist.uid < y.artist.uid) }
        var from = Set<String>()
        for a in derived { out.append(a.artist); from.insert(a.artist.uid); seen.insert(canon(a.artist.uid)) }
        // Artists the person plays: at least `minPlays` counted plays by an artist that is not already above (video-upload channels are not artists).
        var playedAcc: [String: Acc] = [:]
        for (i, t) in played.enumerated() {
            for ref in t.artists.prefix(2) where !isUnknown(ref.name) && !ref.id.isEmpty && !ref.isUploaderChannel(of: t) {
                let key = canon(t.providerID + ":" + ref.id)
                if seen.contains(key) { continue }
                if var a = playedAcc[key] { a.count += 1; playedAcc[key] = a }
                else { playedAcc[key] = Acc(artist: MusicArtist(id: ref.id, providerID: t.providerID, name: ref.name, thumbnails: ref.thumbnails), count: 1, first: i) }
            }
        }
        let more = playedAcc.values.filter { $0.count >= minPlays }.sorted { (x: Acc, y: Acc) -> Bool in x.count != y.count ? x.count > y.count : (x.first != y.first ? x.first < y.first : x.artist.uid < y.artist.uid) }
        for a in more where seen.insert(canon(a.artist.uid)).inserted { out.append(a.artist); from.insert(a.artist.uid) }
        return Artists(artists: out, fromSongs: from)
    }
}
