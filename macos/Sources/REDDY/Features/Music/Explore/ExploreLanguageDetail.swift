import SwiftUI

/// One page for every language, built from what the app can find for it everywhere: the music source's own searches (songs, new songs, albums, singers, playlists), Last.fm's tags, the dated
/// release feeds, TMDB's films and people (all through `MusicLanguageModel`, the same engine the app's language page uses), plus the lists the chart sources publish for the language and the
/// songs of the chosen place's chart that are verified to be in it. Each part fills in as it answers; a part with nothing is not drawn; no part repeats another's items.
struct ExploreLanguageDetail: View {
    @Bindable var model: ExploreModel
    let hub: MusicHub
    let id: String
    enum Part: CaseIterable { case overview, songs, albums, artists, playlists, genres, eras, soundtracks, traditional, releases }
    @State private var part: Part = .overview
    @State private var languageModel: MusicLanguageModel?
    @State private var showAll: Set<String> = []
    @State private var facets = ExploreLanguageFacets()
    @Environment(\.exploreLayout) private var layout

    private var language: MusicLanguage? { MusicLanguage(rawValue: id) }

    private func name(_ p: Part) -> String {
        switch p {
        case .overview: Localized.string("Overview"); case .songs: Localized.string("Songs"); case .albums: Localized.string("Albums")
        case .artists: Localized.string("Artists"); case .playlists: Localized.string("Playlists"); case .genres: Localized.string("Genres"); case .eras: Localized.string("Eras"); case .soundtracks: Localized.string("Soundtracks"); case .traditional: Localized.string("Classical and traditional music"); case .releases: Localized.string("New releases")
        }
    }

    var body: some View {
        if let l = language {
            let lm = languageModel ?? MusicLanguageModel(language: l)
            VStack(alignment: .leading, spacing: layout.sectionSpacing) {
                header(l, lm.data)
                VStack(alignment: .leading, spacing: MusicSpace.sm) {
                    ExploreFilterToolbar(model: model)
                    ExploreSegmented(items: Part.allCases.filter { available($0) }, selection: part, title: { name($0) }, select: { part = $0 }, atlasID: "control.music.exploreLanguagePart")
                }
                if lm.loading { loadingRow(l) }
                Group {
                    switch part {
                    case .overview: overview(l, lm.data)
                    case .songs: songsTab(l, lm.data)
                    case .albums: albumsTab(lm.data)
                    case .artists: artistsTab(l, lm.data)
                    case .playlists: playlistsTab(l, lm.data)
                    case .genres: genresTab(l)
                    case .eras: erasTab(l)
                    case .soundtracks: ExploreSpecialtyPage(model: model, hub: hub, hubID: "soundtracks", languageRaw: l.rawValue)
                    case .traditional: ExploreSpecialtyPage(model: model, hub: hub, hubID: "classicalAndTraditional", languageRaw: l.rawValue, allowedSubs: ["classical", "traditional"].filter { facets.hubs.contains($0) })
                    case .releases: MusicNewReleasesSection(hub: hub, title: Localized.string("New releases"), pool: lm.data.fresh)
                    }
                }
                if !lm.loading, lm.data.isEmpty, verifiedSongs(lm.data).isEmpty, collections(l).isEmpty { empty(l, lm) }
                // the same collections Discover and the directories list for this language (a source's own list, its new albums and songs, playlists, releases tagged with the language): no country is involved
                let own = model.collections.filter { $0.languageRaw == l.rawValue }
                if !own.isEmpty {
                    ExploreShelf(title: Localized.string("Collections")) { ExploreCardRow { ForEach(own) { c in ExploreCollectionCard(collection: c) { model.navigate(.collection(c.id.raw)) } } } }
                }
                if part == .overview, ExploreScope.musicBrainzCode(for: l) != nil { ExploreCatalogueSection(model: model, hub: hub, language: l) }
                if part == .overview, !ExploreLanguageCharts.types(l.rawValue, registry: model.capabilities).isEmpty {
                    ExploreShelf(title: Localized.string("Charts"), state: .content) {
                        ExploreCardRow { ExploreCategoryCard(title: Localized.string("%@ charts", l.displayName), subtitle: nil, seed: l.rawValue + "|charts") { model.push(.languageCharts(l.rawValue)) } }
                    }
                }
                related(l)
            }
            .onAppear { model.loadCollections(); model.loadEraRange(); model.loadGenreRegistry(); facets.load(model: model, language: l) }
            .onDisappear { facets.cancel() }
            .onChange(of: model.eraStart) { _, _ in facets.load(model: model, language: l) }
            .task { if languageModel == nil { languageModel = lm }; await lm.load(hub: hub) }
        } else {
            Text(Localized.string("No language matches")).font(Typography.body).foregroundStyle(ColorTokens.textSecondary)
        }
    }

