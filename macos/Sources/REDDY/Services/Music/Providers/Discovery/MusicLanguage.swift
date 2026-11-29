import Foundation

/// The languages Home can tell apart, and the ones its regional sources can be asked for.
/// A song's language is, in this order: the language its SOURCE states (a provider field, see `MusicLanguageDetector.stated`), else the writing system of its
/// title, artist and album text (a weak guess that only works for non-Latin scripts), else nothing. A song written in Latin letters with no stated language
/// is counted as Latin script, never guessed to be Telugu or Hindi.
/// A language Music can tell apart: every language the system knows (about 180, from its own ISO 639 list), not a fixed few. Fourteen of them are "first-class" (they have their own lists on JioSaavn, writing-system
/// detection and years of saved settings under their English names); every other language is the same type, named by its two-letter code. Nothing here is a switch over cases, so a language added to the table works everywhere
/// at once: Explore, the language pages, Listen Now, the taste pickers and radio.
struct MusicLanguage: Hashable, Codable, Sendable, RawRepresentable, CaseIterable {
    /// "telugu" for the fourteen that were named before ("latin" for plain Latin script); the two-letter code ("sw") for every other language. This is what is saved.
    let rawValue: String

    init?(rawValue: String) {
        guard MusicLanguageCatalog.entry(raw: rawValue) != nil else { return nil }
        self.rawValue = rawValue
    }
    fileprivate init(known raw: String) { rawValue = raw }

    static let telugu = MusicLanguage(known: "telugu"), hindi = MusicLanguage(known: "hindi"), tamil = MusicLanguage(known: "tamil"), kannada = MusicLanguage(known: "kannada")
    static let malayalam = MusicLanguage(known: "malayalam"), bengali = MusicLanguage(known: "bengali"), punjabi = MusicLanguage(known: "punjabi"), marathi = MusicLanguage(known: "marathi")
    static let gujarati = MusicLanguage(known: "gujarati"), english = MusicLanguage(known: "english"), spanish = MusicLanguage(known: "spanish"), korean = MusicLanguage(known: "korean")
    static let japanese = MusicLanguage(known: "japanese"), arabic = MusicLanguage(known: "arabic"), latin = MusicLanguage(known: "latin")

    /// Every language, the fourteen first-class ones first, then the others by name, then plain Latin script.
    static var allCases: [MusicLanguage] { MusicLanguageCatalog.all }

    private var entry: MusicLanguageCatalog.Entry { MusicLanguageCatalog.entry(raw: rawValue) ?? MusicLanguageCatalog.latinEntry }

    /// The two-letter ISO code ("te"); nil for plain Latin script.
    var code: String? { entry.code }

    /// The languages of the Indian subcontinent that have their own lists (their songs are looked up the same way).
    /// A language of the Indian subcontinent: the ones named first, and any other language not written in Latin letters that is spoken in India, Pakistan, Bangladesh, Sri Lanka, Nepal or Bhutan
    /// (Odia, Assamese, Urdu, Bhojpuri, Sinhala, Nepali...). English and the other Latin-letter languages of those countries are not.
    var isSouthAsian: Bool {
        if [Self.telugu, .hindi, .tamil, .kannada, .malayalam, .bengali, .punjabi, .marathi, .gujarati].contains(self) { return true }
        guard script != .latin, self != .latin else { return false }
        return !Set(countries).isDisjoint(with: ["in", "pk", "bd", "lk", "np", "bt"])
    }

    /// English name; the screen passes it through `Localized.string`.
    var englishName: String { entry.english }

    var displayName: String {
        entry.firstClass ? Localized.string(englishName) : (code.flatMap { MusicLanguageNames.displayName(code: $0) } ?? englishName)
    }

    /// The language's own name, for the Add language menu.
    var nativeName: String? { entry.native }

    /// How the menu names it: the native name first, then the name in the app's language ("తెలుగు, Telugu").
    var menuName: String { nativeName.map { $0 + ", " + displayName } ?? displayName }

    /// The writing system its songs use, named by the language that stands for it (Marathi and Hindi share Devanagari, so Marathi's script is Hindi; Russian and Ukrainian share Cyrillic, so Ukrainian's is Russian).
    /// The languages written in Latin letters (English, Spanish, Swahili, Turkish and so on) are `.latin`: a script cannot tell them apart.
    var script: MusicLanguage { entry.scriptRaw.map { MusicLanguage(known: $0) } ?? .latin }

