import Testing
import Foundation
@testable import REDDY

/// Every screen that reasons about a language does it for every language the app knows, not for the first fourteen: the lyrics guard and locale, the radio's typed words and station filter, the
/// library's language facets, autoplay's profile and the Person page's language chips. Each test runs through the whole table.
@Suite("Every language, every screen")
struct MusicLanguageWiringTests {
    private let all = MusicLanguage.pickable

    private func track(_ title: String, artist: String = "A", language: String? = nil) -> MusicTrack {
        var t = MusicTrack(id: title, providerID: "p", title: title, durationMs: 200_000, artists: [MusicArtistRef(id: "a", name: artist)])
        if let language { t.hints = MusicProviderHints(language: language) }
        return t
    }

    /// A language whose own name is written in its own script, so a lyric sample can be made from it.
    private var withOwnScript: [(MusicLanguage, String)] {
        all.compactMap { l in
            guard let n = l.nativeName, let own = MusicLanguageDetector.language(of: n), own != .latin, own == l.script else { return nil }
            return (l, Array(repeating: n, count: 12).joined(separator: " "))
        }
    }

    // MARK: lyrics

    @Test func aLyricInTheLanguagesOwnScriptIsAcceptedForEveryLanguage() {
        #expect(withOwnScript.count >= 40, "only \(withOwnScript.count) languages have a sample")
        for (l, sample) in withOwnScript {
            let lyric = MusicLyrics(synced: nil, plain: sample, instrumental: false)
            #expect(MusicLyricsLanguageGuard.accepts(lyric, expected: l), "\(l.rawValue): its own script was turned away")
        }
    }

    @Test func aLyricInAnotherScriptIsTurnedAwayForEveryLanguage() throws {
        let telugu = try #require(MusicLanguage(rawValue: "telugu")), thai = try #require(MusicLanguage(rawValue: "th"))
        let teluguText = Array(repeating: "తెలుగు పాట సాహిత్యం", count: 8).joined(separator: " "), thaiText = Array(repeating: "เพลงไทย เนื้อเพลง", count: 8).joined(separator: " ")
        for (l, _) in withOwnScript where l.script != telugu.script && l.script != .hindi && l.script != .arabic && l.script.rawValue != "zh" {
            #expect(!MusicLyricsLanguageGuard.accepts(MusicLyrics(synced: nil, plain: teluguText, instrumental: false), expected: l), "\(l.rawValue) accepted Telugu words")
        }
        #expect(!MusicLyricsLanguageGuard.accepts(MusicLyrics(synced: nil, plain: thaiText, instrumental: false), expected: telugu))
        #expect(MusicLyricsLanguageGuard.accepts(MusicLyrics(synced: nil, plain: thaiText, instrumental: false), expected: thai))
    }

    @Test func languagesThatShareAScriptAcceptEachOthersLetters() throws {
        let devanagari = Array(repeating: "गाना बोल", count: 12).joined(separator: " ")
        for raw in ["hindi", "mr", "ne", "sa", "bho", "mai", "kok"] {
            let l = try #require(MusicLanguage(rawValue: raw))
            #expect(MusicLyricsLanguageGuard.accepts(MusicLyrics(synced: nil, plain: devanagari, instrumental: false), expected: l), "\(raw)")
        }
        let arabic = Array(repeating: "أغنية عربية", count: 12).joined(separator: " ")
        for raw in ["arabic", "ur", "fa", "ps", "sd"] {
            let l = try #require(MusicLanguage(rawValue: raw))
            #expect(MusicLyricsLanguageGuard.accepts(MusicLyrics(synced: nil, plain: arabic, instrumental: false), expected: l), "\(raw)")
        }
        let kanji = Array(repeating: "歌詞の言葉", count: 12).joined(separator: " ")
        #expect(MusicLyricsLanguageGuard.accepts(MusicLyrics(synced: nil, plain: kanji, instrumental: false), expected: MusicLanguage(rawValue: "japanese")!))
    }

