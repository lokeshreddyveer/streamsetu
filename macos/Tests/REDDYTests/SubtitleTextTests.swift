import Testing
import Foundation
@testable import REDDY

@Suite("Subtitle text encodings") struct SubtitleTextTests {
    private func srt(_ line: String, eol: String = "\n") -> String {
        ["1", "00:00:01,000 --> 00:00:05,000", line, "", "2", "00:00:06,000 --> 00:00:08,000", line, ""].joined(separator: eol)
    }
    private func expectRead(_ line: String, as e: SubtitleEncoding, eol: String = "\n", bom: Bool = false, sourceLocation: SourceLocation = #_sourceLocation) {
        var data = srt(line, eol: eol).data(using: e == .utf8 ? .utf8 : e == .utf16LE ? .utf16LittleEndian : .utf16BigEndian) ?? Data()
        if e != .utf8 && e != .utf16LE && e != .utf16BE { return }
        if bom { data = (e == .utf8 ? Data([0xEF, 0xBB, 0xBF]) : e == .utf16LE ? Data([0xFF, 0xFE]) : Data([0xFE, 0xFF])) + data }
        let r = SubtitleText.decode(data)
        #expect(r.text == srt(line), "\(e) bom=\(bom)", sourceLocation: sourceLocation)
    }

    /// (text, the encoding it must be read as). Typical subtitle lines, a few words long.
    private static let legacy: [(String, SubtitleEncoding)] = [
        ("Příliš žluťoučký kůň úpěl ďábelské ódy.", .centralEuropean), ("Dobrý večer, jak se máte? Děkuji, dobře.", .centralEuropean),
        ("Zażółć gęślą jaźń. Dzień dobry, co słychać?", .centralEuropean), ("Árvíztűrő tükörfúrógép, jó estét kívánok!", .centralEuropean),
        ("Ľudia sú šťastní, čo ste povedali? Ďakujem.", .centralEuropean), ("Dobrodošli, što radite večeras? Čekam te.", .centralEuropean),
        ("Bună seara, ce faceţi? Mulţumesc, şi eu.", .centralEuropean),
        ("Café déjà vu – “naïve” señor, ça va très bien.", .western), ("Möchten Sie ein Bier? Wie groß ist die Straße?", .western),
        ("¿Dónde está la biblioteca? ¡Qué sorpresa, mañana!", .western), ("Não sei o que você quer, coração. Está bem.", .western),
        ("Così è la città, perché più tardi.", .western), ("Vær så god, bjørn og blåbær på øen.", .western),
        ("Hyvää yötä, älä mene sinne, tämä on työtä.", .western), ("Þetta er mjög gott, takk fyrir mig.", .western),
        ("Çağrı şişe ığdır, öğretmen güzel bir İstanbul.", .turkish),
        ("Šis ir ļoti labi, ņemiet ģitāru, ķēniņš.", .baltic), ("Ačiū, labai gerai, ąžuolas žaliuoja šiandien.", .baltic),
        ("Привет мир, это тест субтитров. Как дела?", .cyrillic), ("Добрий вечір, як справи? Дякую, добре, їжак.", .cyrillic),
        ("Здравейте, как сте? Благодаря много.", .cyrillic), ("Καλημέρα κόσμε, δοκιμή υποτίτλων. Τι κάνεις;", .greek),
        ("שלום עולם זהו מבחן כתוביות. מה שלומך", .hebrew), ("مرحبا بالعالم هذا اختبار الترجمة. كيف حالك", .arabic),
        ("สวัสดีชาวโลก ทดสอบคำบรรยาย คุณสบายดีไหม", .thai),
        ("こんにちは世界、字幕のテストです。お元気ですか？", .japanese), ("你好世界，这是字幕测试。你们说什么？", .chineseSimplified),
        ("你好世界，這是字幕測試。你們說什麼？", .chineseTraditional), ("안녕하세요 세계 자막 테스트입니다. 잘 지내세요?", .korean),
    ]

    @Test func everyLanguageIsReadBackExactlyInItsOwnEncoding() {
        for (line, enc) in Self.legacy {
            guard let data = srt(line).data(using: enc.stringEncodingForTests) else { Issue.record("cannot encode \(line) as \(enc)"); continue }
            let r = SubtitleText.decode(data)
            #expect(r.text == srt(line), "\(enc): \(line) -> \(r.text.split(separator: "\n")[2]) (read as \(r.encoding))")
        }
    }