    /// The name the JioSaavn web API uses for this language in its language setting, or nil when it has no list for it.
    var jioSaavnCode: String? { entry.jio ? rawValue : nil }

    /// The words that find this language's music on Last.fm (its tags): the language's name, and the genre names the community uses for it.
    var lastFMTags: [String] { MusicLanguageCatalog.lastFMTags(for: self) }

    /// The countries where this is a main language (ISO region codes, lower case): where its music is made and heard.
    var countries: [String] { MusicLanguageCatalog.countries(of: self) }

    /// The Apple chart country whose songs are mostly in this language, used with a script filter: the country the system itself says the language belongs to
    /// (its likely region, read from Locale). Nil for languages with their own lists on JioSaavn, for languages written in Latin letters (a script filter cannot cut them)
    /// and when Locale names no country.
    var chartCountry: String? {
        guard script != .latin, jioSaavnCode == nil, let code else { return nil }
        let full = Locale.Language(identifier: code).maximalIdentifier
        guard let region = Locale(identifier: full).region?.identifier, region.count == 2 else { return nil }
        return region.lowercased()
    }

    /// The language a source STATES in its own words ("telugu", "Hindi", a two-letter code such as "te", a three-letter one such as "tel", or a tag such as "te-IN"). Nil when it names none this list has.
    init?(stated: String) {
        guard let raw = MusicLanguageCatalog.raw(forStated: stated) else { return nil }
        self.rawValue = raw
    }

    /// The languages a person can pick by hand: every one but plain Latin script.
    static var pickable: [MusicLanguage] { allCases.filter { $0 != .latin } }
}

/// The table behind `MusicLanguage`: built once from the system's own language list (names through Locale) and the few facts a system list cannot know. Pure data, no network.
enum MusicLanguageCatalog {
    struct Entry: Sendable {
        var raw: String
        var code: String?
        var english: String
        var native: String?
        /// The raw value of the language that stands for its writing system; nil for Latin letters.
        var scriptRaw: String?
        var jio: Bool
        var firstClass: Bool
    }

    /// The fourteen languages that were first-class before the list was opened up: (raw, code, native name, JioSaavn list).
    private static let firstClass: [(String, String, String?, Bool)] = [
        ("telugu", "te", "తెలుగు", true), ("hindi", "hi", "हिन्दी", true), ("tamil", "ta", "தமிழ்", true), ("kannada", "kn", "ಕನ್ನಡ", true), ("malayalam", "ml", "മലയാളം", true),
        ("bengali", "bn", "বাংলা", true), ("punjabi", "pa", "ਪੰਜਾਬੀ", true), ("marathi", "mr", "मराठी", false), ("gujarati", "gu", "ગુજરાતી", false),
        ("english", "en", nil, false), ("spanish", "es", "Español", false), ("korean", "ko", "한국어", false), ("japanese", "ja", "日本語", false), ("arabic", "ar", "العربية", false),
    ]

    /// Language code to the code of the language that stands for its writing system. Anything not here is written in Latin letters.
    private static let scriptOf: [String: String] = {
        var m: [String: String] = [:]
        for c in ["ar", "fa", "ur", "ps", "sd", "ug", "ku"] { m[c] = "ar" }
        for c in ["hi", "mr", "ne", "sa", "bho", "mai", "kok"] { m[c] = "hi" }
        for c in ["bn", "as"] { m[c] = "bn" }
        for c in ["ru", "uk", "be", "bg", "sr", "mk", "kk", "ky", "tg", "mn", "tt", "ba", "cv", "ce"] { m[c] = "ru" }
        for c in ["he", "yi"] { m[c] = "he" }
        for c in ["am", "ti"] { m[c] = "am" }
        for c in ["pa", "gu", "or", "ta", "te", "kn", "ml", "si", "th", "lo", "km", "my", "bo", "ka", "hy", "el", "ko", "ja", "zh"] { m[c] = c }
        return m
    }()

