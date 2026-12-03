import Foundation
import Testing
@testable import REDDY

private let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
private let now: Date = { var c = DateComponents(); c.year = 2026; c.month = 12; c.day = 20; c.hour = 12; c.timeZone = TimeZone(identifier: "UTC"); return cal.date(from: c)! }()
private func ago(_ days: Int, hour: Int = 10) -> Date { cal.date(byAdding: .hour, value: hour - 12, to: cal.date(byAdding: .day, value: -days, to: now)!)! }

private func track(_ id: String, _ title: String, artist: (id: String, name: String)? = ("a1", "Artist"), album: (id: String, title: String)? = ("al1", "Album"), provider: String = "p") -> MusicTrack {
    MusicTrack(id: id, providerID: provider, title: title, durationMs: 200_000, artists: artist.map { [MusicArtistRef(id: $0.id, name: $0.name)] } ?? [],
               album: album.map { MusicAlbumRef(id: $0.id, title: $0.title) })
}
private func play(_ t: MusicTrack, _ days: Int, hour: Int = 10) -> PlayRecord { PlayRecord(track: t, at: ago(days, hour: hour), playedMs: 120_000) }

struct RecentPlaysEngineTests {
    @Test func aPeriodKeepsOnlyThePlaysInsideItOnThePersonsOwnCalendar() {
        let a = track("1", "A")
        let plays = [play(a, 0), play(a, 1), play(a, 6), play(a, 7), play(a, 29), play(a, 30), play(a, 100)]
        func days(_ p: MusicRecentPlays.Period) -> [Int] { MusicRecentPlays.filtered(plays, period: p, query: "", now: now, calendar: cal).map { cal.dateComponents([.day], from: $0.at, to: now).day! } }
        #expect(days(.today) == [0])
        #expect(days(.last7) == [0, 1, 6])
        #expect(days(.last30) == [0, 1, 6, 7, 29])
        #expect(days(.last90).count == 6)
        #expect(days(.allTime).count == 7)
        #expect(days(.thisYear).count == 7)          // all of these are in 2026
    }

    @Test func aCustomRangeIncludesBothEndsAndIgnoresTheOrderTheyWereGiven() {
        let a = track("1", "A")
        let plays = (0..<10).map { play(a, $0) }
        let r1 = MusicRecentPlays.filtered(plays, period: .custom(from: ago(5), to: ago(2)), query: "", now: now, calendar: cal)
        let r2 = MusicRecentPlays.filtered(plays, period: .custom(from: ago(2), to: ago(5)), query: "", now: now, calendar: cal)
        #expect(r1.count == 4 && r1 == r2)
    }

    @Test func searchMatchesTitleArtistAndAlbum() {
        let plays = [play(track("1", "Blue Road", artist: ("x", "Singer One"), album: ("b", "Night Songs")), 0), play(track("2", "Other", artist: ("y", "Someone")), 0)]
        func n(_ q: String) -> Int { MusicRecentPlays.filtered(plays, period: .allTime, query: q, now: now, calendar: cal).count }
        #expect(n("blue") == 1 && n("singer") == 1 && n("night") == 1 && n("zzz") == 0 && n("") == 2)
    }

    @Test func theTimelineKeepsEveryRepeatedPlayAndOrdersThem() {
        let a = track("1", "A"), b = track("2", "B")
        let plays = [play(a, 3), play(b, 2), play(a, 1), play(a, 0)]
        #expect(MusicRecentPlays.timeline(plays, order: .newest).map { $0.track.id } == ["1", "1", "2", "1"])
        #expect(MusicRecentPlays.timeline(plays, order: .oldest).map { $0.track.id } == ["1", "2", "1", "1"])
        #expect(MusicRecentPlays.timeline(plays, order: .newest).count == 4)          // repeats are never merged here
        let most = MusicRecentPlays.timeline(plays, order: .mostPlayed)
        #expect(most.map { $0.track.id } == ["1", "1", "1", "2"])
    }

