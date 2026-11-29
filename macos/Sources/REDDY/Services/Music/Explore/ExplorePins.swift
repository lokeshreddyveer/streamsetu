import Foundation

/// The countries and languages the person keeps at the top of their selectors. Order is the order pinned; nothing here names a country or a language.
struct ExplorePins: Equatable, Codable, Sendable {
    static let limit = 12

    private(set) var regions: [String] = []
    private(set) var languages: [String] = []

    init(regions: [String] = [], languages: [String] = []) {
        self.regions = Self.cleanRegions(regions); self.languages = Self.cleanLanguages(languages)
    }

    static func cleanRegions(_ list: [String]) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for r in list.map({ $0.lowercased() }) where r.count == 2 && r.allSatisfy({ $0.isASCII && $0.isLetter }) && seen.insert(r).inserted { out.append(r) }
        return Array(out.prefix(limit))
    }

    static func cleanLanguages(_ list: [String]) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for l in list where MusicLanguage(rawValue: l) != nil && seen.insert(l).inserted { out.append(l) }
        return Array(out.prefix(limit))
    }

    func isPinned(region code: String) -> Bool { regions.contains(code.lowercased()) }
    func isPinned(language raw: String) -> Bool { languages.contains(raw) }

    /// Pins a country that is not pinned and unpins one that is. Returns false (and changes nothing) for a value that is not a country, or when the list is full.
    @discardableResult mutating func toggle(region code: String) -> Bool {
        let c = code.lowercased()
        if let i = regions.firstIndex(of: c) { regions.remove(at: i); return true }
        guard Self.cleanRegions([c]) == [c], regions.count < Self.limit else { return false }
        regions.append(c); return true
    }

    @discardableResult mutating func toggle(language raw: String) -> Bool {
        if let i = languages.firstIndex(of: raw) { languages.remove(at: i); return true }
        guard MusicLanguage(rawValue: raw) != nil, languages.count < Self.limit else { return false }
        languages.append(raw); return true
    }
}

/// Where the pins are kept: the app's settings, as one JSON value. Reading answers empty pins for a missing or damaged value.
// UserDefaults is documented as thread-safe; the type is not marked Sendable by the SDK.
struct ExplorePinStore: @unchecked Sendable {
    static let key = "music.explore.pins"
    var defaults: UserDefaults = .standard

    func load() -> ExplorePins {
        guard let data = defaults.data(forKey: Self.key), let pins = try? JSONDecoder().decode(ExplorePins.self, from: data) else { return ExplorePins() }
        return ExplorePins(regions: pins.regions, languages: pins.languages)       // made valid again: a value that stopped being one is not kept
    }

    func save(_ pins: ExplorePins) {
        if let data = try? JSONEncoder().encode(pins) { defaults.set(data, forKey: Self.key) }
    }
}
