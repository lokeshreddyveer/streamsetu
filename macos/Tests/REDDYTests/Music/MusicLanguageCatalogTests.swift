import Testing
import Foundation
@testable import REDDY

/// Every language works the same way: not fourteen with special cases and the rest ignored.
struct MusicLanguageCatalogTests {
    @Test func theCatalogHoldsEveryLanguageTheSystemKnows() {
        let all = MusicLanguage.allCases
        #expect(all.count >= 150)
        #expect(Set(all.map(\.rawValue)).count == all.count)          // no language twice
        for name in ["Swahili", "Turkish", "Vietnamese", "Indonesian", "Persian", "Hebrew", "Greek", "Thai", "Nepali", "Sinhala", "Urdu", "Odia", "Amharic", "Zulu", "Yoruba", "Filipino", "Polish", "Ukrainian", "Welsh", "Bhojpuri", "Maithili", "Konkani", "Tulu", "Santali", "Cantonese", "Cebuano", "Kurdish", "Tagalog", "Hmong"] {
            #expect(MusicLanguage(stated: name) != nil, "\(name)")
        }
    }

    @Test func theFourteenKeepTheirSavedNamesAndTheRestAreSavedByCode() {
        for (l, raw) in [(MusicLanguage.telugu, "telugu"), (.hindi, "hindi"), (.tamil, "tamil"), (.kannada, "kannada"), (.malayalam, "malayalam"), (.bengali, "bengali"), (.punjabi, "punjabi"),
                         (.marathi, "marathi"), (.gujarati, "gujarati"), (.english, "english"), (.spanish, "spanish"), (.korean, "korean"), (.japanese, "japanese"), (.arabic, "arabic"), (.latin, "latin")] {
            #expect(l.rawValue == raw)
        }
        #expect(MusicLanguage(stated: "Swahili")?.rawValue == "sw")
        #expect(MusicLanguage(stated: "Turkish")?.rawValue == "tr")
    }

