import Testing
import Foundation
@testable import REDDY

/// The artist tiles of Listen Now carry what the picture sources need to confirm a match.
@MainActor
@Suite("Listen Now: artist tiles")
struct HomeArtistTileTests {
    private func taste(_ plays: [(String, String, String)]) -> HomeTaste {
        let h = plays.enumerated().map { i, p in HomePersona.play(HomePersona.track("t\(i)", p.0, artist: p.1, album: p.2), daysAgo: Double(i) * 0.2) }
        return HomeTaste.build(history: h, liked: [], followed: [], now: HomePersona.now)
    }

    @Test func anArtistTileCarriesTheAlbumsOfTheirsThatWerePlayedOnceEach() throws {
        let t = taste([("a", "Singer", "Album One"), ("b", "Singer", "Album One"), ("c", "Singer", "Album Two"), ("d", "Other", "Elsewhere")])
        let stat = try #require(t.artists.first { $0.name == "Singer" })
        let item = HomeEngine.artistItem(stat, taste: t)
        #expect(Set(item.works ?? []) == ["Album One", "Album Two"])
        #expect(item.kind == .artist)
    }

    @Test func atMostFourAlbumsAreCarriedAndAnArtistWithNoAlbumCarriesNone() throws {
        let t = taste((0..<9).map { ("s\($0)", "Prolific", "Album \($0)") })
        #expect((HomeEngine.artistItem(try #require(t.artists.first), taste: t).works ?? []).count == 4)
        var noAlbum = HomePersona.track("x", "X", artist: "Loner"); noAlbum.album = nil
        let t2 = HomeTaste.build(history: [HomePersona.play(noAlbum, daysAgo: 1)], liked: [], followed: [], now: HomePersona.now)
        #expect(HomeEngine.artistItem(try #require(t2.artists.first), taste: t2).works == nil)
    }

    @Test func theCardAsksForAPictureWithTheArtistTheirSourceTheirRolesAndTheirAlbums() throws {
        let t = taste([("a", "Singer", "Album One")])
        let item = HomeEngine.artistItem(try #require(t.artists.first), taste: t)
        let s = try #require(MusicHomeActions.artworkSubject(of: item))
        #expect(s.kind == .person && s.name == "Singer")
        #expect(s.providerID == item.artist?.providerID && s.providerItemID == item.artist?.id, "the source and id the picture sources can match by")
        #expect(s.roles.contains(.singer) && s.works == ["Album One"])
    }

    @Test func onlyArtistsGetThisSubject() {
        let song = HomeItem.make(HomePersona.track("s", "S", artist: "A"))
        #expect(MusicHomeActions.artworkSubject(of: song) == nil)
    }

    @Test func theAlbumsSurviveTheSavedFeed() throws {
        let t = taste([("a", "Singer", "Album One")])
        let item = HomeEngine.artistItem(try #require(t.artists.first), taste: t)
        let back = try JSONDecoder().decode(HomeItem.self, from: JSONEncoder().encode(item))
        #expect(back.works == ["Album One"])
        // a feed saved before this field existed still opens
        var plain = item; plain.works = nil
        #expect(try JSONDecoder().decode(HomeItem.self, from: JSONEncoder().encode(plain)).works == nil)
    }

    // MARK: an artist no source has a picture of

    private func tasteWith(artistThumbs: [MusicThumbnail], songs: [(id: String, plays: Int, art: String?)]) -> HomeTaste {
        var h: [PlayRecord] = []
        var n = 0
        for s in songs {
            var t = HomePersona.track(s.id, "Song \(s.id)", artist: "Singer", album: "Album")
            t.thumbnails = s.art.map { [MusicThumbnail(url: $0)] } ?? []
            t.album?.thumbnails = []
            t.artists = [MusicArtistRef(id: "singer-id", name: "Singer", thumbnails: artistThumbs)]
            for _ in 0..<s.plays { h.append(HomePersona.play(t, daysAgo: Double(n) * 0.2)); n += 1 }
        }
        return HomeTaste.build(history: h, liked: [], followed: [], now: HomePersona.now)
    }

    @Test func anArtistWithNoPictureGetsTheCoverOfTheirMostPlayedSongAsALastResort() throws {
        let t = tasteWith(artistThumbs: [], songs: [("a", 2, "https://art.example/a.jpg"), ("b", 9, "https://art.example/b.jpg"), ("c", 1, nil)])
        let item = HomeEngine.artistItem(try #require(t.artists.first), taste: t)
        #expect(item.fallbackArt?.first?.url == "https://art.example/b.jpg", "the cover of the most played song")
        #expect(item.thumbnails.isEmpty, "the artist still has no picture of their own: the search runs first")
    }

    @Test func anArtistWithAPictureNeverGetsAFallback() throws {
        let t = tasteWith(artistThumbs: [MusicThumbnail(url: "https://art.example/portrait.jpg")], songs: [("a", 3, "https://art.example/a.jpg")])
        let item = HomeEngine.artistItem(try #require(t.artists.first), taste: t)
        #expect(item.fallbackArt == nil)
        #expect(item.thumbnails.first?.url == "https://art.example/portrait.jpg")
    }

    @Test func noSongWithACoverMeansNoFallbackAndTheInitialsStay() throws {
        let t = tasteWith(artistThumbs: [], songs: [("a", 3, nil), ("b", 2, nil)])
        #expect(HomeEngine.artistItem(try #require(t.artists.first), taste: t).fallbackArt == nil)
    }

    @Test func aSongCoverThatIsOnlyOnItsAlbumIsUsedToo() throws {
        var h: [PlayRecord] = []
        var t = HomePersona.track("x", "Song X", artist: "Singer", album: "Album")
        t.thumbnails = []
        t.album?.thumbnails = [MusicThumbnail(url: "https://art.example/album.jpg")]
        for k in 0..<3 { h.append(HomePersona.play(t, daysAgo: Double(k))) }
        let taste = HomeTaste.build(history: h, liked: [], followed: [], now: HomePersona.now)
        #expect(HomeEngine.artistItem(try #require(taste.artists.first), taste: taste).fallbackArt?.first?.url == "https://art.example/album.jpg")
    }

    @Test func theFallbackSurvivesTheSavedFeed() throws {
        let t = tasteWith(artistThumbs: [], songs: [("a", 3, "https://art.example/a.jpg")])
        let item = HomeEngine.artistItem(try #require(t.artists.first), taste: t)
        let back = try JSONDecoder().decode(HomeItem.self, from: JSONEncoder().encode(item))
        #expect(back.fallbackArt == item.fallbackArt)
        var plain = item; plain.fallbackArt = nil
        #expect(try JSONDecoder().decode(HomeItem.self, from: JSONEncoder().encode(plain)).fallbackArt == nil, "a feed saved before this field existed still opens")
    }
}

