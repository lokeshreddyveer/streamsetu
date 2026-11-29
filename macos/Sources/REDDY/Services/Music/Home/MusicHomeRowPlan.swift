import Foundation

/// One row of Listen Now as it is drawn. The order and the conditions live here, as a pure function of the feed, so the page and the tests read the same rule: the page only turns each row into a view.
struct MusicHomeRow: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable {
        /// "You are offline" or "Playback is paused".
        case note
        /// The first-run card for a person with nothing saved.
        case welcome
        /// The songs last played, in a row of their own at the top.
        case continueListening
        case hero
        /// The films and people block, built from the graph.
        case graph
        /// Songs in columns, ready to start (the one shelf that is a list).
        case quickPicks
        /// Any other shelf: songs, albums, artists, playlists or mixes, by what the section holds.
        case shelf
        /// The person's most played songs, as a list.
        case topTracks
        case exploreMore
        /// The rows above the page's dimmed part (they do not dim while a refresh runs).
        var isLead: Bool { self == .note || self == .welcome || self == .continueListening }
    }
    var kind: Kind
    var id: String
    /// The section a shelf row draws.
    var sectionID: String?
}

enum MusicHomeRowPlan {
    /// The rows in drawing order: the notice (offline, paused), the welcome (a new listener only), continue listening (never for a new listener), the hero, the feed's sections as the engine ordered them, the
    /// most played list, and "explore more" last.
    static func rows(for feed: HomeFeed, continueCount: Int, graphShelves: Int? = nil) -> [MusicHomeRow] {
        var out: [MusicHomeRow] = []
        if feed.mode == .offline || feed.mode == .gated { out.append(MusicHomeRow(kind: .note, id: "note")) }
        if feed.mode == .newUser { out.append(MusicHomeRow(kind: .welcome, id: "welcome")) }
        if continueCount > 0, feed.mode != .newUser { out.append(MusicHomeRow(kind: .continueListening, id: "continue")) }
        if let hero = feed.hero { out.append(MusicHomeRow(kind: .hero, id: "hero-" + hero.id)) }
        for s in feed.sections {
            let kind: MusicHomeRow.Kind = s.kind == .graph ? .graph : (s.kind == .quickPicks ? .quickPicks : .shelf)
            out.append(MusicHomeRow(kind: kind, id: "section-" + s.id, sectionID: s.id))
        }
        if !feed.topTracks.isEmpty { out.append(MusicHomeRow(kind: .topTracks, id: "top")) }
        out.append(MusicHomeRow(kind: .exploreMore, id: "explore"))
        return capped(out, feed: feed, graphShelves: graphShelves)
    }

    /// The page never has more than this many rows (shelves and lists), the films and people block counting as the shelves it draws.
    static let maxRows = 20
    /// The most shelves the films and people block draws (see `MusicConnectedHomeBlock.limit`); it is one row here, and weighs this much.
    static let graphWeight = 5

    /// How much the person's own listening is behind a row: 0 is what they play and like, 1 is built from it, 2 is found next to it, 3 is the films and people block. Rows over the limit are dropped from the
    /// highest number down, and from the bottom of the page up within a number, so the personal rows are the last to go.
    static func reach(of row: MusicHomeRow, in feed: HomeFeed) -> Int {
        switch row.kind {
        case .note, .welcome, .continueListening, .hero, .quickPicks, .topTracks, .exploreMore: return 0
        case .graph: return 3
        case .shelf:
            guard let k = feed.sections.first(where: { $0.id == row.sectionID })?.kind else { return 2 }
            switch k {
            case .onRepeat, .timeOfDay, .madeForYou, .albumsMostPlayed, .recentlyPlayed: return 0
            case .rediscover, .yourDecade, .yourPlaylists, .artistsYouLove, .languageMix, .localMusic: return 1
            default: return 2
            }
        }
    }

    /// A row weighs one; the films and people block weighs the shelves it draws (`graphShelves`), or the most it can draw when that is not known yet.
    static func weight(_ r: MusicHomeRow, graphShelves: Int? = nil) -> Int { r.kind == .graph ? max(0, graphShelves ?? graphWeight) : 1 }

    static func capped(_ rows: [MusicHomeRow], feed: HomeFeed, limit: Int = maxRows, graphShelves: Int? = nil) -> [MusicHomeRow] {
        var kept = rows
        var total = kept.reduce(0) { $0 + weight($1, graphShelves: graphShelves) }
        while total > limit {
            // the least personal row, the lowest on the page among those; the rows that are never dropped (notes, continue, hero, quick picks, the lists) stay
            guard let drop = kept.indices.filter({ !isKept(kept[$0]) }).max(by: { a, b in
                let ra = reach(of: kept[a], in: feed), rb = reach(of: kept[b], in: feed)
                return ra != rb ? ra < rb : a < b
            }) else { break }
            total -= weight(kept[drop], graphShelves: graphShelves)
            kept.remove(at: drop)
        }
        return kept
    }

    private static func isKept(_ r: MusicHomeRow) -> Bool {
        switch r.kind { case .note, .welcome, .continueListening, .hero, .quickPicks, .topTracks, .exploreMore: return true; default: return false }
    }
}

extension HomeSection {
    /// A section that holds songs (a row the person can play from).
    var holdsSongs: Bool { items.contains { $0.kind == .track } }
}
