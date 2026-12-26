import Foundation

/// The text encodings a subtitle file can be read as. `automatic` is not one of them: it asks `SubtitleText` to work the encoding out.
enum SubtitleEncoding: String, CaseIterable, Identifiable, Sendable {
    case utf8, utf16LE, utf16BE
    case western, centralEuropean, centralEuropeanISO, baltic, turkish
    case cyrillic, cyrillicKOI8, cyrillicDOS, greek, hebrew, arabic, thai
    case japanese, japaneseEUC, chineseSimplified, chineseTraditional, korean

    var id: String { rawValue }

    var label: String {
        switch self {
        case .utf8: "Unicode (UTF-8)"
        case .utf16LE: "Unicode (UTF-16 little-endian)"
        case .utf16BE: "Unicode (UTF-16 big-endian)"
        case .western: "Western (Windows-1252)"
        case .centralEuropean: "Central European (Windows-1250)"
        case .centralEuropeanISO: "Central European (ISO 8859-2)"
        case .baltic: "Baltic (Windows-1257)"
        case .turkish: "Turkish (Windows-1254)"
        case .cyrillic: "Cyrillic (Windows-1251)"
        case .cyrillicKOI8: "Cyrillic (KOI8-R)"
        case .cyrillicDOS: "Cyrillic (DOS 866)"
        case .greek: "Greek (Windows-1253)"
        case .hebrew: "Hebrew (Windows-1255)"
        case .arabic: "Arabic (Windows-1256)"
        case .thai: "Thai (Windows-874)"
        case .japanese: "Japanese (Shift-JIS)"
        case .japaneseEUC: "Japanese (EUC-JP)"
        case .chineseSimplified: "Chinese, Simplified (GBK)"
        case .chineseTraditional: "Chinese, Traditional (Big5)"
        case .korean: "Korean (EUC-KR)"
        }
    }

    fileprivate var stringEncoding: String.Encoding {
        func cf(_ e: CFStringEncodings) -> String.Encoding { String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(e.rawValue))) }
        switch self {
        case .utf8: return .utf8
        case .utf16LE: return .utf16LittleEndian
        case .utf16BE: return .utf16BigEndian
        case .western: return .windowsCP1252
        case .centralEuropean: return .windowsCP1250
        case .centralEuropeanISO: return .isoLatin2
        case .baltic: return cf(.windowsBalticRim)
        case .turkish: return .windowsCP1254
        case .cyrillic: return .windowsCP1251
        case .cyrillicKOI8: return cf(.KOI8_R)
        case .cyrillicDOS: return cf(.dosRussian)
        case .greek: return .windowsCP1253
        case .hebrew: return cf(.windowsHebrew)
        case .arabic: return cf(.windowsArabic)
        case .thai: return cf(.dosThai)
        case .japanese: return .shiftJIS
        case .japaneseEUC: return .japaneseEUC
        case .chineseSimplified: return cf(.GB_18030_2000)
        case .chineseTraditional: return cf(.big5)
        case .korean: return cf(.EUC_KR)
        }
    }
}

/// Reads the bytes of a subtitle file as text and hands back clean UTF-8 text with plain `\n` line endings.
///
/// mpv's own detection (`sub-codepage=auto`) was measured on 14 encodings: it misread Windows-1250 (Czech š, ž, ť were dropped) and, for UTF-16 files with LF-only
/// line endings, lost the first character of every line. Reading the file here fixes both, and lets the person pick the encoding by hand when a guess is wrong.
enum SubtitleText {
    struct Result: Equatable, Sendable {
        var text: String
        var encoding: SubtitleEncoding
        /// More than one reading was about as likely, and they give different text. The player offers the encoding menu more prominently then.
        var ambiguous: Bool
        /// The file was not valid in the encoding it was read as and some bytes were replaced.
        var damaged: Bool
    }