    /// Languages with music of their own that the system's two-letter list does not carry (they only have three-letter codes): (code, English name, own name, the language whose script they use).
    private static let extras: [(String, String, String?, String?)] = [
        ("fil", "Filipino", "Filipino", nil), ("yue", "Cantonese", "粵語", "zh"), ("bho", "Bhojpuri", "भोजपुरी", "hi"), ("mai", "Maithili", "मैथिली", "hi"), ("kok", "Konkani", "कोंकणी", "hi"),
        ("tcy", "Tulu", "ತುಳು", "kn"), ("sat", "Santali", "ᱥᱟᱱᱛᱟᱲᱤ", "sat"), ("doi", "Dogri", "डोगरी", "hi"), ("mni", "Manipuri", "ꯃꯤꯇꯩꯂꯣꯟ", "mni"), ("brx", "Bodo", "बड़ो", "hi"),
        ("raj", "Rajasthani", "राजस्थानी", "hi"), ("bgc", "Haryanvi", "हरियाणवी", "hi"), ("awa", "Awadhi", "अवधी", "hi"), ("hne", "Chhattisgarhi", "छत्तीसगढ़ी", "hi"), ("mag", "Magahi", "मगही", "hi"),
        ("ceb", "Cebuano", "Cebuano", nil), ("ilo", "Ilocano", "Ilokano", nil), ("hmn", "Hmong", "Hmoob", nil), ("ckb", "Kurdish (Sorani)", "کوردیی ناوەندی", "ar"), ("kmr", "Kurdish (Kurmanji)", "Kurdî", nil),
        ("zgh", "Tamazight", "ⵜⴰⵎⴰⵣⵉⵖⵜ", "zgh"), ("haw", "Hawaiian", "ʻŌlelo Hawaiʻi", nil),
    ]

    /// Other words for a language that a source may use.
    private static let aliases: [String: String] = ["tl": "fil", "tagalog": "fil", "pilipino": "fil", "oriya": "or", "bangla": "bn", "farsi": "fa", "mandarin": "zh", "chinese": "zh", "panjabi": "pa", "kurdish": "ku"]

    private static let english = Locale(identifier: "en")

    private static let built: (all: [MusicLanguage], byRaw: [String: Entry], byName: [String: String], byCode: [String: String]) = {
        var entries: [Entry] = []
        var byRaw: [String: Entry] = [:], byName: [String: String] = [:], byCode: [String: String] = [:]
        func scriptRaw(_ code: String) -> String? {
            guard let rep = scriptOf[code] else { return nil }
            if let f = firstClass.first(where: { $0.1 == rep }) { return f.0 }
            return rep
        }
        func add(_ e: Entry) {
            entries.append(e); byRaw[e.raw] = e
            byName[e.english.lowercased()] = e.raw
            if let c = e.code { byCode[c] = e.raw }
        }
        for (raw, code, native, jio) in firstClass {
            add(Entry(raw: raw, code: code, english: english.localizedString(forLanguageCode: code) ?? raw.capitalized, native: native, scriptRaw: scriptRaw(code), jio: jio, firstClass: true))
        }
        let have = Set(firstClass.map(\.1))
        var others: [Entry] = []
        for c in Locale.LanguageCode.isoLanguageCodes {
            let code = c.identifier
            guard code.count == 2, !have.contains(code), var name = english.localizedString(forLanguageCode: code), name.lowercased() != code else { continue }
            if code == "la" { name = "Classical Latin" }          // "Latin" alone is the writing system and a music genre; the language has its own name
            let own = Locale(identifier: code).localizedString(forLanguageCode: code)
            let native = (own?.lowercased() == name.lowercased() || own?.lowercased() == code) ? nil : own.map { $0.prefix(1).uppercased() + $0.dropFirst() }
            others.append(Entry(raw: code, code: code, english: name, native: native, scriptRaw: scriptRaw(code), jio: false, firstClass: false))
        }
        for x in extras where !have.contains(x.0) { others.append(Entry(raw: x.0, code: x.0, english: x.1, native: x.2, scriptRaw: x.3.flatMap { rep in firstClass.first(where: { $0.1 == rep })?.0 ?? rep }, jio: false, firstClass: false)) }
        for e in others.sorted(by: { $0.english.localizedCaseInsensitiveCompare($1.english) == .orderedAscending }) { add(e) }
        let latin = Entry(raw: "latin", code: nil, english: "Latin script", native: nil, scriptRaw: nil, jio: false, firstClass: true)
        entries.append(latin); byRaw["latin"] = latin
        return (entries.map { MusicLanguage(known: $0.raw) }, byRaw, byName, byCode)
    }()

