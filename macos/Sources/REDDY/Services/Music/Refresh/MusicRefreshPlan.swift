import Foundation

/// When Music's data is refreshed on its own, and when it is left alone. Pure: the same facts give the same answer, so it is tested without a network.
enum MusicRefreshPlan {
    /// Off, every 4 hours, every 6 hours.
    static let choices = [0, 4, 6]
    static let defaultHours = 6
    /// How often the loop looks at the clock (what is due is decided each time; a run is never started twice inside its interval).
    static let checkEvery: TimeInterval = 15 * 60
    /// A refresh is due once this much of the interval has passed (the check is every quarter hour, so "6 hours" is 6 hours to within one check).
    static let dueFraction = 0.95

    static func hours(_ stored: Int?) -> Int { stored.flatMap { choices.contains($0) ? $0 : nil } ?? defaultHours }

    struct Context: Sendable, Equatable {
        var hours: Int
        var now: Date
        var lastRun: Date?
        var gated = false
        var offline = false
        /// A metered, cellular or data-saver link, or a Mac in low-power mode.
        var constrained = false
        /// A song is starting or buffering: the network is left to it.
        var playbackBusy = false
        var privateSession = false
        /// Nothing was ever set up (Music's first-run window is still open): there is nothing to refresh.
        var notSetUp = false
    }

    enum Decision: Equatable, Sendable {
        case skip(String)
        /// `personal` is false in a private session: only public lists are refreshed, nothing that is built from the person's listening.
        case run(personal: Bool)
    }

    static func decide(_ c: Context) -> Decision {
        if c.hours == 0 { return .skip("off") }
        if c.notSetUp { return .skip("not set up") }
        if c.gated { return .skip("locked") }
        if c.offline { return .skip("offline") }
        if c.constrained { return .skip("metered or low power") }
        if c.playbackBusy { return .skip("a song is starting") }
        if let last = c.lastRun, c.now.timeIntervalSince(last) >= 0, c.now.timeIntervalSince(last) < Double(c.hours) * 3600 * dueFraction { return .skip("fresh") }
        return .run(personal: !c.privateSession)
    }

    /// When the next refresh is due, for the Settings line.
    static func nextDue(lastRun: Date?, hours: Int, now: Date = Date()) -> Date? {
        guard hours > 0 else { return nil }
        return max(now, (lastRun ?? now).addingTimeInterval(Double(hours) * 3600))
    }

    /// The languages a refresh warms: the ones the person chose, then the chosen country's own, each once, at most `limit`.
    static func languages(chosen: [MusicLanguage], region: String, limit: Int = 6) -> [MusicLanguage] {
        var seen = Set<MusicLanguage>(), out: [MusicLanguage] = []
        for l in chosen + MusicCountryMusic.languages(region: region, chips: 3) where l != .latin && seen.insert(l).inserted { out.append(l) }
        return Array(out.prefix(limit))
    }
}

/// The saved choice and the time of the last refresh.
enum MusicRefreshSettings {
    static let hoursKey = "music.refresh.hours", lastKey = "music.refresh.lastRun"

    static func hours(_ d: UserDefaults = .standard) -> Int { MusicRefreshPlan.hours(d.object(forKey: hoursKey) as? Int) }
    static func setHours(_ h: Int, _ d: UserDefaults = .standard) { d.set(MusicRefreshPlan.hours(h), forKey: hoursKey) }
    static func lastRun(_ d: UserDefaults = .standard) -> Date? { (d.object(forKey: lastKey) as? Double).map { Date(timeIntervalSince1970: $0) } }
    static func setLastRun(_ at: Date?, _ d: UserDefaults = .standard) { if let at { d.set(at.timeIntervalSince1970, forKey: lastKey) } else { d.removeObject(forKey: lastKey) } }
}

/// The release pools of languages, kept for a few hours and shared by every page that shows them (a language page, Recently Added, Listen Now), so a page opens at once and a background
/// refresh has something to fill. Off unless a caller passes it: a test's hub never reads or writes it.
actor MusicFreshPoolStore {
    static let shared = MusicFreshPoolStore()
    static let lifetime: TimeInterval = 6 * 3600
    private var kept: [String: (at: Date, albums: [MusicAlbum])] = [:]
    private let limit = 40

    func pool(_ key: String, now: Date = Date()) -> [MusicAlbum]? {
        guard let k = kept[key], now.timeIntervalSince(k.at) < Self.lifetime, !k.albums.isEmpty else { return nil }
        return k.albums
    }

    func set(_ albums: [MusicAlbum], key: String, now: Date = Date()) {
        guard !albums.isEmpty else { return }
        kept[key] = (now, albums)
        if kept.count > limit, let oldest = kept.min(by: { $0.value.at < $1.value.at })?.key { kept[oldest] = nil }
    }

    func forget(_ key: String) { kept[key] = nil }
    func forgetAll() { kept = [:] }
    var count: Int { kept.count }
}
