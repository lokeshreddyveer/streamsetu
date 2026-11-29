import Testing
import Foundation
@testable import REDDY

/// Listen Now on the person's REAL listening history (read-only: the history file is read once and nothing is written back, nothing is sent anywhere), in the best, a moderate and the worst shapes it can take: the whole
/// history, the same history cut down to a short one, only the last days, one artist, one song, and a history in the future. Off unless STREAMSETU_LIVE_HOME=1. Prints counts and shelf names, never a song or an artist.
private enum HomeLive {
    static let on = ProcessInfo.processInfo.environment["STREAMSETU_LIVE_HOME"] != nil
    static let historyURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/REDDY/Music/history.json")

    static let history: [PlayRecord] = {
        struct Envelope: Decodable { var value: [PlayRecord] }
        guard let data = try? Data(contentsOf: historyURL) else { return [] }
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        return ((try? d.decode(Envelope.self, from: data))?.value ?? (try? d.decode([PlayRecord].self, from: data)) ?? []).sorted { $0.at > $1.at }
    }()

    /// Plays that really shape the taste (at least half the song heard): a history of quick skips has few of them, and the page is built from those.
    static func counted(_ h: [PlayRecord]) -> Int { h.filter { HomeTaste.shapesTaste($0, now: Date()) }.count }

    static func signals(_ h: [PlayRecord]) -> HomeSignals { var s = HomeSignals(); s.history = h; s.allHistory = h; return s }

    static func compose(_ h: [PlayRecord], seed: UInt64 = 1, now: Date = Date()) -> HomeFeed {
        var c = HomePersona.ctx(seed: seed); c.now = now
        return HomeEngine.compose(signals(h), ctx: c)
    }

    /// What every page, however short the history, must keep to.
    static func invariants(_ f: HomeFeed, _ label: String) {
        let shelves = f.sections.filter { $0.kind != .graph }
        #expect(shelves.allSatisfy { !$0.items.isEmpty && !$0.title.isEmpty }, "\(label): an empty or untitled shelf")
        #expect(shelves.allSatisfy { Set($0.items.map(\.id)).count == $0.items.count }, "\(label): a shelf repeats an item")
        let ids = f.sections.map(\.id)
        #expect(Set(ids).count == ids.count, "\(label): a shelf twice")
        // nothing on two shelves
        var seen = Set<String>(); var clash = 0
        for s in shelves where s.kind != .because { for i in s.items { if !seen.insert(i.id).inserted { clash += 1 } } }
        #expect(clash == 0, "\(label): \(clash) items on two shelves")
        #expect(f.continueItems.count <= HomeEngine.continueLimit)
        if let h = f.hero { #expect(!h.item.thumbnails.isEmpty, "\(label): a hero without a picture") }
    }

    static func summary(_ f: HomeFeed) -> String { "mode \(f.mode.rawValue), hero \(f.hero == nil ? "no" : "yes"), shelves \(f.sections.filter { $0.kind != .graph }.map { "\($0.id)=\($0.items.count)" }.joined(separator: " "))" }
}

@Suite("Listen Now on the real history, live", .serialized, .enabled(if: HomeLive.on))
struct HomeListenNowLiveTests {
    private var all: [PlayRecord] { HomeLive.history }

    @Test func theHistoryIsReadable() throws {
        guard !all.isEmpty else { print("LIVE skipped: " + "no history file at \(HomeLive.historyURL.path)"); return }
        let artists = Set(all.compactMap { $0.track.artists.first?.name })
        let span = (all.first?.at.timeIntervalSince(all.last!.at) ?? 0) / 86_400
        print("LIVE history: \(all.count) plays, \(artists.count) artists, \(Int(span)) days, \(all.filter { HomeTaste.counts($0) }.count) counted")
        #expect(all.count >= 10)
    }

    // MARK: better: the whole history