    /// Lines written after the scoring was tuned, so they were not used to shape it.
    private static let heldOut: [(String, SubtitleEncoding)] = [
        ("Kde je nádraží? Musíme už jít, je pozdě.", .centralEuropean), ("Co się stało z moim samochodem? Nie wiem, proszę pana.", .centralEuropean),
        ("Nem tudom, hová menjünk ma este. Köszönöm szépen.", .centralEuropean), ("Hvala vam, vidimo se sutra ujutro u gradu.", .centralEuropean),
        ("Nu ştiu unde e ţara asta, dar mă duc acasă.", .centralEuropean), ("Aký je váš názov? Ľahko sa to hovorí.", .centralEuropean),
        ("Où est la gare? Je ne sais pas, mon frère est là-bas.", .western), ("Ich weiß nicht, wo wir übernachten können.", .western),
        ("El niño comió pan con jamón y se fue a la cama.", .western), ("Eu não tenho certeza, mas a ação foi ótima.", .western),
        ("Jeg har ikke set hende siden i går, søn.", .western), ("Hän lähti kotiin, koska oli myöhä.", .western), ("Ik heb geen idee, maar ze is geweldig.", .western),
        ("Bugün hava çok güzel, ışık her yerde.", .turkish), ("Ačiū, laba naktis, ąžuolas žaliuoja visur.", .baltic),
        ("Я не знаю, где он находится. Пойдём домой.", .cyrillic), ("Що ти робиш сьогодні ввечері? Нічого особливого.", .cyrillic),
        ("Той не знае къде е гарата, но ще дойде.", .cyrillic), ("Где ты был вчера? Мы тебя искали везде.", .cyrillicKOI8),
        ("Δεν ξέρω πού πάμε απόψε, αλλά θα έρθω μαζί σου.", .greek), ("אני לא יודע לאן אנחנו הולכים הערב, אבל אבוא איתך.", .hebrew),
        ("لا أعرف إلى أين سنذهب هذا المساء، لكنني سآتي معك.", .arabic), ("ฉันไม่รู้ว่าเราจะไปที่ไหนคืนนี้ แต่ฉันจะไปกับคุณ", .thai),
        ("今夜どこへ行くのかわかりませんが、一緒に行きます。", .japanese), ("我不知道今晚我们去哪里，但是我会和你一起去。", .chineseSimplified),
        ("我不知道今晚我們去哪裡，但是我會和你一起去。", .chineseTraditional), ("오늘 밤 어디로 가는지 모르겠지만 같이 갈게요.", .korean),
    ]

    @Test func linesWrittenAfterTuningAreAlsoReadCorrectly() {
        var wrong: [String] = []
        for (line, enc) in Self.heldOut {
            guard let data = srt(line).data(using: enc.stringEncodingForTests) else { Issue.record("cannot encode \(line) as \(enc)"); continue }
            let r = SubtitleText.decode(data)
            if r.text != srt(line) { wrong.append("\(enc) read as \(r.encoding): \(line)") }
        }
        #expect(wrong.isEmpty, "\(wrong)")
    }

    @Test func unicodeFilesWithAndWithoutByteOrderMarks() {
        for line in ["Привет 你好 café", "Hello, plain ASCII", "Příliš žluťoučký kůň", "안녕하세요 こんにちは"] {
            for e in [SubtitleEncoding.utf8, .utf16LE, .utf16BE] {
                for eol in ["\n", "\r\n", "\r"] { for bom in [true, false] { expectRead(line, as: e, eol: eol, bom: bom) } }
            }
        }
    }

    @Test func utf16WithLineFeedOnlyKeepsTheFirstCharacter() {
        let data = Data([0xFF, 0xFE]) + srt("Привет мир").data(using: .utf16LittleEndian)!
        #expect(SubtitleText.decode(data).text.contains("\nПривет мир\n"))
    }

    @Test func mixedLineEndingsBecomeLineFeeds() {
        let s = "1\r\n00:00:01,000 --> 00:00:02,000\nOne\r\rTwo\n\r\n"
        let r = SubtitleText.decode(Data(s.utf8))
        #expect(!r.text.contains("\r") && r.text.contains("One\n\nTwo"))
    }

