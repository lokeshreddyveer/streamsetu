import SwiftUI

// Geographic charts (2.3): Charts > Countries (Overview, All countries), a selected country's pages, and the continent page. A continent is a way to find countries (a filter in the directory), not a chart. Every chart opened from here is the shared
// Chart Detail of one chart identity (place, kind, period, genre, source), so Discover, Charts and Worldwide reach the same chart with the same stored answer and history. Nothing here asks for a chart
// until it is in view, and a card makes no request at all.

// MARK: Charts > Countries

struct ExploreCountriesHub: View {
    @Bindable var model: ExploreModel
    let hub: MusicHub
    @Environment(\.exploreLayout) private var layout

    var body: some View {
        VStack(alignment: .leading, spacing: MusicSpace.lg) {
            ExploreSegmented(items: ExploreCountriesSection.allCases, selection: model.countriesSection, title: { $0.title }, select: { model.countriesSection = $0 }, atlasID: "control.music.exploreCountriesSection")
            Group {
                switch model.countriesSection {
                case .overview: ExploreCountriesOverview(model: model)
                case .countries: ExploreCountryDirectory(model: model)
                }
            }.id(model.countriesSection)
        }
    }
}

/// Shelves of country charts. A card is a chart's identity (a place and a kind), opened on tap; none of them is fetched to be listed.
struct ExploreCountriesOverview: View {
    @Bindable var model: ExploreModel

    private func shelf(_ type: ExploreChartType, title: String) -> some View {
        let cards = ExploreGeography.chartCards(type: type, registry: model.capabilities)
        return Group {
            if !cards.isEmpty {
                ExploreShelf(title: title, state: .content) {
                    ExploreCardRow { ForEach(cards) { c in ExploreChartCard(chart: c) { model.openChart(ExploreSelection(tab: .charts, region: c.region, type: type)) } } }
                }
            }
        }
    }

    var body: some View {
        let featured = model.countryCharts
        LazyVStack(alignment: .leading, spacing: MusicSpace.xl) {
            if !featured.isEmpty {
                ExploreShelf(title: Localized.string("Featured country charts"), state: .content) {
                    ExploreCardRow { ForEach(featured) { c in ExploreChartCard(chart: c) { model.push(.country(c.region)) } } }
                }
            }
            shelf(.songs, title: Localized.string("Top songs around the world"))
            shelf(.albums, title: Localized.string("Top albums around the world"))
            shelf(.artists, title: Localized.string("Top artists around the world"))
            shelf(.playlists, title: Localized.string("Popular playlists by country"))
            ExploreShelf(title: Localized.string("All available country charts"), onShowAll: { model.countriesSection = .countries }, showAllTitle: Localized.string("All countries"), state: .content) {
                ExploreCardRow { ForEach(model.countryCharts) { c in ExploreChartCard(chart: c) { model.push(.country(c.region)) } } }
            }
        }
    }
}

/// The approved countries with the controls that apply to a directory: search, continent, region, the kind of chart, and the order.
struct ExploreCountryDirectory: View {
    @Bindable var model: ExploreModel
    @State private var query = ""
    @State private var continent: String?
    @State private var type: ExploreChartType?
    @State private var order: ExploreGeography.Order = .registry

    private var places: [(code: String, name: String)] { ExploreScope.places() }
    private var continents: [String] { ExploreRegions.regions(of: places).map(\.continent) }
    private var kinds: [ExploreChartType] { [.songs, .albums, .artists, .playlists].filter { t in places.contains { !model.capabilities.regionalSources(for: t, region: $0.code).isEmpty } } }

    var body: some View {
        VStack(alignment: .leading, spacing: MusicSpace.md) {
            ExploreSearchField(prompt: Localized.string("Search countries"), text: $query).atlas("control.music.exploreCountrySearch")
            MusicChipFlow(spacing: MusicSpace.lg) {
                Menu {
                    Button(Localized.string("All continents")) { continent = nil }.atlas("control.music.exploreCountryContinent")
                    ForEach(continents, id: \.self) { c in Button(ExploreRegions.continentName(c)) { continent = c }.atlas("control.music.exploreCountryContinent") }
                } label: { ExploreDropdownLabel(title: continent.map(ExploreRegions.continentName) ?? Localized.string("All continents"), active: continent != nil) }.exploreDropdown().atlas("control.music.exploreCountryContinent")
                if kinds.count > 1 {
                    Menu {
                        Button(Localized.string("Any chart")) { type = nil }.atlas("control.music.exploreCountryType")
                        ForEach(kinds, id: \.self) { t in Button(ExploreTitles.typeName(t)) { type = t }.atlas("control.music.exploreCountryType") }
                    } label: { ExploreDropdownLabel(title: type.map { ExploreTitles.typeName($0) } ?? Localized.string("Any chart"), active: type != nil) }.exploreDropdown().atlas("control.music.exploreCountryType")
                }
                Menu {
                    Button(Localized.string("Default order")) { order = .registry }.atlas("control.music.exploreCountryOrder")
                    Button(Localized.string("A to Z")) { order = .alphabetical }.atlas("control.music.exploreCountryOrder")
                } label: { ExploreDropdownLabel(title: order == .registry ? Localized.string("Default order") : Localized.string("A to Z"), active: order != .registry) }.exploreDropdown().atlas("control.music.exploreCountryOrder")
            }
            let codes = ExploreGeography.directory(query: query, continent: continent, type: type, order: order, registry: model.capabilities).map(\.code)
            if codes.isEmpty { Text(Localized.string("No country matches")).font(Typography.body).foregroundStyle(ColorTokens.textSecondary) } else { ExploreCountryList(model: model, codes: codes) }
        }
    }

}