    @Test func uniqueItemsMergeOnlyTheSameRecordingAndShowTheLatestPlayAndTheCount() {
        let a = track("1", "A"), b = track("2", "B"), samePlace = track("3", "A", artist: ("z", "Another"))   // same title, different recording
        let plays = [play(a, 5), play(b, 4), play(a, 1), play(a, 0, hour: 9), play(samePlace, 2)]
        let u = MusicRecentPlays.unique(plays, kind: .songs, order: .newest)
        #expect(u.map(\.id) == [a.uid, samePlace.uid, b.uid] || u.map(\.id) == [a.uid, b.uid, samePlace.uid])
        let first = u.first { $0.id == a.uid }!
        #expect(first.plays == 3 && first.lastPlayed == ago(0, hour: 9))
        #expect(u.count == 3, "a title alone never joins two recordings")
        #expect(MusicRecentPlays.unique(plays, kind: .songs, order: .mostPlayed).first?.id == a.uid)
    }

    @Test func albumsAndArtistsAreCountedFromIdsNeverFromNamesAlone() {
        let t1 = track("1", "S1", artist: ("a1", "Same Name"), album: ("al1", "Greatest Hits"))
        let t2 = track("2", "S2", artist: ("a2", "Same Name"), album: ("al2", "Greatest Hits"))      // another artist and another album with the same names
        let t3 = track("3", "S3", artist: ("", "Same Name"), album: nil)                               // no ids: counts toward nothing
        let plays = [play(t1, 0), play(t1, 1), play(t2, 2), play(t3, 3)]
        let albums = MusicRecentPlays.unique(plays, kind: .albums, order: .newest)
        #expect(albums.count == 2 && albums.map(\.plays).sorted() == [1, 2])
        let artists = MusicRecentPlays.unique(plays, kind: .artists, order: .newest)
        #expect(artists.count == 2 && Set(artists.map(\.id)) == ["p:a1", "p:a2"])
        #expect(!artists.contains { $0.plays == 3 }, "two artists with one name are not merged")
    }

    @Test func groupingFollowsTheCalendarFromTodayThroughMonths() {
        func title(_ d: Int) -> String { MusicRecentPlays.heading(for: ago(d), now: now, calendar: cal, locale: Locale(identifier: "en_US")).title }
        #expect(title(0) == "Today" && title(1) == "Yesterday")
        #expect(title(2) == "This Week" && title(6) == "This Week")
        #expect(title(7) == "Earlier This Month" && title(19) == "Earlier This Month")        // 20 December: back to 1 December
        #expect(title(20) == "November 2026" && title(60) == "October 2026")
        let groups = MusicRecentPlays.groups(dates: [ago(0), ago(0, hour: 8), ago(1), ago(3), ago(10), ago(40)], now: now, calendar: cal, locale: Locale(identifier: "en_US"))
        #expect(groups.map(\.heading.title) == ["Today", "Yesterday", "This Week", "Earlier This Month", "November 2026"])
        #expect(groups.map(\.start) == [0, 2, 3, 4, 5])
    }

    @Test func aStoredPeriodRoundTripsAndAnUnknownOneIsAllTime() {
        for p in MusicRecentPlays.Period.presets { #expect(MusicRecentPlays.Period.stored(p.storedName) == p) }
        #expect(MusicRecentPlays.Period.stored("nonsense") == .allTime && MusicRecentPlays.Period.stored(nil) == .allTime)
    }
}

@MainActor struct RecentPlaysLibraryTests {
    private func library() -> (MusicLibrary, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("recent-\(UUID().uuidString)")
        return (MusicLibrary(directory: dir, debounce: .milliseconds(1)), dir)
    }

    @Test func removingPlaysTakesOnlyThosePlaysAndNeverSavedMusic() {
        let (lib, dir) = library(); defer { try? FileManager.default.removeItem(at: dir) }
        let a = track("1", "A"), b = track("2", "B")
        lib.toggleLike(a)                                 // a favorite
        lib.recordPlay(a, playedMs: 30_000); lib.recordPlay(a, playedMs: 30_000); lib.recordPlay(b, playedMs: 30_000)
        #expect(lib.history.count == 3)
        let target = lib.history.first { $0.track.uid == a.uid }!
        lib.removeHistory([target])
        #expect(lib.history.count == 2 && lib.history.filter { $0.track.uid == a.uid }.count == 1, "one play of A is gone, the other stays")
        #expect(lib.liked.contains { $0.uid == a.uid }, "the favorite is untouched")
    }

    @Test func clearingTheHistoryLeavesEverythingSaved() {
        let (lib, dir) = library(); defer { try? FileManager.default.removeItem(at: dir) }
        let a = track("1", "A")
        lib.toggleLike(a)
        lib.recordPlay(a, playedMs: 30_000)
        lib.clearHistory()
        #expect(lib.history.isEmpty && lib.liked.count == 1)
    }
}