    static let latinEntry = Entry(raw: "latin", code: nil, english: "Latin script", native: nil, scriptRaw: nil, jio: false, firstClass: true)
    static var all: [MusicLanguage] { built.all }

    /// The table entry for a saved raw value, its two-letter code, or its English name; nil when there is none.
    static func entry(raw: String) -> Entry? {
        if let e = built.byRaw[raw] { return e }
        let w = raw.lowercased()
        return built.byRaw[w] ?? built.byCode[w].flatMap { built.byRaw[$0] } ?? built.byName[w].flatMap { built.byRaw[$0] }
    }

    /// The raw value for what a source states: a name, a two- or three-letter code, or a tag ("te-IN", "pt_BR"). Plain Latin script is only ever stated as "latin".
    static func raw(forStated stated: String) -> String? {
        let w = stated.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !w.isEmpty, w != "latin" else { return nil }          // "Latin" is a genre and the Latin writing system, never a language a source states
        if let e = built.byRaw[w] ?? built.byName[w].flatMap({ built.byRaw[$0] }) { return e.raw }
        if let r = built.byCode[w] { return built.byRaw[r]?.raw }
        if let a = aliases[w], let e = built.byRaw[a] ?? built.byCode[a].flatMap({ built.byRaw[$0] }) { return e.raw }
        let tag = w.replacingOccurrences(of: "_", with: "-")
        guard tag.count <= 12, tag.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) else { return nil }
        // "te-IN", "pt-BR" and "es-419" are the language before the dash; a three-letter code ("tel", "swa") is turned into its two-letter one by the system.
        let base = String(tag.split(separator: "-").first ?? "")
        guard !base.isEmpty, base.allSatisfy(\.isLetter) else { return nil }
        if let r = built.byCode[base] { return built.byRaw[r]?.raw }
        if let a = aliases[base], let e = built.byRaw[a] ?? built.byCode[a].flatMap({ built.byRaw[$0] }) { return e.raw }
        if base.count == 3, let two = Locale.LanguageCode(base).identifier(.alpha2), let r = built.byCode[two] { return r }
        return nil
    }

    /// Last.fm tags for a language: the community's own words for the music of that language, the plain name first.
    private static let extraTags: [String: [String]] = [
        "ko": ["k-pop", "korean pop"], "ja": ["j-pop", "japanese pop"], "zh": ["mandopop", "c-pop", "chinese"], "es": ["latin", "reggaeton"], "pt": ["brazilian", "mpb"],
        "te": ["tollywood"], "ta": ["kollywood", "tamil film music"], "hi": ["bollywood"], "ml": ["mollywood"], "kn": ["sandalwood"], "bn": ["bangla", "bengali pop"],
        "ar": ["arabic pop", "khaleeji"], "tr": ["turkish pop"], "fr": ["chanson", "french pop"], "de": ["deutsch", "schlager"], "it": ["italiano", "italian pop"],
        "ru": ["russian pop", "russian rock"], "sw": ["bongo flava"], "yo": ["afrobeats", "naija"], "pa": ["bhangra", "punjabi pop"], "id": ["indonesian pop", "dangdut"],
        "tl": ["opm", "filipino"], "fa": ["persian pop", "iranian"], "ur": ["pakistani", "ghazal"], "th": ["t-pop", "thai pop"], "vi": ["v-pop", "vietnamese pop"],
    ]
    static func lastFMTags(for l: MusicLanguage) -> [String] {
        var out = [l.englishName.lowercased()]
        if let c = l.code { out += extraTags[c] ?? [] }
        return out
    }

    /// Main languages of countries, ISO region (lower case) to language codes, first the most spoken. The system's list says where a language is spoken but not which are a country's main ones, so
    /// this is the one place that is written out: it only decides which language lists a country's page leads with.
    static let countryLanguages: [String: [String]] = [
        "in": ["hi", "te", "ta", "kn", "ml", "bn", "mr", "pa", "gu", "ur", "or", "as", "bho", "mai", "kok", "tcy", "sat", "doi", "raj", "bgc", "awa", "hne", "mag", "mni", "brx", "en"], "pk": ["ur", "pa", "sd", "ps", "en"], "bd": ["bn", "en"], "lk": ["si", "ta", "en"], "np": ["ne", "hi", "en"],
        "us": ["en", "es"], "gb": ["en"], "ca": ["en", "fr"], "au": ["en"], "nz": ["en"], "ie": ["en"], "za": ["en", "zu", "af", "xh"], "ng": ["en", "yo", "ha", "ig"], "ke": ["sw", "en"], "gh": ["en"],
        "tz": ["sw", "en"], "et": ["am", "om", "ti"], "eg": ["ar"], "sa": ["ar"], "ae": ["ar", "en"], "ma": ["ar", "fr"], "dz": ["ar", "fr"], "iq": ["ar", "ku"], "il": ["he", "ar", "en"], "ir": ["fa"],
        "tr": ["tr", "ku"], "mx": ["es"], "ar": ["es"], "co": ["es"], "cl": ["es"], "pe": ["es", "qu"], "ve": ["es"], "es": ["es", "ca", "gl", "eu"], "br": ["pt"], "pt": ["pt"],
        "fr": ["fr"], "de": ["de"], "at": ["de"], "ch": ["de", "fr", "it"], "it": ["it"], "nl": ["nl"], "be": ["nl", "fr"], "se": ["sv"], "no": ["no", "nb"], "dk": ["da"], "fi": ["fi", "sv"], "is": ["is"],
        "pl": ["pl"], "cz": ["cs"], "sk": ["sk"], "hu": ["hu"], "ro": ["ro"], "bg": ["bg"], "gr": ["el"], "rs": ["sr"], "hr": ["hr"], "ua": ["uk", "ru"], "ru": ["ru", "tt"], "by": ["be", "ru"],
        "kz": ["kk", "ru"], "uz": ["uz", "ru"], "jp": ["ja"], "kr": ["ko"], "cn": ["zh"], "tw": ["zh"], "hk": ["zh", "en"], "th": ["th"], "vn": ["vi"], "id": ["id", "jv"], "my": ["ms", "en", "zh", "ta"],
        "ph": ["fil", "en"], "sg": ["en", "zh", "ms", "ta"], "mm": ["my"], "kh": ["km"], "la": ["lo"], "mn": ["mn"], "af": ["fa", "ps"], "am": ["hy"], "ge": ["ka"], "az": ["az"],
    ]

    static func countries(of l: MusicLanguage) -> [String] {
        guard let c = l.code else { return [] }
        return countryLanguages.filter { $0.value.contains(c) }.map(\.key).sorted()
    }

    /// A country's main languages, the most spoken first (empty for a country this list does not have).
    static func languages(ofCountry region: String) -> [MusicLanguage] {
        (countryLanguages[region.lowercased()] ?? []).compactMap { MusicLanguage(stated: $0) }
    }
}

