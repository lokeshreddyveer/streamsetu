import Foundation

// Explore's approved initial scope: which countries and languages are offered, in one place. It does not define countries or languages (the app's own registries do, `MusicDiscoveryRegion` and `MusicLanguage`,
// and they stay complete for later expansion): it names which of their ids Explore covers first. It is kept apart from three other things on purpose:
//   - the registries: everything the app recognizes;
//   - the provider capability table (`ExploreCapabilityRegistry`): what a source can actually give;
//   - the person's preferences (pins, recent places, chosen languages) and each screen's own filter state.
// Every Explore screen reads its countries and languages from here. A data table: the hardcode guard exempts this file by name, as it does the other data tables.

enum ExploreScope {
    enum Priority: Int, Sendable { case first = 0, second = 1 }

    struct Country: Sendable { let code: String; let priority: Priority }

    /// The approved countries, in priority order (lower-case ISO 3166 ids, as the registries use). Global is not a country: it is a context of its own (`isGlobalIncluded`).
    static let countries: [Country] = [
        .init(code: "us", priority: .first), .init(code: "gb", priority: .first), .init(code: "in", priority: .first), .init(code: "jp", priority: .first), .init(code: "kr", priority: .first),
        .init(code: "de", priority: .first), .init(code: "fr", priority: .first), .init(code: "br", priority: .first), .init(code: "mx", priority: .first), .init(code: "ca", priority: .first),
        .init(code: "au", priority: .second), .init(code: "es", priority: .second), .init(code: "it", priority: .second), .init(code: "id", priority: .second), .init(code: "tr", priority: .second),
        .init(code: "ae", priority: .second), .init(code: "sa", priority: .second), .init(code: "ng", priority: .second), .init(code: "za", priority: .second), .init(code: "ph", priority: .second),
    ]

    /// Worldwide is covered as a discovery context of its own.
    static let isGlobalIncluded = true

    struct Language: Sendable {
        /// The code the approved list names (ISO 639).
        let code: String
        /// The code the app's language registry knows it by, where that differs (the registry has one Chinese entry, Mandarin).
        let registryCode: String
        let priority: Priority
    }

    /// The approved languages, in priority order.
    static let languageTable: [Language] = [
        .init(code: "en", registryCode: "en", priority: .first), .init(code: "es", registryCode: "es", priority: .first), .init(code: "hi", registryCode: "hi", priority: .first),
        .init(code: "te", registryCode: "te", priority: .first), .init(code: "ko", registryCode: "ko", priority: .first), .init(code: "ja", registryCode: "ja", priority: .first),
        .init(code: "pt", registryCode: "pt", priority: .first), .init(code: "ar", registryCode: "ar", priority: .first), .init(code: "fr", registryCode: "fr", priority: .first),
        .init(code: "cmn", registryCode: "zh", priority: .first),
        .init(code: "de", registryCode: "de", priority: .second), .init(code: "it", registryCode: "it", priority: .second), .init(code: "ta", registryCode: "ta", priority: .second),
        .init(code: "ml", registryCode: "ml", priority: .second), .init(code: "kn", registryCode: "kn", priority: .second), .init(code: "pa", registryCode: "pa", priority: .second),
        .init(code: "bn", registryCode: "bn", priority: .second), .init(code: "tr", registryCode: "tr", priority: .second), .init(code: "id", registryCode: "id", priority: .second),
        .init(code: "ru", registryCode: "ru", priority: .second),
    ]

    // MARK: reading the scope

    /// The approved countries as the registry lists them (code and name in the app's language), in priority order. A code the registry does not list is left out rather than invented.
    static func places() -> [(code: String, name: String)] {
        let known = Dictionary(uniqueKeysWithValues: ExploreRegions.places().map { ($0.code, $0.name) })
        return countries.compactMap { c in known[c.code].map { (code: c.code, name: $0) } }
    }

    static var countryCodes: [String] { places().map(\.code) }

    /// The approved languages as the app's registry has them, in priority order. Computed once.
    static let languages: [MusicLanguage] = languageTable.compactMap { MusicLanguage(stated: $0.registryCode) }

    static func contains(country code: String) -> Bool { countries.contains { $0.code == code.lowercased() } }
    static func contains(language: MusicLanguage) -> Bool { languages.contains(language) }

    static func priority(of country: String) -> Priority? { countries.first { $0.code == country.lowercased() }?.priority }

    // MARK: provider mappings

    /// The MusicBrainz language code for a language. Normally the three-letter code of its two-letter one; Chinese is `zho` there (the code MusicBrainz's release search accepts; `cmn` could not be checked, so it is not used).
    static func musicBrainzCode(for language: MusicLanguage) -> String? { ExploreReleases.iso3(for: language) }
}
