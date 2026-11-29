import Testing
import Foundation
@testable import REDDY

@Suite("Explore: a song is in a language only on evidence")
struct ExploreLanguageEvidenceTests {
    private func lang(_ raw: String) -> MusicLanguage { MusicLanguage(rawValue: raw)! }
    private func song(_ id: String, title: String = "Plain Title", stated: String? = nil) -> MusicTrack {
        var t = HomePersona.track(id, title, artist: "Singer")
        if let stated { t.hints = MusicProviderHints(language: stated) }
        return t
    }

    @Test func theStrongestEvidenceWinsInTheOrderTheOwnerGave() {
        let t = song("a", stated: "Telugu")
        let all = ExploreLanguageEvidence.verdict(for: t, work: lang("hindi"), collection: lang("tamil"), corrections: [t.uid: "kannada"])
        #expect(all.language == lang("telugu") && all.level == .recording, "the provider's word about the recording first")
        let noRecording = ExploreLanguageEvidence.verdict(for: song("b"), work: lang("hindi"), collection: lang("tamil"), corrections: [song("b").uid: "kannada"])
        #expect(noRecording.language == lang("hindi") && noRecording.level == .work, "then the language of the work")
        let noWork = ExploreLanguageEvidence.verdict(for: song("c"), collection: lang("tamil"), corrections: [song("c").uid: "kannada"])
        #expect(noWork.language == lang("tamil") && noWork.level == .collection, "then a list made for the language")
        let onlyCorrection = ExploreLanguageEvidence.verdict(for: song("d"), corrections: [song("d").uid: "kannada"])
        #expect(onlyCorrection.language == lang("kannada") && onlyCorrection.level == .correction)
        #expect(ExploreLanguageLevel.recording > .work && ExploreLanguageLevel.work > .collection && ExploreLanguageLevel.collection > .correction && ExploreLanguageLevel.correction > .unknown)
    }

    @Test func noEvidenceMeansUnknownAndUnknownIsNeverTheLanguage() {
        let v = ExploreLanguageEvidence.verdict(for: song("e"))
        #expect(v == .unknown && !v.isVerified)
        #expect(!ExploreLanguageEvidence.matches(v, wanted: Set(MusicLanguage.pickable.map(\.rawValue))), "unknown matches no language at all")
    }

    @Test func aTitleWrittenInAScriptIsNotEvidenceOfTheLyrics() {
        let t = song("f", title: "పాట కొత్తది")
        let v = ExploreLanguageEvidence.verdict(for: t)
        #expect(v.titleScript == lang("telugu"), "the writing of the title is noted")
        #expect(!v.isVerified && v.language == nil, "but a title's writing does not say what is sung")
        #expect(!ExploreLanguageEvidence.matches(v, wanted: ["telugu"]))
    }

    @Test func latinLettersSayNothingAboutAnyLanguage() {
        #expect(ExploreLanguageEvidence.scriptLanguage(of: song("g", title: "Hello World")) == nil)
    }

    @Test func aMatchNeedsTheWantedLanguageAndEnoughEvidence() {
        let corrected = ExploreLanguageVerdict(language: lang("telugu"), level: .correction, titleScript: nil)
        #expect(ExploreLanguageEvidence.matches(corrected, wanted: ["telugu", "tamil"]))
        #expect(!ExploreLanguageEvidence.matches(corrected, wanted: ["tamil"]))
        #expect(!ExploreLanguageEvidence.matches(corrected, wanted: ["telugu"], minimum: .collection), "a stricter minimum leaves out weaker evidence")
        let recording = ExploreLanguageVerdict(language: lang("telugu"), level: .recording, titleScript: nil)
        #expect(ExploreLanguageEvidence.matches(recording, wanted: ["telugu"], minimum: .recording))
    }

    @Test func splitKeepsTheOrderAndCountsWhatItLeavesOutHonestly() {
        let items: [MusicTrack] = [song("1", stated: "Telugu"), song("2"), song("3", stated: "Hindi"), song("4", stated: "Telugu"), song("5", title: "పాట")]
        let r = ExploreLanguageEvidence.split(items, wanted: ["telugu"]) { ExploreLanguageEvidence.verdict(for: $0) }
        #expect(r.matching.map(\.id) == ["1", "4"], "in the order given")
        #expect(r.other == 1, "verified to be another language")
        #expect(r.unknown == 2, "no evidence: not counted as any language, the title's writing included")
    }

    @Test func aStatedLanguageThatIsNotOneTheCatalogueKnowsIsNotEvidence() {
        let v = ExploreLanguageEvidence.verdict(for: song("h", stated: "Klingonish"))
        #expect(v == .unknown)
    }
}
