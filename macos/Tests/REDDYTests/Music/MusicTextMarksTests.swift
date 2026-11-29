import Testing
import Foundation
@testable import REDDY

/// How titles are folded to compare them: accents do not matter, but the marks that are part of a letter do.
@Suite("Music text: marks that are letters")
struct MusicTextMarksTests {
    private func differ(_ a: String, _ b: String) -> Bool { MusicText.normalize(a) != MusicText.normalize(b) }

    @Test(arguments: [("కల", "కాల"), ("कल", "कली"), ("मेरा", "मर"), ("কল", "কলি"), ("ਕਲ", "ਕਲੀ"), ("கல", "காலை"), ("ಕಲ", "ಕಾಲ"), ("കല", "കാല"), ("કલ", "કલી"),
                      ("か", "が"), ("は", "ぱ"), ("กา", "กำ"), ("ကာ", "က")])
    func twoWordsThatDifferOnlyByAMarkThatIsALetterAreTwoWords(_ pair: (String, String)) {
        #expect(differ(pair.0, pair.1), "\(pair.0) and \(pair.1) folded to the same text")
    }

    @Test(arguments: [("é", "e"), ("Beyoncé", "beyonce"), ("Ñandú", "nandu"), ("Zażółć", "zazołc"), ("Björk", "bjork"), ("Ёлка", "елка"), ("ά", "α")])
    func accentsOfLatinGreekAndCyrillicStillFold(_ pair: (String, String)) {
        #expect(MusicText.normalize(pair.0) == MusicText.normalize(pair.1), "\(pair.0) vs \(pair.1)")
    }

    @Test func optionalVowelPointsOfArabicAndHebrewStillFold() {
        #expect(MusicText.normalize("مُحَمَّد") == MusicText.normalize("محمد"))
        #expect(MusicText.normalize("שָׁלוֹם") == MusicText.normalize("שלום"))
    }

    @Test(arguments: ["కాల", "कली", "ਕਲੀ", "が", "Beyoncé", "Hello, World!", "A & B", "d'amour", "  spaced   out  "])
    func foldingIsIdempotentAndStable(_ s: String) {
        let once = MusicText.normalize(s)
        #expect(MusicText.normalize(once) == once)
        #expect(!once.hasPrefix(" ") && !once.hasSuffix(" ") && !once.contains("  "))
    }

    @Test func theSameSongInDifferentCaseAndSpacingStillMatchesInEveryScript() {
        #expect(MusicText.normalize("కాల  గమనం") == MusicText.normalize("కాల గమనం"))
        #expect(MusicText.normalize("Kesariya") == MusicText.normalize("KESARIYA"))
        #expect(MusicText.normalize("तेरी मेरी") == MusicText.normalize("तेरी  मेरी"))
    }

    @Test func twoSongsOfOneArtistWithTitlesThatDifferOnlyByAVowelSignAreTwoSongsOnTheHomePage() {
        let a = HomePersona.track("a", "कल", artist: "Singer"), b = HomePersona.track("b", "कली", artist: "Singer")
        #expect(HomeKeys.recording(a) != HomeKeys.recording(b))
        #expect(HomeItem.make(a).id != HomeItem.make(b).id)
    }
}