/// Finds the language of a piece of text from its writing system. Pure; no network and no word lists.
enum MusicLanguageDetector {
    private static let ranges: [(ClosedRange<UInt32>, MusicLanguage)] = [
        (0x0C00...0x0C7F, .telugu), (0x0C80...0x0CFF, .kannada), (0x0D00...0x0D7F, .malayalam), (0x0B80...0x0BFF, .tamil),
        (0x0980...0x09FF, .bengali), (0x0A00...0x0A7F, .punjabi), (0x0A80...0x0AFF, .gujarati), (0x0900...0x097F, .hindi),
        (0xAC00...0xD7AF, .korean), (0x1100...0x11FF, .korean), (0x3130...0x318F, .korean),
        (0x3040...0x309F, .japanese), (0x30A0...0x30FF, .japanese),
        (0x0600...0x06FF, .arabic), (0x0750...0x077F, .arabic), (0xFB50...0xFDFF, .arabic), (0xFE70...0xFEFF, .arabic),
        // The other writing systems, each named by the language that stands for it (see `MusicLanguage.script`).
        (0x0B00...0x0B7F, MusicLanguage(known: "or")), (0x0D80...0x0DFF, MusicLanguage(known: "si")), (0x0E00...0x0E7F, MusicLanguage(known: "th")), (0x0E80...0x0EFF, MusicLanguage(known: "lo")),
        (0x1780...0x17FF, MusicLanguage(known: "km")), (0x1000...0x109F, MusicLanguage(known: "my")), (0x0F00...0x0FFF, MusicLanguage(known: "bo")), (0x10A0...0x10FF, MusicLanguage(known: "ka")),
        (0x0530...0x058F, MusicLanguage(known: "hy")), (0x0370...0x03FF, MusicLanguage(known: "el")), (0x0590...0x05FF, MusicLanguage(known: "he")), (0x0400...0x04FF, MusicLanguage(known: "ru")),
        (0x1C50...0x1C7F, MusicLanguage(known: "sat")), (0xABC0...0xABFF, MusicLanguage(known: "mni")), (0x2D30...0x2D7F, MusicLanguage(known: "zgh")),
        (0x1200...0x137F, MusicLanguage(known: "am")), (0x4E00...0x9FFF, MusicLanguage(known: "zh")), (0x3400...0x4DBF, MusicLanguage(known: "zh"))
    ]