// MARK: a selected country

/// One country's chart pages. The shelves are the same ones the Global pages use, for this country: the top charts with their source ranks, what is new, rising or falling when two readings exist, and the genres a
/// source can cut the country's chart to. A kind no source gives for the country is not offered, and nothing from the world's chart stands in for it.
struct ExploreCountryChartsPage: View {
    @Bindable var model: ExploreModel
    let hub: MusicHub
    let region: String
    @State private var loader = ExploreGlobalLoader()

    private var sections: [ExploreCountrySection] { ExploreGeography.sections(for: region, registry: model.capabilities) }
    private var section: ExploreCountrySection { let s = model.countrySection(region); return sections.contains(s) ? s : .overview }

    var body: some View {
        VStack(alignment: .leading, spacing: MusicSpace.lg) {
            HStack(alignment: .center, spacing: MusicSpace.md) {
                if sections.count > 2 { ExploreSegmented(items: sections, selection: section, title: { $0.title }, select: { model.setCountrySection($0, region: region) }, atlasID: "control.music.exploreCountrySection") }
                Spacer(minLength: MusicSpace.sm)
                if let first = ExploreGeography.types(for: region, registry: model.capabilities).first {
                    // the country's own chart pages, in full: the same charts Charts > Countries opens
                    Button { model.openChart(ExploreSelection(tab: .charts, region: region, type: first)) } label: { Label(Localized.string("View charts"), systemImage: "chart.bar") }
                        .musicButton(.secondary, size: .compact).atlas("control.music.exploreCountryViewCharts")
                }
            }
            if section == .newReleases {
                countryReleases
            } else if ExploreGeography.types(for: region, registry: model.capabilities).isEmpty {
                MusicEmptyState(glyph: .emptySearch, title: Localized.string("No chart for %@ yet", MusicDiscoveryRegion.name(region)), message: Localized.string("None of the sources that are on has a chart for this country. Its languages and music below still open."), compact: true)
            } else {
                content.id(section.rawValue)
            }
        }
        .onChange(of: model.chartRefreshes) { _, _ in loader.reload(model: model) }
        .onChange(of: model.preferences) { _, _ in loader.reload(model: model) }
        .onDisappear { loader.cancelAll() }
    }

    @ViewBuilder private var content: some View {
        switch section {
        case .overview, .songs, .albums, .artists, .playlists:
            LazyVStack(alignment: .leading, spacing: MusicSpace.xl) {
                ForEach(ExploreGlobalShelf.shelves(for: section.globalSection, registry: model.capabilities, region: region)) { shelf in ExploreGlobalShelfView(shelf: shelf, model: model, hub: hub, loader: loader) }
                if section == .overview { Text(Localized.string("These are the charts of %@: what is popular there, not only music made there.", MusicDiscoveryRegion.name(region))).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary) }
                if section == .overview || section == .artists { artistsOnTheCharts }
            }
        case .newReleases: EmptyView()
        }
    }

    private var genreTypes: [ExploreChartType] { ExploreGeography.types(for: region, registry: model.capabilities) }

    // MARK: derived artists and releases

    /// Artists with songs on the country's chart: a collection derived from the chart, never a ranking of artists, and not a statement of where an artist is from.
    @ViewBuilder private var artistsOnTheCharts: some View {
        let dz = DeezerDiscoveryProvider.id
        if model.capabilities.capability(dz) != nil, model.capabilities.regionalSources(for: .songs, region: region).contains(where: { $0.providerID == dz }) {
            ExploreShelf(title: Localized.string("Artists on the charts"), subtitle: Localized.string("Artists with songs on a chart. This is not a ranking, and not where they are from."), state: .content) {
                ExploreCardRow {
                    ExploreCategoryCard(title: Localized.string("Artists from %@ top songs", MusicDiscoveryRegion.name(region)), subtitle: nil, seed: "chart-artists|" + region) {
                        model.navigate(.collection(ExploreCollectionID(provider: dz, kind: "chart-artists", key: "0").raw))
                    }
                }
            }
        }
    }
}

extension ExploreCountryChartsPage {
    /// Releases of the country (MusicBrainz's release country), asked when this page is opened and shown with the shared releases shelf. Where something was released says nothing of where it is from, and the shelf says so.
    @ViewBuilder var countryReleases: some View {
        VStack(alignment: .leading, spacing: MusicSpace.md) {
            ExploreReleasesShelf(model: model, hub: hub, showAll: .constant([]))
            Text(Localized.string("Released in %@. This is where a release came out, not where the artist is from.", MusicDiscoveryRegion.name(region))).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary)
        }
        .onAppear { if model.selection.region == region { model.loadReleases() } }
    }
}

