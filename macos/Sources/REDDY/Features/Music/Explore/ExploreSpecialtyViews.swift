import SwiftUI

// Specialty hubs and their detail pages (Section 1.6): one reusable hub page for soundtracks, film, television, games, scores, classical, traditional, instrumental, instruments and cultures; a composer page (musical works),
// a work page (movements and recordings) and an instrument page. A work, a movement and a recording are separate things: the work page lists the work's movements (works of their own) and its recordings (songs).
// Nothing is drawn that has no data: each shelf appears when its source answered, each pill when it has releases.

/// Which languages have releases for a hub, found by asking the catalogue (each answer is cached and is the first page of that language's hub page).
@MainActor @Observable final class ExploreSpecialtyFacets {
    private(set) var languages: [MusicLanguage] = []
    private var started = ""
    private var task: Task<Void, Never>?

    /// Stops the probing when the page is left; a later visit starts again.
    func cancel() { task?.cancel(); task = nil; started = "" }

    func load(model: ExploreModel, hub: ExploreSpecialtyHub) {
        guard hub.offersLanguages, started != hub.id else { return }
        started = hub.id
        let loader = model.catalogueLoader
        let tags = hub.tags, type = hub.type
        languages = []
        task = Task {
            for l in ExploreScope.languages {
                if Task.isCancelled { return }
                guard let code = ExploreScope.musicBrainzCode(for: l) else { continue }
                var q = ExploreCatalogueQuery(language: code); q.tags = tags; q.type = type
                if let p = try? await loader(q, .albums), !p.albums.isEmpty { languages.append(l) }
            }
        }
    }
}

struct ExploreSpecialtyPage: View {
    @Bindable var model: ExploreModel
    let hub: MusicHub
    let hubID: String
    var languageRaw: String? = nil
    /// Inside a language page: the sub-hubs that language has releases for.
    var allowedSubs: [String]? = nil
    @State private var facets = ExploreSpecialtyFacets()
    @State private var role: Int?
    @State private var artists: [MusicArtist] = []
    @State private var roleLoading = false
    @State private var roleFailed = false
    @State private var roleFinished = false
    @State private var instruments: [ExploreEntity] = []
    @State private var family: String?
    @State private var instrumentQuery = ""
    @State private var instrumentsGen = 0
    @State private var instrumentsLoading = false
    @State private var instrumentsFailed = false
    @State private var instrumentsFinished = false
    @State private var cultureQuery = ""

    private var spec: ExploreSpecialtyHub? { ExploreSpecialty.hub(hubID) }
    private var language: MusicLanguage? { languageRaw.flatMap { MusicLanguage(rawValue: $0) } }

    var body: some View {
        if let s = spec {
            VStack(alignment: .leading, spacing: MusicSpace.lg) {
                switch s.kind {
                case .directory: directory(s)
                case .instruments: instrumentsView
                case .catalogue: catalogueHub(s)
                }
            }
            .onAppear { model.loadCollections(); model.loadEraRange(); model.loadGenreRegistry(); if language == nil { facets.load(model: model, hub: s) } }
            .onDisappear { facets.cancel() }
        } else {
            Text(Localized.string("This category is not available any more.")).font(Typography.body).foregroundStyle(ColorTokens.textSecondary)
        }
    }

    // MARK: directories (classical and traditional; cultures)