    @Test func aFewStrayBytesInUTF8DoNotTurnItIntoALegacyEncoding() {
        var data = Data(srt("Příliš žluťoučký kůň úpěl ďábelské ódy").utf8)
        data.insert(0xFF, at: data.count - 5)
        let r = SubtitleText.decode(data)
        #expect(r.encoding == .utf8 && r.damaged && r.text.contains("žluťoučký"))
    }

    @Test func aCutOffUTF16FileStillReads() {
        var data = Data([0xFF, 0xFE]) + srt("Hello").data(using: .utf16LittleEndian)!
        data.removeLast()
        let r = SubtitleText.decode(data)
        #expect(r.text.hasPrefix("1\n00:00:01,000") && r.encoding == .utf16LE)
    }

    @Test func emptyAndBinaryInputNeverCrash() {
        #expect(SubtitleText.decode(Data()).text == "")
        _ = SubtitleText.decode(Data((0..<2000).map { UInt8($0 % 251) }))
        _ = SubtitleText.decode(Data([0xFF]))
        _ = SubtitleText.decode(Data([0xFF, 0xFE, 0x00]))
    }

    @Test func aChosenEncodingOverridesTheGuess() {
        let data = "Příliš žluťoučký kůň".data(using: .windowsCP1250)!
        let r = SubtitleText.decode(data, forced: .centralEuropean)
        #expect(r.text == "Příliš žluťoučký kůň" && !r.ambiguous)
        #expect(SubtitleText.decode(data, forced: .western).text != "Příliš žluťoučký kůň")
        #expect(SubtitleText.decode(Data([0x41, 0xFF, 0x42]), forced: .utf8).damaged)
    }

    @Test func textIsAmbiguousWhenTwoReadingsFitAboutEqually() {
        // Byte 0xE3 alone is ã in Windows-1252 and ă in Windows-1250: nothing says which language this is.
        let data = Data("1\n00:00:01,000 --> 00:00:02,000\nma".utf8) + Data([0xE3]) + Data("\n".utf8)
        #expect(SubtitleText.decode(data).ambiguous)
        #expect(SubtitleText.decode(data, hint: "ro").text.contains("ă") || SubtitleText.decode(data, hint: "pt").text.contains("ã"))
    }

    /// Latvian ā and ī are the same bytes as French â and î: only a guess is possible, so the file is flagged, the language hint settles it, and the menu can override.
    @Test func latvianLooksLikeFrenchUntilTheLanguageIsKnown() {
        let data = srt("Mans vārds ir Jānis, es dzīvoju Rīgā.").data(using: SubtitleEncoding.baltic.stringEncodingForTests)!
        #expect(SubtitleText.decode(data).ambiguous)
        #expect(SubtitleText.decode(data, hint: "lv").text == srt("Mans vārds ir Jānis, es dzīvoju Rīgā."))
        #expect(SubtitleText.decode(data, forced: .baltic).text == srt("Mans vārds ir Jānis, es dzīvoju Rīgā."))
    }

    @Test func controlBytesAndTruncatedCharactersDoNotRuleOutTheRightEncoding() {
        var cyr = srt("Привет мир, это тест субтитров").data(using: .windowsCP1251)!; cyr.append(0x1A)
        #expect(SubtitleText.decode(cyr).text == srt("Привет мир, это тест субтитров") && SubtitleText.decode(cyr).encoding == .cyrillic)
        var sj = srt("こんにちは世界、字幕のテストです").data(using: .shiftJIS)!; sj.append(0x82)           // a cut-off two-byte character
        #expect(SubtitleText.decode(sj).encoding == .japanese)
        var nul = srt("Příliš žluťoučký kůň úpěl").data(using: .windowsCP1250)!; nul.insert(0, at: 20)
        #expect(SubtitleText.decode(nul).text.contains("žluťoučký"))
    }

    @Test func aPoundSignInEnglishStaysAPoundSign() {
        let data = srt("That costs £5, mate.").data(using: .windowsCP1252)!
        #expect(SubtitleText.decode(data).text == srt("That costs £5, mate."))
    }

    @Test func englishWithCurlyApostrophesIsNotMarkedUncertain() {
        let r = SubtitleText.decode(srt("I don’t know – “really”.").data(using: .windowsCP1252)!)
        #expect(r.text == srt("I don’t know – “really”.") && !r.ambiguous)
    }

