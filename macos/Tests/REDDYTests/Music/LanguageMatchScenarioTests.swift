import Testing
import Foundation
@testable import REDDY

/// Dubbed songs share a title and credits with the original. Checked across many languages and layouts, not one film: for each language the row's own edition outranks the untagged original,
/// another language's edition is refused, and native-script text decides when the titles are written in their own script.
struct LanguageMatchScenarioTests {
    private static let langs = ["Telugu", "Kannada", "Tamil", "Malayalam", "Hindi", "Bengali", "Marathi", "Punjabi", "Gujarati", "Korean", "Japanese", "Spanish", "Arabic", "Russian"]

    private func row(_ title: String, album: String? = nil, artist: String = "Composer X") -> MusicTrack {
        MusicTrack(id: "w", providerID: "ytmusic", title: title, durationMs: 240_000, artists: [MusicArtistRef(id: "a", name: artist)], album: album.map { MusicAlbumRef(id: "al", title: $0) })
    }
    private func cand(_ title: String, album: String? = nil, artist: String? = "Composer X") -> MusicAudioSource {
        MusicAudioSource(id: UUID().uuidString, providerID: "yt", title: title, artist: artist, album: album, durationMs: 240_000, externalURL: nil, confidence: 0.8)
    }
    private func penalty(_ w: MusicTrack, _ c: MusicAudioSource) -> Float? {
        if case .accepted(let p) = MusicCandidateRules.evaluate(track: w, candidate: c) { return p } else { return nil }
    }

    @Test func forEveryLanguageTheOwnEditionBeatsTheUntaggedOriginal() {
        for l in Self.langs {
            let w = row("Big Song (\(l))")
            let own = penalty(w, cand("Big Song (\(l))")), original = penalty(w, cand("Big Song"))
            #expect(own == 0, "\(l): its own edition should carry no penalty")
            #expect((original ?? 0) > (own ?? 1), "\(l): the untagged original should rank below its own edition")
        }
    }

    @Test func forEveryLanguageAnotherLanguagesEditionIsRefused() {
        for l in Self.langs {
            let other = Self.langs.first { $0 != l }!
            let w = row("Big Song (\(l))")
            #expect(MusicCandidateRules.evaluate(track: w, candidate: cand("Big Song (\(other))")) == .rejected(.version), "\(l) row against \(other) edition")
        }
    }

    @Test func aLanguageNamedByTheAlbumAloneIsTreatedTheSameWay() {
        for l in Self.langs {
            let w = row("Big Song", album: "The Film (\(l))")
            #expect(penalty(w, cand("Big Song", album: "The Film (\(l))")) == 0, "\(l)")
            #expect((penalty(w, cand("Big Song")) ?? 0) > 0, "\(l)")
            #expect(MusicCandidateRules.evaluate(track: w, candidate: cand("Big Song", album: "The Film (\(Self.langs.first { $0 != l }!))")) == .rejected(.version), "\(l)")
        }
    }

    @Test func nativeScriptTitlesDecideBetweenIndianLanguages() {
        let titles: [(name: String, text: String)] = [("Telugu", "సలాం రాకీ భాయ్"), ("Kannada", "ಸಲಾಂ ರಾಕಿ ಭಾಯ್"), ("Tamil", "சலாம் ராக்கி பாய்"), ("Malayalam", "സലാം റോക്കി ഭായ്"),
                                                       ("Hindi", "सलाम रॉकी भाई"), ("Bengali", "সালাম রকি ভাই"), ("Gujarati", "સલામ રોકી ભાઈ"), ("Punjabi", "ਸਲਾਮ ਰੌਕੀ ਭਾਈ")]
        for a in titles { for b in titles {
            let verdict = MusicCandidateRules.evaluate(track: row(a.text, artist: "Composer X"), candidate: cand(b.text))
            if a.name == b.name { #expect(verdict.isAccepted, "\(a.name) against itself") }
            else { #expect(verdict == .rejected(.version), "\(a.name) against \(b.name)") }
        } }
    }

    @Test func plainLatinTitlesWithNoLanguageAreNotAffected() {
        #expect(penalty(row("Blinding Lights", artist: "The Weeknd"), cand("Blinding Lights", artist: "The Weeknd")) == 0)
        #expect(penalty(row("Despacito", artist: "Luis Fonsi"), cand("Despacito (Official Audio)", artist: "Luis Fonsi")) == 0)
    }

    @Test func aRowThatNamesALanguageGetsASearchWithThatWordFirst() {
        for l in Self.langs {
            let q = MusicCandidateRules.queries(for: row("Big Song (\(l))"))
            #expect(q.first?.localizedCaseInsensitiveContains(l) == true, "\(l)")
            #expect(q.count <= 4)
        }
    }
}
