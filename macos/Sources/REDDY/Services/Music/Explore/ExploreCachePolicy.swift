import Foundation

/// How long what Explore asked of a source stays fresh: each kind of data has its own window, and a source that publishes on a schedule is asked again at its next publication,
/// not on a fixed timer. The windows are targets to tune against measurements, not facts about any source.
enum ExploreDataKind: String, CaseIterable, Codable, Sendable {
    case dailyRegionalChart, trendingChart, weeklyChart, newReleases, editorialCollection, genreMapping, supportedCountries, recordingMetadata, providerCapabilities, catalogue
}

enum ExploreCachePolicy {
    private static let hour: TimeInterval = 3600, day: TimeInterval = 86_400

    /// The range a lifetime is chosen from, in seconds.
    static func window(for kind: ExploreDataKind) -> ClosedRange<TimeInterval> {
        switch kind {
        case .dailyRegionalChart: 4 * hour ... 6 * hour
        case .trendingChart: 1 * hour ... 3 * hour
        case .weeklyChart: 6 * hour ... 12 * hour             // when the provider names its next update, that date is used instead
        case .newReleases: 6 * hour ... 12 * hour
        case .editorialCollection: 12 * hour ... 24 * hour
        case .genreMapping: 7 * day ... 7 * day
        case .supportedCountries: 7 * day ... 7 * day
        case .recordingMetadata: 7 * day ... 30 * day          // never longer than 30 days
        case .providerCapabilities: 1 * day ... 3 * day
        case .catalogue: 1 * day ... 3 * day
        }
    }

    /// How long a stored answer lives. Inside the window, a stable value picked from the key: many answers made at one moment (the countries of a chart shelf) do not all expire at one moment.
    /// `nextPublication` is when the provider publishes next, if it says; the answer then lives until a short while after it.
    static func lifetime(for kind: ExploreDataKind, key: String, fetchedAt: Date = Date(), nextPublication: Date? = nil) -> TimeInterval {
        let w = window(for: kind)
        if let next = nextPublication, next > fetchedAt {
            let untilNext = next.timeIntervalSince(fetchedAt) + 5 * 60
            return min(max(untilNext, 5 * 60), w.upperBound)
        }
        guard w.upperBound > w.lowerBound else { return w.lowerBound }
        let fraction = Double(stableHash(key) % 10_000) / 10_000
        return w.lowerBound + (w.upperBound - w.lowerBound) * fraction
    }

    static func isFresh(fetchedAt: Date, now: Date = Date(), kind: ExploreDataKind, key: String, nextPublication: Date? = nil) -> Bool {
        let age = now.timeIntervalSince(fetchedAt)
        return age >= 0 && age < lifetime(for: kind, key: key, fetchedAt: fetchedAt, nextPublication: nextPublication)
    }

    // MARK: failures

    static let firstFailureWait: TimeInterval = 120
    static let longestFailureWait: TimeInterval = 30 * 60

    /// How long a failed request is not repeated: two minutes, doubling with each failure in a row, at most half an hour.
    static func failureWait(afterFailures n: Int) -> TimeInterval {
        guard n > 0 else { return 0 }
        return min(firstFailureWait * pow(2, Double(min(n, 20) - 1)), longestFailureWait)
    }

    /// FNV-1a: the same key gives the same number on every run (Swift's own hashing changes from run to run).
    static func stableHash(_ s: String) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return h
    }
}
