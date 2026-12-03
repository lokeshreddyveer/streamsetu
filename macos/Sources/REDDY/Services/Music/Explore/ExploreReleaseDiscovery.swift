import Foundation

// Release discovery (Section 1.4): what a release is, when it came out, what kind it is, and which collections of releases can be made from a source's list without inventing anything.
// A release date is the date the source gives; an upcoming release is one the source lists with a future date. Nothing here estimates a date, calls a release a reissue unless its own title says so,
// or collapses two different release groups. The functions are pure: the loader passes in the source's list and the current time.

enum ExploreReleaseType: String, Sendable, Hashable { case album, single, ep, other }

/// An edition the title itself names. No source in use says which releases are reissues, so this is evidence from the title only.
enum ExploreReleaseEdition: String, Sendable, Hashable { case remaster, deluxe, reissue, anniversary, expanded

    /// The edition a title names, or nil. Words, not guesses: "Remastered", "Deluxe", "Reissue", "Anniversary Edition", "Expanded".
    static func named(in title: String) -> ExploreReleaseEdition? {
        let t = title.lowercased()
        if t.contains("remaster") { return .remaster }
        if t.contains("reissue") || t.contains("re-issue") { return .reissue }
        if t.contains("anniversary") { return .anniversary }
        if t.contains("deluxe") { return .deluxe }
        if t.contains("expanded") { return .expanded }
        return nil
    }
}

struct ExploreRelease: Hashable, Sendable {
    var releaseID: String
    var groupID: String
    var title: String
    var artist: String
    var artistIDs: [String]
    /// The date as the source gives it (yyyy-MM-dd, or less).
    var date: String
    var primaryType: String?
    var secondaryType: String?
    var tags: [String]
    var listens: Int
    var coverID: Int?
    var type: ExploreReleaseType
    var edition: ExploreReleaseEdition?
    /// How many releases of this group the list held (editions of one release group are one release here).
    var editions: Int = 1

    /// A date with its precision: a whole date is a day; a year and month is a month; a year is a year.
    enum Precision: Sendable { case day, month, year }
    var precision: Precision { date.count >= 10 ? .day : date.count >= 7 ? .month : .year }

    var coverURL: String? { coverID.map { "https://coverartarchive.org/release/\(releaseID)/\($0)-500.jpg" } }

    /// As an album that opens in the existing album page (the ListenBrainz provider reads a release by its MusicBrainz id).
    var album: MusicAlbum {
        var a = MusicAlbum(id: releaseID, providerID: ListenBrainzDiscoveryProvider.id, title: title, artists: artist.isEmpty ? [] : [MusicArtistRef(id: artistIDs.first ?? "", name: artist)],
                           thumbnails: coverURL.map { [MusicThumbnail(url: $0, width: 500, height: 500)] } ?? [], releaseDate: date, albumType: [primaryType, secondaryType, edition.map { $0.rawValue.capitalized }].compactMap { $0 }.joined(separator: " · "))
        a.listens = listens > 0 ? listens : nil
        return a
    }
}

enum ExploreReleaseFeed {
    static func parse(_ obj: Any?) -> [ExploreRelease] {
        ((obj as? [String: Any])?["payload"] as? [String: Any])?["releases"].flatMap { $0 as? [[String: Any]] }.map { rows in
            rows.compactMap { d -> ExploreRelease? in
                guard let release = d["release_mbid"] as? String, let title = (d["release_name"] as? String)?.trimmingCharacters(in: .whitespaces), !title.isEmpty, let date = d["release_date"] as? String, !date.isEmpty else { return nil }
                let primary = d["release_group_primary_type"] as? String, secondary = d["release_group_secondary_type"] as? String
                let type: ExploreReleaseType
                switch primary?.lowercased() { case "album"?: type = .album; case "single"?: type = .single; case "ep"?: type = .ep; default: type = .other }
                return ExploreRelease(releaseID: release, groupID: (d["release_group_mbid"] as? String) ?? release, title: title, artist: (d["artist_credit_name"] as? String) ?? "", artistIDs: (d["artist_mbids"] as? [String]) ?? [],
                                      date: date, primaryType: primary, secondaryType: secondary, tags: ((d["release_tags"] as? [String]) ?? []).map { $0.lowercased() }, listens: (d["listen_count"] as? Int) ?? 0,
                                      coverID: d["caa_id"] as? Int, type: type, edition: .named(in: title))
            }
        } ?? []
    }

