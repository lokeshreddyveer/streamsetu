import SwiftUI

// The pickers behind the toolbar's pills. Each is a popover: a search field, the choice made now at the top, then the rest. Nothing here lists a country, language or genre: they come from the app's
// registries and from what the sources published.

/// Region: Worldwide, the pinned and recent places, the continents to browse, and every place A to Z. A place no source that is on has a chart for says so beside its name.
struct ExploreRegionPicker: View {
    @Bindable var model: ExploreModel
    let dismiss: () -> Void
    @State private var query = ""
    @State private var continent: String?
    @FocusState private var searching: Bool

    private var places: [(code: String, name: String)] { ExploreScope.places() }
    private var matches: [(code: String, name: String)] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return [] }
        return places.filter { $0.name.lowercased().contains(q) || $0.code == q }
    }
    private func name(_ c: String) -> String { MusicDiscoveryRegion.name(c) }

    var body: some View {
        VStack(alignment: .leading, spacing: MusicSpace.xs) {
            Text(Localized.string("Select region")).font(Typography.bodyMedium)
            TextField(Localized.string("Search country or region"), text: $query).textFieldStyle(.roundedBorder).focused($searching).atlas("control.music.exploreRegionSearch")
                .onSubmit { if let first = matches.first { pick(first.code) } }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if !query.isEmpty {
                        ForEach(matches, id: \.code) { row($0.code) }
                        if matches.isEmpty { Text(Localized.string("No country or region matches")).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary) }
                    } else if let continent {
                        Button { self.continent = nil } label: { Label(ExploreRegions.continentName(continent), systemImage: "chevron.backward") }.buttonStyle(.plain).foregroundStyle(ColorTokens.accentText)
                            .atlas("control.music.exploreRegionContinent").padding(.vertical, 4)
                        ForEach(places.filter { ExploreRegions.continent(of: $0.code) == continent }, id: \.code) { row($0.code) }
                    } else {
                        // the choice made now stays at the top, so it is always in view
                        let current = model.selection.region
                        header(Localized.string("Selected")); row(current)
                        if !current.isEmpty { row(MusicDiscoveryRegion.worldwide) }
                        let pinned = model.pins.regions.filter { $0 != current }
                        if !pinned.isEmpty { header(Localized.string("Pinned")); ForEach(pinned, id: \.self) { row($0) } }
                        let recents = model.recentRegions.filter { !model.pins.regions.contains($0) && $0 != current }
                        if !recents.isEmpty { header(Localized.string("Recent")); ForEach(recents, id: \.self) { row($0) } }
                        header(Localized.string("Browse by continent"))
                        ForEach(ExploreRegions.byContinent(places), id: \.continent) { group in
                            Button { continent = group.continent } label: { HStack { Text(verbatim: group.name); Spacer(); Image(systemName: "chevron.forward").font(.caption2).foregroundStyle(ColorTokens.textTertiary) }.contentShape(Rectangle()) }
                                .buttonStyle(.plain).padding(.vertical, 4).atlas("control.music.exploreRegionContinent")
                        }
                        header(Localized.string("All countries and territories"))
                        ForEach(places, id: \.code) { row($0.code) }
                    }
                }
            }.frame(height: 360)
        }.padding(MusicSpace.md).frame(width: 340).onAppear { searching = true }
    }

    private func header(_ text: String) -> some View { Text(verbatim: text).font(Typography.captionMedium).foregroundStyle(ColorTokens.textTertiary).padding(.top, 8) }

    private func pick(_ code: String) { model.choose(region: code); dismiss() }

    @ViewBuilder private func row(_ code: String) -> some View {
        let selected = model.selection.region == code
        HStack {
            Button { pick(code) } label: {
                HStack(spacing: 8) {
                    Image(systemName: selected ? "checkmark" : "").frame(width: 14)
                    Text(verbatim: code.isEmpty ? Localized.string("Worldwide") : name(code))
                    Spacer()
                    if !code.isEmpty && !model.hasChartSource(region: code) { Text(Localized.string("no chart")).font(Typography.caption).foregroundStyle(ColorTokens.textTertiary) }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : []).atlas("control.music.exploreRegionRow")
            if !code.isEmpty {
                Button { model.togglePin(region: code) } label: { Image(systemName: model.pins.regions.contains(code) ? "pin.fill" : "pin") }
                    .buttonStyle(.plain).foregroundStyle(ColorTokens.textSecondary).atlas("control.music.explorePinRegion").accessibilityLabel(model.pins.regions.contains(code) ? Localized.string("Unpin %@", name(code)) : Localized.string("Pin %@", name(code)))
            }
        }.padding(.vertical, 3)
    }
}

