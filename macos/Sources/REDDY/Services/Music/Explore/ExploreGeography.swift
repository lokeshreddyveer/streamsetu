import Foundation

// Geographic charts (Section 2.3): which countries Explore lists (continents are only a way to find them), and what each really has. Everything geographic is read from tables that already exist:
//  - the approved countries: `ExploreScope`;
//  - the continents and their parts: the system's region data through `ExploreRegions` (nothing is written here);
//  - what a source gives for a country: `ExploreCapabilityRegistry` (kinds, genres), never a name.
// A continent is a way to find countries, not a chart: no source publishes one, and the rankings of unrelated countries are never merged into one. No source ranks by city, so there is no city page.

/// The pages of a selected country, in order.
enum ExploreCountrySection: String, CaseIterable, Sendable {
    case overview, songs, albums, artists, playlists, newReleases

    var type: ExploreChartType? {
        switch self { case .songs: .songs; case .albums: .albums; case .artists: .artists; case .playlists: .playlists; default: nil }
    }
    var globalSection: ExploreGlobalSection {
        switch self { case .songs: .songs; case .albums: .albums; case .artists: .artists; case .playlists: .playlists; default: .overview }
    }
    var title: String {
        switch self {
        case .overview: Localized.string("Overview")
        case .songs: Localized.string("Songs")
        case .albums: Localized.string("Albums")
        case .artists: Localized.string("Artists")
        case .playlists: Localized.string("Playlists")
        case .newReleases: Localized.string("New releases")
        }
    }
}

/// The pages of Charts > Countries.
enum ExploreCountriesSection: String, CaseIterable, Sendable {
    case overview, countries
    var title: String {
        switch self {
        case .overview: Localized.string("Overview")
        case .countries: Localized.string("All countries")
        }
    }
}

enum ExploreGeography {
    /// The kinds of chart a source that is on gives for the country, in the order the pages list them. A kind no source gives is left out (the page for it is not offered).
    static func types(for region: String, registry: ExploreCapabilityRegistry) -> [ExploreChartType] {
        [ExploreChartType.songs, .albums, .artists, .playlists].filter { !registry.regionalSources(for: $0, region: region).isEmpty }
    }

    /// The pages a country has: Overview and New releases always; a kind's page only when a source gives it.
    static func sections(for region: String, registry: ExploreCapabilityRegistry) -> [ExploreCountrySection] {
        let kinds = Set(types(for: region, registry: registry))
        return ExploreCountrySection.allCases.filter { s in s.type.map { kinds.contains($0) } ?? true }
    }

    /// How the country directory can be ordered.
    enum Order: String, CaseIterable, Sendable { case registry, alphabetical }

    /// The countries of the approved registry that match the directory's controls. Pure: the same inputs give the same list.
    static func directory(query: String = "", continent: String? = nil, region: String? = nil, type: ExploreChartType? = nil, order: Order = .registry, registry: ExploreCapabilityRegistry) -> [(code: String, name: String)] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        var list = ExploreScope.places()
        if !q.isEmpty { list = list.filter { $0.name.lowercased().contains(q) || $0.code == q } }
        if let continent { list = list.filter { ExploreRegions.continent(of: $0.code) == continent } }
        if let region { list = list.filter { ExploreRegions.subregion(of: $0.code) == region } }
        if let type { list = list.filter { !registry.regionalSources(for: type, region: $0.code).isEmpty } }
        if order == .alphabetical { list.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending } }
        return list
    }

    /// The charts of every country for one kind, as the featured-chart cards: only countries a source that is on gives that kind for. No request is made to build them.
    static func chartCards(type: ExploreChartType, registry: ExploreCapabilityRegistry) -> [ExploreFeaturedChart] {
        ExploreScope.places().compactMap { place in
            guard let source = registry.regionalSources(for: type, region: place.code).first else { return nil }
            return ExploreFeaturedChart(id: place.code + "|" + type.rawValue, title: ExploreTitles.chartName(type: type, region: place.code), source: source.name, region: place.code, provider: source.providerID)
        }
    }
}
