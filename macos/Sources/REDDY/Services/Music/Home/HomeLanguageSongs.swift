import Foundation

/// Songs in a language for Listen Now, from every source the person has on. Pure (no network), so each rule is testable: sources are interleaved so none fills the shelf alone, a song is kept
/// once however many sources list it, what the person has played or blocked is left out, and each song must fit the language by what it says about itself (see `MusicLanguageFilter`).
enum HomeLanguageSongs {
    /// Fewer songs than this from the named sources and the page's own music source is asked as well.
    nonisolated static let thin = 12

    /// A source's answers for a language are used when they show the language: for a language with its own writing, at least this share of a source's songs must say so (the source states the language, a tag names it, or the
    /// writing is the language's). A source that answers "Telugu songs" with songs that are only named after the word shows none, and is left out for that language, whatever the source or the language is.
    nonisolated static let minimumEvidence = 0.15
    nonisolated static let smallestJudgedList = 5

    nonisolated static func shows(_ list: [MusicTrack], language: MusicLanguage) -> Bool {
        guard language.script != .latin, list.count >= smallestJudgedList else { return true }
        let proven = list.filter { MusicLanguageFilter.hasEvidence($0.title, album: $0.album?.title, stated: $0.hints?.language, language: language) }.count
        return Double(proven) / Double(list.count) >= minimumEvidence
    }

    /// The lists put together round-robin (first of each, second of each, ...), so a source that answers with thirty songs does not push out one that answers with five.
    nonisolated static func merge(_ lists: [[MusicTrack]], language: MusicLanguage, played: Set<String>, isBlocked: (MusicTrack) -> Bool, limit: Int = 40) -> [MusicTrack] {
        var seen = Set<String>(), out: [MusicTrack] = []
        let usable = lists.filter { shows($0, language: language) }.map { MusicLanguageFilter.tracks($0, language: language) }
        var i = 0
        while out.count < limit, usable.contains(where: { i < $0.count }) {
            for list in usable where i < list.count {
                let t = list[i]
                let key = HomeKeys.recording(t)
                guard !t.title.isEmpty, !t.thumbnails.isEmpty || t.album?.thumbnails.isEmpty == false, !played.contains(key), !isBlocked(t), seen.insert(key).inserted else { continue }
                out.append(t)
                if out.count >= limit { break }
            }
            i += 1
        }
        return out
    }

    /// The ids of the YouTube family, which are one source however many ids it goes by.
    nonisolated static func isYouTube(_ providerID: String) -> Bool { MusicLyricsRequest.youTubeProviderIDs.contains(providerID) }
}

/// "New in <language>" on Listen Now: a release counts as new only when its date is known to the day or the month. A date that is only a year says nothing about being new (any day of the year fits it), so the
/// fallback "This year" window of a language page must not fill this row with such releases.
enum HomeFreshAlbums {
    nonisolated static func preciselyDated(_ pool: [MusicAlbum]) -> [MusicAlbum] {
        pool.filter { a in MusicReleaseDate.parse(a.releaseDate).map { $0.precision != .year } ?? false }
    }
}

