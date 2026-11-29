import Foundation

// Which language a recording is in, and how sure that is. A country chart does not say what language its songs are in, a Latin-letter title says nothing about the lyrics, and a title's
// writing says what the title is written in, not what is sung. So a song counts as being in a language only on evidence, in this order, strongest first:
//   1. a language a provider states for the recording itself,
//   2. a trusted language of the musical work (its lyrics: for example the graph's record of the work),
//   3. a list a provider made for that language (labelled as that on the page),
//   4. a correction kept on this Mac that was checked,
//   5. otherwise the language is unknown, and the song is not counted in any language.

enum ExploreLanguageLevel: Int, Comparable, Sendable {
    case unknown = 0, correction, collection, work, recording
    static func < (a: ExploreLanguageLevel, b: ExploreLanguageLevel) -> Bool { a.rawValue < b.rawValue }
}

struct ExploreLanguageVerdict: Equatable, Sendable {
    var language: MusicLanguage?
    var level: ExploreLanguageLevel
    /// The language the title is written in, when its writing says one. Not evidence of the lyrics: kept so a page can say how many songs have only this.
    var titleScript: MusicLanguage?

    static let unknown = ExploreLanguageVerdict(language: nil, level: .unknown, titleScript: nil)
    var isVerified: Bool { language != nil && level > .unknown }
}

enum ExploreLanguageEvidence {
    /// The evidence for one song. Every input is optional: what is missing simply is not used.
    static func verdict(for track: MusicTrack, work: MusicLanguage? = nil, collection: MusicLanguage? = nil, corrections: [String: String] = [:]) -> ExploreLanguageVerdict {
        let script = scriptLanguage(of: track)
        if let stated = track.hints?.language.flatMap({ MusicLanguage(stated: $0) }) { return ExploreLanguageVerdict(language: stated, level: .recording, titleScript: script) }
        if let work { return ExploreLanguageVerdict(language: work, level: .work, titleScript: script) }
        if let collection { return ExploreLanguageVerdict(language: collection, level: .collection, titleScript: script) }
        if let raw = corrections[track.uid], let corrected = MusicLanguage(rawValue: raw) { return ExploreLanguageVerdict(language: corrected, level: .correction, titleScript: script) }
        return ExploreLanguageVerdict(language: nil, level: .unknown, titleScript: script)
    }

    /// True when the song is verified to be in one of the wanted languages (`MusicLanguage.rawValue`s). Unknown never matches, whatever the title's writing is.
    static func matches(_ verdict: ExploreLanguageVerdict, wanted: Set<String>, minimum: ExploreLanguageLevel = .correction) -> Bool {
        guard let language = verdict.language, verdict.level >= minimum else { return false }
        return wanted.contains(language.rawValue)
    }

    struct Split<Item: Sendable>: Sendable {
        var matching: [Item]
        /// How many had no verified language (they are not counted as being in any language, and a page says so).
        var unknown: Int
        /// How many were verified to be in another language.
        var other: Int
    }

    /// Cuts a list to the wanted languages by evidence, keeping the order. `verdictFor` gives each item's verdict.
    static func split<Item: Sendable>(_ items: [Item], wanted: Set<String>, minimum: ExploreLanguageLevel = .correction, verdictFor: (Item) -> ExploreLanguageVerdict) -> Split<Item> {
        var out: [Item] = [], unknown = 0, other = 0
        for item in items {
            let v = verdictFor(item)
            if matches(v, wanted: wanted, minimum: minimum) { out.append(item) }
            else if v.isVerified { other += 1 }
            else { unknown += 1 }
        }
        return Split(matching: out, unknown: unknown, other: other)
    }

    /// The language a title is written in when its writing says one (never Latin: Latin letters carry no language).
    static func scriptLanguage(of track: MusicTrack) -> MusicLanguage? {
        guard let l = MusicLanguageDetector.language(of: track), l != .latin else { return nil }
        return l
    }

    /// The evidence for a browse item: a song as above; an album by the language its provider states for it; anything else has none.
    static func verdict(for item: MusicBrowseItem, work: MusicLanguage? = nil, collection: MusicLanguage? = nil, corrections: [String: String] = [:]) -> ExploreLanguageVerdict {
        switch item {
        case .track(let t): return verdict(for: t, work: work, collection: collection, corrections: corrections)
        case .album(let a):
            if let stated = a.hints?.language.flatMap({ MusicLanguage(stated: $0) }) { return ExploreLanguageVerdict(language: stated, level: .recording, titleScript: nil) }
            if let work { return ExploreLanguageVerdict(language: work, level: .work, titleScript: nil) }
            if let collection { return ExploreLanguageVerdict(language: collection, level: .collection, titleScript: nil) }
            return .unknown
        case .artist, .playlist: return collection.map { ExploreLanguageVerdict(language: $0, level: .collection, titleScript: nil) } ?? .unknown
        }
    }
}