    @ViewBuilder private func directory(_ s: ExploreSpecialtyHub) -> some View {
        if !s.subs.isEmpty {
            let subs = s.subs.filter { allowedSubs?.contains($0) ?? true }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190, maximum: 300), spacing: MusicSpace.md, alignment: .top)], alignment: .leading, spacing: MusicSpace.md) {
                ForEach(subs.compactMap { ExploreSpecialty.hub($0) }) { h in ExploreCategoryCard(title: h.title, subtitle: nil, seed: h.id, action: { model.push(.specialty(h.id, languageRaw ?? "")) }, width: nil) }
            }
        } else {
            // cultures: every tradition the registry verified below the anchors, searchable, no limit
            let all = ExploreSpecialty.descendants(of: s.anchors, in: model.genreRegistry)
            let q = cultureQuery.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).trimmingCharacters(in: .whitespaces)
            let list = all.filter { q.isEmpty || $0.name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).contains(q) }
            if all.isEmpty { ExploreShelfSkeleton() }
            else {
                if all.count > 12 { ExploreSearchField(prompt: Localized.string("Search"), text: $cultureQuery) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170, maximum: 260), spacing: MusicSpace.md, alignment: .top)], alignment: .leading, spacing: MusicSpace.md) {
                    ForEach(list, id: \.id) { g in ExploreCategoryCard(title: g.name.capitalized, subtitle: nil, seed: g.id, action: { model.push(.category(ExploreCategoryKind.genre.rawValue, ExploreCategoryCatalog.key(g.name))) }, width: nil) }
                }
                if list.isEmpty { Text(Localized.string("Nothing matches")).font(Typography.body).foregroundStyle(ColorTokens.textSecondary) }
            }
        }
    }

    // MARK: catalogue hubs

    @ViewBuilder private func catalogueHub(_ s: ExploreSpecialtyHub) -> some View {
        let subs = s.subs.filter { allowedSubs?.contains($0) ?? true }.compactMap { ExploreSpecialty.hub($0) }
        if !subs.isEmpty {
            MusicChipFlow(spacing: MusicSpace.sm) { ForEach(subs) { h in ExplorePill(title: h.title, active: false, opensMenu: false, link: true) { model.push(.specialty(h.id, languageRaw ?? "")) } } }
        }
        if language == nil, !facets.languages.isEmpty {
            ExploreShelf(title: Localized.string("Languages")) {
                MusicChipFlow(spacing: MusicSpace.sm) { ForEach(facets.languages, id: \.rawValue) { l in ExplorePill(title: l.displayName, active: false, opensMenu: false, link: true) { model.push(.specialty(s.id, l.rawValue)) } } }
            }
        }
        if language == nil { collectionsShelf(s) }
        let traditions = ExploreSpecialty.descendants(of: s.anchors, in: model.genreRegistry)
        if language == nil, !traditions.isEmpty {
            ExploreShelf(title: s.anchorsTitle ?? Localized.string("Traditions")) {
                MusicChipFlow(spacing: MusicSpace.sm) { ForEach(traditions, id: \.id) { g in ExplorePill(title: g.name.capitalized, active: false, opensMenu: false, link: true) { model.push(.category(ExploreCategoryKind.genre.rawValue, ExploreCategoryCatalog.key(g.name))) } } }
            }
        }
        if language == nil, !s.roles.isEmpty { rolesShelf(s) }
        ExploreCatalogueSection(model: model, hub: hub, language: language, scopeTags: s.tags, baseType: s.type, heading: Localized.string("Catalogue"))
    }

    /// The curated collections the sources already publish for this hub's tags and traditions (a collection appears once).
    @ViewBuilder private func collectionsShelf(_ s: ExploreSpecialtyHub) -> some View {
        let keys = Set((s.tags + s.anchors).map { ExploreCategoryCatalog.key($0) })
        let found = keys.flatMap { ExploreCategoryCatalog.collections(of: .genre, key: $0, in: model.collections) }
        var seen = Set<String>()
        let unique = found.filter { seen.insert($0.id.raw).inserted }
        if !unique.isEmpty {
            ExploreShelf(title: Localized.string("Collections")) { ExploreCardRow { ForEach(unique) { c in ExploreCollectionCard(collection: c) { model.navigate(.collection(c.id.raw)) } } } }
        }
    }

    @ViewBuilder private func rolesShelf(_ s: ExploreSpecialtyHub) -> some View {
        ExploreShelf(title: Localized.string("Artists")) {
            VStack(alignment: .leading, spacing: MusicSpace.md) {
                MusicChipFlow(spacing: MusicSpace.sm) {
                    ForEach(Array(s.roles.enumerated()), id: \.offset) { i, r in ExplorePill(title: r.title, active: role == i, opensMenu: false) { role = i; artists = []; roleFinished = false; loadRole(more: false) } }
                }
                if let i = role, i < s.roles.count {
                    if roleLoading && artists.isEmpty { ExploreShelfSkeleton() }
                    else if roleFailed { Text(Localized.string("Nothing found for this yet.")).font(Typography.body).foregroundStyle(ColorTokens.textSecondary) }
                    else if s.roles[i].tag == "composer" {
                        // a composer opens a page of musical works; that page carries the artist's own page
                        MusicChipFlow(spacing: MusicSpace.sm) { ForEach(artists, id: \.id) { a in ExplorePill(title: a.name, active: false, opensMenu: false, link: true) { model.push(.composer(a.id, a.name)) } } }
                        moreButton
                    } else {
                        LazyVGrid(columns: MusicLayout.gridColumns, alignment: .leading, spacing: MusicSpace.md) { ForEach(artists, id: \.id) { MusicCard(result: .artist($0), hub: hub) } }
                        moreButton
                    }
                }
            }
        }
    }

    @ViewBuilder private var moreButton: some View {
        if !roleFinished && !artists.isEmpty { Button(Localized.string("Show more")) { loadRole(more: true) }.musicButton(.secondary, size: .compact).disabled(roleLoading).atlas("control.music.exploreCatalogueFilter") }
    }

    private func loadRole(more: Bool) {
        guard let s = spec, let i = role, i < s.roles.count, !roleLoading else { return }
        roleLoading = true; roleFailed = false
        var q = ExploreCatalogueQuery(offset: more ? artists.count : 0)
        q.tags = s.tags; q.role = s.roles[i].tag; q.groupsOnly = s.roles[i].groups
        let chosen = i
        Task {
            do {
                let p = try await model.catalogueLoader(q, .artists)
                guard role == chosen else { roleLoading = false; return }
                artists = more ? artists + p.artists.filter { a in !artists.contains { $0.id == a.id } } : p.artists
                roleFinished = p.artists.count < ExploreCatalogue.pageSize
            } catch { if role == chosen { roleFailed = !more; roleFinished = true } }
            roleLoading = false
        }
    }

    // MARK: instruments

    @ViewBuilder private var instrumentsView: some View {
        let families = Array(Set(instruments.compactMap(\.detail))).sorted()
        VStack(alignment: .leading, spacing: MusicSpace.md) {
            ExploreSearchField(prompt: Localized.string("Search"), text: $instrumentQuery)
            if !families.isEmpty || family != nil {
                ExploreShelf(title: Localized.string("Instrument families")) {
                    MusicChipFlow(spacing: MusicSpace.sm) {
                        ExplorePill(title: Localized.string("All"), active: family == nil, opensMenu: false) { family = nil }
                        ForEach(families, id: \.self) { f in ExplorePill(title: f.capitalized, active: family == f, opensMenu: false) { family = f } }
                    }
                }
            }
            if instrumentsLoading && instruments.isEmpty { ExploreShelfSkeleton() }
            else if instrumentsFailed { ExploreCollectionsMessage(text: Localized.string("Nothing found for this yet."), retry: { loadInstruments(more: false) }) }
            else {
                MusicChipFlow(spacing: MusicSpace.sm) { ForEach(instruments) { i in ExplorePill(title: i.name.capitalized, active: false, opensMenu: false, link: true) { model.push(.instrument(i.id, i.name)) } } }
                if !instrumentsFinished { Button(Localized.string("Show more")) { loadInstruments(more: true) }.musicButton(.secondary, size: .compact).disabled(instrumentsLoading).atlas("control.music.exploreCatalogueFilter") }
            }
        }
        .onAppear { if instruments.isEmpty { loadInstruments(more: false) } }
        .onChange(of: family) { _, _ in instruments = []; instrumentsFinished = false; loadInstruments(more: false) }
        .onChange(of: instrumentQuery) { _, _ in instruments = []; instrumentsFinished = false; loadInstruments(more: false) }
    }

    private func loadInstruments(more: Bool) {
        // "Show more" waits for the load in flight; a new family or search text starts afresh and the load it replaces is ignored when it ends.
        guard !instrumentsLoading || !more else { return }
        instrumentsGen += 1
        let gen = instrumentsGen
        instrumentsLoading = true; instrumentsFailed = false
        var q = ExploreCatalogueQuery(offset: more ? instruments.count : 0)
        q.role = family; q.text = instrumentQuery.isEmpty ? nil : instrumentQuery
        let token = (family ?? "") + "|" + instrumentQuery
        Task {
            do {
                let p = try await model.catalogueLoader(q, .instruments)
                guard token == (family ?? "") + "|" + instrumentQuery, gen == instrumentsGen else { return }
                instruments = more ? instruments + p.entities.filter { e in !instruments.contains { $0.id == e.id } } : p.entities
                instrumentsFinished = p.entities.count < 100
            } catch {
                guard token == (family ?? "") + "|" + instrumentQuery, gen == instrumentsGen else { return }
                instrumentsFailed = !more; instrumentsFinished = true
            }
            instrumentsLoading = false
        }
    }
}

