import Foundation

// Turns words the person typed into a seed: a language they named, an artist or a song the active source finds, else the words themselves as a
// mood or genre. The decision is by what the source answers and by the language names the app already knows, never by a fixed list of genres.

enum RadioSeedWords {
    /// A language named by the words ("telugu", "Telugu songs", "hindi radio"), matched against the app's own language names.
    static func language(in text: String) -> MusicLanguage? {
        var t = MusicCategory.normalise(text)
        for tail in [" songs", " music", " radio", " hits"] where t.hasSuffix(tail) { t = String(t.dropLast(tail.count)) }
        guard !t.isEmpty, t != "latin" else { return nil }          // "Latin" is a genre and a writing system, never a station's language
        // By the English name, the name in the app's language, or the language's own name (తెలుగు, हिन्दी, 한국어); then by any other name a source uses (tagalog, bangla, farsi, a code).
        if let own = MusicLanguage.allCases.first(where: { l in
            l != .latin && ([l.englishName, l.displayName] + [l.nativeName].compactMap { $0 }).contains { MusicCategory.normalise($0) == t }
        }) { return own }
        if let stated = MusicLanguage(stated: t), stated != .latin, t.count >= 3 { return stated }
        return nil
    }

    /// The songs of a language station: those whose own writing is that language's (a Marathi station keeps Marathi songs, not Hindi ones that share the script's letters) when there are any,
    /// else everything the search found. A language written in Latin letters has no script to tell it apart, so its songs are kept as found.
    static func inLanguage(_ found: [MusicTrack], key: String) -> [MusicTrack] {
        guard let l = MusicLanguage(rawValue: key) else { return found }
        let mine = MusicLanguageFilter.tracks(found, language: l)
        return mine.isEmpty ? found : mine
    }

    /// True when the artist's name is what was typed (ignoring case, accents and punctuation), or starts with it when at least four letters were typed.
    static func matches(artist name: String, typed: String) -> Bool {
        let a = MusicCategory.normalise(name), t = MusicCategory.normalise(typed)
        return !t.isEmpty && (a == t || (t.count >= 4 && a.hasPrefix(t)))
    }

    static func display(_ text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.prefix(1).uppercased() + t.dropFirst()
    }
}

@MainActor
enum RadioSeedResolver {
    static func resolve(_ typed: String, hub: MusicHub) async -> RadioSeed? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let l = RadioSeedWords.language(in: text) {
            MusicDebugLog.log("radio", "typed \"\(text)\" is the language \(l.englishName)")
            return .language(key: l.rawValue, name: l.englishName)
        }
        if let p = hub.registry.activeMetadata {
            if let a = (try? await p.searchArtists(text, page: nil))?.items.first(where: { RadioSeedWords.matches(artist: $0.name, typed: text) && !MusicCompilationArtist.isCompilation($0.name) }) {
                MusicDebugLog.log("radio", "typed \"\(text)\" is the artist \(a.name)")
                return .artist(a)
            }
            let t = MusicCategory.normalise(text)
            if let song = (try? await p.searchTracks(text, page: nil))?.items.first(where: { MusicCategory.normalise($0.title) == t && $0.isPodcast != true }) {
                MusicDebugLog.log("radio", "typed \"\(text)\" is the song \(song.title)")
                return .song(song)
            }
        }
        MusicDebugLog.log("radio", "typed \"\(text)\" used as words")
        return .mood(RadioSeedWords.display(text))
    }
}