/// Languages: a draft the person edits and then applies (or cancels). The ones chosen stay at the top whatever is searched; a language without a list of its own is marked "checked": its songs are checked
/// one by one against MusicBrainz.
struct ExploreLanguagePicker: View {
    @Bindable var model: ExploreModel
    let dismiss: () -> Void
    @State private var draft: [String] = []
    @State private var query = ""

    private var all: [MusicLanguage] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let list = q.isEmpty ? ExploreScope.languages : ExploreScope.languages.filter { $0.displayName.lowercased().contains(q) || $0.englishName.lowercased().contains(q) || ($0.code ?? "") == q }
        let pinned = Set(model.pins.languages)
        func rank(_ l: MusicLanguage) -> Int { pinned.contains(l.rawValue) ? 0 : (model.languageSupport(l.rawValue) == .ownList ? 1 : 2) }
        return list.filter { !draft.contains($0.rawValue) }.sorted { (rank($0), $0.displayName) < (rank($1), $1.displayName) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MusicSpace.xs) {
            Text(Localized.string("Music languages")).font(Typography.bodyMedium)
            TextField(Localized.string("Search language, native name or alias"), text: $query).textFieldStyle(.roundedBorder).atlas("control.music.exploreLanguageSearch")
            Button { draft = [] } label: { HStack { Image(systemName: draft.isEmpty ? "largecircle.fill.circle" : "circle"); Text(Localized.string("All languages")); Spacer() }.contentShape(Rectangle()) }
                .buttonStyle(.plain).accessibilityAddTraits(draft.isEmpty ? .isSelected : []).atlas("control.music.exploreLanguageClear")
            if !draft.isEmpty {
                MusicChipFlow { ForEach(draft.compactMap { MusicLanguage(rawValue: $0) }, id: \.rawValue) { l in
                    Button { draft.removeAll { $0 == l.rawValue } } label: { HStack(spacing: 4) { Text(verbatim: l.displayName); Image(systemName: "xmark").font(.caption2) } }
                        .buttonStyle(.plain).padding(.horizontal, 8).padding(.vertical, 4).background(Capsule().fill(ColorTokens.accent.opacity(0.18))).atlas("control.music.exploreLanguageToggle")
                } }
            }
            Text(Localized.string("Up to %lld at a time", ExploreSelection.languageLimit)).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(all, id: \.rawValue) { l in
                        HStack {
                            Button { if draft.count < ExploreSelection.languageLimit { draft.append(l.rawValue) } } label: {
                                HStack { Image(systemName: "square"); VStack(alignment: .leading, spacing: 0) {
                                    Text(verbatim: l.displayName)
                                    if let sub = ExploreTabs.nativeAndEnglish(l) { Text(verbatim: sub).font(Typography.caption).foregroundStyle(ColorTokens.textTertiary) }
                                }; Spacer()
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain).atlas("control.music.exploreLanguageToggle")
                            Button { model.togglePin(language: l.rawValue) } label: { Image(systemName: model.pins.languages.contains(l.rawValue) ? "pin.fill" : "pin") }
                                .buttonStyle(.plain).foregroundStyle(ColorTokens.textSecondary).atlas("control.music.explorePinLanguage").accessibilityLabel(model.pins.languages.contains(l.rawValue) ? Localized.string("Unpin %@", l.displayName) : Localized.string("Pin %@", l.displayName))
                        }.padding(.vertical, 3)
                    }
                }
            }.frame(height: 260)
            Text(Localized.string("A language without its own list is found by checking each song of a chart; that takes a little while.")).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary)
            HStack {
                Button(Localized.string("Cancel")) { dismiss() }.musicButton(.tertiary, size: .compact).atlas("control.music.exploreLanguageCancel").keyboardShortcut(.cancelAction)
                Spacer()
                Button(Localized.string("Apply")) { model.choose(languages: draft); dismiss() }.musicButton(.secondary, size: .compact).atlas("control.music.exploreLanguageApply").keyboardShortcut(.defaultAction)
            }
        }.padding(MusicSpace.md).frame(width: 340).onAppear { draft = model.selection.languages }
    }
}

/// Genres, drilled into: the top level first, a genre with subgenres opens them under a breadcrumb, and choosing the parent is a different action from opening it.
struct ExploreGenrePicker: View {
    @Bindable var model: ExploreModel
    let dismiss: () -> Void
    @State private var query = ""
    @State private var parent: String?

