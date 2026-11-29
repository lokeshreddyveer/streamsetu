import Foundation

// What the person has chosen on Explore, as plain data: the tab, a country (or worldwide), the languages, a time window, a chart type and a genre. It holds no
// results and asks no source; the resolver reads it to decide what to ask for. Region and language are separate choices and never derive one from the other.

enum ExploreTab: String, CaseIterable, Codable, Sendable { case discover, charts, browse, worldwide }

enum ExploreTimeWindow: String, CaseIterable, Codable, Sendable { case today, week, month }

enum ExploreChartType: String, CaseIterable, Codable, Sendable { case songs, albums, artists, videos }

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

    var isWorldwide: Bool { region.isEmpty }
    var hasLanguage: Bool { !languages.isEmpty }
    /// Anything other than the world, every language and every genre: what Reset takes back.
    var isCustomised: Bool { !region.isEmpty || !languages.isEmpty || genre != nil }
    var languageSet: [MusicLanguage] { languages.compactMap { MusicLanguage(rawValue: $0) } }

    init(tab: ExploreTab = .discover, region: String = MusicDiscoveryRegion.worldwide, languages: [String] = [], window: ExploreTimeWindow = .week,
         type: ExploreChartType = .songs, genre: String? = nil) {
        self.tab = tab; self.region = region; self.languages = languages; self.window = window; self.type = type; self.genre = genre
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
        return s
    }

    /// The same selection with a different tab: the other choices are kept.
    func on(_ tab: ExploreTab) -> ExploreSelection { var s = self; s.tab = tab; return s }

    /// Names a route for scroll restoration: the tab and the choices that change what the page holds. The window and type are part of it, the tab's scroll position is its own.
    var routeKey: String {
        [tab.rawValue, region, languages.joined(separator: ","), window.rawValue, type.rawValue, genre ?? ""].joined(separator: "|")
    }
}

/// `streamsetu://explore?tab=charts&region=in&lang=telugu,tamil&window=week&type=songs&genre=...`: a selection as a link and back. Only ids travel (a country code, language
/// values, enum values, a genre id), so a link made on one Mac opens the same view on another.
enum ExploreDeepLink {
    static let scheme = "streamsetu"
    static let host = "explore"

    static func url(for selection: ExploreSelection) -> URL {
        let s = selection.normalized()
        var c = URLComponents()
        c.scheme = scheme; c.host = host
        var items = [URLQueryItem(name: "tab", value: s.tab.rawValue)]
        if !s.region.isEmpty { items.append(URLQueryItem(name: "region", value: s.region)) }
        if !s.languages.isEmpty { items.append(URLQueryItem(name: "lang", value: s.languages.joined(separator: ","))) }
        if s.window != .week { items.append(URLQueryItem(name: "window", value: s.window.rawValue)) }
        if s.type != .songs { items.append(URLQueryItem(name: "type", value: s.type.rawValue)) }
        if let g = s.genre { items.append(URLQueryItem(name: "genre", value: g)) }
        c.queryItems = items
        return c.url ?? URL(string: "\(scheme)://\(host)")!
    }

    /// The selection a link names; nil when it is not an Explore link. A value that does not belong (an unknown language, a bad country) is dropped, never guessed at.
    static func selection(from url: URL) -> ExploreSelection? {
        guard url.scheme?.lowercased() == scheme, url.host?.lowercased() == host,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        return ExploreSelection(tab: value("tab").flatMap(ExploreTab.init(rawValue:)) ?? .discover,
                                region: value("region") ?? MusicDiscoveryRegion.worldwide,
                                languages: (value("lang") ?? "").split(separator: ",").map(String.init),
                                window: value("window").flatMap(ExploreTimeWindow.init(rawValue:)) ?? .week,
                                type: value("type").flatMap(ExploreChartType.init(rawValue:)) ?? .songs,
                                genre: value("genre"))
    }
}