/// A composer: the artist's own page (the one the app already has) and the musical works MusicBrainz lists for them, searchable, each its own entity.
struct ExploreComposerPage: View {
    @Bindable var model: ExploreModel
    let hub: MusicHub
    let id: String
    let name: String
    @State private var works: [ExploreEntity] = []
    @State private var query = ""
    @State private var loading = false
    @State private var failed = false
    @State private var finished = false

    var body: some View {
        VStack(alignment: .leading, spacing: MusicSpace.lg) {
            LazyVGrid(columns: MusicLayout.gridColumns, alignment: .leading, spacing: MusicSpace.md) { MusicCard(result: .artist(MusicArtist(id: id, providerID: ListenBrainzDiscoveryProvider.id, name: name)), hub: hub) }
            ExploreShelf(title: Localized.string("Musical works")) {
                VStack(alignment: .leading, spacing: MusicSpace.md) {
                    if works.count > 12 { ExploreSearchField(prompt: Localized.string("Search in this category"), text: $query).frame(maxWidth: 260) }
                    if loading && works.isEmpty { ExploreShelfSkeleton() }
                    else if failed { Text(Localized.string("Nothing found for this yet.")).font(Typography.body).foregroundStyle(ColorTokens.textSecondary) }
                    else {
                        let q = query.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).trimmingCharacters(in: .whitespaces)
                        let shown = works.filter { q.isEmpty || $0.name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).contains(q) }
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(shown) { w in
                                Button { model.push(.work(w.id, w.name)) } label: {
                                    HStack { Text(verbatim: w.name).font(Typography.body).foregroundStyle(ColorTokens.textPrimary); Spacer(); if let d = w.detail { Text(verbatim: d).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary) } }
                                        .padding(.vertical, MusicSpace.xs).contentShape(Rectangle())
                                }.buttonStyle(.plain).atlas("control.music.exploreCatalogueFilter")
                            }
                        }
                        if !finished { Button(Localized.string("Show more")) { load(more: true) }.musicButton(.secondary, size: .compact).disabled(loading).atlas("control.music.exploreCatalogueFilter") }
                    }
                }
            }
        }
        .onAppear { if works.isEmpty { load(more: false) } }
    }

    private func load(more: Bool) {
        guard !loading else { return }
        loading = true; failed = false
        var q = ExploreCatalogueQuery(offset: more ? works.count : 0); q.mbid = id
        Task {
            do {
                let p = try await model.catalogueLoader(q, .works)
                works = more ? works + p.entities.filter { e in !works.contains { $0.id == e.id } } : p.entities
                finished = p.entities.count < 100 || works.count >= p.total
            } catch { failed = !more; finished = true }
            loading = false
        }
    }
}