    /// A tab is offered when it has something: Genres and Eras only for the genres and decades the language's catalogue answered for.
    private func available(_ p: Part) -> Bool {
        switch p { case .genres: !facets.genres.isEmpty; case .eras: !facets.decades.isEmpty; case .soundtracks: facets.hubs.contains("soundtracks"); case .traditional: facets.hubs.contains("classical") || facets.hubs.contains("traditional"); default: true }
    }

    @ViewBuilder private func genresTab(_ l: MusicLanguage) -> some View {
        ExploreShelf(title: Localized.string("Genres")) {
            MusicChipFlow(spacing: MusicSpace.sm) {
                ForEach(facets.genres) { c in ExplorePill(title: c.name.capitalized, active: false, opensMenu: false, link: true) { model.push(.languageCategory(l.rawValue, ExploreCategoryKind.genre.rawValue, c.key)) } }
            }
        }
    }

    @ViewBuilder private func erasTab(_ l: MusicLanguage) -> some View {
        ExploreShelf(title: Localized.string("Decades")) {
            MusicChipFlow(spacing: MusicSpace.sm) {
                ForEach(facets.decades, id: \.self) { d in ExplorePill(title: String(d) + "s", active: false, opensMenu: false, link: true) { model.push(.languageCategory(l.rawValue, ExploreCategoryKind.decade.rawValue, String(d))) } }
            }
        }
    }

    // MARK: header

