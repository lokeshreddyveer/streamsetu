import Foundation

/// One line of the Songs table: the song plus what the library knows about it. Every field is read from data the app already holds; a field with no data is nil and shows as a dash,
/// never a guess.
struct MusicSongRow: Identifiable, Equatable, Sendable {
    var track: MusicTrack
    var id: String { track.uid }
    var title: String { track.shownTitle }
    var artist: String { track.artistLine }
    var album: String { track.album?.title ?? "" }
    var added: Date?
    var lastPlayed: Date?
    var plays: Int
    var year: Int?
    var genre: String
    var language: String
    var discTrack: String
    var downloaded: Bool
    var imported: Bool
    var format: String
    /// Average kilobits per second of a downloaded file: its size over the song's length. Empty when either is unknown.
    var bitrate: Int?
}

enum MusicSongRows {
    /// The file type of a downloaded file, from its name ("song.m4a" is "M4A"); empty when there is none.
    static func format(fileName: String?) -> String {
        guard let n = fileName, let dot = n.lastIndex(of: "."), n.index(after: dot) < n.endIndex else { return "" }
        let ext = n[n.index(after: dot)...]
        return ext.count <= 5 ? ext.uppercased() : ""
    }

    static func bitrate(bytes: Int64, durationMs: Int64) -> Int? {
        guard bytes > 0, durationMs > 0 else { return nil }
        return Int((Double(bytes) * 8 / (Double(durationMs) / 1000) / 1000).rounded())
    }

    static func discTrack(_ t: MusicTrack) -> String {
        switch (t.discNumber, t.trackNumber) {
        case (let d?, let n?): return "\(d)-\(n)"
        case (nil, let n?): return "\(n)"
        case (let d?, nil): return "\(d)-"
        default: return ""
        }
    }

    static func rows(_ tracks: [MusicTrack], added: (MusicTrack) -> Date?, last: [String: Double], counts: [String: Int],
                     downloads: [String: (fileName: String?, bytes: Int64)], imported: Set<String>) -> [MusicSongRow] {
        tracks.map { t in
            let d = downloads[t.uid]
            return MusicSongRow(track: t, added: added(t), lastPlayed: last[t.uid].map { Date(timeIntervalSince1970: $0) }, plays: counts[t.uid] ?? 0,
                                year: t.hints?.year ?? MusicLibraryEngine.year(of: t.album?.releaseDate).nonZero,
                                genre: MusicLibraryFacets.genres(of: t).first?.name ?? "", language: MusicLibraryFacets.languages(of: t).first?.name ?? "",
                                discTrack: discTrack(t), downloaded: d != nil, imported: imported.contains(t.uid),
                                format: format(fileName: d?.fileName), bitrate: d.flatMap { bitrate(bytes: $0.bytes, durationMs: t.durationMs) })
        }
    }
}

private extension Int { var nonZero: Int? { self == 0 ? nil : self } }