    private var shown: [ExploreGenre] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        if !q.isEmpty { return model.genres.filter { $0.name.lowercased().contains(q) } }
        return parent.map { model.subgenres(of: $0) } ?? model.topGenres
    }
    private var parentGenre: ExploreGenre? { parent.flatMap { id in model.genres.first { $0.id == id } } }

    var body: some View {
        VStack(alignment: .leading, spacing: MusicSpace.xs) {
            Text(Localized.string("Genres")).font(Typography.bodyMedium)
            TextField(Localized.string("Search genres"), text: $query).textFieldStyle(.roundedBorder).atlas("control.music.exploreGenreSearch")
            if let p = parentGenre, query.isEmpty {
                HStack(spacing: 6) {
                    Button { parent = nil } label: { Label(Localized.string("All genres"), systemImage: "chevron.backward") }.buttonStyle(.plain).foregroundStyle(ColorTokens.accentText).atlas("control.music.exploreGenreBack")
                    Text(verbatim: "›").foregroundStyle(ColorTokens.textTertiary); Text(verbatim: p.name)
                }.font(Typography.caption)
                choose(p, title: Localized.string("All %@", p.name))
            } else {
                Button { model.choose(genre: nil); dismiss() } label: { HStack { Image(systemName: model.selection.genre == nil ? "checkmark" : "").frame(width: 14); Text(Localized.string("All genres")); Spacer() }.contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityAddTraits(model.selection.genre == nil ? .isSelected : []).atlas("control.music.exploreGenreClear")
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(shown) { g in
                        HStack {
                            choose(g, title: g.name)
                            if query.isEmpty, !model.subgenres(of: g.id).isEmpty {
                                Button { parent = g.id } label: { Image(systemName: "chevron.forward").font(.caption) }.buttonStyle(.plain).foregroundStyle(ColorTokens.textSecondary)
                                    .atlas("control.music.exploreGenreOpen").accessibilityLabel(Localized.string("Subgenres of %@", g.name))
                            }
                        }.padding(.vertical, 3)
                    }
                }
            }.frame(height: 300)
        }.padding(MusicSpace.md).frame(width: 300)
    }

    private func choose(_ g: ExploreGenre, title: String) -> some View {
        Button { model.choose(genre: g.id); dismiss() } label: { HStack { Image(systemName: model.selection.genre == g.id ? "checkmark" : "").frame(width: 14); Text(verbatim: title); Spacer() }.contentShape(Rectangle()) }
            .buttonStyle(.plain).accessibilityAddTraits(model.selection.genre == g.id ? .isSelected : []).atlas("control.music.exploreGenreToggle")
    }
}

/// The settings that are not a place, a language or a genre. Only the ones that apply to the tab and that a source supports are drawn; each applies at once.
struct ExploreFiltersPopover: View {
    @Bindable var model: ExploreModel
    var body: some View {
        VStack(alignment: .leading, spacing: MusicSpace.sm) {
            Text(Localized.string("Filters")).font(Typography.bodyMedium)
            if model.selection.tab == .charts {
                let sources = model.availableSources
                if sources.count > 1 {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Localized.string("Source")).font(Typography.captionMedium).foregroundStyle(ColorTokens.textSecondary)
                        Picker("", selection: Binding(get: { model.selection.provider ?? "" }, set: { model.choose(provider: $0.isEmpty ? nil : $0) })) {
                            Text(Localized.string("Automatic")).tag("")
                            ForEach(sources, id: \.providerID) { Text(verbatim: $0.name).tag($0.providerID) }
                        }.labelsHidden().atlas("control.music.exploreSourcePicker")
                    }
                }
            }
            Toggle(Localized.string("Hide explicit songs"), isOn: Binding(get: { model.preferences.hideExplicit }, set: { model.set(hideExplicit: $0) })).atlas("control.music.exploreHideExplicit")
            Toggle(Localized.string("Only songs that can play"), isOn: Binding(get: { model.preferences.playableOnly }, set: { model.set(playableOnly: $0) })).atlas("control.music.explorePlayableOnly")
            Text(Localized.string("Explicit songs are shown with an E unless you hide them.")).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary)
            if model.preferences.hideExplicit || model.preferences.playableOnly || model.selection.provider != nil {
                Button(Localized.string("Clear all")) { model.clearOptionalFilters(includingLanguages: false) }.musicButton(.tertiary, size: .compact).atlas("control.music.exploreFilterClearAll")
            }
        }.padding(MusicSpace.md).frame(width: 300)
    }
}
