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
    /// What the source gives for a country (when different from the worldwide `types`): Deezer's national charts are songs only.
    var regionalTypes: Set<ExploreChartType>? = nil
    /// The prefix of this source's own genre ids ("deezer:"); nil when it has no genre taxonomy. A genre id of another source is never applied to it.
    var genrePrefix: String? = nil
    /// This source's genres by the registry key they stand for (`ExploreProviderGenres`), to the source's own id; and their names as the source writes them. A chart genre "g:<key>" is applied only where its key is here.
    var genreIDs: [String: String] = [:]
    var genreLabels: [String: String] = [:]
    /// Kinds the source gives only for a genre (Audius's top artists are per genre; it has no plain artist chart): never asked without one, never listed as a plain chart.
    var genreOnlyTypes: Set<ExploreChartType> = []
    /// Kinds the source gives only when it is the one asked for (Audius's trending playlists: a slow list that is its own shelf and never part of, or a wait for, another source's chart).
    var pinnedOnlyTypes: Set<ExploreChartType> = []
    /// True when the source can cut a country's chart to a genre. None here can: a genre chart is a worldwide one.
    var genreByRegion = false
    /// The kinds of chart the source really cuts to a genre; nil means every kind it has. (Deezer's artist chart answers every genre with the same list, so it is not cut.)
    var genreTypes: Set<ExploreChartType>? = nil

    /// What it can give for the place.
    func types(forRegion region: String) -> Set<ExploreChartType> { region.isEmpty ? types : (regionalTypes ?? types) }
    /// True when the source can cut its chart to the genre: a registry genre it has a name for, or one of its own ids.
    func appliesGenre(_ genre: String?, type: ExploreChartType? = nil, region: String = "") -> Bool {
        guard supportsGenre, let genre else { return false }
        if !region.isEmpty && !genreByRegion { return false }
        if let key = ExploreGenreID.key(of: genre) { guard genreIDs[key] != nil else { return false } }
        else { guard let prefix = genrePrefix, genre.hasPrefix(prefix) else { return false } }
        if let type, let only = genreTypes { return only.contains(type) }
        return true
    }

    /// The id the source itself knows the genre by (a chart genre "g:rock" is its own "deezer:152"); a source's own id passes through.
    func providerGenre(_ genre: String?) -> String? {
        guard let genre else { return nil }
        if let key = ExploreGenreID.key(of: genre) { return genreIDs[key] }
        return genre
    }

    /// True when the source can give this kind of chart for the place, with the genre chosen (a kind it gives only per genre needs one).
    func gives(_ type: ExploreChartType, region: String, genre: String?, provider: String? = nil) -> Bool {
        types(forRegion: region).contains(type)
            || (genre != nil && genreOnlyTypes.contains(type) && appliesGenre(genre, type: type, region: region))
            || (provider == providerID && pinnedOnlyTypes.contains(type) && region.isEmpty)
    }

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

    /// The sources that give `type` for a country: those that serve it and give that kind for a country (Deezer's national charts are songs only; a source whose lists follow a language is not a country chart).
    /// Worldwide sources are never counted here.
    func regionalSources(for type: ExploreChartType, region: String) -> [ExploreCapability] {
        guard !region.isEmpty else { return sources(for: type, region: "") }
        return capabilities.filter { $0.serves(region: region) && $0.types(forRegion: region).contains(type) && $0.chartsWithoutLanguage }
    }

    /// The sources that have a list of their own for a language, best first.
    func collections(for language: String) -> [ExploreCapability] { capabilities.filter { $0.hasCollection(for: language) } }

    /// The id the app's own registry gives the Spotify source (the embed pages are read under it), and the one the Apple catalogue's items carry.
    static let spotifyRegistryID = "spotify"
    static let appleCatalogueID = "itunes"
    /// JioSaavn's lists are asked for under the one country its service is made for.
    static let jioSaavnRegion = "in"
    static let spotifyEmbedID = "spotify-embed"
    /// YouTube Music's chart pages (its own provider in the app); its items are read through that provider.
    static let youTubeChartsID = "youtube-charts"

    /// What the research verified live, with the data parts taken from the app's own tables and not written here: the languages JioSaavn has lists for come from the language catalogue,
    /// the languages Spotify's embedded pages have a list for come from the editorial table, and the countries Spotify has a list for are learned (`spotifyCountries`, empty until asked).
    static func builtIn(spotifyCountries: Set<String> = ExploreSpotifyCharts.countries(), spotifyLanguages: Set<String> = Set(MusicSpotifyEditorial.seeds.keys), learned: ExploreLearnedTables = .empty) -> ExploreCapabilityRegistry {
        let jioLanguages = Set(MusicLanguage.allCases.filter { $0.jioSaavnCode != nil }.map(\.rawValue))
        var list = [
            // Apple's feeds: any storefront is asked; one that has none says so and is remembered. The older feed gives up to 100 rows. Explore reads no genre list from Apple and cuts nothing to one of its genres.
            ExploreCapability(providerID: ITunesChartsDiscoveryProvider.id, name: "Apple charts", regions: .anyCountry, servesWorldwide: false, languageCollections: [],
                              types: [.songs, .albums, .videos], windows: [], maxRows: 100, risk: .low, providesTrending: false),
            ExploreCapability(providerID: spotifyEmbedID, name: "Spotify", regions: .only(spotifyCountries), servesWorldwide: true, languageCollections: spotifyLanguages,
                              types: [.songs], windows: [], maxRows: 100, risk: .medium, providesTrending: false),
            ExploreCapability(providerID: JioSaavnDiscoveryProvider.id, name: "JioSaavn", regions: .only(MusicRegionalSources.jioSaavnRegions), servesWorldwide: false, languageCollections: jioLanguages, collectionsAreRegional: true,
                              types: [.songs, .albums], windows: [], maxRows: 50, risk: .high, providesTrending: true, chartsWithoutLanguage: false),
        ]
        let genreTables = ExploreProviderGenres.table(deezer: learned.deezerGenres)
        do {
            // Deezer: the worldwide charts, and a national chart for each country its charts account lists (learned).
            list.append(ExploreCapability(providerID: DeezerDiscoveryProvider.id, name: "Deezer", regions: .only(Set(learned.deezerCharts.keys)), servesWorldwide: true, languageCollections: [],
                                          types: [.songs, .albums, .artists, .playlists], windows: [], maxRows: 100, risk: .medium, providesTrending: false, supportsGenre: true, regionalTypes: [.songs], genrePrefix: "deezer:", genreIDs: genreTables.ids[DeezerDiscoveryProvider.id] ?? [:], genreLabels: genreTables.labels, genreTypes: [.songs, .albums, .playlists]))
        }
        if !learned.youTubeCountries.isEmpty {
            // YouTube Music: the countries its own service says it charts (learned); the artists of the country's chart.
            list.append(ExploreCapability(providerID: youTubeChartsID, name: "YouTube Music", regions: .only(learned.youTubeCountries), servesWorldwide: false, languageCollections: [],
                                          types: [.artists], windows: [], maxRows: 40, risk: .medium, providesTrending: false, supportsGenre: false))
        }
        list.append(ExploreCapability(providerID: ListenBrainzDiscoveryProvider.id, name: "ListenBrainz", regions: .worldwideOnly, servesWorldwide: true, languageCollections: [],
                                      types: [.songs, .albums, .artists], windows: [.week, .month, .quarter, .halfYear, .year, .allTime], maxRows: 100, risk: .low, providesTrending: false))
        list.append(ExploreCapability(providerID: AudiusTrendingDiscoveryProvider.id, name: "Audius", regions: .worldwideOnly, servesWorldwide: true, languageCollections: [],
                                      types: [.songs], windows: [.week, .month, .year, .allTime], maxRows: 100, risk: .low, providesTrending: true, supportsGenre: true, genrePrefix: ExploreProviderGenres.audiusPrefix,
                                      genreIDs: genreTables.ids[AudiusTrendingDiscoveryProvider.id] ?? [:], genreLabels: genreTables.labels, genreOnlyTypes: [.artists], pinnedOnlyTypes: [.playlists], genreTypes: [.songs, .artists]))
        return ExploreCapabilityRegistry(capabilities: list)
    }
}
