import Testing
@testable import REDDY

struct TitleDisplayTests {
    private func track(_ title: String, artist: String = "Someone") -> MusicTrack {
        MusicTrack(id: "x", providerID: "youtube-music", title: title, durationMs: 0, artists: [MusicArtistRef(id: "", name: artist)])
    }
    private func shown(_ title: String) -> String { track(title).shownTitle }

    @Test func aVideoIdAtTheEndIsTakenOff() {
        #expect(shown("Taylor Swift - Delicate [tCXGJQYZ9JA]") == "Taylor Swift - Delicate")
        #expect(shown("Song Name (dQw4w9WgXcQ)") == "Song Name")
        #expect(shown("Song Name [a_b-c1d2e3f]") == "Song Name")
    }
    @Test func theRawTitleIsKeptForMatching() {
        let r = MusicDisplayTitle.display(for: track("Taylor Swift - Delicate [tCXGJQYZ9JA]"))
        #expect(r?.raw == "Taylor Swift - Delicate [tCXGJQYZ9JA]")
        #expect(track("Taylor Swift - Delicate [tCXGJQYZ9JA]").title == "Taylor Swift - Delicate [tCXGJQYZ9JA]")
    }
    @Test func recordingVersionsAreKept() {
        for t in ["Song Name (Live)", "Song Name (Remastered 2025)", "Song Name (feat. Artist)", "Song Name (Acoustic Version)", "Anti-Hero [Taylor Swift Remix]",
                  "Song Name [Instrumental]", "Song Name (Deluxe)", "Song Name [Remastered]"] {
            #expect(shown(t) == t, "\(t)")
        }
    }
    @Test func aPlainWordInBracketsIsNeverTakenForAnId() {
        // eleven letters, one case, no digit or mark: a word, not an id
        #expect(shown("Song Name (Instrumental)") == "Song Name (Instrumental)")
        #expect(shown("Song Name [Remasterize]") == "Song Name [Remasterize]")
        #expect(MusicDisplayTitle.strippingVideoID("Song [instrumental]").stripped == false)
    }
    @Test func multilingualTitlesAndPunctuationAreUntouched() {
        for t in ["नमस्ते (Live)", "காதல் [Remix]", "Beyoncé - Halo", "AC/DC - T.N.T.", "Song: The Sequel!"] { #expect(shown(t) == t) }
    }
    @Test func aTitleThatIsOnlyAnIdIsNotEmptied() {
        #expect(MusicDisplayTitle.strippingVideoID("[tCXGJQYZ9JA]").stripped == false)
    }
    @Test func aSlugIsRecognisedAndNeverInvented() {
        #expect(MusicDisplayTitle.isSlug("taylor-swift-blank-space"))
        #expect(!MusicDisplayTitle.isSlug("Taylor Swift - Blank Space"))
        #expect(!MusicDisplayTitle.isSlug("half-life"))
        #expect(MusicDisplayTitle.shown("taylor-swift-blank-space") == "taylor-swift-blank-space")
    }
    @Test func aSlugTakesAVerifiedTitleOfTheSameWordsOnly() {
        #expect(MusicDisplayTitle.shown("taylor-swift-blank-space", verified: ["Taylor Swift - Blank Space"]) == "Taylor Swift - Blank Space")
        #expect(MusicDisplayTitle.shown("taylor-swift-blank-space", verified: ["Taylor Swift - Delicate"]) == "taylor-swift-blank-space")
    }
    @Test func suggestionTextIsCleanedToo() {
        #expect(MusicDisplayTitle.shown("Taylor Swift - Delicate [tCXGJQYZ9JA]", artists: ["Taylor Swift"]) == "Taylor Swift - Delicate")
        #expect(MusicDisplayTitle.shown("Already Fine") == "Already Fine")
    }
    @Test func cleaningTheDisplayChangesNeitherIdentityNorCacheKeys() {
        let t = track("Taylor Swift - Delicate [tCXGJQYZ9JA]")
        let before = (t.uid, t.id, t.title)
        _ = t.shownTitle
        #expect(before.0 == t.uid && before.1 == t.id && before.2 == t.title)
        // matching still reads the raw title through `clean`, which this change does not touch
        let a = MusicDisplayTitle.clean(title: "Song Name [tCXGJQYZ9JA]").title
        #expect(a == "Song Name [tCXGJQYZ9JA]")
    }
}

struct SettingsEscapeTests {
    @Test func escapeClearsASearchFirstAndThenClosesTheSheet() {
        #expect(MusicSettingsPage.escapeClearsSearch("pla") == true)
        #expect(MusicSettingsPage.escapeClearsSearch("") == false)
    }
}
