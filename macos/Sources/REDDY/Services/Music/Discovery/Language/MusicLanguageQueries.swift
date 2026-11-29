import Foundation

/// What is asked of a music source to fill a language's page. Pure: the words come from the language's own names, so every language is asked the same way.
enum MusicLanguageQueries {
    struct Plan: Equatable, Sendable {
        var songs: [String]
        var newSongs: [String]
        var albums: [String]
        var playlists: [String]
        var artists: [String]
        var composers: [String]
    }

    static func plan(for l: MusicLanguage, year: Int = Calendar.current.component(.year, from: Date())) -> Plan {
        let n = l.englishName
        let own = l.nativeName.flatMap { $0.lowercased() == n.lowercased() ? nil : $0 }
        func unique(_ q: [String?]) -> [String] { var seen = Set<String>(); return q.compactMap { $0 }.filter { seen.insert($0.lowercased()).inserted } }
        return Plan(
            songs: unique(["\(n) songs", "\(n) hit songs", own.map { "\($0) songs" }]),
            newSongs: unique(["new \(n) songs", "\(n) songs \(year)", "latest \(n) songs"]),
            albums: unique(["\(n) movie songs", "\(n) album", "\(n) soundtrack", "best \(n) albums"]),
            playlists: unique(["\(n) hits", "top \(n) songs", "\(n) love songs"]),
            artists: unique(["\(n) singers", "top \(n) artists", own.map { "\($0) singers" }]),
            composers: unique(["\(n) music directors", "\(n) composers"]))
    }
}

/// Keeps what belongs on a language's page. A search for "Telugu songs" also returns Hindi dubs, English covers and songs only named after the language, so each item is judged by what it says about
/// itself: the language its source states, a language named in its title or album, then the writing system of its text. Text in Latin letters with no language word is kept (nothing says it is wrong).
enum MusicLanguageFilter {
    static func fits(_ text: String, album: String? = nil, stated: String? = nil, language: MusicLanguage) -> Bool {
        if let stated, let s = MusicLanguage(stated: stated), s != .latin { return s == language }
        // A language named in the title or the album ("(Telugu)", "[Hindi Version]") must be this one.
        let tags = MusicCandidateRules.versionTags(title: text, album: album).filter { $0.hasPrefix("lang:") }
        if !tags.isEmpty { return tags.contains("lang:" + language.englishName.lowercased()) }
        guard let seen = MusicLanguageDetector.language(of: [text, album ?? ""].joined(separator: " ")), seen != .latin else { return true }
        return seen == language.script || seen == language
    }

    /// True only when the text really shows the language: the source states it, a "(Telugu)" style tag names it, or the writing is its script. Unlike `fits`, Latin letters with no tag prove nothing
    /// and are not enough. Used where a wrong guess is worse than a gap (a release listed as new in a language).
    static func hasEvidence(_ text: String, album: String? = nil, stated: String? = nil, language: MusicLanguage) -> Bool {
        if let stated, let s = MusicLanguage(stated: stated), s != .latin { return s == language }
        let tags = MusicCandidateRules.versionTags(title: text, album: album).filter { $0.hasPrefix("lang:") }
        if !tags.isEmpty { return tags.contains("lang:" + language.englishName.lowercased()) }
        guard let seen = MusicLanguageDetector.language(of: [text, album ?? ""].joined(separator: " ")), seen != .latin else { return false }
        return seen == language.script || seen == language
    }

    /// Albums that show the language in their title, their artists' names or their stated language (see `hasEvidence`), and fit it.
    static func albumsWithEvidence(_ list: [MusicAlbum], language: MusicLanguage) -> [MusicAlbum] {
        list.filter { a in
            let names = a.artists.map(\.name).joined(separator: " ")
            return fits(a.title, stated: a.creditBundle?.hints?.language, language: language)
                && (hasEvidence(a.title, stated: a.creditBundle?.hints?.language, language: language) || hasEvidence(names, language: language))
        }
    }

    static func tracks(_ list: [MusicTrack], language: MusicLanguage) -> [MusicTrack] {
        list.filter { fits($0.title, album: $0.album?.title, stated: $0.hints?.language, language: language) }
    }
    static func albums(_ list: [MusicAlbum], language: MusicLanguage) -> [MusicAlbum] { list.filter { fits($0.title, stated: $0.creditBundle?.hints?.language, language: language) } }
    static func playlists(_ list: [MusicPlaylist], language: MusicLanguage) -> [MusicPlaylist] { list.filter { fits($0.name, language: language) } }
    static func artists(_ list: [MusicArtist], language: MusicLanguage) -> [MusicArtist] { list.filter { fits($0.name, language: language) } }
}
