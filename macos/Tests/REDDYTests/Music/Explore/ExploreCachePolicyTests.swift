import Testing
import Foundation
@testable import REDDY

@Suite("Explore: how long answers stay fresh")
struct ExploreCachePolicyTests {
    private let hour: TimeInterval = 3600, day: TimeInterval = 86_400

    @Test func theWindowsAreTheOnesTheOwnerSet() {
        #expect(ExploreCachePolicy.window(for: .dailyRegionalChart) == 4 * hour ... 6 * hour)
        #expect(ExploreCachePolicy.window(for: .trendingChart) == 1 * hour ... 3 * hour)
        #expect(ExploreCachePolicy.window(for: .newReleases) == 6 * hour ... 12 * hour)
        #expect(ExploreCachePolicy.window(for: .editorialCollection) == 12 * hour ... 24 * hour)
        #expect(ExploreCachePolicy.window(for: .genreMapping) == 7 * day ... 7 * day)
        #expect(ExploreCachePolicy.window(for: .supportedCountries) == 7 * day ... 7 * day)
        #expect(ExploreCachePolicy.window(for: .recordingMetadata).upperBound == 30 * day, "never longer than thirty days")
    }

    @Test func aLifetimeIsInsideItsWindowAndStableForAKey() {
        for kind in ExploreDataKind.allCases {
            let w = ExploreCachePolicy.window(for: kind)
            for key in ["in", "us", "telugu|in", "x"] {
                let a = ExploreCachePolicy.lifetime(for: kind, key: key), b = ExploreCachePolicy.lifetime(for: kind, key: key)
                #expect(a == b, "\(kind) \(key): not stable")
                #expect(w.contains(a), "\(kind) \(key): \(a) outside \(w)")
            }
        }
    }

    @Test func manyKeysDoNotAllExpireAtOneMoment() {
        let lifetimes = Set((0..<200).map { ExploreCachePolicy.lifetime(for: .dailyRegionalChart, key: "country-\($0)") })
        #expect(lifetimes.count > 100, "only \(lifetimes.count) different lifetimes for 200 countries")
    }

    @Test func aSourceThatNamesItsNextPublicationIsAskedAgainThen() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let next = now.addingTimeInterval(2 * hour)
        let life = ExploreCachePolicy.lifetime(for: .weeklyChart, key: "k", fetchedAt: now, nextPublication: next)
        #expect(life == 2 * hour + 5 * 60, "until a little after the publication")
        let far = ExploreCachePolicy.lifetime(for: .weeklyChart, key: "k", fetchedAt: now, nextPublication: now.addingTimeInterval(6 * day))
        #expect(far == ExploreCachePolicy.window(for: .weeklyChart).upperBound, "a date far away does not keep an answer for days")
        let past = ExploreCachePolicy.lifetime(for: .weeklyChart, key: "k", fetchedAt: now, nextPublication: now.addingTimeInterval(-hour))
        #expect(ExploreCachePolicy.window(for: .weeklyChart).contains(past), "a date already past is ignored")
    }

    @Test func freshnessEndsAtTheLifetimeAndNeverComesFromTheFuture() {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        let life = ExploreCachePolicy.lifetime(for: .newReleases, key: "k")
        #expect(ExploreCachePolicy.isFresh(fetchedAt: t, now: t.addingTimeInterval(life - 1), kind: .newReleases, key: "k"))
        #expect(!ExploreCachePolicy.isFresh(fetchedAt: t, now: t.addingTimeInterval(life), kind: .newReleases, key: "k"))
        #expect(!ExploreCachePolicy.isFresh(fetchedAt: t.addingTimeInterval(60), now: t, kind: .newReleases, key: "k"), "a clock that moved back is not trusted")
    }

    @Test func aFailedRequestWaitsLongerEachTimeUpToHalfAnHour() {
        #expect(ExploreCachePolicy.failureWait(afterFailures: 0) == 0)
        let waits = (1...8).map { ExploreCachePolicy.failureWait(afterFailures: $0) }
        #expect(waits == [120, 240, 480, 960, 1800, 1800, 1800, 1800])
        #expect(ExploreCachePolicy.failureWait(afterFailures: 1_000_000) == 1800, "a huge count does not overflow")
    }

    @Test func theHashIsTheSameOnEveryRun() {
        #expect(ExploreCachePolicy.stableHash("explore") == ExploreCachePolicy.stableHash("explore"))
        #expect(ExploreCachePolicy.stableHash("a") != ExploreCachePolicy.stableHash("b"))
        #expect(ExploreCachePolicy.stableHash("") == 0xcbf29ce484222325, "FNV-1a of nothing is its offset")
    }
}