    private func header(_ l: MusicLanguage, _ d: MusicLanguageHubData) -> some View {
        let songs = d.playable
        return HStack(alignment: .center, spacing: MusicSpace.md) {
            VStack(alignment: .leading, spacing: 2) {
                if let names = ExploreTabs.nativeAndEnglish(l) { Text(verbatim: names).font(Typography.bodyMedium).foregroundStyle(ColorTokens.textPrimary) }
                Text(verbatim: summary(d)).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary)
            }
            Spacer(minLength: MusicSpace.sm)
            Button { hub.play(songs, at: 0, sourceName: l.displayName) } label: { Label(Localized.string("Play"), systemImage: "play.fill") }
                .musicButton(.hero, size: .compact).disabled(songs.isEmpty).atlas("control.music.exploreLanguagePlay")
            Button { hub.playShuffled(songs, sourceName: l.displayName) } label: { Label(Localized.string("Shuffle"), systemImage: "shuffle") }
                .musicButton(.secondary, size: .compact).disabled(songs.isEmpty).atlas("control.music.exploreLanguageShuffle")
        }
    }

    /// One quiet line of what was found, so the page says what it holds instead of explaining what it lacks.
    private func summary(_ d: MusicLanguageHubData) -> String {
        var bits: [String] = []
        if !d.songs.isEmpty { bits.append(Localized.plural(d.songs.count, one: "%@ song", other: "%@ songs")) }
        if !d.albums.isEmpty { bits.append(Localized.plural(d.albums.count, one: "%@ album", other: "%@ albums")) }
        if !d.singers.isEmpty { bits.append(Localized.plural(d.singers.count, one: "%@ artist", other: "%@ artists")) }
        if !d.playlists.isEmpty { bits.append(Localized.plural(d.playlists.count, one: "%@ playlist", other: "%@ playlists")) }
        return bits.joined(separator: " · ")
    }

    private func loadingRow(_ l: MusicLanguage) -> some View {
        HStack(spacing: MusicSpace.xs) { ProgressView().controlSize(.small); Text(Localized.string("Finding %@ music…", l.displayName)).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary) }
            .accessibilityElement(children: .combine)
    }

    private func empty(_ l: MusicLanguage, _ lm: MusicLanguageModel) -> some View {
        MusicEmptyState(glyph: .emptySearch, title: Localized.string("Nothing found for %@ yet", l.displayName),
                        message: Localized.string("The sources that are on had no music for this language. Try again, or switch another source on in Music settings."),
                        actionTitle: Localized.string("Try again")) { Task { await lm.reload(hub: hub) } }
    }

    // MARK: what the chart sources add

    /// The lists a source that is on publishes for this language (one card each), opening the app's own page for it.
    private func collections(_ l: MusicLanguage) -> [ExploreCapability] { model.capabilities.collections(for: l.rawValue) }

    /// Songs of the chosen place's chart that are verified to be in the language, without any the searches already found.
    private func verifiedSongs(_ d: MusicLanguageHubData) -> [MusicTrack] {
        guard let list = model.preview.result?.primary, case .verifiedLanguage = list.scope else { return [] }
        let known = Set(d.songs.map(\.uid) + d.newSongs.map(\.uid))
        return list.rows.compactMap { if case .track(let t) = $0.item, !known.contains(t.uid) { t } else { nil } }
    }

    // MARK: overview

    @ViewBuilder private func overview(_ l: MusicLanguage, _ d: MusicLanguageHubData) -> some View {
        VStack(alignment: .leading, spacing: layout.sectionSpacing) {
            if !d.playlists.isEmpty {
                ExploreShelf(title: Localized.string("Featured playlists"), onShowAll: d.playlists.count > 6 ? { part = .playlists } : nil) {
                    ExploreCardRow {
                        ForEach(d.playlists.prefix(8), id: \.uid) { MusicCard(playlist: $0, hub: hub) }
                    }
                }
            }
            if !d.songs.isEmpty { songsShelf(Localized.string("Popular songs"), d.songs, key: "pop", rows: 6, more: { part = .songs }) }
            if !d.newSongsNotInTop.isEmpty { songsShelf(Localized.string("New and trending songs"), d.newSongsNotInTop, key: "new", rows: 5, more: { part = .songs }) }
            let verified = verifiedSongs(d)
            if !verified.isEmpty { songsShelf(Localized.string("In the %@ chart", MusicDiscoveryRegion.name(model.selection.region)), verified, key: "ver", rows: 5, more: { model.choose(tab: .charts) }) }
            if !d.albums.isEmpty { ExploreShelf(title: Localized.string("Popular albums"), onShowAll: d.albums.count > 8 ? { part = .albums } : nil) { ExploreCardRow { ForEach(d.albums.prefix(14), id: \.uid) { MusicCard(album: $0, hub: hub) } } } }
            if !d.fresh.isEmpty { ExploreShelf(title: Localized.string("New releases"), onShowAll: { part = .releases }) { ExploreCardRow { ForEach(d.fresh.prefix(14), id: \.uid) { MusicCard(album: $0, hub: hub) } } } }
            if !d.singers.isEmpty { ExploreShelf(title: Localized.string("Popular artists"), onShowAll: d.singers.count > 8 ? { part = .artists } : nil) { ExploreCardRow { ForEach(d.singers.prefix(14), id: \.uid) { MusicCard(artist: $0, hub: hub) } } } }
            genreShelf(l)
            decadeShelf(l)
            if !d.films.isEmpty {
                ExploreShelf(title: Localized.string("Soundtracks")) { ExploreCardRow { ForEach(d.films.prefix(12), id: \.id) { f in filmCard(f) } } }
            }
            if !d.composers.isEmpty {
                ExploreShelf(title: Localized.string("Music directors")) { ExploreCardRow { ForEach(d.composers.prefix(12), id: \.id) { p in personCard(p, d, caption: Localized.string("Music director")) } } }
            }
        }
    }

    private func songsShelf(_ title: String, _ list: [MusicTrack], key: String, rows: Int, more: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: MusicSpace.xs) {
            HStack(alignment: .firstTextBaseline) {
                MusicSectionTitle(title: title)
                Spacer()
                if list.count > rows { Button(Localized.string("Show all %lld", list.count), action: more).buttonStyle(.plain).foregroundStyle(ColorTokens.accentText).font(Typography.bodyMedium).atlas("control.music.exploreShowAll") }
            }
            MusicChartSongs(hub: hub, tracks: Array(list.prefix(MusicAvailabilityPolicy.candidatePool(forVisible: rows))), chartID: "explore-language:" + id + ":" + key, numbered: false, showsAlbum: false, capacity: rows, continuousNumbers: true)
        }
    }

    /// The genres of the chart source, each as a search of that genre in this language. A genre says nothing about the language: the card opens a search, and its songs are those the search gives.
    @ViewBuilder private func genreShelf(_ l: MusicLanguage) -> some View {
        let genres = Array(model.topChartGenres.prefix(10))
        if !genres.isEmpty {
            ExploreShelf(title: Localized.string("Explore by genre")) {
                ExploreCardRow {
                    ForEach(genres) { g in
                        ExploreCategoryCard(title: g.name, subtitle: l.displayName, seed: g.id + l.rawValue) { hub.open(.genre(MusicBrowseGenre(id: "search:" + l.englishName + " " + g.name + " songs", name: l.displayName + " · " + g.name))) }
                    }
                }
            }
        }
    }

    /// Decades counted back from today, each as a search of that decade's songs in this language.
    @ViewBuilder private func decadeShelf(_ l: MusicLanguage) -> some View {
        let thisYear = Calendar.current.component(.year, from: Date())
        let decades = stride(from: thisYear / 10 * 10, through: thisYear / 10 * 10 - 50, by: -10).map { "\($0)s" }
        ExploreShelf(title: Localized.string("Music through the years")) {
            ExploreCardRow {
                ForEach(decades, id: \.self) { d in
                    ExploreCategoryCard(title: d, subtitle: l.displayName, seed: d + l.rawValue) { hub.open(.genre(MusicBrowseGenre(id: "search:" + l.englishName + " " + d + " songs", name: l.displayName + " · " + d))) }
                }
            }
        }
    }

    // MARK: songs

    @ViewBuilder private func songsTab(_ l: MusicLanguage, _ d: MusicLanguageHubData) -> some View {
        VStack(alignment: .leading, spacing: layout.sectionSpacing) {
            if !d.songs.isEmpty { fullSongs(Localized.string("Popular songs"), d.songs, key: "pop") }
            if !d.newSongsNotInTop.isEmpty { fullSongs(Localized.string("New and trending songs"), d.newSongsNotInTop, key: "new") }
            let verified = verifiedSongs(d)
            if !verified.isEmpty { fullSongs(Localized.string("Verified in the %@ chart", MusicDiscoveryRegion.name(model.selection.region)), verified, key: "ver") }
            let cols = collections(l)
            if !cols.isEmpty {
                ExploreShelf(title: Localized.string("Lists by source")) {
                    ExploreCardRow { ForEach(cols, id: \.providerID) { c in ExploreCategoryCard(title: c.name, subtitle: l.displayName, seed: c.providerID + l.rawValue) { ExploreTabs.open(ExploreTabs.languageTile(l), hub: hub) } } }
                }
            }
            Button(Localized.string("Open the %@ chart with its own ranks", MusicDiscoveryRegion.name(model.selection.region))) { model.choose(tab: .charts) }.buttonStyle(.plain).foregroundStyle(ColorTokens.accentText).font(Typography.bodyMedium).atlas("control.music.exploreShowAll")
        }
    }

    @ViewBuilder private func fullSongs(_ title: String, _ list: [MusicTrack], key: String) -> some View {
        let open = showAll.contains(key)
        VStack(alignment: .leading, spacing: MusicSpace.xs) {
            MusicSectionTitle(title: title)
            MusicChartSongs(hub: hub, tracks: open ? list : Array(list.prefix(MusicAvailabilityPolicy.candidatePool(forVisible: 10))), chartID: "explore-language:" + id + ":tab:" + key, numbered: false, capacity: open ? nil : 10, continuousNumbers: true)
            if !open, list.count > 10 { Button(Localized.string("Show all %lld", list.count)) { showAll.insert(key) }.buttonStyle(.plain).foregroundStyle(ColorTokens.accentText).font(Typography.bodyMedium).atlas("control.music.exploreShowAll") }
        }
    }

    // MARK: albums, artists, playlists

    @ViewBuilder private func albumsTab(_ d: MusicLanguageHubData) -> some View {
        let singles = d.fresh.filter { ($0.albumType ?? "").lowercased().contains("single") || ($0.albumType ?? "").lowercased().contains("ep") }
        let singleIDs = Set(singles.map(\.uid))
        let newAlbums = d.fresh.filter { !singleIDs.contains($0.uid) }
        let seen = Set(newAlbums.map(\.uid))
        VStack(alignment: .leading, spacing: layout.sectionSpacing) {
            grid(Localized.string("Popular albums"), d.albums.filter { !seen.contains($0.uid) }) { MusicCard(album: $0, hub: hub) }
            grid(Localized.string("New albums"), Array(newAlbums.prefix(24))) { MusicCard(album: $0, hub: hub) }
            grid(Localized.string("New singles and EPs"), Array(singles.prefix(24))) { MusicCard(album: $0, hub: hub) }
        }
    }

    @ViewBuilder private func artistsTab(_ l: MusicLanguage, _ d: MusicLanguageHubData) -> some View {
        VStack(alignment: .leading, spacing: layout.sectionSpacing) {
            grid(Localized.string("Popular artists"), d.singers) { MusicCard(artist: $0, hub: hub) }
            grid(Localized.string("Music directors"), d.composers) { personCard($0, d, caption: Localized.string("Music director")) }
            grid(Localized.string("Actors"), d.actors) { personCard($0, d, caption: Localized.string("Actor")) }
            grid(Localized.string("Directors"), d.directors) { personCard($0, d, caption: Localized.string("Director")) }
        }
    }

    @ViewBuilder private func playlistsTab(_ l: MusicLanguage, _ d: MusicLanguageHubData) -> some View {
        VStack(alignment: .leading, spacing: layout.sectionSpacing) {
            grid(Localized.string("Editorial playlists"), d.playlists) { MusicCard(playlist: $0, hub: hub) }
            moodShelf(l)
            genreShelf(l)
            decadeShelf(l)
        }
    }

    /// The moods of the browsing source, each as a search of that mood in this language.
    @ViewBuilder private func moodShelf(_ l: MusicLanguage) -> some View {
        let moods = Array((model.categories ?? []).filter { $0.kind == .mood }.prefix(10))
        if !moods.isEmpty {
            ExploreShelf(title: Localized.string("By mood")) {
                ExploreCardRow { ForEach(moods) { m in ExploreCategoryCard(title: m.name, subtitle: l.displayName, seed: m.name + l.rawValue) { hub.open(.genre(MusicBrowseGenre(id: "search:" + l.englishName + " " + m.name + " songs", name: l.displayName + " · " + m.name))) } } }
            }
        }
    }

    @ViewBuilder private func grid<T, V: View>(_ title: String, _ items: [T], @ViewBuilder card: @escaping (T) -> V) -> some View where T: Identifiable {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: MusicSpace.sm) {
                MusicSectionTitle(title: title)
                LazyVGrid(columns: MusicLayout.gridColumns, alignment: .leading, spacing: MusicSpace.md) { ForEach(items) { card($0) } }
            }
        }
    }

    // MARK: films, people, related languages

    private func filmCard(_ f: MusicFilmCredit) -> some View {
        MusicGraphFilmCard(title: f.title, year: f.year, subtitle: Localized.string("Songs from the film"), imageRef: f.posterPath.map { MusicLanguageFilms.imageAddress($0, size: "w342") }) {
            hub.open(.genre(MusicBrowseGenre(id: "search:" + f.title + " songs", name: f.title)))
        }
    }

    private func personCard(_ p: MusicLangPerson, _ d: MusicLanguageHubData, caption: String) -> some View {
        MusicGraphCastCard(name: p.person.name, roleCaption: caption, imageRef: p.person.photoURL, detail: Localized.plural(p.films, one: "%@ film", other: "%@ films")) {
            Task {
                if p.role == .actor { hub.open(.actor(MusicActorRoute(person: p.person, language: language?.code, providerID: hub.registry.activeMetadata?.id ?? "", filmTitle: d.films.first?.title ?? ""))); return }
                if let provider = hub.registry.activeMetadata, let hit = (try? await provider.searchArtists(p.person.name, page: nil).items)?.first(where: { MusicLanguageHub.same($0.name, p.person.name) }) { hub.open(artist: hit) }
                else { hub.open(.genre(MusicBrowseGenre(id: "search:" + p.person.name, name: p.person.name))) }
            }
        }
    }

    @ViewBuilder private func related(_ l: MusicLanguage) -> some View {
        let others = MusicLanguageLayout.related(to: l, own: MusicTastePreferences.shared.prefs.languageSet.sorted { $0.rawValue < $1.rawValue })
        if !others.isEmpty {
            ExploreShelf(title: Localized.string("Related languages")) {
                ExploreCardRow { ForEach(others, id: \.self) { o in ExploreCategoryCard(title: o.displayName, subtitle: ExploreTabs.nativeAndEnglish(o), seed: o.rawValue) { model.push(.language(o.rawValue)) } } }
            }
        }
    }
}

/// One page for every genre and every subgenre: its subgenres (when it has any), then its songs, from the sources that give a chart for it. The place and the language chosen before are kept, and Back gives them back.
/// A genre says nothing about the language of its songs, and the page says so.
