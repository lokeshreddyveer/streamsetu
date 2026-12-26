import Testing
import Foundation
@testable import REDDY

@Suite struct MusicSongsNativeTableTests {
    @Test func columnsKeepTheEarlierSetOrderAndDefaults() {
        let ids = MusicSongColumn.all.map(\.id)
        #expect(ids == ["title", "artist", "album", "duration", "added", "last", "plays", "year", "genre", "language", "discTrack", "download", "format", "bitrate"])
        #expect(Set(ids).count == ids.count)
        #expect(MusicSongColumn.all.filter { !$0.hiddenByDefault }.map(\.id) == ["title", "artist", "album", "duration"])
        #expect(MusicSongColumn.all.first?.id == "title" && MusicSongColumn.all.allSatisfy { $0.minWidth > 0 && $0.idealWidth >= $0.minWidth })
    }

    @Test func clockFormatsLikeTheEarlierTable() {
        #expect(MusicSongColumn.clock(150) == "2:30" && MusicSongColumn.clock(0) == "0:00" && MusicSongColumn.clock(.nan) == "0:00" && MusicSongColumn.clock(-3) == "0:00")
    }

    @Test func layoutRoundTripsInAThrowawayStore() throws {
        let name = "songs-table-layout-\(UUID().uuidString)"
        let d = try #require(UserDefaults.test(suiteName: name)); defer { d.removePersistentDomain(forName: name) }
        #expect(MusicSongsTableLayout.load(d).isEmpty)
        let e = [MusicSongsTableLayout.Entry(id: "title", width: 300, hidden: false), MusicSongsTableLayout.Entry(id: "year", width: 56, hidden: false), MusicSongsTableLayout.Entry(id: "artist", width: 120, hidden: true)]
        MusicSongsTableLayout.save(e, d)
        #expect(MusicSongsTableLayout.load(d) == e)
    }

    @Test func aRowTextIsBlankWhenTheValueIsMissing() {
        let t = MusicTrack(id: "1", providerID: "p", title: "T", durationMs: 0, artists: [], album: nil)
        let r = MusicSongRow(track: t, added: nil, lastPlayed: nil, plays: 0, year: nil, genre: "", language: "", discTrack: "", downloaded: false, imported: false, format: "", bitrate: nil)
        for c in MusicSongColumn.all where c.id != "title" { #expect(c.text(r) == nil, Comment(rawValue: c.id)) }
        #expect(MusicSongColumn.all[0].text(r) == r.title)
    }
}
