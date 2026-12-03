import Foundation

// What the person has chosen on Explore, as plain data: the tab, a country (or worldwide), the languages, a time window, a chart type and a genre. It holds no
// results and asks no source; the resolver reads it to decide what to ask for. Region and language are separate choices and never derive one from the other.

enum ExploreTab: String, CaseIterable, Codable, Sendable { case discover, charts, browse, worldwide }

/// The periods a source can give a chart for (only the ones a source that serves the chart has are offered). `today` is a day's chart; `quarter` .. `allTime` are the longer ranges ListenBrainz keeps.
enum ExploreTimeWindow: String, CaseIterable, Codable, Sendable {
    case today, week, month, quarter, halfYear, year, allTime
    /// The ranges longer than a month: their readings are compared month to month.
    var isLong: Bool { switch self { case .quarter, .halfYear, .year, .allTime: true; default: false } }
}

enum ExploreChartType: String, CaseIterable, Codable, Sendable { case songs, albums, artists, videos, playlists }

struct ExploreSelection: Equatable, Hashable, Codable, Sendable {
    /// The most languages that can be chosen together: each one is a separate request, so the number is bounded.
    static let languageLimit = 5

    var tab: ExploreTab = .discover
    /// Two lower-case letters, or "" for worldwide (the one value that is not a country).
    var region: String = MusicDiscoveryRegion.worldwide
    /// `MusicLanguage.rawValue`s in the order chosen; empty means every language.
    var languages: [String] = []
    var window: ExploreTimeWindow = .week
    var type: ExploreChartType = .songs
    /// The id of a genre of the app's own taxonomy, or nil for every genre.
    var genre: String? = nil
    /// The source the person chose for the chart (its provider id), or nil for automatic: the sources that serve the place, in the registry's order. A chosen source replaces the others.
    var provider: String? = nil

    var isWorldwide: Bool { region.isEmpty }
    var hasLanguage: Bool { !languages.isEmpty }
    /// Anything other than the world, every language and every genre: what Reset takes back.
    var isCustomised: Bool { !region.isEmpty || !languages.isEmpty || genre != nil || provider != nil }
    var languageSet: [MusicLanguage] { languages.compactMap { MusicLanguage(rawValue: $0) } }

    init(tab: ExploreTab = .discover, region: String = MusicDiscoveryRegion.worldwide, languages: [String] = [], window: ExploreTimeWindow = .week,
         type: ExploreChartType = .songs, genre: String? = nil, provider: String? = nil) {
        self.tab = tab; self.region = region; self.languages = languages; self.window = window; self.type = type; self.genre = genre; self.provider = provider
        self = normalized()
    }

    /// The same choice with every value made valid: a country is two lower-case ASCII letters (anything else becomes worldwide), a language is one the catalogue knows,
    /// each language appears once, at most `languageLimit` are kept, and an empty genre is none.
    func normalized() -> ExploreSelection {
        var s = self
        let r = region.lowercased()
        s.region = (r.count == 2 && r.allSatisfy { $0.isASCII && $0.isLetter }) ? r : MusicDiscoveryRegion.worldwide
        var seen = Set<String>(), langs: [String] = []
        for l in languages where MusicLanguage(rawValue: l) != nil && seen.insert(l).inserted { langs.append(l) }
        s.languages = Array(langs.prefix(Self.languageLimit))
        let g = genre?.trimmingCharacters(in: .whitespacesAndNewlines)
        s.genre = (g?.isEmpty ?? true) ? nil : g
        let p = provider?.trimmingCharacters(in: .whitespacesAndNewlines)
        s.provider = (p?.isEmpty ?? true) ? nil : p
        return s
    }

    /// The same selection with a different tab: the other choices are kept.
    func on(_ tab: ExploreTab) -> ExploreSelection { var s = self; s.tab = tab; return s }

    /// Names a route for scroll restoration: the tab and the choices that change what the page holds. The window and type are part of it, the tab's scroll position is its own.
    var routeKey: String {
        [tab.rawValue, region, languages.joined(separator: ","), window.rawValue, type.rawValue, genre ?? "", provider ?? ""].joined(separator: "|")
    }
}
