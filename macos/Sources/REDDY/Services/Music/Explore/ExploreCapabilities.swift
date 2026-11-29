import Foundation

// What each source can honestly answer for Explore. The resolver reads this, never the sources' names: a source is asked only for what it is known to be able to give, and
// anything it cannot give is said so on the page instead of being filled from another country or language.

enum ExploreRegionSupport: Equatable, Sendable {
    /// Any country: it is asked, and a country it has no chart for answers with nothing (which the page says).
    case anyCountry
    /// Only these countries.
    case only(Set<String>)
    /// No country parameter: its lists are worldwide (or per genre) only.
    case worldwideOnly
}

enum ExploreTermsRisk: String, Sendable { case low, medium, high }

struct ExploreCapability: Equatable, Sendable {
    var providerID: String
    var name: String
    var regions: ExploreRegionSupport
    /// True when the source publishes a worldwide list (Apple publishes per country only).
    var servesWorldwide: Bool
    /// `MusicLanguage.rawValue`s the source has a list of its own for (a language collection).
    var languageCollections: Set<String>
    /// True when the source's lists for a language are themselves a country's dataset (JioSaavn's are India's), so they answer "<country> + <language>" for that country. False when they
    /// are worldwide lists (Spotify's "Latest <language>"), which answer only "Worldwide + <language>".
    var collectionsAreRegional: Bool = false
    var types: Set<ExploreChartType>
    var windows: Set<ExploreTimeWindow>
    /// The most rows one request gives.
    var maxRows: Int
    var risk: ExploreTermsRisk
    /// The source defines trending itself (its own algorithm); only such a source may feed a section called Trending.
    var providesTrending: Bool
    /// The source can cut its chart to a genre. One that cannot is not asked for a genre, and the page says the genre was not applied.
    var supportsGenre: Bool = false
    /// The source gives a chart of the place with no language chosen. JioSaavn does not: its lists follow a language, so it answers only for a language.
    var chartsWithoutLanguage: Bool = true

    func serves(region: String) -> Bool {
        if region.isEmpty { return servesWorldwide }
        switch regions {
        case .anyCountry: return true
        case .only(let set): return set.contains(region.lowercased())
        case .worldwideOnly: return false
        }
    }

    func hasCollection(for language: String) -> Bool { languageCollections.contains(language) }
}

struct ExploreCapabilityRegistry: Sendable {
    var capabilities: [ExploreCapability]

    func capability(_ providerID: String) -> ExploreCapability? { capabilities.first { $0.providerID == providerID } }

    /// The sources that can give `type` for the place (a country, or worldwide), in the registry's order.
    func sources(for type: ExploreChartType, region: String) -> [ExploreCapability] {
        capabilities.filter { $0.types.contains(type) && $0.serves(region: region) }
    }

    /// The sources that have a list of their own for a language, best first.
    func collections(for language: String) -> [ExploreCapability] { capabilities.filter { $0.hasCollection(for: language) } }

    /// The id the app's own registry gives the Spotify source (the embed pages are read under it), and the one the Apple catalogue's items carry.
    static let spotifyRegistryID = "spotify"
    static let appleCatalogueID = "itunes"
    /// JioSaavn's lists are asked for under the one country its service is made for.
    static let jioSaavnRegion = "in"
    static let spotifyEmbedID = "spotify-embed"

    /// What the research verified live, with the data parts taken from the app's own tables and not written here: the languages JioSaavn has lists for come from the language catalogue,
    /// the languages Spotify's embedded pages have a list for come from the editorial table, and the countries Spotify has a list for are learned (`spotifyCountries`, empty until asked).
    static func builtIn(spotifyCountries: Set<String> = ExploreSpotifyCharts.countries(), spotifyLanguages: Set<String> = Set(MusicSpotifyEditorial.seeds.keys)) -> ExploreCapabilityRegistry {
        let jioLanguages = Set(MusicLanguage.allCases.filter { $0.jioSaavnCode != nil }.map(\.rawValue))
        return ExploreCapabilityRegistry(capabilities: [
            ExploreCapability(providerID: ITunesChartsDiscoveryProvider.id, name: "Apple charts", regions: .anyCountry, servesWorldwide: false, languageCollections: [],
                              types: [.songs, .albums, .videos], windows: [], maxRows: 50, risk: .low, providesTrending: false, supportsGenre: false),
            ExploreCapability(providerID: spotifyEmbedID, name: "Spotify", regions: .only(spotifyCountries), servesWorldwide: true, languageCollections: spotifyLanguages,
                              types: [.songs], windows: [], maxRows: 100, risk: .medium, providesTrending: false),
            ExploreCapability(providerID: JioSaavnDiscoveryProvider.id, name: "JioSaavn", regions: .only(MusicRegionalSources.jioSaavnRegions), servesWorldwide: false, languageCollections: jioLanguages, collectionsAreRegional: true,
                              types: [.songs, .albums], windows: [], maxRows: 50, risk: .high, providesTrending: true, chartsWithoutLanguage: false),
            ExploreCapability(providerID: DeezerDiscoveryProvider.id, name: "Deezer", regions: .worldwideOnly, servesWorldwide: true, languageCollections: [],
                              types: [.songs, .albums, .artists], windows: [], maxRows: 100, risk: .medium, providesTrending: false, supportsGenre: false),
            ExploreCapability(providerID: ListenBrainzDiscoveryProvider.id, name: "ListenBrainz", regions: .worldwideOnly, servesWorldwide: true, languageCollections: [],
                              types: [.songs, .albums, .artists], windows: [.week, .month], maxRows: 100, risk: .low, providesTrending: false),
            ExploreCapability(providerID: AudiusTrendingDiscoveryProvider.id, name: "Audius", regions: .worldwideOnly, servesWorldwide: true, languageCollections: [],
                              types: [.songs], windows: [.week, .month], maxRows: 100, risk: .low, providesTrending: true, supportsGenre: false),
        ])
    }
}
