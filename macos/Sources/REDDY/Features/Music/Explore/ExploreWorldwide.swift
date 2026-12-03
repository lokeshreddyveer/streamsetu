import SwiftUI

/// Worldwide: explore music by country, in two parts. Global is the world as one place (its charts and new releases); Countries is the approved countries, each opening its own page (Overview, Songs, Albums, Artists,
/// Playlists, New releases). Nothing here is blended into one ranking, no continent, region or city page exists, and no language is combined with a country. A country's charts say what is popular there; they are
/// never presented as where music comes from.
struct ExploreWorldwideTab: View {
    @Bindable var model: ExploreModel
    let hub: MusicHub
    @Environment(\.exploreLayout) private var layout

    var body: some View {
        VStack(alignment: .leading, spacing: layout.sectionSpacing) {
            ExploreSegmented(items: ExploreWorldwideSection.allCases, selection: model.worldwideSection, title: { $0.title }, select: { model.worldwideSection = $0 }, atlasID: "control.music.exploreWorldwideSection")
            switch model.worldwideSection {
            case .global: ExploreWorldGlobal(model: model, hub: hub)
            case .countries: ExploreWorldCountries(model: model)
            }
        }
    }
}

enum ExploreWorldwideSection: String, CaseIterable, Sendable {
    case global, countries
    var title: String { self == .global ? Localized.string("Global") : Localized.string("Countries") }
}

/// The world as one place: the kinds of worldwide chart a source gives (each opens the shared Chart Detail) and this week's new releases.
struct ExploreWorldGlobal: View {
    @Bindable var model: ExploreModel
    let hub: MusicHub
    @State private var showAll: Set<String> = []

    private var kinds: [ExploreChartType] { [.songs, .albums, .artists, .playlists].filter { !model.capabilities.regionalSources(for: $0, region: "").isEmpty } }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: MusicSpace.xl) {
            if !kinds.isEmpty {
                ExploreShelf(title: Localized.string("Global charts"), state: .content) {
                    ExploreCardRow {
                        ForEach(kinds, id: \.self) { t in
                            ExploreChartCard(chart: ExploreFeaturedChart(id: "world|" + t.rawValue, title: ExploreTitles.chartName(type: t, region: ""), source: "", region: "", provider: "")) { model.navigate(.globalCharts(t)) }
                        }
                    }
                }
            }
            ExploreReleasesShelf(model: model, hub: hub, showAll: $showAll)
        }
        .onAppear { if model.selection.region.isEmpty { model.loadReleases() } }
    }
}

/// The approved countries: search, a continent filter, the kinds of chart each has, and an order; the countries you pinned or opened lately come first.
struct ExploreWorldCountries: View {
    @Bindable var model: ExploreModel

    var body: some View {
        VStack(alignment: .leading, spacing: MusicSpace.lg) {
            let kept = (model.pins.regions + model.recentRegions.filter { !model.pins.regions.contains($0) }).filter { ExploreScope.contains(country: $0) }
            if !kept.isEmpty {
                ExploreShelf(title: Localized.string("Your places"), state: .content) {
                    ExploreCardRow { ForEach(kept.prefix(10), id: \.self) { code in ExploreCategoryCard(title: MusicDiscoveryRegion.name(code), subtitle: nil, seed: code) { model.push(.country(code)) } } }
                }
            }
            ExploreCountryDirectory(model: model)
        }
    }
}
