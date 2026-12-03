import SwiftUI

// The four tabs. Charts: the choice's chart. Discover: a short page of previews. Browse: ways in by language, genre, mood, decade and independent music. Worldwide: places and their languages.

struct ExploreChartsTab: View {
    @Bindable var model: ExploreModel
    let hub: MusicHub
    @Binding var showAll: Set<String>
    var body: some View {
        if model.chartMode == .global {
            // Global charts (2.2): Overview, Songs, Albums, Artists and Playlists; every shelf opens the shared Chart Detail
            ExploreGlobalHub(model: model, hub: hub)
        } else if model.chartMode == .language {
            ExploreLanguagesHub(model: model)
        } else if model.chartMode == .genre {
            ExploreGenresHub(model: model)
        } else if model.chartMode == .country {
            // Countries (2.3): the overview, the directory, continents, regions and cities; a country opens its own chart pages
            ExploreCountriesHub(model: model, hub: hub)
        } else {
            VStack(alignment: .leading, spacing: MusicSpace.md) {
                ExploreChartChoices(model: model)
                ExploreResultView(state: model.chart, model: model, hub: hub, showAll: $showAll, previewCount: 10, idPrefix: "chart", verification: model.verification, fullChart: true)
            }
        }
    }
}

@MainActor enum ExploreTabs {
    /// Every language's name written in itself, worked out once (a lookup per language is not repeated for each card).
    private static let nativeNames: [String: String] = {
        var out: [String: String] = [:]
        for l in MusicLanguage.pickable {
            guard let code = l.code, !code.isEmpty, let n = Locale(identifier: code).localizedString(forLanguageCode: code), !n.isEmpty else { continue }
            out[l.rawValue] = n.prefix(1).uppercased() + n.dropFirst()
        }
        return out
    }()

    /// The language written in itself (its native name), when the system knows one that differs from the name shown.
    static func nativeName(_ l: MusicLanguage) -> String? { nativeNames[l.rawValue] }

    /// The other names a language goes by, native first, never repeating the one shown.
    static func nativeAndEnglish(_ l: MusicLanguage) -> String? {
        var names: [String] = []
        for n in [nativeName(l), l.englishName] { if let n, n != l.displayName, !names.contains(n) { names.append(n) } }
        return names.isEmpty ? nil : names.joined(separator: " · ")
    }

    /// What goes under a language's own name on a card: its name in the app's language, when that is a different word.
    static func nativeAndEnglishBelow(_ l: MusicLanguage) -> String? {
        let own = nativeName(l)
        return (own == nil || own == l.displayName) ? (l.displayName == l.englishName ? nil : l.englishName) : l.displayName
    }


    static func languageTile(_ l: MusicLanguage) -> MusicCategory {
        MusicCategory(name: l.displayName, kind: .language, target: .search(l.englishName), language: l, stableName: l.englishName)
    }

    /// A mood or a genre of the browsing source: its own page.
    static func openCategory(_ c: MusicCategory, hub: MusicHub) {
        if case .genre(var g) = c.target { if g.thumbnails.isEmpty { g.thumbnails = c.thumbnails }; hub.open(.genre(g)) }
        else if case .search(let q) = c.target { hub.open(.genre(MusicBrowseGenre(id: "search:" + q, name: c.name, thumbnails: c.thumbnails, stableName: c.stableName))) }
    }

    static func open(_ c: MusicCategory, hub: MusicHub) {
        if let l = c.language { hub.open(.genre(MusicBrowseGenre(id: MusicLanguageLayout.routeID(l), name: c.name, thumbnails: c.thumbnails, stableName: c.stableName))) }
    }
}

/// New releases for the choice. What the list is, said in its title: worldwide from ListenBrainz, or released in the country, or tagged with the RELEASE language (which says nothing about what is sung).
struct ExploreReleasesShelf: View {
    @Bindable var model: ExploreModel
    let hub: MusicHub
    @Binding var showAll: Set<String>

    private func title(_ l: ExploreReleaseList) -> String {
        switch l.scope {
        case .worldwide: return Localized.string("New releases this week")
        case .search(let region, let languages):
            let place = region.isEmpty ? nil : MusicDiscoveryRegion.name(region)
            let names = languages.compactMap { MusicLanguage(rawValue: $0)?.displayName }
            let name = names.isEmpty ? nil : names.joined(separator: ", ")
            switch (place, name) {
            case (let p?, let n?): return Localized.string("New releases in %1$@ tagged %2$@", p, n)
            case (let p?, nil): return Localized.string("New releases in %@", p)
            case (nil, let n?): return Localized.string("New releases tagged %@", n)
            default: return Localized.string("New releases")
            }
        }
    }

    var body: some View {
        if let list = model.releases.list {
            ExploreShelf(title: title(list), subtitle: languageNote(list), onShowAll: { model.selection.region.isEmpty && model.selection.languages.isEmpty ? model.navigate(.collectionDirectory(.newReleases, ExploreCollectionFacet.overview.key)) : model.navigate(.route(.newReleases)) }, state: model.sectionState("newReleases").shelfBody, onRefresh: { model.refresh(section: "newReleases") }) {
                ExploreCardRow { ForEach(list.albums.prefix(12), id: \.uid) { MusicCard(album: $0, hub: hub, subtitle: caption($0)) } }
                    .opacity(model.releases.isLoading ? 0.45 : 1)
            }
        } else if case .failed = model.releases {
            ExploreShelf(title: DiscoverRegistry.descriptor("newReleases")?.title ?? "", state: .failed, onRefresh: { model.refresh(section: "newReleases") }) { EmptyView() }
        } else if model.releases.isLoading {
            ExploreShelf(title: DiscoverRegistry.descriptor("newReleases")?.title ?? "", state: .loading) { EmptyView() }
        }
    }

    private func languageNote(_ l: ExploreReleaseList) -> String? {
        if case .search(_, let languages) = l.scope, !languages.isEmpty { return Localized.string("Tagged with this language as the release's language; it does not say what is sung.") }
        return nil
    }

    private func caption(_ a: MusicAlbum) -> String {
        let credit = MusicHeroText.cardCredit(a.artists) ?? ""
        guard let type = a.albumType, !type.isEmpty else { return credit }
        return credit.isEmpty ? type.capitalized : credit + " · " + type.capitalized
    }
}

/// What kind of chart and which period, above the chart: only the kinds and periods a source that is on can give for the place chosen.
struct ExploreChartChoices: View {
    @Bindable var model: ExploreModel
    var body: some View {
        let types = model.availableTypes, windows = model.availableWindows
        if types.count > 1 || windows.count > 1 {
            MusicChipFlow(spacing: MusicSpace.lg) {
                if types.count > 1 { ExploreSegmented(items: types, selection: model.selection.type, title: { ExploreTitles.typeName($0) }) { model.choose(type: $0) } }
                if windows.count > 1 {
                    Menu {
                        ForEach(windows, id: \.self) { w in Button(ExploreTitles.windowName(w)) { model.choose(window: w) }.atlas("control.music.exploreWindow") }
                    } label: { ExploreDropdownLabel(title: ExploreTitles.windowName(model.selection.window)) }.exploreDropdown().atlas("control.music.exploreWindow")
                }
            }
        }
    }
}
