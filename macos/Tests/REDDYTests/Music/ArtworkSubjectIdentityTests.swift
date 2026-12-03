import Testing
@testable import REDDY

struct ArtworkSubjectIdentityTests {
    @Test func twoPeopleWithOneNameAndDifferentWorksDoNotShareAKey() {
        let a = MusicArtworkSubject.person("John Smith", works: ["Blue Road", "Night Songs"])
        let b = MusicArtworkSubject.person("John Smith", works: ["Country Roads Vol 2"])
        #expect(a.key != b.key)
    }
    @Test func theSamePersonWithTheSameWorksKeepsOneKeyWhateverTheOrder() {
        let a = MusicArtworkSubject.person("John Smith", works: ["Blue Road", "Night Songs"])
        let b = MusicArtworkSubject.person("John Smith", works: ["night songs", "BLUE ROAD"])
        #expect(a.key == b.key)
    }
    @Test func aGraphIdAlwaysWinsOverEverythingElse() {
        let id = MusicEntityID(kind: .person, token: "abc123")
        let a = MusicArtworkSubject(kind: .person, name: "John Smith", id: id, works: ["A"])
        let b = MusicArtworkSubject(kind: .person, name: "Somebody Else", id: id, works: ["B"])
        #expect(a.key == b.key)
    }
    @Test func aProviderItemIdSeparatesAlbumsThatShareATitle() {
        let a = MusicArtworkSubject(kind: .album, name: "Greatest Hits", creator: "Band", providerID: "deezer", providerItemID: "111")
        let b = MusicArtworkSubject(kind: .album, name: "Greatest Hits", creator: "Band", providerID: "deezer", providerItemID: "222")
        #expect(a.key != b.key)
    }
    @Test func aNameOnlyPersonWithNoOtherEvidenceKeepsTheOldKeyAndAPictureChosenEarlierIsStillFound() {
        let bare = MusicArtworkSubject.person("John Smith")
        #expect(bare.key == bare.legacyKey)
        let withWorks = MusicArtworkSubject.person("John Smith", works: ["Blue Road"])
        #expect(withWorks.key != withWorks.legacyKey)
        #expect(withWorks.legacyKey == bare.legacyKey)
    }
}
