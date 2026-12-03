import Testing
import Foundation
@testable import REDDY

/// The two address families, in the worst situations: one refused, one hanging, one broken, both refused, a flapping network, many lookups at once, a lookup cancelled half way.
struct YouTubeNetworkPathTests {
    private static let ok = #"{"playabilityStatus":{"status":"OK"},"streamingData":{}}"#
    private static let bot = #"{"playabilityStatus":{"status":"LOGIN_REQUIRED","reason":"Sign in to confirm you're not a bot"}}"#
    private static let age = #"{"playabilityStatus":{"status":"LOGIN_REQUIRED","reason":"Sign in to confirm your age"}}"#
    private static let unplayable = #"{"playabilityStatus":{"status":"UNPLAYABLE","reason":"Video unavailable"}}"#
    private static func response(_ json: String) -> YTMResponse { YTMResponse(root: (try? JSONSerialization.jsonObject(with: Data(json.utf8))) ?? [:]) }
    private struct Boom: Error {}

    /// What each family does when asked.
    private enum Mode: Sendable { case ok, bot, age, unplayable, fail, hang }

    private final class Rig: @unchecked Sendable {
        let lock = NSLock()
        var modes: [IPFamily: Mode]
        private(set) var asked: [IPFamily] = []
        private(set) var cancelledWhileHanging = 0
        var cancelled: Int { lock.withLock { cancelledWhileHanging } }
        init(v4: Mode, v6: Mode) { modes = [.v4: v4, .v6: v6] }
        func set(_ f: IPFamily, _ m: Mode) { lock.withLock { modes[f] = m } }
        var count: Int { lock.withLock { asked.count } }
        var families: [IPFamily] { lock.withLock { asked } }
        func call() async throws -> YTMResponse {
            guard let f = YouTubeNetworkPath.forced else { throw Boom() }          // a call must always be made over a named family
            let m = lock.withLock { asked.append(f); return modes[f] ?? .ok }
            switch m {
            case .ok: return YouTubeNetworkPathTests.response(YouTubeNetworkPathTests.ok)
            case .bot: return YouTubeNetworkPathTests.response(YouTubeNetworkPathTests.bot)
            case .age: return YouTubeNetworkPathTests.response(YouTubeNetworkPathTests.age)
            case .unplayable: return YouTubeNetworkPathTests.response(YouTubeNetworkPathTests.unplayable)
            case .fail: throw Boom()
            case .hang:
                do { try await Task.sleep(nanoseconds: 60 * 1_000_000_000) } catch { lock.withLock { cancelledWhileHanging += 1 } ; throw error }
                return YouTubeNetworkPathTests.response(YouTubeNetworkPathTests.ok)
            }
        }
    }

    private func path(_ preferred: IPFamily = .v4) -> YouTubeNetworkPath { YouTubeNetworkPath(preferred: preferred, firstTryTimeout: 0.3) }

    @Test func theWorkingFirstFamilyIsAskedOnce() async {
        let rig = Rig(v4: .ok, v6: .bot), p = path()
        let a = await p.run { try await rig.call() }
        #expect(a.family == .v4 && a.requests == 1 && rig.families == [.v4] && !a.refusedEverywhere)
    }

    @Test func aRefusedFirstFamilyHandsOverToTheOtherAndTheOtherIsRemembered() async {
        let rig = Rig(v4: .bot, v6: .ok), p = path()
        let a = await p.run { try await rig.call() }
        #expect(a.family == .v6 && a.requests == 2 && !a.refusedEverywhere && p.preferred == .v6)
        let b = await p.run { try await rig.call() }          // the next lookup starts where it last worked
        #expect(b.family == .v6 && b.requests == 1 && rig.families == [.v4, .v6, .v6])
    }

    @Test func bothRefusedIsAnIPLevelBlock() async {
        let rig = Rig(v4: .bot, v6: .bot), p = path()
        let a = await p.run { try await rig.call() }
        #expect(a.family == nil && a.refusedEverywhere && a.requests == 2 && a.response != nil)
        #expect(p.preferred == .v4)          // nothing worked, so nothing is remembered
    }

    @Test(.timeLimit(.minutes(1)))
    func aFamilyThatNeverAnswersDoesNotHoldUpTheOther() async {
        let rig = Rig(v4: .hang, v6: .ok), p = path()
        let started = Date()
        let a = await p.run { try await rig.call() }
        #expect(a.family == .v6 && p.preferred == .v6)
        #expect(Date().timeIntervalSince(started) < 40)          // the hang is 60 s; a lookup that waited for it would be over that. The margin is wide because the full suite runs thousands of tests at once
        // and the hanging request was let go, not left running. The cancelled request notices that on its own task, a moment after the lookup has returned, so the count is waited for
        // (until it is seen, bounded by the 60 s the hang itself would last) instead of read at the instant the lookup returns: under a loaded test run that instant can come first.
        let deadline = Date().addingTimeInterval(30)
        while rig.cancelled == 0, Date() < deadline { try? await Task.sleep(nanoseconds: 5_000_000) }
        #expect(rig.cancelled == 1)
    }

    @Test func aFamilyThatFailsAtOnceHandsOver() async {
        let rig = Rig(v4: .fail, v6: .ok), p = path()
        let a = await p.run { try await rig.call() }
        #expect(a.family == .v6 && a.requests == 2)
    }