    /// Letters per script. Latin letters are counted under `.latin`.
    static func scriptCounts(_ text: String) -> [MusicLanguage: Int] {
        var out: [MusicLanguage: Int] = [:]
        for u in text.unicodeScalars where u.properties.isAlphabetic {
            let v = u.value
            if let hit = ranges.first(where: { $0.0.contains(v) }) { out[hit.1, default: 0] += 1 }
            else if v < 0x250 { out[.latin, default: 0] += 1 }
        }
        return out
    }

    /// The language of the text: the commonest non-Latin script when there is one (a Telugu title with "(From ...)" in Latin letters is Telugu),
    /// else Latin when there are enough Latin letters, else nil.
    static func language(of text: String) -> MusicLanguage? {
        var counts = scriptCounts(text)
        // Japanese and Korean titles carry Han characters too (kanji, hanja): kana or hangul beside them make the text Japanese or Korean, not Chinese.
        let han = MusicLanguage(known: "zh")
        if let h = counts[han], h > 0 {
            if (counts[.japanese] ?? 0) > 0 { counts[.japanese, default: 0] += h; counts[han] = nil }
            else if (counts[.korean] ?? 0) > 0 { counts[.korean, default: 0] += h; counts[han] = nil }
        }
        if let top = counts.filter({ $0.key != .latin }).max(by: { $0.value != $1.value ? $0.value < $1.value : $0.key.rawValue > $1.key.rawValue }) { return top.key }
        return (counts[.latin] ?? 0) >= 3 ? .latin : nil
    }

    /// The language the track's source states, or nil when it states none (or one this list does not have).
    static func stated(_ track: MusicTrack) -> MusicLanguage? {
        track.hints?.language.flatMap { MusicLanguage(stated: $0) }
    }

    /// A song's language: what its source states first, then the writing system of its text (see `MusicLanguage`).
    static func language(of track: MusicTrack) -> MusicLanguage? {
        if let s = stated(track) { return s }
        // The title and the album title only. The artist's name says where the artist is from, not what language this song is in (a Korean act releases English songs).
        let text = [track.title, track.album?.title ?? ""].joined(separator: " ")
        return language(of: text)
    }
}

/// What a person's own plays and likes say about the languages they listen to.
struct MusicLanguageProfile: Equatable, Sendable {
    var counts: [MusicLanguage: Int] = [:]
    var total = 0

    static func build(from tracks: [MusicTrack]) -> MusicLanguageProfile {
        var p = MusicLanguageProfile()
        for t in tracks {
            guard let l = MusicLanguageDetector.language(of: t) else { continue }
            p.counts[l, default: 0] += 1
            p.total += 1
        }
        return p
    }

    func share(_ language: MusicLanguage) -> Double { total > 0 ? Double(counts[language] ?? 0) / Double(total) : 0 }

    /// Non-Latin languages seen at least `minCount` times, most played first.
    func found(minCount: Int = 2) -> [MusicLanguage] {
        counts.filter { $0.key != .latin && $0.value >= minCount }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.rawValue < $1.key.rawValue }.map(\.key)
    }

    /// The one non-Latin language that clearly leads: at least `minCount` songs and at least `minShare` of everything classified.
    func dominant(minShare: Double = 0.3, minCount: Int = 3) -> MusicLanguage? {
        guard let top = found(minCount: minCount).first, share(top) >= minShare else { return nil }
        return top
    }
}
