import Testing
import Foundation
@testable import REDDY

/// The table of Spotify's own "new songs" lists: only well-formed ids, only languages the app knows, each list once.
@Suite("Spotify editorial lists: the table")
struct MusicSpotifyEditorialTests {
    @Test func everyEntryIsAWellFormedIdOfALanguageTheAppKnows() {
        for (raw, ids) in MusicSpotifyEditorial.seeds {
            #expect(MusicLanguage(rawValue: raw) != nil, "\(raw) is not a language of the catalogue")
            #expect(!ids.isEmpty && ids.count <= 3, "\(raw): \(ids.count) lists")
            for id in ids { #expect(MusicSpotifyEditorial.isListID(id), "\(raw): '\(id)' is not a Spotify list id") }
        }
    }

    @Test func noListIsGivenToTwoLanguages() {
        let all = MusicSpotifyEditorial.seeds.values.flatMap { $0 }
        #expect(Set(all).count == all.count, "a list is the table's answer for two languages")
    }

    @Test func theTableAnswersForItsLanguagesAndForNoOther() throws {
        for raw in MusicSpotifyEditorial.seeds.keys {
            let l = try #require(MusicLanguage(rawValue: raw))
            #expect(!MusicSpotifyEditorial.playlistIDs(for: l, overrides: [:]).isEmpty, "\(raw)")
        }
        let others = MusicLanguage.allCases.filter { MusicSpotifyEditorial.seeds[$0.rawValue] == nil }
        #expect(others.count > 100, "the catalogue should have many languages without a list")
        for l in others.prefix(40) { #expect(MusicSpotifyEditorial.playlistIDs(for: l, overrides: [:]).isEmpty, "\(l.rawValue)") }
    }

    @Test func theOverrideFileAddsALanguageWithoutACodeChange() throws {
        let l = try #require(MusicLanguage(rawValue: "bengali"))
        let id = "37i9dQZF1DXabcdefghij0"
        #expect(MusicSpotifyEditorial.playlistIDs(for: l, overrides: [l.rawValue: [id]]) == [id])
        #expect(MusicSpotifyEditorial.playlistIDs(for: l, overrides: [l.rawValue: ["not a list id"]]).isEmpty, "a malformed id is ignored")
    }

    @Test func aListIsUsedOnlyWhenSpotifyPublishesIt() {
        #expect(MusicSpotifyEditorial.isEditorial(owner: "Spotify") && MusicSpotifyEditorial.isEditorial(owner: " spotify "))
        #expect(!MusicSpotifyEditorial.isEditorial(owner: "Musico Playlists") && !MusicSpotifyEditorial.isEditorial(owner: nil))
    }
}
