import Foundation

/// "Playlists for you": playlists found for the artists the person plays most, from every source the person has on. Pure (no network): a playlist is kept when it is about the artist it was searched for, a playlist two
/// sources both list is kept once, and the sources are interleaved so one source with many answers does not fill the row.
enum HomePlaylists {
    /// True when the playlist is about the artist: the artist's name is in the playlist's name or its owner's name (so "Best of X" and "This Is X" pass, an unrelated playlist the search returned does not).
    nonisolated static func isAbout(_ p: MusicPlaylist, artist: String) -> Bool {
        let a = MusicText.normalize(artist)
        guard !a.isEmpty else { return false }
        // A long name (or one with a space) is found anywhere in the text; a short one must stand alone as a word ("Ed" is not in "Weekend"). A script written without spaces counts as long.
        let short = a.count <= 4 && !a.contains(" ") && a.allSatisfy { $0.isASCII }
        return [p.name, p.owner ?? ""].contains { text in
            let t = MusicText.normalize(text)
            return short ? (" " + t + " ").contains(" " + a + " ") : t.contains(a)
        }
    }

    /// Per source, the playlists it gave for one artist; at most `limit` come out, round-robin across the sources, each playlist once (by its name), none without a picture.
    nonisolated static func merge(_ lists: [[MusicPlaylist]], artist: String, limit: Int = 5) -> [MusicPlaylist] {
        let usable = lists.map { $0.filter { !$0.thumbnails.isEmpty && !$0.name.isEmpty && isAbout($0, artist: artist) } }
        var seen = Set<String>(), out: [MusicPlaylist] = []
        var i = 0
        while out.count < limit, usable.contains(where: { i < $0.count }) {
            for list in usable where i < list.count && out.count < limit {
                let p = list[i]
                if seen.insert(MusicText.normalize(p.name)).inserted { out.append(p) }
            }
            i += 1
        }
        return out
    }
}
