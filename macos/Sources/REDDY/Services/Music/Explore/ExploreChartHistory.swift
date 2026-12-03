import Foundation

// Chart history (Section 2.1): what a chart looked like when it was last read, kept so that a later reading can say how each entry moved. Nothing here is a source's own statistic and nothing is invented: a movement exists
// only when an earlier reading of the SAME chart (same source, place, kind, period, genre) was stored a comparable time ago, and it is calculated from the two rank lists. Without such a reading there is no movement, no
// "new entry" and no "rising".

/// How an entry's place changed since a comparable earlier reading of the same chart.
enum ExploreChartMovement: Codable, Equatable, Hashable, Sendable {
    /// Not in the comparable earlier reading (which held at least as many places as this chart does now).
    case new
    case up(Int)
    case down(Int)
    case same

    var isRising: Bool { if case .up = self { true } else { false } }
    /// Places gained (positive) or lost (negative); 0 for no change and for a new entry (which has no earlier place).
    var change: Int { switch self { case .up(let n): n; case .down(let n): -n; default: 0 } }
}

/// How often a chart is published, which sets the reporting window a reading belongs to. Sources do not say when they published, so the window is the calendar day, ISO week or month (UTC) in which the reading was taken.
enum ExploreChartPeriod: String, Codable, Sendable {
    case daily, weekly, monthly

    /// The moment `n` reporting windows before `date` (the same time of day, one window each).
    func shifted(_ date: Date, windows n: Int) -> Date {
        switch self {
        case .daily: return date.addingTimeInterval(-Double(n) * 86_400)
        case .weekly: return date.addingTimeInterval(-Double(n) * 7 * 86_400)
        case .monthly:
            var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC") ?? .current
            return cal.date(byAdding: .month, value: -n, to: date) ?? date
        }
    }

    /// The number of the window a moment falls in: whole days since 1970, ISO weeks since 1970 (weeks start on Monday), or months since 1970. Consecutive windows have consecutive numbers.
    func window(of date: Date) -> Int {
        let days = Int((date.timeIntervalSince1970 / 86_400).rounded(.down))
        switch self {
        case .daily: return days
        case .weekly: return (days + 3) / 7        // 1 Jan 1970 was a Thursday: Monday-based weeks
        case .monthly:
            let c = Calendar(identifier: .gregorian)
            var cal = c; cal.timeZone = TimeZone(identifier: "UTC") ?? .current
            let p = cal.dateComponents([.year, .month], from: date)
            return ((p.year ?? 1970) - 1970) * 12 + ((p.month ?? 1) - 1)
        }
    }
}

/// One stored reading: when, which reporting window it belongs to, and the keys of the entries in the source's order (index 0 is rank 1). One reading is kept per window: the latest of it.
struct ExploreChartSnapshot: Codable, Equatable, Sendable {
    var at: Date
    var keys: [String]
    var window: Int = 0
    var period: ExploreChartPeriod = .daily
}

/// A chart's identity, the same whichever screen opens it: its choice (place or language, kind, period, genre, chosen source). The tab it was reached from is not part of it.
struct ExploreChartID: Hashable, Codable, Sendable {
    var selection: ExploreSelection
    init(_ selection: ExploreSelection) { self.selection = selection.on(.charts) }
    /// A stable text for scroll restoration and tests.
    var raw: String { selection.on(.charts).routeKey }
}

enum ExploreChartComparison {
    /// The reading of the window right before the one `readAt` falls in: the only reading a chart is compared with. A reading from "about a week ago" that is not the previous window is not used, and two readings of the same window are not a movement.
    static func previous(in history: [ExploreChartSnapshot], readAt: Date, period: ExploreChartPeriod) -> ExploreChartSnapshot? {
        let now = period.window(of: readAt)
        return history.first { $0.period == period && $0.window == now - 1 }
    }

    /// The movement of every entry of `keys` (current order) against `previous`, a reading of the previous window of the same chart. An entry is `.new` when the earlier reading did not hold it and held at least as many places as this chart does now: it is new
    /// to this chart's known ranking window (its top N), not necessarily to the chart's history or to the music. Entries are not marked new against a shorter earlier list.
    static func movements(current keys: [String], previous: ExploreChartSnapshot) -> [String: ExploreChartMovement] {
        var before: [String: Int] = [:]
        for (i, k) in previous.keys.enumerated() where before[k] == nil { before[k] = i + 1 }
        var out: [String: ExploreChartMovement] = [:]
        for (i, k) in keys.enumerated() {
            let rank = i + 1
            if let was = before[k] { out[k] = was > rank ? .up(was - rank) : was < rank ? .down(rank - was) : .same }
            else if previous.keys.count >= keys.count { out[k] = .new }
        }
        return out
    }
}

