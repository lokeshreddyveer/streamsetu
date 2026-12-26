import SwiftUI

/// "Add to Collection" for any channel, movie or series. Collections double as named favourite lists for channels.
struct CollectionMenu: View {
    let itemID: String
    let kind: ContentKind
    /// What this is called on screen: a Group for channels, a Collection for movies and series.
    private var noun: String { kind == .channel ? "Group" : "Collection" }
    @Environment(\.container) private var container
    @Environment(AppState.self) private var state
    @State private var naming = false
    @State private var newName = ""

    /// The collections, read once for every menu (not by each menu's body, on the main thread) and again when the catalogue's version moves.
    @MainActor private enum Names { static var kept: (version: Int, list: [CatalogCollection])? }
    @State private var shown: [CatalogCollection] = []

    var body: some View {
        let cols = shown
        Menu {
            ForEach(cols) { c in Button(c.name) { add(c) } }
            if !cols.isEmpty { Divider() }
            Button("New \(noun)…", systemImage: "plus") { naming = true }
        } label: { Label("Add to \(noun)", systemImage: kind == .channel ? "folder.badge.plus" : "square.stack") }
        .alert("New \(noun)", isPresented: $naming) {
            TextField("Name", text: $newName)
            Button("Create") {
                let name = newName.trimmingCharacters(in: .whitespaces)
                if let c = container { Task { if let col = await Task.detached(operation: { try? c.favoritesRepo.createCollection(name: name) }).value { add(col) } } }
                newName = ""
            }
            Button("Cancel", role: .cancel) { newName = "" }
        }
        .atlas("control.ios.collections.addTo")
        .task(id: state.catalogVersion) {
            let version = state.catalogVersion
            if let k = Names.kept, k.version == version { shown = k.list; return }
            guard let repo = container?.favoritesRepo else { return }
            let list = await Task.detached { (try? repo.collections()) ?? [] }.value
            Names.kept = (version, list)
            shown = list
        }
    }

    private func add(_ c: CatalogCollection) {
        let id = itemID, k = kind, cid = c.id, name = c.name
        CollectionWrite.run(container, { try? $0.add(itemID: id, kind: k, toCollection: cid) }) {
            state.catalogVersion += 1
            state.toasts.show("Added to \(name)", symbol: "square.stack.fill")
        }
    }
}

struct CollectionsView: View {
    @Environment(AppState.self) private var state
    @Environment(\.container) private var container
    @State private var collections: [CatalogCollection] = []
    @State private var naming = false
    @State private var newName = ""

    var body: some View {
        List {
            if collections.isEmpty {
                EmptyState(symbol: "square.stack", title: "No collections yet", message: "Group channels, movies and series your own way. Channels in a collection also appear as a list in Live TV.").listRowBackground(Color.clear).listRowSeparator(.hidden)
            }
            ForEach(collections) { c in
                NavigationLink(value: CollectionRef(id: c.id)) { LibraryRow(symbol: "square.stack.fill", tint: .indigo, title: c.name, count: nil) }
                    .swipeActions { Button(role: .destructive) { let id = c.id; collections.removeAll { $0.id == id }; CollectionWrite.run(container, { try? $0.deleteCollection(id: id) }) { state.catalogVersion += 1; reload() } } label: { Label("Delete", systemImage: "trash") } }
                    .atlas("gesture.ios.swipeCollection")
            }
        }
        .keepsListPlace("library/collections.offset")
        .navigationTitle("Collections").atlasScreen("screen.ios.collections").themed("Collections")
        .toolbar { TrailingPills { Button { naming = true } label: { Image(systemName: "plus").pillIcon() }.accessibilityLabel("New collection").atlas("control.ios.collections.new") } }
        .alert("New Collection", isPresented: $naming) {
            TextField("Name", text: $newName)
            Button("Create") { let name = newName.trimmingCharacters(in: .whitespaces); newName = ""; CollectionWrite.run(container, { _ = try? $0.createCollection(name: name) }) { state.catalogVersion += 1; reload() } }
            Button("Cancel", role: .cancel) { newName = "" }
        }
        .listTools(sort: nil, canClear: !collections.isEmpty, clearLabel: "Delete All Collections", confirmTitle: "Delete all collections?",
                   confirmMessage: "Every collection is deleted. The movies, series and channels in them stay in your library.") {
            let ids = collections.map(\.id)
            collections = []
            CollectionWrite.run(container, { r in for id in ids { try? r.deleteCollection(id: id) } }) { reload(); state.catalogVersion += 1 }
        }
        .taskWhenShown(id: state.catalogVersion) { reload() }
    }

    private func reload() { collections = (try? container?.favoritesRepo.collections()) ?? [] }
}