    /// What makes a release distinct: its release group and its title as written. The same group listed again under the same title (another country's pressing, a re-listing) is one release, and the
    /// count of such listings is kept; a "Deluxe", "Remastered" or "Anniversary" edition has its own title, so it stays its own release, shown with its edition. Two groups are never merged.
    static func deduplicated(_ all: [ExploreRelease]) -> [ExploreRelease] {
        func key(_ r: ExploreRelease) -> String { r.groupID + "|" + r.title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).trimmingCharacters(in: .whitespaces) }
        var best: [String: ExploreRelease] = [:], order: [String] = [], seen: [String: Int] = [:]
        for r in all {
            let k = key(r)
            seen[k, default: 0] += 1
            guard let kept = best[k] else { best[k] = r; order.append(k); continue }
            if (r.coverID != nil && kept.coverID == nil) || ((r.coverID != nil) == (kept.coverID != nil) && r.listens > kept.listens) { best[k] = r }
        }
        return order.compactMap { k in best[k].map { var r = $0; r.editions = seen[k] ?? 1; return r } }
    }

    // MARK: dates (UTC days, as the sources give them)

    static let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    static func day(_ date: String) -> Date? {
        guard date.count >= 10 else { return nil }
        let f = DateFormatter(); f.calendar = calendar; f.timeZone = calendar.timeZone; f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f.date(from: String(date.prefix(10)))
    }

    /// Whole days from `now`'s day to the release's day: negative for the past, 0 for today, positive for the future. Nil when the source gave less than a day (the release is not placed in a day window).
    static func daysFromNow(_ r: ExploreRelease, now: Date) -> Int? {
        guard r.precision == .day, let d = day(r.date) else { return nil }
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: d).day
    }

    enum PastWindow: String, Sendable { case today, week, month }
    static func inWindow(_ r: ExploreRelease, _ w: PastWindow, now: Date) -> Bool {
        guard let n = daysFromNow(r, now: now) else { return false }
        switch w { case .today: return n == 0; case .week: return n <= 0 && n > -7; case .month: return n <= 0 && n > -30 }
    }

    enum FutureWindow: String, Sendable { case thisWeek, nextWeek, thisMonth, nextMonth, later }
    /// Calendar windows for announced releases: this week is the next seven days, next week the seven after; this month and next month are calendar months; later is beyond next month.
    static func inFuture(_ r: ExploreRelease, _ w: FutureWindow, now: Date) -> Bool {
        guard let n = daysFromNow(r, now: now), n > 0, let d = day(r.date) else { return false }
        let months = calendar.dateComponents([.month], from: calendar.date(from: calendar.dateComponents([.year, .month], from: now))!, to: calendar.date(from: calendar.dateComponents([.year, .month], from: d))!).month ?? 0
        switch w {
        case .thisWeek: return n <= 7
        case .nextWeek: return n > 7 && n <= 14
        case .thisMonth: return months == 0
        case .nextMonth: return months == 1
        case .later: return months >= 2
        }
    }

    /// Releases of one kind. A studio album is an album with no secondary type; compilations, live albums and soundtracks are albums with that secondary type (MusicBrainz's own classification).
    static func studioAlbums(_ all: [ExploreRelease]) -> [ExploreRelease] { all.filter { $0.type == .album && $0.secondaryType == nil } }
    static func bySecondary(_ all: [ExploreRelease], _ kind: String) -> [ExploreRelease] { all.filter { $0.secondaryType?.lowercased() == kind } }

    /// The tags that more than `minimum` releases carry, most common first: the genres of the list, read from it.
    static func genres(_ all: [ExploreRelease], minimum: Int, limit: Int) -> [String] {
        var counts: [String: Int] = [:]
        for r in all { for t in Set(r.tags) { counts[t, default: 0] += 1 } }
        return counts.filter { $0.value >= minimum }.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(limit).map(\.key)
    }
}