    /// `forced` is the person's choice. `hint` is the person's preferred subtitle language (ISO 639), used only to break a near tie between Latin-script code pages.
    static func decode(_ data: Data, forced: SubtitleEncoding? = nil, hint: String? = nil) -> Result {
        if let forced { return forcedRead(data, forced) }
        if let r = readByteOrderMark(data) { return r }
        if let e = guessBOMlessUTF16(data) { return forcedRead(data, e, automatic: true) }
        if let r = readUTF8(data) { return r }
        return readLegacy(data, hint: hint)
    }

    // MARK: Unicode

    private static func readByteOrderMark(_ d: Data) -> Result? {
        let b = [UInt8](d.prefix(4))
        if b.starts(with: [0xEF, 0xBB, 0xBF]) { return finish(String(decoding: d.dropFirst(3), as: UTF8.self), .utf8, damaged: String(data: d.dropFirst(3), encoding: .utf8) == nil) }
        if b.starts(with: [0xFF, 0xFE, 0x00, 0x00]) { return decodeUnicode(d.dropFirst(4), .utf32LittleEndian, .utf16LE) }
        if b.starts(with: [0x00, 0x00, 0xFE, 0xFF]) { return decodeUnicode(d.dropFirst(4), .utf32BigEndian, .utf16BE) }
        if b.starts(with: [0xFF, 0xFE]) { return decodeUnicode(d.dropFirst(2), .utf16LittleEndian, .utf16LE) }
        if b.starts(with: [0xFE, 0xFF]) { return decodeUnicode(d.dropFirst(2), .utf16BigEndian, .utf16BE) }
        return nil
    }

    private static func decodeUnicode(_ body: Data, _ enc: String.Encoding, _ tag: SubtitleEncoding) -> Result {
        // An odd trailing byte (a cut-off file) would make the whole read fail; drop it.
        var bytes = body
        let unit = (enc == .utf32LittleEndian || enc == .utf32BigEndian) ? 4 : 2
        let extra = bytes.count % unit
        if extra != 0 { bytes = bytes.dropLast(extra) }
        if let s = String(data: bytes, encoding: enc) { return finish(s, tag, damaged: extra != 0) }
        let s = NSString(data: bytes, encoding: enc.rawValue) as String? ?? ""
        return finish(s, tag, damaged: true)
    }

    /// UTF-16 without a byte-order mark: one parity of bytes holds the high bytes of each unit, which for Latin text are zero and for one script (Cyrillic: 04) nearly constant.
    /// A subtitle file always has ASCII time codes, so some zeros sit on that parity even when the text is dense Cyrillic or Greek.
    private static func guessBOMlessUTF16(_ d: Data) -> SubtitleEncoding? {
        let sample = [UInt8](d.prefix(8192))
        guard sample.count >= 8 else { return nil }
        var even = 0, odd = 0
        for (i, v) in sample.enumerated() where v == 0 { if i % 2 == 0 { even += 1 } else { odd += 1 } }
        let half = Double(sample.count / 2)
        if Double(odd) >= half * 0.10, even * 2 <= odd { return .utf16LE }       // U+3000 and similar put a few zeros on the other side
        if Double(even) >= half * 0.10, odd * 2 <= even { return .utf16BE }
        return nil
    }

    private static func forcedRead(_ data: Data, _ enc: SubtitleEncoding, automatic: Bool = false) -> Result {
        var body = data
        switch enc {
        case .utf8: if body.starts(with: [0xEF, 0xBB, 0xBF]) { body = body.dropFirst(3) }
        case .utf16LE: if body.starts(with: [0xFF, 0xFE]) { body = body.dropFirst(2) }
        case .utf16BE: if body.starts(with: [0xFE, 0xFF]) { body = body.dropFirst(2) }
        default: break
        }
        if enc == .utf16LE || enc == .utf16BE { return decodeUnicode(body, enc.stringEncoding, enc) }
        if let s = String(data: body, encoding: enc.stringEncoding) { return finish(s, enc, damaged: false) }
        // Not valid in that encoding. Single and multi-byte encodings here are ASCII-compatible, so read line by line and keep every line that does read; a line that does not
        // is shown as Latin-1 text so nothing disappears.
        if enc == .utf8 { return finish(String(decoding: body, as: UTF8.self), enc, damaged: true) }
        let lines = body.split(separator: body.contains(0x0A) ? 0x0A : 0x0D, omittingEmptySubsequences: false).map { line -> String in
            String(data: line, encoding: enc.stringEncoding) ?? String(data: line.dropLast(), encoding: enc.stringEncoding) ?? String(data: line, encoding: .isoLatin1) ?? ""
        }
        return finish(lines.joined(separator: "\n"), enc, damaged: true)
    }