    @Test func theWholeHistoryGivesARichPage() throws {
        guard all.count >= 30 else { print("LIVE skipped: " + "not enough data"); return }
        let t = Date(); let f = HomeLive.compose(all)
        print("LIVE whole (\(Int(Date().timeIntervalSince(t) * 1000)) ms): \(HomeLive.summary(f))")
        HomeLive.invariants(f, "whole")
        let n = HomeLive.counted(all)
        print("LIVE counted plays: \(n) of \(all.count)")
        if n >= 3 { #expect(f.hero != nil && !f.continueItems.isEmpty) }
        let shelves = f.sections.filter { $0.kind != .graph }.count
        if n >= 30 { #expect(shelves >= 4, "\(n) counted plays but \(shelves) shelves") } else if n >= 8 { #expect(shelves >= 2, "\(n) counted plays but \(shelves) shelves") }
        #expect(f.sections.contains { $0.id == "recentArtists" } || !all.contains { $0.at > Date().addingTimeInterval(-14 * 86_400) && HomeTaste.counts($0) })
        if n >= 5 { #expect(f.sections.contains { $0.id == "recentlyPlayed" } || f.continueItems.count >= n, "recently played missing: \(f.hidden.filter { $0.hasPrefix("recentlyPlayed") })") }
    }

    @Test func composingTakesMillisecondsEvenForTheWholeHistory() throws {
        guard all.count >= 30 else { print("LIVE skipped: " + "not enough data"); return }
        let t = Date()
        for seed in 1...20 { _ = HomeLive.compose(all, seed: UInt64(seed)) }
        let each = Date().timeIntervalSince(t) / 20
        print("LIVE compose time: \(Int(each * 1000)) ms each over 20 seeds")
        #expect(each < 1.0, "\(each) s each")
    }

    @Test func eachVisitDrawsDifferentSongsFromTheSameHistory() throws {
        guard HomeLive.counted(all) >= 12 else { print("LIVE skipped: " + "fewer than 12 counted plays"); return }
        let pages = (1...6).map { HomeLive.compose(all, seed: UInt64($0)) }
        let firsts = pages.compactMap { $0.sections.first(where: { $0.kind == .quickPicks })?.items.map(\.id) }
        print("LIVE variety: \(Set(firsts.map { $0.joined(separator: ",") }).count) different Quick picks in \(firsts.count) visits")
        #expect(Set(firsts.map { $0.joined(separator: ",") }).count >= 2 || firsts.count < 2)
        #expect(pages.allSatisfy { $0.mode == .full || HomeLive.counted(all) < HomeEngine.lightListenerPlays })
    }

    @Test func theSameVisitIsTheSamePage() throws {
        guard all.count >= 30 else { print("LIVE skipped: " + "not enough data"); return }
        let a = HomeLive.compose(all, seed: 77), b = HomeLive.compose(all, seed: 77)
        #expect(a.sections.map(\.id) == b.sections.map(\.id) && a.sections.map { $0.items.map(\.id) } == b.sections.map { $0.items.map(\.id) })
    }

    // MARK: moderate: a shorter history, cut from the real one

    @Test(arguments: [3, 6, 10, 15, 25, 40, 80])
    func theLastNPlaysGiveAPageNotAnEmptyOne(_ n: Int) throws {
        guard all.count >= n else { print("LIVE skipped: " + "not enough data"); return }
        let f = HomeLive.compose(Array(all.prefix(n)))
        print("LIVE last \(n): \(HomeLive.summary(f))")
        HomeLive.invariants(f, "last \(n)")
        let c = HomeLive.counted(Array(all.prefix(n)))
        print("LIVE last \(n): \(c) of them counted")
        // A page needs plays that were really listened to; skipped ones give nothing, so what is asked of the page follows the counted plays.
        if c >= 3 { #expect(f.hero != nil && !f.continueItems.isEmpty, "last \(n) (\(c) counted)") }
        if c >= 5 { #expect(!f.sections.filter { $0.kind != .graph }.isEmpty, "last \(n): no shelf at all (\(f.hidden.prefix(6)))") }
        if c == 0 { #expect(f.mode == .newUser) }
    }

    @Test func onlyTheLastWeekStillGivesAPage() throws {
        let week = all.filter { $0.at > Date().addingTimeInterval(-7 * 86_400) }
        guard HomeLive.counted(week) >= 8 else { print("LIVE skipped: " + "fewer than 8 counted plays in the last week"); return }
        let f = HomeLive.compose(week)
        print("LIVE last week (\(week.count) plays): \(HomeLive.summary(f))")
        HomeLive.invariants(f, "week")
        #expect(f.hero != nil && f.sections.contains { $0.id == "recentArtists" })
    }

    @Test func theOldestPlaysAloneNeverShowRecentArtists() throws {
        let oldOnly = all.filter { $0.at < Date().addingTimeInterval(-30 * 86_400) }
        guard oldOnly.count >= 10 else { print("LIVE skipped: " + "less than 10 plays older than a month"); return }
        let f = HomeLive.compose(oldOnly)
        HomeLive.invariants(f, "old")
        #expect(!f.sections.contains { $0.id == "recentArtists" } && !f.sections.contains { $0.kind == .onRepeat })
    }

    // MARK: worst

    @Test func oneArtistOnlyGivesAPageWithoutRepeats() throws {
        let top = Dictionary(grouping: all, by: { $0.track.artists.first?.name ?? "" }).filter { !$0.key.isEmpty }.max { $0.value.count < $1.value.count }?.value ?? []
        guard top.count >= 5 else { print("LIVE skipped: " + "not enough data"); return }
        let f = HomeLive.compose(top)
        print("LIVE one artist (\(top.count) plays): \(HomeLive.summary(f))")
        HomeLive.invariants(f, "one artist")
    }

    @Test func oneSongPlayedManyTimesIsOneEntryNotAWall() throws {
        let one = all.first!
        let f = HomeLive.compose((0..<50).map { PlayRecord(track: one.track, at: Date().addingTimeInterval(-Double($0) * 3600), playedMs: one.track.durationMs > 0 ? one.track.durationMs : 200_000) })
        HomeLive.invariants(f, "one song")
        #expect(f.continueItems.count == 1)
        #expect(f.topTracks.count <= 1)
    }

    @Test func playsDatedInTheFutureOrInTheDistantPastDoNotBreakIt() throws {
        var h = Array(all.prefix(40))
        for i in 0..<10 { h[i].at = Date().addingTimeInterval(Double(i + 1) * 40 * 86_400) }
        for i in 10..<20 { h[i].at = Date(timeIntervalSince1970: 0) }
        for i in 20..<25 { h[i].playedMs = 0 }
        let f = HomeLive.compose(h)
        HomeLive.invariants(f, "wild dates")
    }

    @Test func everySongSkippedAtOnceGivesNoTasteNotAnError() throws {
        let skipped = all.prefix(60).map { var r = $0; r.playedMs = 1_000; return r }
        let f = HomeLive.compose(Array(skipped))
        print("LIVE all skipped: \(HomeLive.summary(f))")
        HomeLive.invariants(f, "skipped")
        #expect(f.mode == .newUser || f.mode == .light)
    }

    @Test func aHugeHistoryStaysFast() throws {
        guard all.count >= 30 else { print("LIVE skipped: " + "not enough data"); return }
        var big: [PlayRecord] = []
        for round in 0..<30 { big += all.map { var r = $0; r.at = r.at.addingTimeInterval(-Double(round) * 400 * 86_400); return r } }
        let t = Date(); let f = HomeLive.compose(big)
        let ms = Int(Date().timeIntervalSince(t) * 1000)
        print("LIVE \(big.count) plays composed in \(ms) ms")
        HomeLive.invariants(f, "huge")
        #expect(ms < 5_000)
    }

    @Test func offlineKeepsToWhatIsDownloaded() throws {
        var c = HomePersona.ctx(seed: 3); c.offline = true
        let f = HomeEngine.compose(HomeLive.signals(Array(all.prefix(120))), ctx: c)
        #expect(f.mode == .offline)
        #expect(f.sections.allSatisfy { $0.items.allSatisfy { $0.track == nil } || $0.items.isEmpty } || f.sections.isEmpty)
    }

    // MARK: the languages and the new releases, from the real history, against the real sources

    @Test(.timeLimit(.minutes(3)))
    func theLanguagesInTheHistoryGetRealNewReleases() async throws {
        // The language of each play as the page knows it without the graph: the script of the title and the artist.
        var count: [MusicLanguage: Int] = [:]
        for r in all.prefix(400) { if let l = MusicLanguageDetector.language(of: r.track), l != .latin { count[l, default: 0] += 1 } }
        let top = count.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.rawValue < $1.key.rawValue }.prefix(HomeEngine.languageShelves).map(\.key)
        print("LIVE languages by script in the history: \(count.sorted { $0.value > $1.value }.map { "\($0.key.rawValue)=\($0.value)" })")
        guard !top.isEmpty else { print("LIVE skipped: " + "every title is in Latin letters: the graph is needed for the language (the app asks it)"); return }
        let provider = YouTubeMusicFullProvider()
        var s = HomeLive.signals(Array(all.prefix(400)))
        for l in top {
            let pool = await MusicLanguageHub(provider: provider, lastFM: nil, tmdb: nil, timeout: 20).freshReleases(for: l)
            let window = MusicFreshPool.defaultWindow(pool)
            let items = MusicFreshPool.releases(pool, in: window).prefix(16).map { var i = HomeItem.make($0); i.bucket = l.rawValue; return i }
            print("LIVE \(l.rawValue): pool \(pool.count), window \(window), shelf \(items.count)")
            #expect(!pool.isEmpty, "\(l.rawValue)")
            s.languageFresh[l.rawValue] = Array(items)
            for r in all { s.trackLanguages[r.track.uid] = MusicLanguageDetector.language(of: r.track).map(\.rawValue) ?? s.trackLanguages[r.track.uid] }
        }
        let f = HomeEngine.compose(s, ctx: HomePersona.ctx(seed: 5))
        print("LIVE page with new releases: \(HomeLive.summary(f))")
        HomeLive.invariants(f, "languages")
        // The shelf is for a language the person really plays (counted plays): with none of them in a language, no shelf is the right answer.
        let share = HomeTaste.build(history: s.history, liked: [], followed: [], now: Date(), languageOf: s.trackLanguages).bucketShare
        let played = top.filter { (share[$0.rawValue] ?? 0) > 0 }
        print("LIVE languages with counted plays: \(played.map(\.rawValue))")
        if !played.isEmpty { #expect(f.sections.contains { $0.id.hasPrefix("languageFresh-") }, "\(f.hidden.filter { $0.contains("anguage") })") }
    }
}