/// A musical work or one movement of it. Its movements are works of their own; its recordings are songs, each a separate recording of the work.
struct ExploreWorkPage: View {
    @Bindable var model: ExploreModel
    let hub: MusicHub
    let id: String
    let name: String
    @State private var movements: [ExploreEntity] = []
    @State private var recordings: [MusicTrack] = []
    @State private var loading = false
    @State private var failed = false
    @State private var finished = false

    var body: some View {
        VStack(alignment: .leading, spacing: MusicSpace.lg) {
            if !movements.isEmpty {
                ExploreShelf(title: Localized.string("Movements and sections")) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(movements.enumerated()), id: \.element.id) { i, m in
                            Button { model.push(.work(m.id, m.name)) } label: {
                                HStack(spacing: MusicSpace.sm) { Text(verbatim: String(i + 1)).font(Typography.caption).foregroundStyle(ColorTokens.textTertiary).frame(width: 24, alignment: .trailing); Text(verbatim: m.name).font(Typography.body).foregroundStyle(ColorTokens.textPrimary); Spacer() }
                                    .padding(.vertical, MusicSpace.xs).contentShape(Rectangle())
                            }.buttonStyle(.plain).atlas("control.music.exploreCatalogueFilter")
                        }
                    }
                }
            }
            ExploreShelf(title: Localized.string("Recordings")) {
                VStack(alignment: .leading, spacing: MusicSpace.md) {
                    if loading && recordings.isEmpty { ExploreShelfSkeleton() }
                    else if failed { Text(Localized.string("Nothing found for this yet.")).font(Typography.body).foregroundStyle(ColorTokens.textSecondary) }
                    else {
                        LazyVStack(spacing: 0) { ForEach(Array(recordings.enumerated()), id: \.element.uid) { i, t in MusicTrackRow(track: t, index: i, queue: recordings, hub: hub) } }
                        if !finished { Button(Localized.string("Show more")) { load(more: true) }.musicButton(.secondary, size: .compact).disabled(loading).atlas("control.music.exploreCatalogueFilter") }
                    }
                }
            }
        }
        .onAppear {
            if recordings.isEmpty { load(more: false) }
            if movements.isEmpty { var q = ExploreCatalogueQuery(); q.mbid = id; Task { if let p = try? await model.catalogueLoader(q, .movements) { movements = p.entities } } }
        }
    }

    private func load(more: Bool) {
        guard !loading else { return }
        loading = true; failed = false
        var q = ExploreCatalogueQuery(offset: more ? recordings.count : 0); q.mbid = id
        Task {
            do {
                let p = try await model.catalogueLoader(q, .workRecordings)
                recordings = more ? recordings + p.songs.filter { s in !recordings.contains { $0.id == s.id } } : p.songs
                finished = p.songs.count < ExploreCatalogue.pageSize
            } catch { failed = !more; finished = true }
            loading = false
        }
    }
}

/// An instrument from MusicBrainz's instrument list: its family and the releases people tagged with its name (a tag, not a credit).
struct ExploreInstrumentPage: View {
    @Bindable var model: ExploreModel
    let hub: MusicHub
    let id: String
    let name: String

    var body: some View {
        VStack(alignment: .leading, spacing: MusicSpace.lg) {
            ExploreCatalogueSection(model: model, hub: hub, scopeTags: [name.lowercased()], heading: Localized.string("Releases tagged “%@”", name))
        }
    }
}
