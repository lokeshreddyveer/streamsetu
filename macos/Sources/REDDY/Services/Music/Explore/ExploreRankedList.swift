import Foundation

/// What a ranked list is about, said in the words of the page: the country's own chart, a worldwide one, a list a provider made for a language, or songs checked to be
/// in a language within a country's chart. Never a country chart under a language's name.
enum ExploreListScope: Equatable, Hashable, Sendable {
    case region(String)                              // "" is worldwide
    case languageCollection(String)                  // a provider's own list for the language (`MusicLanguage.rawValue`)
    case verifiedLanguage(language: String, region: String)
}

/// One place in a ranked list. The rank is the place the source gave it, and it never changes: a filter may hide a row, the rows that stay keep their numbers.
struct ExploreRow<Item: Hashable & Sendable>: Hashable, Sendable {
    let rank: Int
    let item: Item
}

struct ExploreRankedList<Item: Hashable & Sendable>: Sendable {
    var providerID: String
    var title: String
    var scope: ExploreListScope
    /// In the order the source gave, with the source's ranks.
    private(set) var rows: [ExploreRow<Item>]
    /// How many places the source's list had.
    let sourceLength: Int
    /// How many places the person's filters (explicit, playable only, language) hid.
    private(set) var hiddenByFilters: Int
    /// When the source's list was read: a list shown from a stored copy says so.
    var asOf: Date
    /// How entries moved since a comparable earlier reading of this chart, by `ExploreItemKey`; empty when there is no such reading.
    var movements: [String: ExploreChartMovement] = [:]

    init(providerID: String, title: String, scope: ExploreListScope, items: [Item], asOf: Date = Date()) {
        self.providerID = providerID; self.title = title; self.scope = scope; self.asOf = asOf
        rows = items.enumerated().map { ExploreRow(rank: $0.offset + 1, item: $0.element) }
        sourceLength = items.count; hiddenByFilters = 0
    }

    var count: Int { rows.count }
    var isEmpty: Bool { rows.isEmpty }

    /// The rows for which `keep` is true, with their original ranks. The order is the source's, never changed.
    func filtered(_ keep: (Item) -> Bool) -> ExploreRankedList {
        var copy = self
        let kept = rows.filter { keep($0.item) }
        copy.hiddenByFilters += rows.count - kept.count
        copy.rows = kept
        return copy
    }

    /// The same rows in another order (each keeps its own rank). The sort is stable: rows that compare equal stay in the source's order.
    func sorted(by areInOrder: (Item, Item) -> Bool) -> ExploreRankedList {
        var copy = self
        copy.rows = rows.enumerated().sorted { a, b in
            if areInOrder(a.element.item, b.element.item) { return true }
            if areInOrder(b.element.item, a.element.item) { return false }
            return a.offset < b.offset
        }.map(\.element)
        return copy
    }

    /// The first `n` rows that are shown (5 to 10 on the page itself; opening the list shows all of them).
    func preview(_ n: Int) -> [ExploreRow<Item>] { Array(rows.prefix(max(0, n))) }
}

/// The person's own switches for what a chart shows, kept in the app's settings. Defaults: explicit songs are shown (with their badge) and unplayable ones are shown too.
struct ExplorePreferences: Equatable, Sendable {
    static let hideExplicitKey = "music.explore.hideExplicit"
    static let playableOnlyKey = "music.explore.playableOnly"

    var hideExplicit = false
    var playableOnly = false

    init(hideExplicit: Bool = false, playableOnly: Bool = false) { self.hideExplicit = hideExplicit; self.playableOnly = playableOnly }

    init(defaults: UserDefaults) {
        self.init(hideExplicit: defaults.bool(forKey: Self.hideExplicitKey), playableOnly: defaults.bool(forKey: Self.playableOnlyKey))
    }

    func save(to defaults: UserDefaults) {
        defaults.set(hideExplicit, forKey: Self.hideExplicitKey)
        defaults.set(playableOnly, forKey: Self.playableOnlyKey)
    }

    /// A chart of songs as these switches show it. Ranks are kept; `isPlayable` says whether a song can be played here (the resolver's answer, or true when it is not known).
    func apply(_ list: ExploreRankedList<MusicTrack>, isPlayable: (MusicTrack) -> Bool = { _ in true }) -> ExploreRankedList<MusicTrack> {
        guard hideExplicit || playableOnly else { return list }
        return list.filtered { track in
            if hideExplicit && track.explicit { return false }
            if playableOnly && !isPlayable(track) { return false }
            return true
        }
    }
}

extension ExplorePreferences {
    /// The same switches for a list of browse items: explicit and playable apply to songs; albums, artists and playlists are not touched by them.
    func apply(_ list: ExploreRankedList<MusicBrowseItem>, isPlayable: (MusicTrack) -> Bool = { _ in true }) -> ExploreRankedList<MusicBrowseItem> {
        guard hideExplicit || playableOnly else { return list }
        return list.filtered { item in
            guard case .track(let t) = item else { return true }
            if hideExplicit && t.explicit { return false }
            if playableOnly && !isPlayable(t) { return false }
            return true
        }
    }
}

enum ExploreItemKey {
    /// A key that names one thing in one source's list.
    static func key(_ item: MusicBrowseItem) -> String {
        switch item {
        case .track(let t): "t:" + t.uid
        case .album(let a): "a:" + a.uid
        case .artist(let a): "r:" + a.uid
        case .playlist(let p): "p:" + p.uid
        }
    }
}