    @Test func aPreferredFamilyThatBreaksLaterFallsBackToTheFirstAgain() async {
        let rig = Rig(v4: .bot, v6: .ok), p = path()
        _ = await p.run { try await rig.call() }
        #expect(p.preferred == .v6)
        rig.set(.v6, .fail); rig.set(.v4, .ok)          // the network changed under it
        let a = await p.run { try await rig.call() }
        #expect(a.family == .v4 && p.preferred == .v4 && a.requests == 2)
    }

    @Test func noFamilyAnsweringIsNotABlockOnlyAFailure() async {
        let rig = Rig(v4: .fail, v6: .fail), p = path()
        let a = await p.run { try await rig.call() }
        #expect(a.response == nil && a.family == nil && !a.refusedEverywhere && a.requests == 2)
    }

    @Test func oneRefusalAndOneFailureIsNotAnIPLevelBlockEither() async {
        let r1 = Rig(v4: .bot, v6: .fail), r2 = Rig(v4: .fail, v6: .bot)
        let a = await path().run { try await r1.call() }, b = await path().run { try await r2.call() }
        #expect(!a.refusedEverywhere && !b.refusedEverywhere)
        #expect(a.response != nil && b.response != nil)          // the refusal that did come is still handed back to be read
    }

    @Test func ordinaryRefusalsAreAnswersNotReasonsToTryTheOtherFamily() async {
        for mode in [Mode.age, .unplayable] {
            let rig = Rig(v4: mode, v6: .ok), p = path()
            let a = await p.run { try await rig.call() }
            #expect(a.family == .v4 && a.requests == 1 && p.preferred == .v4, "\(mode)")
        }
    }

    @Test func aFlappingNetworkNeverCostsMoreThanTwoRequestsALookup() async {
        let rig = Rig(v4: .bot, v6: .bot), p = path()
        var worst = 0, wins = 0
        for i in 0..<60 {
            rig.set(.v4, i % 3 == 0 ? .ok : (i % 3 == 1 ? .bot : .fail)); rig.set(.v6, i % 2 == 0 ? .bot : .ok)
            let before = rig.count
            let a = await p.run { try await rig.call() }
            worst = max(worst, rig.count - before); if a.family != nil { wins += 1 }
        }
        #expect(worst <= 2)
        #expect(wins > 0 && p.switches >= 2)
    }

    @Test(.timeLimit(.minutes(1)))
    func hundredsOfLookupsAtOnceStayBounded() async {
        let rig = Rig(v4: .bot, v6: .ok), p = path()
        let results = await withTaskGroup(of: IPFamily?.self) { g -> [IPFamily?] in
            for _ in 0..<300 { g.addTask { await p.run { try await rig.call() }.family } }
            var out: [IPFamily?] = []; for await f in g { out.append(f) }; return out
        }
        #expect(results.allSatisfy { $0 == .v6 })
        #expect(rig.count <= 600)          // two requests a lookup at the very worst
        #expect(p.preferred == .v6)
    }

    @Test(.timeLimit(.minutes(1)))
    func aCancelledLookupLetsGoOfBothRequests() async {
        let rig = Rig(v4: .hang, v6: .hang), p = YouTubeNetworkPath(preferred: .v4, firstTryTimeout: 30)
        let t = Task { await p.run { try await rig.call() } }
        try? await Task.sleep(nanoseconds: 100_000_000)
        t.cancel()
        let a = await t.value
        #expect(a.family == nil && a.response == nil)
        try? await Task.sleep(nanoseconds: 200_000_000)
        #expect(rig.cancelledWhileHanging >= 1)
        #expect(rig.count <= 2)
    }

    @Test func theFamilyIsOnlyNamedInsideTheCall() async {
        #expect(YouTubeNetworkPath.forced == nil)
        let rig = Rig(v4: .ok, v6: .ok)
        _ = await path().run { try await rig.call() }
        #expect(YouTubeNetworkPath.forced == nil)
    }

    @Test func bothFamiliesNeverWorkingDoesNotLoopForever() async {
        let rig = Rig(v4: .hang, v6: .hang), p = path()
        let started = Date()
        let a = await p.run { try await rig.call() }
        #expect(a.response == nil && a.requests == 2)
        #expect(Date().timeIntervalSince(started) < 40)          // two first-try timeouts of 0.3 s, not the 60 s hang (wide margin: the full suite loads the machine)
    }
}

extension YouTubeNetworkPathTests {
    @Test func onceBothFamiliesAreKnownRefusedTheNextClientIsAskedOnce() async {
        let rig = Rig(v4: .bot, v6: .bot), p = path()
        let first = await p.run { try await rig.call() }
        #expect(first.refusedEverywhere && first.requests == 2)
        let next = await p.run(bothFamilies: false) { try await rig.call() }
        #expect(next.requests == 1 && next.refusedEverywhere && rig.count == 3)
        // and a working family is still used straight away when the flag is off
        let ok = Rig(v4: .ok, v6: .bot)
        let a = await p.run(bothFamilies: false) { try await ok.call() }
        #expect(a.family == .v4 && a.requests == 1)
    }
}