/// How the person's presentation choices (search text, the movement filter, the movement order, the release type) show a chart: they hide or reorder rows and never renumber them, change no identity and ask no source for anything.
enum ExploreChartMovementFilter: String, CaseIterable, Sendable { case all, new, rising, falling, unchanged }

/// The order rows are shown in. Whatever the order, each row keeps the place its source gave it.
enum ExploreChartOrder: String, CaseIterable, Sendable {
    case chart, biggestClimbers, biggestFallers
}

/// The kinds of release a chart of albums can be narrowed to. The kind is what the source says about each album; an album whose source says nothing is not counted in any kind.
enum ExploreAlbumKind: String, CaseIterable, Sendable {
    case album, single, ep, compilation, live, soundtrack

    /// The kind a source's own label (or MusicBrainz's primary/secondary type) names; nil when it names none of these.
    static func from(_ label: String?) -> ExploreAlbumKind? {
        switch (label ?? "").lowercased().trimmingCharacters(in: .whitespaces) {
        case "album", "studio", "lp": return .album
        case "single": return .single
        case "ep": return .ep
        case "compilation", "compile": return .compilation
        case "live": return .live
        case "soundtrack": return .soundtrack
        default: return nil
        }
    }
}

enum ExploreChartPresentation {
    static func apply(_ list: ExploreRankedList<MusicBrowseItem>, query: String, only: ExploreChartMovementFilter, order: ExploreChartOrder = .chart, releaseType: ExploreAlbumKind? = nil) -> ExploreRankedList<MusicBrowseItem> {
        let q = query.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).trimmingCharacters(in: .whitespaces)
        var l = list
        if !q.isEmpty { l = l.filtered { matches($0, q) } }
        switch only {
        case .all: break
        case .new: l = l.filtered { list.movements[ExploreItemKey.key($0)] == .new }
        case .rising: l = l.filtered { list.movements[ExploreItemKey.key($0)]?.isRising == true }
        case .falling: l = l.filtered { if case .down = list.movements[ExploreItemKey.key($0)] { true } else { false } }
        case .unchanged: l = l.filtered { list.movements[ExploreItemKey.key($0)] == .same }
        }
        if let releaseType { l = l.filtered { if case .album(let a) = $0 { ExploreAlbumKind.from(a.albumType) == releaseType } else { false } } }
        switch order {
        case .chart: break
        case .biggestClimbers: l = l.sorted { (list.movements[ExploreItemKey.key($0)]?.change ?? 0) > (list.movements[ExploreItemKey.key($1)]?.change ?? 0) }.filtered { (list.movements[ExploreItemKey.key($0)]?.change ?? 0) > 0 }
        case .biggestFallers: l = l.sorted { (list.movements[ExploreItemKey.key($0)]?.change ?? 0) < (list.movements[ExploreItemKey.key($1)]?.change ?? 0) }.filtered { (list.movements[ExploreItemKey.key($0)]?.change ?? 0) < 0 }
        }
        return l
    }

    /// The kinds of release the albums of a chart actually carry, in the standard order: only these are offered, so a kind that no row has is not a choice.
    static func releaseTypes(in list: ExploreRankedList<MusicBrowseItem>?) -> [ExploreAlbumKind] {
        guard let list else { return [] }
        let present = Set(list.rows.compactMap { row -> ExploreAlbumKind? in if case .album(let a) = row.item { ExploreAlbumKind.from(a.albumType) } else { nil } })
        return ExploreAlbumKind.allCases.filter { present.contains($0) }
    }

    static func matches(_ item: MusicBrowseItem, _ q: String) -> Bool {
        func has(_ s: String) -> Bool { s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).contains(q) }
        switch item {
        case .track(let t): return has(t.title) || t.artists.contains { has($0.name) } || (t.album.map { has($0.title) } ?? false)
        case .album(let a): return has(a.title) || a.artists.contains { has($0.name) }
        case .artist(let a): return has(a.name)
        case .playlist(let p): return has(p.name)
        }
    }

    /// The songs of the chart as shown (after search, movement filter and the person's explicit and playable choices), in the chart's order: what Play all, Shuffle, Play next and Add to queue act on.
    static func songs(_ list: ExploreRankedList<MusicBrowseItem>?) -> [MusicTrack] {
        list?.rows.compactMap { if case .track(let t) = $0.item { t } else { nil } } ?? []
    }
}
