import Foundation

/// How far back "new" reaches. A window is real only where a source dates its releases to the day: JioSaavn (the Indian languages) and ListenBrainz (every language, by the writing system of its titles).
/// A release dated to the month or the year only is never claimed for a window it might not belong to.
enum MusicNewWindow: String, CaseIterable, Sendable, Hashable {
    case week, month, quarter, year

    var days: Int { switch self { case .week: 7; case .month: 30; case .quarter: 90; case .year: 365 } }
    var title: String {
        switch self {
        case .week: Localized.string("This week")
        case .month: Localized.string("This month")
        case .quarter: Localized.string("3 months")
        case .year: Localized.string("This year")
        }
    }
}

enum MusicReleaseDate {
    /// How exactly a release is dated.
    enum Precision: Int, Comparable, Sendable { case year = 0, month, day
        static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }
    struct Parsed: Equatable, Sendable { var start: Date; var end: Date; var precision: Precision }

    /// All dates are read and compared in UTC, so the same release is in the same window wherever the person is.
    static let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()

    /// "2026-11-19", "2026-11", "2026", or a full timestamp ("2026-11-19T10:00:00Z"). Anything else, or a date that does not exist, is nil.
    static func parse(_ raw: String?) -> Parsed? {
        guard let t = raw?.trimmingCharacters(in: .whitespacesAndNewlines), t.count >= 4, t.count <= 40 else { return nil }
        let parts = t.prefix(10).split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard let y = Int(parts[0]), parts[0].count == 4, (1900...2200).contains(y) else { return nil }
        func make(_ y: Int, _ m: Int, _ d: Int) -> Date? {
            var c = DateComponents(); c.year = y; c.month = m; c.day = d
            guard let date = calendar.date(from: c), calendar.component(.month, from: date) == m else { return nil }          // 2026-02-31 is not a date
            return date
        }
        if parts.count == 1 || (parts.count == 2 && parts[1].isEmpty) {
            guard let s = make(y, 1, 1), let e = make(y, 12, 31) else { return nil }
            return Parsed(start: s, end: e, precision: .year)
        }
        guard let m = Int(parts[1]), (1...12).contains(m) else { return nil }
        if parts.count == 2 {
            guard let s = make(y, m, 1), let e = calendar.date(byAdding: DateComponents(month: 1, day: -1), to: s) else { return nil }
            return Parsed(start: s, end: e, precision: .month)
        }
        guard parts.count == 3, let d = Int(parts[2]), (1...31).contains(d), let date = make(y, m, d) else { return nil }
        return Parsed(start: date, end: date, precision: .day)
    }

    /// Whether a release belongs in a window. A day is judged exactly (a release dated tomorrow still counts: time zones). A month counts only when all of it lies after the window began, so a release dated
    /// "2026-11" is never shown under "This week" (its first day is older than a week) but is under "This month" once the month began less than 30 days ago. A year counts under "This year" only, and only for the current calendar year.
    static func isWithin(_ raw: String?, _ w: MusicNewWindow, now: Date = Date()) -> Bool {
        guard let p = parse(raw) else { return false }
        let from = now.addingTimeInterval(-Double(w.days) * 86_400), until = now.addingTimeInterval(86_400)
        switch p.precision {
        case .day: return p.start >= calendar.startOfDay(for: from) && p.start <= until
        case .month: return p.start >= calendar.startOfDay(for: from) && p.start <= until          // the whole month lies after the window began (the current month counts: it cannot be dated later than today)
        case .year: return w == .year && calendar.component(.year, from: p.start) == calendar.component(.year, from: now)
        }
    }

    /// Newest first; at the same moment the more exactly dated one first. Undated releases sort last.
    static func sortKey(_ raw: String?) -> (Double, Int) {
        guard let p = parse(raw) else { return (-.infinity, 0) }
        return (p.end.timeIntervalSince1970, p.precision.rawValue)
    }
}

/// The releases a language's page offers under "New releases": every source's albums in one list, each once, newest first, and the window that shows them.
enum MusicFreshPool {
    private static func key(_ a: MusicAlbum) -> String {
        let title = MusicText.normalize(MusicCandidateRules.cleanTitle(a.title))
        return title + "|" + MusicText.normalize(a.artists.first?.name ?? "")
    }

    /// Lists merged by title and first artist: the copy with the more exact date is kept, and the result is newest first.
    static func merge(_ lists: [[MusicAlbum]]) -> [MusicAlbum] {
        var byKey: [String: MusicAlbum] = [:]
        var order: [String] = []
        for a in lists.joined() where !a.title.isEmpty {
            let k = key(a)
            if let have = byKey[k] {
                let better = (MusicReleaseDate.parse(a.releaseDate)?.precision ?? .year) > (MusicReleaseDate.parse(have.releaseDate)?.precision ?? .year) && MusicReleaseDate.parse(a.releaseDate) != nil
                if better { byKey[k] = a }
            } else { byKey[k] = a; order.append(k) }
        }
        return order.compactMap { byKey[$0] }.sorted { x, y in
            let a = MusicReleaseDate.sortKey(x.releaseDate), b = MusicReleaseDate.sortKey(y.releaseDate)
            return a.0 != b.0 ? a.0 > b.0 : a.1 > b.1
        }
    }

    static func releases(_ pool: [MusicAlbum], in w: MusicNewWindow, now: Date = Date()) -> [MusicAlbum] {
        pool.filter { MusicReleaseDate.isWithin($0.releaseDate, w, now: now) }
    }

    /// The narrowest window that holds at least `minimum` releases (a week with two releases is not worth opening on), else the widest one.
    static func defaultWindow(_ pool: [MusicAlbum], now: Date = Date(), minimum: Int = 3) -> MusicNewWindow {
        MusicNewWindow.allCases.first { releases(pool, in: $0, now: now).count >= minimum } ?? .year
    }
}

/// The sources that date their releases. Each answers on its own; one failing never costs the others.
struct MusicFreshReleases: Sendable {
    var http: MusicHTTP = MusicHTTP()

    struct Release: Sendable, Equatable { var title: String; var artist: String; var date: String }

    /// JioSaavn's newest albums in one language: dated to the day, and already that language's.
    func jioSaavn(_ l: MusicLanguage) async throws -> [MusicAlbum] {
        guard let code = l.jioSaavnCode else { return [] }
        let launch = try await JioSaavnProvider(http: http).launchData(languages: [code])
        return JioSaavnDiscoveryProvider.newAlbums(in: launch, languages: [l])
    }

    /// ListenBrainz's fresh releases of the last `days` days (every language together, the newest first).
    func listenBrainz(days: Int = 90) async throws -> [Release] {
        let data = try await http.get(URL(string: "https://api.listenbrainz.org/1/explore/fresh-releases/")!,
                                      query: ["days": String(max(1, min(days, 90))), "sort": "release_date", "past": "true", "future": "false"])
        return Self.parseListenBrainz(data)
    }

    static func parseListenBrainz(_ data: Data) -> [Release] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let rows = (root["payload"] as? [String: Any])?["releases"] as? [[String: Any]] else { return [] }
        return rows.compactMap { r in
            guard let t = (r["release_name"] as? String)?.trimmingCharacters(in: .whitespaces), !t.isEmpty, t.count <= 200,
                  let a = (r["artist_credit_name"] as? String)?.trimmingCharacters(in: .whitespaces), !a.isEmpty, a.count <= 200,
                  let d = r["release_date"] as? String, MusicReleaseDate.parse(d) != nil else { return nil }
            return Release(title: t, artist: a, date: String(d.prefix(10)))
        }
    }
}