    @Test func savedSettingsFromBeforeStillLoadAndNewLanguagesRoundTrip() throws {
        let old = try JSONDecoder().decode([MusicLanguage].self, from: Data(#"["telugu","hindi","korean"]"#.utf8))
        #expect(old == [.telugu, .hindi, .korean])
        let mixed: [MusicLanguage] = [.telugu, try #require(MusicLanguage(stated: "sw")), try #require(MusicLanguage(stated: "fa"))]
        let back = try JSONDecoder().decode([MusicLanguage].self, from: JSONEncoder().encode(mixed))
        #expect(back == mixed)
        // A value that names no language is refused, as an unknown case always was.
        #expect(throws: (any Error).self) { _ = try JSONDecoder().decode([MusicLanguage].self, from: Data(#"["klingon-ish"]"#.utf8)) }
        #expect(MusicLanguage(rawValue: "zz-nothing") == nil)
    }

    @Test func aSourcesWordsForALanguageAreAllUnderstood() {
        for (word, raw) in [("te", "telugu"), ("TE", "telugu"), ("te-IN", "telugu"), ("te_IN", "telugu"), ("tel", "telugu"), ("Telugu", "telugu"), ("  telugu  ", "telugu"),
                            ("pt-BR", "pt"), ("PT", "pt"), ("swa", "sw"), ("Swahili", "sw"), ("zh-Hans", "zh"), ("en-US", "english"), ("es-419", "spanish"), ("fil", "fil"), ("tl", "fil"), ("Tagalog", "fil"), ("fil-PH", "fil"), ("bho", "bho"), ("yue", "yue"), ("tcy", "tcy"), ] {
            #expect(MusicLanguage(stated: word)?.rawValue == raw, "\(word)")
        }
        #expect(MusicLanguage(stated: "Latin") == nil && MusicLanguage(stated: "latin") == nil, "a genre called Latin is never a language a source states")
        #expect(MusicLanguage(stated: "Classical Latin")?.rawValue == "la")
        for junk in ["", " ", "zz", "xx-YY", "not a language at all", "123", "t3", "-", "🙂", String(repeating: "a", count: 40)] { #expect(MusicLanguage(stated: junk) == nil, "\(junk.debugDescription)") }
    }

    @Test func writingSystemsAreNamedByTheLanguageThatStandsForThem() {
        #expect(MusicLanguage.marathi.script == .hindi)
        #expect(MusicLanguage(stated: "ne")?.script == .hindi)
        #expect(MusicLanguage(stated: "uk")?.script == MusicLanguage(stated: "ru"))
        #expect(MusicLanguage(stated: "fa")?.script == .arabic && MusicLanguage(stated: "ur")?.script == .arabic)
        #expect(MusicLanguage(stated: "bho")?.script == .hindi && MusicLanguage(stated: "tcy")?.script == .kannada && MusicLanguage(stated: "yue")?.script == MusicLanguage(stated: "zh"))
        #expect(MusicLanguage.telugu.script == .telugu && MusicLanguage.korean.script == .korean)
        for l in ["en", "es", "sw", "tr", "vi", "id", "fr", "de", "pl"].compactMap({ MusicLanguage(stated: $0) }) { #expect(l.script == .latin, "\(l.rawValue)") }
        #expect(MusicLanguage.latin.script == .latin)
    }

    @Test func textInAnyWritingSystemIsRecognised() {
        func code(_ t: String) -> String? { MusicLanguageDetector.language(of: t)?.rawValue }
        #expect(code("สวัสดี ที่รัก") == "th" && code("שלום עולם") == "he" && code("Привет мир") == "ru" && code("Γειά σου κόσμε") == "el")
        #expect(code("ආයුබෝවන්") == "si" && code("ଓଡ଼ିଆ ଗୀତ") == "or" && code("ქართული") == "ka" && code("Հայերեն") == "hy")
        #expect(code("ᱥᱟᱱᱛᱟᱲᱤ ᱜᱟᱱ") == "sat")
        #expect(code("తెలుగు పాట") == "telugu" && code("ಕನ್ನಡ ಹಾಡು") == "kannada")
        #expect(code("夜に駆ける") == "japanese")          // kanji and kana: Japanese, not Chinese
        #expect(code("東京ブギウギ") == "japanese")
        #expect(code("我的中国心") == "zh")          // Han alone
        #expect(code("사랑해 愛") == "korean")          // hangul with a hanja
        #expect(code("Blinding Lights") == "latin" && code("") == nil && code("12 34") == nil)
    }

    @Test func aLanguageKnowsItsCountriesAndACountryItsLanguages() {
        #expect(MusicLanguage.telugu.countries == ["in"])
        #expect(MusicLanguage.spanish.countries.contains("mx") && MusicLanguage.spanish.countries.contains("es"))
        #expect(MusicLanguageCatalog.languages(ofCountry: "in").prefix(3).map(\.rawValue) == ["hindi", "telugu", "tamil"])
        #expect(MusicLanguageCatalog.languages(ofCountry: "IN").count == MusicLanguageCatalog.languages(ofCountry: "in").count)
        #expect(MusicLanguageCatalog.languages(ofCountry: "zz").isEmpty && MusicLanguageCatalog.languages(ofCountry: "").isEmpty)
        // every language a country lists exists in the catalogue
        for (country, codes) in MusicLanguageCatalog.countryLanguages { for c in codes { #expect(MusicLanguage(stated: c) != nil, "\(country): \(c)") } }
    }

    @Test func everyLanguageHasANameAndTheTagsToFindItsMusic() {
        for l in MusicLanguage.allCases {
            #expect(!l.englishName.isEmpty && !l.displayName.isEmpty && !l.menuName.isEmpty, "\(l.rawValue)")
            #expect(!l.lastFMTags.isEmpty, "\(l.rawValue)")
        }
        #expect(MusicLanguage.telugu.lastFMTags.contains("telugu") && MusicLanguage.telugu.lastFMTags.contains("tollywood"))
        #expect(MusicLanguage.korean.lastFMTags.contains("k-pop"))
        #expect(MusicLanguage.telugu.nativeName == "తెలుగు" && MusicLanguage.english.nativeName == nil)
        #expect(MusicLanguage(stated: "sw")?.nativeName?.isEmpty == false)
    }

    @Test func theListIsOrderedAndLatinIsNeverAChoice() {
        let all = MusicLanguage.allCases
        #expect(Array(all.prefix(3)) == [.telugu, .hindi, .tamil] && all.last == .latin)
        #expect(!MusicLanguage.pickable.contains(.latin) && MusicLanguage.pickable.count == all.count - 1)
        let others = all.dropFirst(14).dropLast().map(\.englishName)
        #expect(others == others.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending })
    }

    @Test func theOldRulesAboutListsAndCountriesStillHold() {
        #expect(MusicLanguage.telugu.jioSaavnCode == "telugu" && MusicLanguage.marathi.jioSaavnCode == nil && MusicLanguage(stated: "sw")?.jioSaavnCode == nil)
        #expect(MusicLanguage.telugu.chartCountry == nil && MusicLanguage.english.chartCountry == nil)          // own list / Latin letters
        #expect(MusicLanguage.korean.chartCountry == "kr" || MusicLanguage.korean.chartCountry != nil)
        #expect(MusicLanguage.telugu.isSouthAsian && !MusicLanguage.korean.isSouthAsian)
    }
}
