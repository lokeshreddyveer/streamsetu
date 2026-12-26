import Testing
import Foundation
@testable import REDDY

@Suite struct YouTubeMusicPageCacheSingleFlightTests {
    private final class Counter: @unchecked Sendable {
        private let l = NSLock(); private var n = 0
        func bump() { l.withLock { n += 1 } }
        var value: Int { l.withLock { n } }
    }

    @Test func severalViewsAskingAtOnceShareOneRequest() async throws {
        let cache = YouTubeMusicPageCache()
        let calls = Counter()
        let results = try await withThrowingTaskGroup(of: [String].self) { g in
            for _ in 0..<5 { g.addTask { try await cache.load("home:") { calls.bump(); try await Task.sleep(nanoseconds: 100_000_000); return ["a", "b"] } } }
            var out: [[String]] = []
            for try await r in g { out.append(r) }
            return out
        }
        #expect(calls.value == 1)
        #expect(results.count == 5 && results.allSatisfy { $0 == ["a", "b"] })
        // and the answer is kept: a later ask does not build again
        _ = try await cache.load("home:") { calls.bump(); return ["x"] }
        #expect(calls.value == 1)
    }

    @Test func aFailedRequestIsNotKeptAndTheNextAskTriesAgain() async throws {
        let cache = YouTubeMusicPageCache()
        struct Boom: Error {}
        await #expect(throws: Boom.self) { try await cache.load("k", as: [String].self) { throw Boom() } }
        let v = try await cache.load("k") { ["ok"] }
        #expect(v == ["ok"])
    }
}