    /// Valid UTF-8 (or plain ASCII). A few stray bytes in an otherwise UTF-8 file do not turn it into a legacy encoding: it is read as UTF-8 with those bytes replaced.
    private static func readUTF8(_ data: Data) -> Result? {
        // Valid as UTF-8 but full of control characters (UTF-16 Cyrillic is bytes like 1F 04): not text in UTF-8.
        let controls = data.prefix(8192).filter { $0 < 0x20 && $0 != 0x0A && $0 != 0x0D && $0 != 0x09 }.count
        if controls * 50 > min(data.count, 8192) {
            // NUL padding or stray control bytes around real UTF-8 text: drop them and try again.
            let stripped = Data(data.filter { $0 >= 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 })
            if let s = String(data: stripped, encoding: .utf8), s.unicodeScalars.contains(where: { $0.value > 0x7F }) { return finish(s, .utf8, damaged: false) }
            return nil
        }
        if let s = String(data: data, encoding: .utf8) { return finish(s, .utf8, damaged: false) }
        let lossy = String(decoding: data, as: UTF8.self)
        let replaced = lossy.unicodeScalars.filter { $0 == "\u{FFFD}" }.count
        let multibyte = lossy.unicodeScalars.filter { $0.value > 0x7F && $0 != "\u{FFFD}" }.count
        // A legacy file has no valid multi-byte sequences at all, or almost none; a damaged UTF-8 file has several and no more bad bytes than good characters.
        if multibyte >= 3, replaced <= multibyte { return finish(lossy, .utf8, damaged: true) }
        return nil
    }

    // MARK: legacy encodings

    private struct Candidate { var encoding: SubtitleEncoding; var text: String; var score: Double; var bad = 0 }

