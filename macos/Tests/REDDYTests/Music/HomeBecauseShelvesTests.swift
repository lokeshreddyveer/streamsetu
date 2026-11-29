import Testing
import Foundation
@testable import REDDY

/// "Artists like X", "Songs like those of X" and "Albums like those of X": three shelves from what sits next to an artist the person plays.
@Suite("Listen Now: because-you-play shelves")
struct HomeBecauseShelvesTests {
    private func artist(_ n: Int) -> HomeItem {
        HomeItem.make(MusicArtist(id: "ra\(n)", providerID: "p", name: "Related Artist \(n)", thumbnails: [MusicThumbnail(url: "https://art.example/ra\(n).jpg")])).adjacent(to: "Lead Artist")
    }
    private func song(_ n: Int) -> HomeItem { HomeItem.make(HomePersona.track("rs\(n)", "Related Song \(n)", artist: "Related Artist \(n % 5)", album: "Rel Album \(n)")).adjacent(to: "Lead Artist") }
    private func album(_ n: Int) -> HomeItem {
        HomeItem.make(MusicAlbum(id: "al\(n)", providerID: "p", title: "Related Album \(n)", artists: [MusicArtistRef(id: "ra\(n)", name: "Related Artist \(n)")], thumbnails: [MusicThumbnail(url: "https://art.example/al\(n).jpg")])).adjacent(to: "Lead Artist")
    }
    private func listener(_ adjacent: [HomeItem]) -> HomeFeed {
        var s = HomeSignals()
        let own = (0..<40).map { HomePersona.track("own\($0)", "Own Song \($0)", artist: $0 % 2 == 0 ? "Lead Artist" : "Artist \($0 % 5)", album: "Album \($0 % 6)") }
        for (i, t) in own.enumerated() { for k in 0..<3 { s.history.append(HomePersona.play(t, daysAgo: Double(i) * 0.5 + Double(k) * 0.3)) } }
        s.history.sort { $0.at > $1.at }
        s.adjacent = adjacent
        return HomeEngine.compose(s, ctx: HomePersona.ctx(seed: 4))
    }

    @Test func artistsSongsAndAlbumsEachGetTheirOwnShelfWithTheirOwnKind() {
        let f = listener((0..<8).map(artist) + (0..<8).map(song) + (0..<6).map(album))
        func shelf(_ prefix: String) -> HomeSection? { f.sections.first { $0.id.hasPrefix(prefix) } }
        #expect(shelf("similarArtists-")?.items.allSatisfy { $0.kind == .artist } == true, "artists shelf: \(f.sections.map(\.id))")
        #expect(shelf("similarSongs-")?.items.allSatisfy { $0.kind == .track } == true)
        #expect(shelf("similarAlbums-")?.items.allSatisfy { $0.kind == .album } == true, "albums shelf missing: \(f.sections.map(\.id))")
    }

    @Test func noItemIsOnTwoShelvesAndNoAlbumShelfAppearsWithoutAlbums() {
        let f = listener((0..<8).map(artist) + (0..<8).map(song))
        #expect(!f.sections.contains { $0.id.hasPrefix("similarAlbums-") }, "an albums shelf with no albums")
        let all = f.sections.filter { $0.kind != .because || true }.flatMap(\.items).map(\.id)
        #expect(Set(all).count == all.count, "an item is on two shelves")
    }

    @Test func nothingFromTheBecauseShelvesIsShownOffline() {
        var s = HomeSignals()
        s.history = [HomePersona.play(HomePersona.track("o", "O", artist: "Lead Artist"), daysAgo: 1)]
        s.adjacent = (0..<8).map(artist) + (0..<6).map(album)
        let f = HomeEngine.compose(s, ctx: HomePersona.ctx(offline: true))
        #expect(!f.sections.contains { $0.id.hasPrefix("similar") })
    }
}
