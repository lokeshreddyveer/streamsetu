import Foundation

/// Which writing systems a piece of text uses, and which of them a language is written in. Pure; no language is special-cased: every script in the table is treated the same way.
/// A dubbed film song shares its title, artists and length with the original, so the title and artist text often tells them apart only by script ("సలాం రాకీ భాయ్" against "ಸಲಾಂ ರಾಕಿ ಭಾಯ್").
enum MusicScriptLanguage {
    enum Script: String, Sendable, CaseIterable {
        case telugu, kannada, tamil, malayalam, devanagari, bengali, gurmukhi, gujarati, odia, sinhala, thai, hangul, kana, arabic, hebrew, cyrillic, greek
    }

    private static let ranges: [(Script, ClosedRange<UInt32>)] = [
        (.devanagari, 0x0900...0x097F), (.bengali, 0x0980...0x09FF), (.gurmukhi, 0x0A00...0x0A7F), (.gujarati, 0x0A80...0x0AFF), (.odia, 0x0B00...0x0B7F),
        (.tamil, 0x0B80...0x0BFF), (.telugu, 0x0C00...0x0C7F), (.kannada, 0x0C80...0x0CFF), (.malayalam, 0x0D00...0x0D7F), (.sinhala, 0x0D80...0x0DFF),
        (.thai, 0x0E00...0x0E7F), (.hangul, 0xAC00...0xD7AF), (.hangul, 0x1100...0x11FF), (.kana, 0x3040...0x30FF), (.arabic, 0x0600...0x06FF),
        (.arabic, 0x0750...0x077F), (.hebrew, 0x0590...0x05FF), (.cyrillic, 0x0400...0x04FF), (.greek, 0x0370...0x03FF),
    ]

    /// The non-Latin scripts the text uses.
    static func scripts(in text: String) -> Set<Script> {
        var out = Set<Script>()
        for u in text.unicodeScalars where u.value >= 0x0370 {
            for (s, r) in ranges where r.contains(u.value) { out.insert(s); break }
        }
        return out
    }

    /// The script a language (as named in a title, "telugu") is written in, when it has a script of its own.
    static func script(ofLanguage name: String) -> Script? {
        switch name.lowercased() {
        case "telugu": .telugu
        case "kannada": .kannada
        case "tamil": .tamil
        case "malayalam": .malayalam
        case "hindi", "marathi", "nepali", "sanskrit", "bhojpuri": .devanagari
        case "bengali", "bangla", "assamese": .bengali
        case "punjabi": .gurmukhi
        case "gujarati": .gujarati
        case "odia", "oriya": .odia
        case "sinhala": .sinhala
        case "thai": .thai
        case "korean": .hangul
        case "japanese": .kana
        case "urdu", "arabic", "persian", "farsi": .arabic
        case "hebrew": .hebrew
        case "russian", "ukrainian", "bulgarian": .cyrillic
        case "greek": .greek
        default: nil
        }
    }

    /// True when the two texts are written in scripts that have nothing in common (each uses a non-Latin script, and they share none). Latin on either side says nothing.
    static func contradict(_ a: String, _ b: String) -> Bool {
        let x = scripts(in: a), y = scripts(in: b)
        return !x.isEmpty && !y.isEmpty && x.isDisjoint(with: y)
    }
}
