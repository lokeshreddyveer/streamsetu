import Testing
import Foundation
@testable import REDDY

/// "Playlists for you" put together from several sources, offline.
@Suite("Listen Now: playlists for you from every source")
struct HomePlaylistsTests {
    private func list(_ id: String, _ name: String, owner: String? = nil, art: Bool = true, provider: String = "p") -> MusicPlaylist {
        MusicPlaylist(id: id, providerID: provider, name: name, owner: owner, thumbnails: art ? [MusicThumbnail(url: "https://art.example/\(id).jpg")] : [])
    }

    @Test func aPlaylistMustBeAboutTheArtist() {
        #expect(HomePlaylists.isAbout(list("1", "Best of Arijit Singh"), artist: "Arijit Singh"))
        #expect(HomePlaylists.isAbout(list("2", "This Is Arijit Singh"), artist: "arijit singh"))
        #expect(HomePlaylists.isAbout(list("3", "Hits", owner: "Arijit Singh"), artist: "Arijit Singh"))
        #expect(!HomePlaylists.isAbout(list("4", "Morning Coffee"), artist: "Arijit Singh"))
        #expect(!HomePlaylists.isAbout(list("5", "Anything"), artist: ""))
    }

    @Test func sourcesAreInterleavedAndEachPlaylistIsKeptOnce() {
        let a = (0..<6).map { list("a\($0)", "Best of Singer \($0)", provider: "a") }
        let b = [list("b0", "Best of Singer 0", provider: "b"), list("b1", "Singer Love Songs", provider: "b")]
        let out = HomePlaylists.merge([a, b], artist: "Singer")
        #expect(out.count == 5)
        #expect(out.contains { $0.providerID == "b" }, "the second source has a place")
        #expect(Set(out.map { MusicText.normalize($0.name) }).count == out.count, "a playlist twice")
    }

    @Test func playlistsWithoutPictureOrAboutSomeoneElseAreLeftOut() {
        let out = HomePlaylists.merge([[list("1", "Singer Mix", art: false), list("2", "Other Person Hits"), list("3", "Singer Hits")]], artist: "Singer")
        #expect(out.map(\.id) == ["3"])
    }

    @Test func emptyAndFailedSourcesGiveTheOthersAnswers() {
        #expect(HomePlaylists.merge([[], [list("1", "Singer Hits")], []], artist: "Singer").count == 1)
        #expect(HomePlaylists.merge([], artist: "Singer").isEmpty)
    }

    @Test(arguments: ["Arijit Singh", "అనిరుధ్ రవిచందర్", "ਦਿਲਜੀਤ ਦੋਸਾਂਝ", "BTS", "Rosalía"])
    func anyArtistInAnyWritingIsMatchedByItsName(_ artist: String) {
        #expect(HomePlaylists.isAbout(list("1", "Best of \(artist)"), artist: artist))
        #expect(!HomePlaylists.isAbout(list("2", "Best of Somebody Else"), artist: artist))
    }
}