    private static func readLegacy(_ data: Data, hint: String?) -> Result {
        let order: [SubtitleEncoding] = [.western, .centralEuropean, .centralEuropeanISO, .baltic, .turkish, .cyrillic, .cyrillicKOI8, .cyrillicDOS, .greek, .hebrew, .arabic, .thai,
                                         .japanese, .japaneseEUC, .korean, .chineseSimplified, .chineseTraditional]
        // Control bytes other than tab, LF and CR (NUL, the DOS end-of-file mark 0x1A) say nothing about the encoding: take them out. No code page uses them as part of a character.
        // Almost no file has any: then the bytes are used as they are (no second copy of a large file).
        let cleaned = hasStrayControlBytes(data) ? Data(data.filter { $0 >= 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) : data
        let separator: UInt8 = cleaned.contains(0x0A) ? 0x0A : 0x0D
        // Detection reads the lines that hold non-ASCII bytes, from the whole file, up to 16 KB: a long English header or style block must not hide the text that tells the encoding.
        // The lines are walked one at a time and the walk stops when the sample is full, so a large file is never split into an array of every line.
        var sample: [Data] = []; var size = 0
        var start = cleaned.startIndex
        while start < cleaned.endIndex, size < 16_384 {
            let end = cleaned[start...].firstIndex(of: separator) ?? cleaned.endIndex
            let line = cleaned[start..<end]
            if line.contains(where: { $0 >= 0x80 }) {
                let part = Data(line.prefix(16_384 - size + 1)); sample.append(part); size += part.count + 1          // a file with no line breaks cannot make the sample larger than its budget
            }
            start = end == cleaned.endIndex ? end : cleaned.index(after: end)
        }
        guard !sample.isEmpty else { return forcedRead(cleaned, .western) }            // pure ASCII
        /// Each line read on its own, so one damaged line costs that line, not the encoding. A cut-off multi-byte character at the end of a line is tolerated.
        func read(_ lines: [Data], _ e: SubtitleEncoding) -> (text: String, bad: Int)? {
            var out: [String] = []; var bad = 0
            for line in lines {
                var got: String?
                for cut in 0...3 where line.count >= cut { if let t = String(data: line.dropLast(cut), encoding: e.stringEncoding), isClean(t) { got = t; break } }
                if let got { out.append(got) } else { bad += 1 }
            }
            return out.isEmpty ? nil : (out.joined(separator: "\n"), bad)
        }
        // Text whose only non-ASCII characters are typographic punctuation (an English file with "don’t") reads the same in every Western code page: nothing to guess.
        if let w = read(sample, .western), w.bad == 0, w.text.unicodeScalars.allSatisfy({ $0.value < 0x80 || typographic.contains($0.value) }) {
            return readWhole(cleaned, .western, ambiguous: false)
        }
        var found: [Candidate] = []
        for e in order {
            guard let r = read(sample, e) else { continue }
            let penalty = 6 * Double(r.bad) / Double(sample.count)
            found.append(Candidate(encoding: e, text: r.text, score: score(r.text, e, hint: hint) - penalty, bad: r.bad))
        }
        guard !found.isEmpty else { return forcedRead(cleaned, .western) }
        // The Western reading has no letter that could tell the code pages apart (only £ « © and the like): nothing supports another reading, so keep Western and flag the file
        // if some other reading would have found letters in it.
        if let w = found.first(where: { $0.encoding == .western }), w.bad == 0, !w.text.unicodeScalars.contains(where: { $0.value > 0x7F && !neutral($0) }) {
            return readWhole(cleaned, .western, ambiguous: found.contains { $0.text != w.text && $0.score > 0 } || hasMarksInsideWords(w.text))
        }
        // Stable: on equal scores the earlier entry in `order` wins.
        let ranked = found.enumerated().sorted { ($0.element.score, -$0.offset) > ($1.element.score, -$1.offset) }.map(\.element)
        let best = ranked[0]
        // Uncertain when another reading is about as good, or when even the best reading is poor (an encoding the list does not have, such as DOS 437 or ISO 8859-7).
        let ambiguous = ranked.dropFirst().contains { $0.text != best.text && best.score - $0.score < 0.12 } || best.score < 0.5
        return readWhole(cleaned, best.encoding, ambiguous: ambiguous)
    }

    /// The whole file in the chosen encoding; lines that do not read are kept as Latin-1 text and the result is marked damaged.
    private static func readWhole(_ data: Data, _ e: SubtitleEncoding, ambiguous: Bool) -> Result {
        if data.count > 2_000_000, let chunked = readChunked(data, e, ambiguous: ambiguous) { return chunked }
        for cut in 0...3 where data.count > cut {
            if let t = String(data: data.dropLast(cut), encoding: e.stringEncoding), isClean(t) { return finish(t, e, damaged: false, ambiguous: ambiguous) }
        }
        var r = forcedRead(data, e); r.ambiguous = ambiguous
        return r
    }

    /// A large file decoded in pieces of about 1 MB that end on a line break (no supported encoding has a line-break byte inside a character), each piece cleaned up before it is added,
    /// so the system never holds a second full-size copy of the text in its own string format. nil when a piece does not read: the caller then reads the whole file the careful way.
    private static func readChunked(_ data: Data, _ e: SubtitleEncoding, ambiguous: Bool) -> Result? {
        let separator: UInt8 = data.contains(0x0A) ? 0x0A : 0x0D
        var text = String()
        text.reserveCapacity(data.count * 2)          // Cyrillic and Greek take two bytes per letter in UTF-8; growing a string in place would copy it
        var position = data.startIndex
        while position < data.endIndex {
            var end = min(data.endIndex, position + 1_000_000)
            if end < data.endIndex { end = data[end...].firstIndex(of: separator).map { $0 + 1 } ?? data.endIndex }
            let piece = data[position..<end]
            var decoded: String?
            // Only the last piece can end in a cut-off character.
            for cut in 0...(end == data.endIndex ? 3 : 0) where piece.count > cut {
                if let t = String(data: piece.dropLast(cut), encoding: e.stringEncoding), isClean(t) { decoded = t; break }
            }
            guard let decoded else { return nil }
            text += normalized(decoded)
            position = end
        }
        return finish(text, e, damaged: false, ambiguous: ambiguous)
    }

    /// † ‡ „ between two letters ("Hur m†r du"): bytes 0x84 0x86 0x87 inside words are letters of a DOS code page (437, 850), not punctuation.
    private static func hasMarksInsideWords(_ text: String) -> Bool {
        let u = Array(text.unicodeScalars)
        guard u.count > 2 else { return false }
        for i in 1..<(u.count - 1) where [0x2020, 0x2021, 0x201E].contains(u[i].value) && u[i - 1].properties.isAlphabetic && u[i + 1].properties.isAlphabetic { return true }
        return false
    }

    /// Punctuation every Western code page spells the same way: quotes, dashes, ellipsis, bullet.
    private static let typographic: Set<UInt32> = [0x2018, 0x2019, 0x201C, 0x201D, 0x2013, 0x2014, 0x2026, 0x2022, 0xA0]

    /// No replacement characters and no C1 control characters: bytes the code page does not define show up as those.
    private static func isClean(_ s: String) -> Bool {
        !s.unicodeScalars.contains { $0 == "\u{FFFD}" || (0x80...0x9F).contains($0.value) || ($0.value < 0x20 && $0 != "\n" && $0 != "\r" && $0 != "\t") }
    }

    /// Non-ASCII letters each language writes, grouped by the code page that carries them. A text read in the right code page uses only letters from one language's set.
    private static let latinProfiles: [(SubtitleEncoding, String, String)] = [
        (.western, "fr", "àâçéèêëîïôùûüÿœæ"), (.western, "de", "äöüß"), (.western, "es", "áéíóúñü¿¡"), (.western, "pt", "ãõáâàçéêíóôú"),
        (.western, "it", "àèéìòù"), (.western, "da", "æøåé"), (.western, "sv", "åäöé"), (.western, "fi", "äöå"), (.western, "nl", "ëïéèó"),
        (.western, "is", "þðæöáéíóúý"), (.western, "ca", "àçéèíïòóúü"),
        (.centralEuropean, "cs", "áčďéěíňóřšťúůýž"), (.centralEuropean, "sk", "áäčďéíĺľňóôŕšťúýž"), (.centralEuropean, "pl", "ąćęłńóśźż"),
        (.centralEuropean, "hu", "áéíóöőúüű"), (.centralEuropean, "ro", "ăâîşţ"), (.centralEuropean, "hr", "čćđšž"), (.centralEuropean, "sl", "čšž"),
        (.turkish, "tr", "çğıöşüâîûİ"),
        (.baltic, "lt", "ąčęėįšųūž"), (.baltic, "lv", "āčēģīķļņšūž"), (.baltic, "et", "äõöüšž"),
    ]

    private static func score(_ text: String, _ e: SubtitleEncoding, hint: String?) -> Double {
        let scalars = text.unicodeScalars
        let high = Array(scalars.filter { $0.value > 0x7F })
        guard !high.isEmpty else { return 0 }
        let n = Double(max(1, high.filter { !neutral($0) }.count))
        switch e {
        case .western, .centralEuropean, .centralEuropeanISO, .baltic, .turkish:
            var best = -Double.infinity
            let group: SubtitleEncoding = e == .centralEuropeanISO ? .centralEuropean : e
            for (enc, lang, letters) in latinProfiles where enc == group {
                let set = Set(letters.unicodeScalars.flatMap { c in [c] + String(c).uppercased().unicodeScalars })
                var v = 0.0
                for c in high {
                    if set.contains(c) { v += 1 }
                    else if neutral(c) { continue }
                    else if isLetter(c) { v -= 3 }
                    else { v -= 3 }
                }
                if let h = hint?.lowercased().prefix(2), h == lang { v += 0.5 }
                best = max(best, v / n)
            }
            return best
        case .cyrillic, .cyrillicKOI8, .cyrillicDOS: return unigramScore(text, Self.cyrillicFrequency)
        case .greek: return unigramScore(text, Self.greekFrequency)
        case .hebrew: return unigramScore(text, Self.hebrewFrequency) + finalFormBonus(text)
        case .arabic: return unigramScore(text, Self.arabicFrequency)
        case .thai: return unigramScore(text, Self.thaiFrequency, slack: 4.4)
        case .japanese, .japaneseEUC:
            let kana = Double(high.filter { (0x3040...0x30FF).contains($0.value) }.count)
            let bad = Double(high.filter { !neutral($0) && !isCJKPunctuation($0) && !(0x3040...0x30FF).contains($0.value) && !(0x4E00...0x9FFF).contains($0.value) }.count)
            return min(1, kana / n / 0.3) - bad / n * 3
        case .korean:
            return commonShare(high, Self.koreanCommon, n, per: 0.25)
        case .chineseSimplified: return commonShare(high, Self.simplifiedCommon, n, per: 0.25)
        case .chineseTraditional: return commonShare(high, Self.traditionalCommon, n, per: 0.25)
        default: return 0
        }
    }

    /// How much of the non-ASCII text is made of the characters the language uses most. Real text in the right encoding is about a quarter or more; a wrong reading is near zero.
    private static func commonShare(_ high: [Unicode.Scalar], _ common: Set<Unicode.Scalar>, _ n: Double, per: Double) -> Double {
        let hit = Double(high.filter { common.contains($0) }.count)
        let bad = Double(high.filter { !neutral($0) && !isCJKPunctuation($0) && !(0x4E00...0x9FFF).contains($0.value) && !(0xAC00...0xD7A3).contains($0.value) }.count)
        return min(1, hit / n / per) - bad / n * 3
    }

    /// Average log-likelihood of the letters under the language's letter frequencies, rescaled so text in the right encoding scores about 1 and a wrong reading below 0.
    /// A word that mixes ASCII letters with letters of the other script (Latin text read as Greek, "Cafι") counts against the reading.
    private static func unigramScore(_ text: String, _ freq: [Character: Double], slack: Double = 3.5) -> Double {
        var sum = 0.0, count = 0.0, mixed = 0.0, high = 0.0, upper = 0.0
        var wordHasASCII = false, wordHasOther = false, wordOther = 0.0
        func endWord() { if wordHasASCII && wordHasOther { mixed += wordOther }; wordHasASCII = false; wordHasOther = false; wordOther = 0 }
        for original in text.unicodeScalars {
            if original.value > 0x7F, original.properties.isUppercase { upper += 1 }
            let c = original.properties.isUppercase ? (original.properties.lowercaseMapping.unicodeScalars.first ?? original) : original
            let ch = Character(c)
            if c.value < 0x80 { if c.properties.isAlphabetic { wordHasASCII = true } else { endWord() }; continue }
            if neutral(c) { continue }
            guard c.properties.isAlphabetic || c.properties.generalCategory == .nonspacingMark else { sum += log(0.0005); count += 1; high += 1; continue }
            high += 1; count += 1; wordHasOther = true; wordOther += 1
            sum += log(max((freq[ch] ?? 0.05) / 100, 0.0005))
        }
        endWord()
        guard count > 0 else { return 0 }
        let s = (sum / count + slack) / 0.5
        // Text is mostly lower case; a reading that turns nearly every letter into a capital (Hebrew bytes read as KOI8-R) is the wrong one.
        let caps = max(0, upper / max(count, 1) - 0.3) * 3
        return max(-3, min(1, s)) - 3 * mixed / high - caps
    }

    /// Hebrew has five letters (ך ם ן ף ץ) written only at the end of a word; a reading where words often end in one is Hebrew. Short lines have no other clear sign.
    private static func finalFormBonus(_ text: String) -> Double {
        let finals = Set("ךםןףץ".unicodeScalars)
        let words = text.split { !$0.unicodeScalars.contains { $0.value >= 0x5D0 && $0.value <= 0x5EA } }
        guard !words.isEmpty else { return 0 }
        let ending = words.filter { w in w.unicodeScalars.last.map(finals.contains) ?? false }.count
        let inside = words.filter { w in w.unicodeScalars.dropLast().contains { finals.contains($0) } }.count
        return min(0.4, 1.5 * Double(ending) / Double(words.count)) - Double(inside) / Double(words.count) * 2
    }

    /// "о10.9 е8.5": a letter followed by its percentage. Read by scalar: a combining mark after a space would otherwise fuse with it into one character.
    private static func table(_ s: String) -> [Character: Double] {
        var d: [Character: Double] = [:]
        for item in s.unicodeScalars.split(separator: " ") {
            guard let first = item.first else { continue }
            var number = ""; number.unicodeScalars.append(contentsOf: item.dropFirst())
            if let f = Double(number) { d[Character(first)] = f }
        }
        return d
    }
    private static let cyrillicFrequency = table("о10.9 е8.5 а8.0 и7.4 н6.7 т6.3 с5.5 р4.7 в4.5 л4.3 к3.5 м3.2 д3.0 п2.8 у2.6 я2.0 ы1.9 ь1.7 г1.7 з1.6 б1.6 ч1.4 й1.2 х1.0 ж0.9 ш0.7 ю0.6 ц0.5 щ0.4 э0.3 ф0.3 ъ0.3 ё0.2 і1.5 ї0.3 є0.4 ґ0.1")
    private static let greekFrequency = table("α11 ο9.5 ε8.5 ι8 τ8 ν7 σ6 ς2 ρ5 π4.5 κ4.5 μ4 υ4 η4 ω3 λ3 δ2.5 χ1.5 θ1.5 γ1.5 φ1 β0.7 ξ0.5 ζ0.5 ψ0.4 ά0.8 έ0.8 ή0.8 ί0.8 ό0.8 ύ0.8 ώ0.8 ϊ0.1 ΐ0.1 ϋ0.1")
    private static let hebrewFrequency = table("י10 ו10 ה8.5 ל7 א6 ר5.5 ת5.5 מ4.5 ב4.5 ש4 נ3.5 ע3 כ2 ד2.5 ח2 ק1.7 ס1.3 פ1.2 צ1 ז1 ט1 ג1 ם1.5 ן1.2 ף0.2 ץ0.3 ך0.8")
    private static let arabicFrequency = table("ا14 ل11 ي6.5 م5 ن5 و5 ر4 ه4 ب4 ت4 ع3 ة3 ك2.5 د2.5 س2.5 ف2 ق2 ح1.5 ج1 ذ1 ص1 ش1 خ0.8 ط0.8 ز0.6 ض0.6 ث0.5 ظ0.2 غ0.5 ء0.5 ى1 أ1.5 إ0.3 آ0.1 ؤ0.2 ئ0.4")
    private static let thaiFrequency = table("า8 น7.5 อ5.5 ก5.5 ร5 ม4 ง4 ย3.5 ว3.5 ต3.5 ท3 ด3 บ2.5 ล2.5 ห2.5 ค2.5 ใ2 ไ1.5 ส2.5 ข1.5 จ1.5 พ1.5 แ1.5 ป1.5 เ4.5 ั4 ิ3 ี3 ่4 ้3 ุ1.5 ู1 ื0.5 ช1.3 ะ1.5 โ1 ๆ0.3 ำ1")
    private static let simplifiedCommon = Set("的一是不了人我在有他这中大来上国个到说们为子和你地出道也时年得就那要下以生会自着去之过家学对可她里后小么心多天而能好都然没日于起还发成事只作当想看文无开手十用主行方又前所本见经头面公同三已老从动两长知民样现分将外但身些与高意进把法此实回二理美点月明其种声全工话儿者向情部正名定女问力机给等几很业最间新什写使".unicodeScalars)
    private static let traditionalCommon = Set("的一是不了人我在有他這中大來上國個到說們為子和你地出道也時年得就那要下以生會自著去之過家學對可她裡後小麼心多天而能好都然沒日於起還發成事只作當想看文無開手十用主行方又前所本見經頭面公同三已老從動兩長知民樣現分將外但身些與高意進把法此實回二理美點月明其種聲全工話兒者向情部正名定女問力機給等幾很業最間新什寫使".unicodeScalars)
    private static let koreanCommon = Set("이다는을에하고서의가지요니세어한기로도나리아사말그있게내것들면때수보자제러해으안마오시전같거무데부라정성인주없우여과일년되라".unicodeScalars)

    /// Characters that say nothing about the encoding: typographic quotes and dashes, bullets, ellipsis, currency signs, fractions, trademark, degree, copyright, guillemets, no-break space.
    private static func neutral(_ c: Unicode.Scalar) -> Bool {
        (0x2010...0x203A).contains(c.value) || [0x20AC, 0x2122, 0xA0, 0xB0, 0xA9, 0xAB, 0xBB, 0xB7, 0x2C6, 0x2DC, 0xA3, 0xA5, 0xA2, 0xA7, 0xBC, 0xBD, 0xBE].contains(c.value)
    }
    private static func isCJKPunctuation(_ c: Unicode.Scalar) -> Bool { (0x3000...0x303F).contains(c.value) || ((0xFF00...0xFF60).contains(c.value) || (0xFFE0...0xFFEF).contains(c.value)) }
    private static func isLetter(_ c: Unicode.Scalar) -> Bool { c.properties.isAlphabetic }

    // MARK: result

    /// Plain `\n` line endings (CRLF, CR and mixed files all become LF), no byte-order mark, no NUL characters.
    private static func finish(_ text: String, _ enc: SubtitleEncoding, damaged: Bool, ambiguous: Bool = false) -> Result {
        Result(text: normalized(text), encoding: enc, ambiguous: ambiguous, damaged: damaged)
    }

    private static func hasStrayControlBytes(_ data: Data) -> Bool {
        data.withUnsafeBytes { raw in raw.contains { $0 < 0x20 && $0 != 0x0A && $0 != 0x0D && $0 != 0x09 } }
    }

    /// NUL characters and a byte-order mark removed, `\r\r\n`, `\r\n` and `\r` turned into `\n`. One pass over the bytes, and nothing is copied when the text is already clean:
    /// a large file used to be copied four times here (one `replacingOccurrences` per rule).
    private static func normalized(_ text: String) -> String {
        var t = text
        t.makeContiguousUTF8()
        let needs = t.utf8.withContiguousStorageIfAvailable { b -> Bool in
            if b.count >= 3, b[0] == 0xEF, b[1] == 0xBB, b[2] == 0xBF { return true }
            return b.contains { $0 == 0 || $0 == 13 }
        } ?? true
        guard needs else { return t }
        let out = t.utf8.withContiguousStorageIfAvailable { b -> [UInt8] in
            var o = [UInt8](); o.reserveCapacity(b.count)
            var i = 0
            if b.count >= 3, b[0] == 0xEF, b[1] == 0xBB, b[2] == 0xBF { i = 3 }
            while i < b.count {
                let c = b[i]
                if c == 0 { i += 1; continue }
                if c == 13 {
                    var j = i + 1
                    while j < b.count, b[j] == 13 { j += 1 }
                    // `\r\r\n` and `\r\n` are one line break; every other `\r` is a line break of its own.
                    if j < b.count, b[j] == 10 { o.append(10); i = j + 1 } else { o.append(10); i += 1 }
                    continue
                }
                o.append(c); i += 1
            }
            return o
        }
        guard let out else { return t }
        return String(decoding: out, as: UTF8.self)
    }

    // MARK: files

    /// File types read as text. Binary subtitle formats (VobSub .sub/.idx, .sup) are handed to the player untouched.
    static func isTextFile(_ url: URL) -> Bool { ["srt", "vtt", "ass", "ssa", "sub", "smi", "txt"].contains(url.pathExtension.lowercased()) && !looksBinary(url) }

    /// A `.sub` that starts with the MPEG program-stream marker is VobSub picture data.
    private static func looksBinary(_ url: URL) -> Bool {
        guard let h = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? h.close() }
        let head = (try? h.read(upToCount: 4)) ?? Data()
        return [UInt8](head).starts(with: [0x00, 0x00, 0x01, 0xBA])
    }
}