struct CollectionDetailView: View {
    let collection: CatalogCollection
    @Environment(AppState.self) private var state
    @Environment(\.container) private var container
    @State private var channels: [Channel] = []
    @State private var titles: [LibraryItem] = []
    @State private var name = ""
    @State private var renaming = false
    @Retained("library/collection.sort", default: TitleSort.recent) private var sort
    @State private var editing = false
    @State private var loaded = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if channels.isEmpty, titles.isEmpty { EmptyState(symbol: "square.stack", title: "Empty", message: "Add items from their menus.") }
                if !channels.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        ListHeader(title: "Channels", count: channels.count)
                        ChannelTileGrid(channels: sort.apply(channels), editing: editing, onPlay: { ch in if let container { Play.channel(ch, queue: channels, container) } }, onRemove: { remove($0.id) })
                    }
                }
                if !titles.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        ListHeader(title: "Movies and Series", count: titles.count)
                        TitleGrid(items: sort.apply(titles), editing: editing, onRemove: { remove($0.id) })
                    }
                }
            }.padding(16)
        }
        .keepsGridPlace("library/collection/\(collection.id)/\(sort)", ids: sort.apply(titles).map(\.id), ready: loaded)
        .navigationTitle(collection.name).atlasScreen("screen.collection.detail").themed(collection.name)
        .editButton($editing, enabled: !channels.isEmpty || !titles.isEmpty)
        .toolbar { TrailingPills { Button("Rename") { name = collection.name; renaming = true }.atlas("control.ios.collections.rename") } }
        .listTools(sort: $sort, canClear: !channels.isEmpty || !titles.isEmpty, clearLabel: "Remove Everything from This Collection", confirmTitle: "Empty this collection?",
                   confirmMessage: "Everything in “\(collection.name)” is removed from it. The collection stays, and nothing leaves your library.") {
            let ids = channels.map(\.id) + titles.map(\.id), cid = collection.id
            let repo = container?.favoritesRepo
            channels = []; titles = []
            Task {
                await Task.detached { for id in ids { try? repo?.remove(itemID: id, fromCollection: cid) } }.value          // written off the main thread
                state.catalogVersion += 1
            }
        }
        .alert("Rename Collection", isPresented: $renaming) {
            TextField("Name", text: $name)
            Button("Save") { let id = collection.id, n = name; CollectionWrite.run(container, { try? $0.renameCollection(id: id, name: n) }) { state.catalogVersion += 1 } }
            Button("Cancel", role: .cancel) {}
        }
        .taskWhenShown(id: state.catalogVersion) { await load() }
    }

    private func remove(_ id: String) {
        let cid = collection.id
        channels.removeAll { $0.id == id }; titles.removeAll { $0.id == id }
        CollectionWrite.run(container, { try? $0.remove(itemID: id, fromCollection: cid) }) { state.catalogVersion += 1 }
    }

    private func load() async {
        guard let c = container else { return }
        let cid = collection.id
        let (ch, ti) = await Task.detached { () -> ([Channel], [LibraryItem]) in
            let items = (try? c.favoritesRepo.collectionItems(id: cid)) ?? []
            let cids = items.filter { $0.kind == .channel }.map(\.itemID)
            var q = ChannelQuery(); q.collapseVariants = false; q.ids = cids
            let byID = Dictionary(((cids.isEmpty ? [] : (try? c.catalog.channels(q))) ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let chans = cids.compactMap { byID[$0] }
            let titles = TitleBatch.items(items.filter { $0.kind == .movie }.map { (id: $0.itemID, kind: $0.kind) } + items.filter { $0.kind == .series }.map { (id: $0.itemID, kind: $0.kind) }, c)
            return (chans, titles)
        }.value
        channels = ch; titles = ti; loaded = true
    }
}

/// Reads many movies and series by id in two queries (one for the movies, one for the series), not one query per title; the order of `entries` is kept, a title that is
/// Writes to the collections tables off the main thread, then runs `done` on it (a swipe or a tap never waits for the disk).
enum CollectionWrite {
    private static let queue = DispatchQueue(label: "streamsetu.collection-writes", qos: .userInitiated)
    @MainActor static func run(_ c: AppContainer?, _ work: @escaping @Sendable (any FavoritesRepository) -> Void, done: @escaping @MainActor () -> Void = {}) {
        guard let c else { return }
        let repo = c.favoritesRepo
        queue.async { work(repo); Task { @MainActor in done() } }
    }
}

/// gone is left out, and hidden titles are included (as a single read by id always did). Call it off the main thread.
enum TitleBatch {
    nonisolated static func items(_ entries: [(id: String, kind: ContentKind)], _ c: AppContainer) -> [LibraryItem] {
        let movieIDs = entries.filter { $0.kind == .movie }.map(\.id), seriesIDs = entries.filter { $0.kind == .series }.map(\.id)
        var movies: [String: LibraryItem] = [:], series: [String: LibraryItem] = [:]
        if !movieIDs.isEmpty {
            var q = VODQuery(); q.ids = movieIDs; q.includeHidden = true; q.limit = nil
            for m in (try? c.catalog.movies(q)) ?? [] { movies[m.id] = .movie(m) }
        }
        if !seriesIDs.isEmpty {
            var q = VODQuery(); q.ids = seriesIDs; q.includeHidden = true; q.limit = nil
            for s in (try? c.catalog.series(q)) ?? [] { series[s.id] = .series(s) }
        }
        return entries.compactMap { $0.kind == .series ? series[$0.id] : movies[$0.id] }
    }
}