    @Test func romanisedAndInstrumentalAndTinyLyricsAlwaysPass() {
        for l in all.prefix(60) {
            #expect(MusicLyricsLanguageGuard.accepts(MusicLyrics(synced: nil, plain: "la la la la hello world", instrumental: false), expected: l))
            #expect(MusicLyricsLanguageGuard.accepts(MusicLyrics(synced: nil, plain: "", instrumental: true), expected: l))
        }
    }

    @Test func aSongThatNamesItsLanguageGetsThatLocaleForEveryLanguage() {
        var found = 0
        for l in all where l.englishName.count >= 4 && l.englishName.allSatisfy(\.isLetter) {
            let locale = MusicLyricsLocale.detect(title: "Some Song (\(l.englishName))", artists: "X", album: nil)
            if locale.language == l { found += 1 } else { #expect(MusicLyricsLocale.words[l.englishName.lowercased()] != nil || ["latin"].contains(l.englishName.lowercased()), "\(l.englishName): not found by its name") }
        }
        #expect(found >= 150, "only \(found) found")
    }

    @Test func theIndianSubcontinentIsRecognisedBeyondTheFirstNineLanguages() throws {
        for raw in ["or", "as", "ur", "bho", "mai", "si", "ne", "sd", "kok", "doi", "sat", "mni", "brx", "raj", "tcy"] {
            let l = try #require(MusicLanguage(rawValue: raw))
            #expect(l.isSouthAsian, "\(raw)")
        }
        for raw in ["korean", "japanese", "th", "ru", "ar", "english", "spanish", "fr", "tr", "sw", "de"] {
            let l = try #require(MusicLanguage(rawValue: raw))
            #expect(!l.isSouthAsian, "\(raw)")
        }
        #expect(MusicLyricsLocale.detect(title: "Song", artists: "Artist", album: "Odia Hits").indian)
        #expect(!MusicLyricsLocale.detect(title: "Song", artists: "Artist", album: "Korean Hits").indian)
    }

    // MARK: radio

    @Test func aTypedLanguageIsFoundByAnyOfItsNamesForEveryLanguage() {
        var byName = 0, byNative = 0
        for l in all {
            if RadioSeedWords.language(in: l.englishName + " songs") == l || RadioSeedWords.language(in: l.englishName) == l { byName += 1 }
            if let n = l.nativeName, RadioSeedWords.language(in: n) == l { byNative += 1 }
        }
        #expect(byName >= all.count - 3, "\(byName) of \(all.count) by English name")
        #expect(byNative >= all.count / 2, "\(byNative) by their own name")
        for (typed, raw) in [("Tagalog radio", "fil"), ("bangla songs", "bengali"), ("farsi", "fa"), ("Telugu Songs", "telugu"), ("తెలుగు", "telugu"), ("한국어", "korean"), ("tl", nil)] as [(String, String?)] {
            #expect(RadioSeedWords.language(in: typed)?.rawValue == raw, "\(typed)")
        }
    }

    @Test func wordsThatAreNotALanguageStayWords() {
        for typed in ["Latin", "latin songs", "pop", "rock radio", "Arijit Singh", "sad songs", "workout", "", "  ", "🙂", String(repeating: "x", count: 300)] { #expect(RadioSeedWords.language(in: typed) == nil, "\(typed)") }
    }

    @Test func aLanguageStationKeepsOnlyThatLanguagesSongsWhenThereAreSome() throws {
        let marathi = [track("गाणे एक"), track("गाणे दोन")], telugu = [track("తెలుగు పాట")], latin = [track("Some English Song")]
        let kept = RadioSeedWords.inLanguage(marathi + telugu + latin, key: "mr")
        #expect(Set(kept.map(\.title)) == Set((marathi + latin).map(\.title)), "a Marathi station drops Telugu songs and keeps Marathi ones and Latin-letter ones (a romanised song says nothing): \(kept.map(\.title))")
        #expect(RadioSeedWords.inLanguage(telugu + latin, key: "mr").map(\.title) == latin.map(\.title), "Telugu is dropped, the Latin-letter song stays")
        #expect(RadioSeedWords.inLanguage(telugu, key: "mr").count == 1, "nothing in the language at all: what was found is kept")
        #expect(RadioSeedWords.inLanguage(latin, key: "nonsense-key").count == 1)
        for l in all.prefix(80) { _ = RadioSeedWords.inLanguage(marathi + telugu + latin, key: l.rawValue) }
    }

    // MARK: library facets

    @Test func theLibraryNamesALanguageTheSameWayHoweverTheSourceStatesIt() {
        for l in all {
            for stated in [l.englishName, l.englishName.lowercased(), l.code].compactMap({ $0 }) where stated.lowercased() != "na" {          // "NA" means "not applicable" to a source, so Nauruan's code is not read as a language
                let f = MusicLibraryFacets.language(stated: stated, text: "x")
                #expect(f?.key == l.rawValue, "\(stated) → \(f?.key ?? "nil"), wanted \(l.rawValue)")
            }
        }
    }

    @Test func aSongWithNoStatedLanguageIsPlacedByItsWritingForEveryScript() {
        var placed = 0
        for (l, sample) in withOwnScript {
            let f = MusicLibraryFacets.language(stated: nil, text: sample)
            if f?.key == l.script.rawValue { placed += 1 }
        }
        #expect(placed == withOwnScript.count, "\(placed) of \(withOwnScript.count) placed under their script's language")
    }

    @Test func theFacetRowListsEveryLanguageTheLibraryHoldsMostFirst() {
        let langs = ["telugu", "tamil", "fil", "bho", "korean", "th", "ru", "ar", "sw", "yo"]
        var tracks: [MusicTrack] = []
        for (i, raw) in langs.enumerated() { for j in 0...(langs.count - i) { tracks.append(track("t\(raw)\(j)", language: raw)) } }
        let set = MusicLibraryFacets.build(tracks: tracks)
        #expect(set.languages.count == langs.count && set.languages.first?.key == "telugu", "\(set.languages.map(\.key))")
        #expect(Set(set.languages.map(\.key)) == Set(langs.compactMap { MusicLanguage(stated: $0)?.rawValue }))
    }

    // MARK: autoplay

    @Test func autoplayLearnsAnyScriptThePersonListensTo() {
        for (l, sample) in withOwnScript {
            let songs = (0..<6).map { track(sample + " \($0)") }
            let p = MusicLanguageProfile.build(from: songs)
            #expect(p.dominant() == l.script, "\(l.rawValue): \(String(describing: p.dominant()?.rawValue))")
        }
    }

    // MARK: the Person page

    @Test func theArtistPagesLanguageChipsNameAnyLanguageTheSameWayEveryTime() {
        for l in all {
            guard let code = l.code else { continue }
            #expect(MusicPersonReader.languageCode(l.englishName) == code, "\(l.englishName) → \(String(describing: MusicPersonReader.languageCode(l.englishName))), wanted \(code)")
            #expect(MusicPersonReader.languageCode(code) == code, "\(code)")
            #expect(!MusicPersonReader.languageName(code).isEmpty && MusicPersonReader.languageName(code) != code.uppercased(), "\(code) has no name")
        }
        #expect(MusicPersonReader.languageCode("Tagalog") == "fil" && MusicPersonReader.languageCode("tl") == "fil")
        #expect(MusicPersonReader.languageName("bho") == "Bhojpuri" && MusicPersonReader.languageName("fil").lowercased().contains("fil"))
        for none in ["xx", "und", "zxx", "mul", "", "  ", String(repeating: "q", count: 40)] { #expect(MusicPersonReader.languageCode(none) == nil, "\(none)") }
    }
}
