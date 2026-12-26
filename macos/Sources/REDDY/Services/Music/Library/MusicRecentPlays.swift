import Foundation

// Recently Played as plain values: the listening history cut by a period and a search, shown as a timeline (one row per play, repeats kept) or as unique items (one row per recording, album or
// artist with its latest play and how many plays), grouped by the person's own calendar. Everything is worked out from the plays the library already recorded: no session is invented, an album or an
// artist is only counted from an id a play carries (never from a name alone), and nothing here changes the library.

enum MusicRecentPlays {
    enum Kind: String, CaseIterable, Identifiable, Sendable, Hashable {
        case all, songs, albums, artists
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: Localized.string("All")
            case .songs: Localized.string("Songs")
            case .albums: Localized.string("Albums")
            case .artists: Localized.string("Artists")
            }
        }
    }

    enum Period: Equatable, Hashable, Sendable {
        case today, last7, last30, last90, thisYear, allTime
        case custom(from: Date, to: Date)

        static let presets: [Period] = [.today, .last7, .last30, .last90, .thisYear, .allTime]

        var title: String {
            switch self {
            case .today: Localized.string("Today")
            case .last7: Localized.string("Last 7 Days")
            case .last30: Localized.string("Last 30 Days")
            case .last90: Localized.string("Last 90 Days")
            case .thisYear: Localized.string("This Year")
            case .allTime: Localized.string("All Time")
            case .custom: Localized.string("Custom Range")
            }
        }

        /// A stored form, so the choice survives a restart. A custom range is not stored (it falls back to All Time).
        var storedName: String {
            switch self {
            case .today: "today"; case .last7: "last7"; case .last30: "last30"; case .last90: "last90"; case .thisYear: "thisYear"; case .allTime, .custom: "allTime"
            }
        }
        static func stored(_ s: String?) -> Period { presets.first { $0.storedName == s } ?? .allTime }

        /// Whether a play at `date` is inside the period, on the person's own calendar days.
        func contains(_ date: Date, now: Date, calendar: Calendar = .current) -> Bool {
            let today = calendar.startOfDay(for: now), day = calendar.startOfDay(for: date)
            let ago = calendar.dateComponents([.day], from: day, to: today).day ?? 0
            switch self {
            case .today: return ago == 0
            case .last7: return ago >= 0 && ago < 7
            case .last30: return ago >= 0 && ago < 30
            case .last90: return ago >= 0 && ago < 90
            case .thisYear: return calendar.component(.year, from: date) == calendar.component(.year, from: now) && date <= now.addingTimeInterval(86_400)
            case .allTime: return true
            case .custom(let from, let to):
                let a = calendar.startOfDay(for: min(from, to)), b = calendar.startOfDay(for: max(from, to))
                return day >= a && day <= b
            }
        }
    }

    enum Order: String, CaseIterable, Identifiable, Sendable, Hashable {
        case newest, oldest, mostPlayed
        var id: String { rawValue }
        var title: String {
            switch self {
            case .newest: Localized.string("Most recent")
            case .oldest: Localized.string("Oldest first")
            case .mostPlayed: Localized.string("Most played")
            }
        }
    }

    enum Mode: String, CaseIterable, Identifiable, Sendable, Hashable {
        case timeline, unique
        var id: String { rawValue }
        var title: String { self == .timeline ? Localized.string("Listening timeline") : Localized.string("Unique items") }
    }

    // MARK: filtering

    /// The plays inside the period that match the words typed (title, artist or album), in the order given.
    static func filtered(_ plays: [PlayRecord], period: Period, query: String, now: Date = Date(), calendar: Calendar = .current) -> [PlayRecord] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return plays.filter { r in
            period.contains(r.at, now: now, calendar: calendar) && (q.isEmpty || MusicLibraryOrdering.matches(r.track, query: q))
        }
    }

    // MARK: timeline

    /// One row per play. Newest first or oldest first; "most played" puts the recordings played most first, each with its own plays together, newest first inside a recording.
    static func timeline(_ plays: [PlayRecord], order: Order) -> [PlayRecord] {
        switch order {
        case .newest: return plays.enumerated().sorted { a, b in a.element.at != b.element.at ? a.element.at > b.element.at : a.offset < b.offset }.map(\.element)
        case .oldest: return plays.enumerated().sorted { a, b in a.element.at != b.element.at ? a.element.at < b.element.at : a.offset > b.offset }.map(\.element)
        case .mostPlayed:
            var counts: [String: Int] = [:]
            for r in plays { counts[r.track.uid, default: 0] += 1 }
            return plays.enumerated().sorted { a, b in
                let x = counts[a.element.track.uid] ?? 0, y = counts[b.element.track.uid] ?? 0
                if x != y { return x > y }
                if a.element.track.uid != b.element.track.uid { return a.element.track.uid < b.element.track.uid }
                return a.element.at != b.element.at ? a.element.at > b.element.at : a.offset < b.offset
            }.map(\.element)
        }
    }

    // MARK: unique items

    /// One thing the person played: a recording, an album or an artist, with the recording that was played last, when, and how many plays it has in the period.
    struct Entry: Identifiable, Hashable, Sendable {
        var id: String
        var kind: Kind
        var title: String
        var subtitle: String
        var thumbnails: [MusicThumbnail]
        /// The recording played most recently under this entry: what "play again" starts.
        var track: MusicTrack
        var lastPlayed: Date
        var plays: Int
        /// The album or artist this entry stands for, for opening its page.
        var album: MusicAlbumRef?
        var artist: MusicArtistRef?
    }

    /// Identity of an album from a play: the provider and the album's own id. A play with no album id counts toward no album (a title alone never makes one).
    static func albumKey(_ t: MusicTrack) -> String? {
        guard let a = t.album, !a.id.isEmpty else { return nil }
        return MusicLibraryIdentity.shared.canonical(t.providerID + ":" + a.id)
    }
    /// Identity of an artist from a credit: the provider and the credit's own id. A credit with no id counts toward no artist (two artists with one name stay apart, and a bare name never joins them).
    static func artistKey(_ ref: MusicArtistRef, provider: String) -> String? { ref.id.isEmpty ? nil : MusicLibraryIdentity.shared.canonical(provider + ":" + ref.id) }

    static func unique(_ plays: [PlayRecord], kind: Kind, order: Order) -> [Entry] {
        var by: [String: Entry] = [:], seen: [String] = []
        func add(_ key: String, _ make: () -> Entry, _ r: PlayRecord) {
            if var e = by[key] {
                e.plays += 1
                if r.at > e.lastPlayed { e.lastPlayed = r.at; e.track = r.track }
                by[key] = e
            } else { by[key] = make(); seen.append(key) }
        }
        for r in plays {
            let t = r.track
            switch kind {
            case .all, .songs:
                add(t.uid, { Entry(id: t.uid, kind: .songs, title: t.shownTitle, subtitle: t.displayArtistLine, thumbnails: t.thumbnails, track: t, lastPlayed: r.at, plays: 1, album: t.album, artist: t.artists.first) }, r)
            case .albums:
                guard let key = albumKey(t), let a = t.album else { continue }
                add(key, { Entry(id: key, kind: .albums, title: a.title, subtitle: t.displayArtistLine, thumbnails: a.thumbnails.isEmpty ? t.thumbnails : a.thumbnails, track: t, lastPlayed: r.at, plays: 1, album: a, artist: t.artists.first) }, r)
            case .artists:
                for ref in t.artists {
                    guard let key = artistKey(ref, provider: t.providerID) else { continue }
                    add(key, { Entry(id: key, kind: .artists, title: ref.name, subtitle: "", thumbnails: t.thumbnails, track: t, lastPlayed: r.at, plays: 1, album: nil, artist: ref) }, r)
                }
            }
        }
        let list = seen.compactMap { by[$0] }
        switch order {
        case .newest: return list.sorted { $0.lastPlayed != $1.lastPlayed ? $0.lastPlayed > $1.lastPlayed : $0.id < $1.id }
        case .oldest: return list.sorted { $0.lastPlayed != $1.lastPlayed ? $0.lastPlayed < $1.lastPlayed : $0.id < $1.id }
        case .mostPlayed: return list.sorted { $0.plays != $1.plays ? $0.plays > $1.plays : ($0.lastPlayed != $1.lastPlayed ? $0.lastPlayed > $1.lastPlayed : $0.id < $1.id) }
        }
    }

    /// The plays behind each entry of `unique`, keyed by the entry's id, worked out in one pass (asking once per entry compared every entry with every play).
    static func playsByEntry(_ plays: [PlayRecord], kind: Kind) -> [String: [PlayRecord]] {
        var out: [String: [PlayRecord]] = [:]
        for r in plays {
            let t = r.track
            switch kind {
            case .all, .songs: out[t.uid, default: []].append(r)
            case .albums: if let key = albumKey(t) { out[key, default: []].append(r) }
            case .artists: for key in Set(t.artists.compactMap { artistKey($0, provider: t.providerID) }) { out[key, default: []].append(r) }          // once per play, even when an artist is credited twice
            }
        }
        return out
    }

    // MARK: grouping

    struct Heading: Equatable, Sendable { var key: String; var title: String }

    /// The heading a play belongs under, on the person's own calendar: Today, Yesterday, This Week (the five days before yesterday), Earlier This Month, then one heading per month.
    static func heading(for date: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> Heading {
        heading(for: date, now: now, calendar: calendar, monthTitle: { monthFormatter(calendar: calendar, locale: locale).string(from: $0) })
    }

    private static func monthFormatter(calendar: Calendar, locale: Locale) -> DateFormatter {
        let f = DateFormatter(); f.calendar = calendar; f.timeZone = calendar.timeZone; f.locale = locale; f.setLocalizedDateFormatFromTemplate("LLLL yyyy")
        return f
    }

    private static func heading(for date: Date, now: Date, calendar: Calendar, monthTitle: (Date) -> String) -> Heading {
        let today = calendar.startOfDay(for: now), day = calendar.startOfDay(for: date)
        let ago = calendar.dateComponents([.day], from: day, to: today).day ?? 0
        if ago <= 0 { return Heading(key: "today", title: Localized.string("Today")) }
        if ago == 1 { return Heading(key: "yesterday", title: Localized.string("Yesterday")) }
        if ago <= 6 { return Heading(key: "week", title: Localized.string("This Week")) }
        let a = calendar.dateComponents([.year, .month], from: date), b = calendar.dateComponents([.year, .month], from: now)
        if a.year == b.year && a.month == b.month { return Heading(key: "month", title: Localized.string("Earlier This Month")) }
        return Heading(key: "m-\(a.year ?? 0)-\(a.month ?? 0)", title: monthTitle(date))
    }

    /// Where each heading starts in a list already in time order: `(heading, first index)`. A list that is not in time order (most played) is not grouped.
    static func groups(dates: [Date], now: Date, calendar: Calendar = .current, locale: Locale = .current) -> [(heading: Heading, start: Int)] {
        var out: [(Heading, Int)] = []
        // One formatter for the whole list, and each month's title worked out once.
        let formatter = monthFormatter(calendar: calendar, locale: locale)
        var titles: [String: String] = [:]
        for (i, d) in dates.enumerated() {
            let h = heading(for: d, now: now, calendar: calendar) { date in
                let k = calendar.dateComponents([.year, .month], from: date)
                let key = "\(k.year ?? 0)-\(k.month ?? 0)"
                if let t = titles[key] { return t }
                let t = formatter.string(from: date); titles[key] = t; return t
            }
            if out.last?.0.key != h.key { out.append((h, i)) }
        }
        return out
    }
}
