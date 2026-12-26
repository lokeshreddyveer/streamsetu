import Testing
import Foundation
@testable import REDDY

@Suite("Refreshing Music's data on a schedule")
struct MusicRefreshPlanTests {
    private let now = ISO8601DateFormatter().date(from: "2026-11-28T12:00:00Z")!
    private func ctx(_ edit: (inout MusicRefreshPlan.Context) -> Void = { _ in }) -> MusicRefreshPlan.Context {
        var c = MusicRefreshPlan.Context(hours: 6, now: now, lastRun: nil); edit(&c); return c
    }
    private func ago(_ hours: Double) -> Date { now.addingTimeInterval(-hours * 3600) }

    @Test func theChoicesAreOffFourAndSixHoursAndSixIsTheDefault() {
        #expect(MusicRefreshPlan.choices == [0, 4, 6] && MusicRefreshPlan.defaultHours == 6)
        for odd in [nil, -1, 1, 5, 24, 99] { #expect(MusicRefreshPlan.hours(odd) == 6, "\(String(describing: odd))") }
        #expect(MusicRefreshPlan.hours(0) == 0 && MusicRefreshPlan.hours(4) == 4 && MusicRefreshPlan.hours(6) == 6)
    }

    @Test func neverRunBeforeRunsAtOnce() { #expect(MusicRefreshPlan.decide(ctx()) == .run(personal: true)) }

    @Test(arguments: [(0.1, false), (2.0, false), (3.5, false), (3.7, false), (3.9, true), (4.0, true), (4.1, true), (9.0, true)])
    func fourHoursMeansFourHours(_ hoursAgo: Double, _ due: Bool) {
        let d = MusicRefreshPlan.decide(ctx { $0.hours = 4; $0.lastRun = ago(hoursAgo) })
        #expect((d == .run(personal: true)) == due, "\(hoursAgo) h ago")
    }

    @Test(arguments: [(5.0, false), (5.8, true), (6.5, true)])
    func sixHoursMeansSixHours(_ hoursAgo: Double, _ due: Bool) {
        #expect((MusicRefreshPlan.decide(ctx { $0.lastRun = ago(hoursAgo) }) == .run(personal: true)) == due)
    }

    @Test func offMeansNothingEverRuns() {
        #expect(MusicRefreshPlan.decide(ctx { $0.hours = 0; $0.lastRun = ago(1000) }) == .skip("off"))
    }

    @Test func eachReasonToWaitIsHonouredAndNamed() {
        #expect(MusicRefreshPlan.decide(ctx { $0.gated = true }) == .skip("locked"))
        #expect(MusicRefreshPlan.decide(ctx { $0.offline = true }) == .skip("offline"))
        #expect(MusicRefreshPlan.decide(ctx { $0.constrained = true }) == .skip("metered or low power"))
        #expect(MusicRefreshPlan.decide(ctx { $0.playbackBusy = true }) == .skip("a song is starting"))
        #expect(MusicRefreshPlan.decide(ctx { $0.notSetUp = true }) == .skip("not set up"))
    }

    @Test func aPrivateSessionRefreshesOnlyPublicLists() {
        #expect(MusicRefreshPlan.decide(ctx { $0.privateSession = true }) == .run(personal: false))
    }

    @Test func aClockSetBackwardsDoesNotMakeItWaitForever() {
        // The last run is "in the future": the clock was wrong. It is treated as due, not as fresh.
        #expect(MusicRefreshPlan.decide(ctx { $0.lastRun = now.addingTimeInterval(3 * 86_400) }) == .run(personal: true))
    }

    @Test func nextDueIsOneIntervalAfterTheLastRun() {
        #expect(MusicRefreshPlan.nextDue(lastRun: ago(2), hours: 6, now: now) == now.addingTimeInterval(4 * 3600))
        #expect(MusicRefreshPlan.nextDue(lastRun: ago(10), hours: 6, now: now) == now)
        #expect(MusicRefreshPlan.nextDue(lastRun: nil, hours: 0, now: now) == nil)
    }

    @Test func theLanguagesWarmedAreTheChosenOnesThenTheCountrysEachOnce() throws {
        let telugu = try #require(MusicLanguage(rawValue: "telugu")), korean = try #require(MusicLanguage(rawValue: "korean"))
        let l = MusicRefreshPlan.languages(chosen: [korean, telugu, telugu, .latin], region: "in")
        #expect(l.first == korean && l.filter { $0 == telugu }.count == 1 && !l.contains(.latin) && Set(l).count == l.count && l.count <= 6)
        #expect(MusicRefreshPlan.languages(chosen: [], region: "").isEmpty, "no choice and no country: nothing to warm")
        #expect(MusicRefreshPlan.languages(chosen: [], region: "in").count == 3)
    }

    @Test func theSavedChoiceAndTimeSurviveAndBadValuesAreRepaired() {
        let d = UserDefaults.test(suiteName: "music.refresh.test.\(UUID().uuidString)")!
        #expect(MusicRefreshSettings.hours(d) == 6 && MusicRefreshSettings.lastRun(d) == nil)
        MusicRefreshSettings.setHours(4, d); MusicRefreshSettings.setLastRun(now, d)
        #expect(MusicRefreshSettings.hours(d) == 4 && MusicRefreshSettings.lastRun(d) == now)
        MusicRefreshSettings.setHours(17, d)
        #expect(MusicRefreshSettings.hours(d) == 6, "an unknown choice falls back to the default")
        d.set("junk", forKey: MusicRefreshSettings.hoursKey)
        #expect(MusicRefreshSettings.hours(d) == 6)
        MusicRefreshSettings.setLastRun(nil, d)
        #expect(MusicRefreshSettings.lastRun(d) == nil)
    }

    // MARK: the shared pools

    private func album(_ t: String) -> MusicAlbum { MusicAlbum(id: t, providerID: "p", title: t, artists: [], thumbnails: []) }

    @Test func aPoolIsKeptForSixHoursAndThenAskedAgain() async {
        let s = MusicFreshPoolStore()
        await s.set([album("A")], key: "p|telugu", now: now)
        let early = await s.pool("p|telugu", now: now.addingTimeInterval(5.9 * 3600)), late = await s.pool("p|telugu", now: now.addingTimeInterval(6.1 * 3600)), other = await s.pool("p|hindi", now: now)
        #expect(early?.count == 1 && late == nil && other == nil)
    }

    @Test func anEmptyPoolIsNeverKeptAndForgettingWorks() async {
        let s = MusicFreshPoolStore()
        await s.set([], key: "k", now: now)
        let empty = await s.count
        #expect(empty == 0)
        await s.set([album("A")], key: "k", now: now); await s.set([album("B")], key: "j", now: now)
        await s.forget("k")
        let k = await s.pool("k", now: now), j = await s.pool("j", now: now)
        #expect(k == nil && j != nil)
        await s.forgetAll()
        let n = await s.count
        #expect(n == 0)
    }

    @Test func theStoreStaysBounded() async {
        let s = MusicFreshPoolStore()
        for i in 0..<200 { await s.set([album("a\(i)")], key: "k\(i)", now: now.addingTimeInterval(Double(i))) }
        let n = await s.count, newest = await s.pool("k199", now: now.addingTimeInterval(200))
        #expect(n <= 41)
        #expect(newest != nil, "the newest stays")
    }
}
