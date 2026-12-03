import SwiftUI

// What a country's music is, on Explore: the languages spoken there (the main ones first), and for each of the first few its new releases, top songs, albums and singers. Choosing a country changes
// this whole block, not only the chart above it. Each language loads when it is scrolled to, once; going away and coming back finds it again.

/// One loaded model per language for the life of the app session, so scrolling a block away and back, or choosing the same country again, does not ask the sources again.
@MainActor
final class MusicCountryLanguageStore {
    static let shared = MusicCountryLanguageStore()
    private var models: [MusicLanguage: MusicLanguageModel] = [:]
    private var order: [MusicLanguage] = []
    private let limit = 16

    func model(for l: MusicLanguage) -> MusicLanguageModel {
        if let m = models[l] { order.removeAll { $0 == l }; order.append(l); return m }          // a language in use is the newest, so it is not the one let go
        let m = MusicLanguageModel(language: l)
        models[l] = m; order.append(l)
        if order.count > limit { models[order.removeFirst()] = nil }          // the oldest goes first; a language not seen for a while is asked again
        return m
    }
}

/// Which languages a country's block shows. Pure.
enum MusicCountryMusic {
    /// A country's languages for the chips and shelves: its main languages in order of how many speak them, never the Latin-script stand-in.
    static func languages(region: String, chips: Int = 10) -> [MusicLanguage] {
        guard !region.isEmpty else { return [] }
        var seen = Set<MusicLanguage>()
        return MusicLanguageCatalog.languages(ofCountry: region).filter { $0 != .latin && seen.insert($0).inserted }.prefix(chips).map { $0 }
    }

    /// How many of them get shelves of their own (the rest are a tap away on their chip).
    static let shelfCount = 3

    /// The Explore language tiles with the country's own languages first, each once.
    static func leading(_ tiles: [MusicCategory], region: String) -> [MusicCategory] {
        let own = languages(region: region, chips: 12).map { l in
            tiles.first { $0.language == l } ?? MusicCategory(name: l.displayName, kind: .language, target: .search(MusicCategoryCatalogue.languageQuery(l.englishName)), language: l, stableName: l.englishName)
        }
        guard !own.isEmpty else { return tiles }
        let ids = Set(own.map(\.id))
        return own + tiles.filter { !ids.contains($0.id) }
    }
}

struct MusicCountryMusicSection: View {
    let hub: MusicHub
    let region: String

    var body: some View {
        let languages = MusicCountryMusic.languages(region: region)
        if !languages.isEmpty {
            VStack(alignment: .leading, spacing: MusicSpace.lg) {
                VStack(alignment: .leading, spacing: MusicSpace.xs) {
                    MusicSectionTitle(title: Localized.string("Music in the languages of %@", MusicDiscoveryRegion.name(region)))
                    Text(Localized.string("A language does not say where music is from: songs in these languages are not necessarily made in %@.", MusicDiscoveryRegion.name(region))).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary)
                    MusicHorizontalScroll {
                        HStack(spacing: MusicSpace.xs) {
                            ForEach(languages, id: \.self) { l in
                                Button { hub.open(.genre(MusicBrowseGenre(id: MusicLanguageLayout.routeID(l), name: l.displayName))) } label: { Text(verbatim: l.displayName).musicText(.caption) }
                                    .musicButton(.secondary, size: .compact).accessibilityLabel(l.displayName).atlas("control.music.countryLanguageChip")
                            }
                        }
                    }
                }
                LazyVStack(alignment: .leading, spacing: MusicSpace.xl) {
                    ForEach(Array(languages.prefix(MusicCountryMusic.shelfCount)), id: \.self) { l in MusicCountryLanguageShelves(hub: hub, language: l).id(region + ":" + l.rawValue) }
                }
            }
        }
    }
}

/// One language's shelves inside a country's block.
struct MusicCountryLanguageShelves: View {
    let hub: MusicHub
    let language: MusicLanguage
    @State private var model: MusicLanguageModel

    init(hub: MusicHub, language: MusicLanguage) {
        self.hub = hub; self.language = language
        _model = State(initialValue: MusicCountryLanguageStore.shared.model(for: language))
    }

    private var data: MusicLanguageHubData { model.data }
    private func openPage() { hub.open(.genre(MusicBrowseGenre(id: MusicLanguageLayout.routeID(language), name: language.displayName))) }

    var body: some View {
        VStack(alignment: .leading, spacing: MusicSpace.lg) {
            if !data.fresh.isEmpty {
                MusicNewReleasesSection(hub: hub, title: Localized.string("%@ new releases", language.displayName), pool: data.fresh, shelf: true)
            }
            if !data.songs.isEmpty {
                let songs = Array(data.songs.prefix(20))
                MusicShelf(title: Localized.string("%@ top songs", language.displayName)) { ForEach(songs, id: \.uid) { MusicCard(result: .track($0), queue: songs, hub: hub) } }.onSeeAll(openPage)
            }
            if !data.albums.isEmpty {
                MusicShelf(title: Localized.string("%@ albums", language.displayName)) { ForEach(data.albums.prefix(20), id: \.uid) { MusicCard(album: $0, hub: hub) } }.onSeeAll(openPage)
            }
            if !data.singers.isEmpty {
                MusicShelf(title: Localized.string("%@ singers", language.displayName)) { ForEach(data.singers.prefix(20), id: \.uid) { MusicCard(artist: $0, hub: hub) } }.onSeeAll(openPage)
            }
            if model.loading { MusicShelfSkeleton(count: 5).accessibilityHidden(true) }
        }
        .task { await model.load(hub: hub) }
    }
}