    @Test func longDenseCyrillicInUTF16WithoutAByteOrderMarkIsRecognised() {
        let long = String(repeating: "Это очень длинная строка субтитров на русском языке. ", count: 6)
        for e in [String.Encoding.utf16LittleEndian, .utf16BigEndian] {
            let r = SubtitleText.decode(srt(long).data(using: e)!)
            #expect(r.text == srt(long), "\(e)")
        }
    }

    @Test func isoLatin2AndDosCyrillicAndEUCJPAreRecognised() {
        let pl = "Zażółć gęślą jaźń. Dzień dobry, co słychać u Państwa?"
        let isoPL = SubtitleText.decode(srt(pl).data(using: .isoLatin2)!)
        #expect(isoPL.text == srt(pl))
        let ru = "Привет мир, это тест субтитров. Как дела у тебя сегодня?"
        let dos = SubtitleText.decode(srt(ru).data(using: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosRussian.rawValue))))!)
        #expect(dos.text == srt(ru))
        let jp = "こんにちは世界、字幕のテストです。お元気ですか？今日はいい天気ですね。"
        #expect(SubtitleText.decode(srt(jp).data(using: .japaneseEUC)!).text == srt(jp))
    }

    @Test func doubleCarriageReturnLineEndingsAreOneLineBreak() {
        let r = SubtitleText.decode(Data("1\r\r\n00:00:01,000 --> 00:00:02,000\r\r\nHello\r\r\nthere\r\r\n\r\r\n".utf8))
        #expect(r.text.contains("Hello\nthere\n\n"))
    }

    @Test func aChosenEncodingKeepsEveryLineEvenWhenSomeBytesDoNotFit() {
        var data = Data("Příliš\n".utf8)                       // valid UTF-8 line
        data.append(contentsOf: "žluťoučký\n".data(using: .windowsCP1250)!)
        data.append(contentsOf: [0x41, 0x81, 0x42, 0x0A])     // 0x81 is undefined in Windows-1250? keep line either way
        let r = SubtitleText.decode(data, forced: .centralEuropean)
        #expect(r.text.contains("žluťoučký") && r.text.split(separator: "\n").count == 3)
    }

    @Test func westernTextWithGuillemetsOrPoundsIsNotTurnedIntoCentralEuropean() {
        for line in ["«Perché è così?»", "Ramón owes £5", "English with one é and a © sign"] {
            let r = SubtitleText.decode(srt(line).data(using: .windowsCP1252)!)
            #expect(r.encoding == .western && r.text == srt(line), "\(line)")
        }
    }

    @Test func aBadByteAfterTheDetectionSampleDoesNotDropTheRestOfALongFile() {
        let cue = "Привет мир, это тест субтитров на русском языке"
        var data = Data()
        for i in 0..<900 { data.append(contentsOf: "\(i)\n00:00:01,000 --> 00:00:02,000\n\(cue)\n\n".data(using: .windowsCP1251)!) }
        #expect(data.count > 30_000)
        data.append(0x98)                                          // undefined in Windows-1251
        data.append(contentsOf: "9999\n00:00:01,000 --> 00:00:02,000\nПоследняя строка\n".data(using: .windowsCP1251)!)
        let r = SubtitleText.decode(data)
        #expect(r.encoding == .cyrillic && r.text.contains("Последняя строка"))
    }

    @Test func utf8WithNulPaddingStillReadsAsUTF8() {
        let body = String(repeating: "Привет мир, это строка субтитров.\n", count: 20)
        let data = Data(body.utf8) + Data(repeating: 0, count: 2048)
        #expect(SubtitleText.decode(data).text.hasPrefix("Привет мир") && SubtitleText.decode(data).encoding == .utf8)
    }

    @Test func utf16WithIdeographicSpacesIsStillRecognisedWithoutAByteOrderMark() {
        let line = String(repeating: "こんにちは　世界。お元気ですか？", count: 8)
        let r = SubtitleText.decode(srt(line).data(using: .utf16LittleEndian)!)
        #expect(r.text == srt(line))
    }

    @Test func decodingALargeFileStaysFast() {
        let cue = "Привет мир, это тест субтитров на русском языке"
        var data = Data()
        for i in 0..<2400 { data.append(contentsOf: "\(i)\n00:00:01,000 --> 00:00:02,000\n\(cue)\n\n".data(using: .windowsCP1251)!) }
        let t = Date()
        _ = SubtitleText.decode(data)
        print("SUBTIMING \(data.count) bytes: \(Date().timeIntervalSince(t)) s")
        #expect(Date().timeIntervalSince(t) < 3)
    }

    @Test func aLongAsciiHeaderDoesNotHideTheEncodingOfTheTextAfterIt() {
        var text = "[Script Info]\nTitle: test\n"
        text += String(repeating: "Style: Default,Arial,20,&H00FFFFFF,&H000000FF,&H00000000,&H00000000\n", count: 400)
        text += "[Events]\nDialogue: 0,0:00:01.00,0:00:05.00,Default,,0,0,0,,Привет мир, это тест субтитров\n"
        let r = SubtitleText.decode(text.data(using: .windowsCP1251)!)
        #expect(r.encoding == .cyrillic && r.text.contains("Привет мир"))
    }

    @Test func oneBadByteNearTheTopDoesNotExcludeTheRightEncoding() {
        let line = "Привет мир, это тест субтитров на русском языке"
        var data = srt(line).data(using: .windowsCP1251)!
        data.insert(0x98, at: 12)                                  // undefined in Windows-1251, inside the first cue's time line
        let r = SubtitleText.decode(data)
        #expect(r.encoding == .cyrillic && r.text.contains(line))
    }

    @Test func anEncodingTheListDoesNotHaveIsFlaggedNotPassedOffAsFine() {
        let dos437 = Data("1\n00:00:01,000 --> 00:00:02,000\nHur mår du, hälsa på människor\n".utf8.map { $0 }) // placeholder bytes replaced below
        _ = dos437
        var bytes = Data("1\n00:00:01,000 --> 00:00:02,000\nHur m".utf8)
        bytes.append(contentsOf: [0x86]); bytes.append(contentsOf: Data("r du, h".utf8)); bytes.append(contentsOf: [0x84]); bytes.append(contentsOf: Data("lsa p".utf8)); bytes.append(contentsOf: [0x86]); bytes.append(contentsOf: Data(" m".utf8)); bytes.append(contentsOf: [0x84]); bytes.append(contentsOf: Data("nniskor\n".utf8))
        #expect(SubtitleText.decode(bytes).ambiguous)
    }

    @Test func fewAccentedUTF8CharactersWithACutOffEndStillReadAsUTF8() {
        var data = Data(String(repeating: "I don’t know. ", count: 10).utf8)
        data.append(contentsOf: [0xE2, 0x80])                      // a curly apostrophe cut off after two bytes
        let r = SubtitleText.decode(data)
        #expect(r.encoding == .utf8 && r.damaged && r.text.contains("don’t"))
    }

    @Test func aPoundSignAloneInAPolishOrWesternFileIsFlaggedNotGuessedSilently() {
        let r = SubtitleText.decode(srt("Costs £5").data(using: .windowsCP1252)!)
        #expect(r.text == srt("Costs £5") || r.ambiguous)
    }

    @Test func plainASCIIIsLeftAlone() {
        let s = srt("Just English here.")
        let r = SubtitleText.decode(Data(s.utf8))
        #expect(r.text == s && r.encoding == .utf8 && !r.ambiguous)
    }
}

private extension SubtitleEncoding {
    var stringEncodingForTests: String.Encoding {
        func cf(_ e: CFStringEncodings) -> String.Encoding { String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(e.rawValue))) }
        switch self {
        case .centralEuropean: return .windowsCP1250
        case .western: return .windowsCP1252
        case .turkish: return .windowsCP1254
        case .baltic: return cf(.windowsBalticRim)
        case .cyrillic: return .windowsCP1251
        case .cyrillicKOI8: return cf(.KOI8_R)
        case .greek: return .windowsCP1253
        case .hebrew: return cf(.windowsHebrew)
        case .arabic: return cf(.windowsArabic)
        case .thai: return cf(.dosThai)
        case .japanese: return .shiftJIS
        case .chineseSimplified: return cf(.GB_18030_2000)
        case .chineseTraditional: return cf(.big5)
        case .korean: return cf(.EUC_KR)
        default: return .utf8
        }
    }
}
