import SwiftUI
import Observation

@MainActor @Observable
final class LiveTVModel {
    var categories: [CatalogCategory] = []
    var channels: [Channel] = []
    /// What is on now, one small observed box per channel (shared with the Mac): a guide batch redraws only the rows whose programme changed,
    /// not every row on screen as one observed dictionary did.
    @ObservationIgnored let nowNext = NowNextStore()
    var categoryID: String?
    var query = ""
    var favouritesOnly = false
    var listID: String?
    var lists: [CatalogCollection] = []
    /// Set when a search found nothing as typed and a corrected spelling did.
    var correctedTo: String?
    var loading = false
    /// The first page could not be read. The channels already shown stay on screen.
    var failed = false
    /// A page is being read. Owned by the gate, which clears it whenever the query changes.
    var loadingMore: Bool { gate.loading }
    /// The next page could not be read.
    var pageFailed = false
    private var gate = PageGate()
    private var generation: Int { gate.generation }
    private var more = false
    private var searchUsed = ""
    private var container: AppContainer?
    private var source: UUID?
    /// Channels are read a page at a time and appended; the rows already on screen are never rebuilt.
    nonisolated static let pageSize = 300
    /// A page is asked for when the person is this close to the end of what is loaded.
    private static let prefetchDistance = 40

    // Guide: only the rows on screen are asked about, in small batches, and a row scrolled past before its turn is dropped.
    private var visible = Set<String>()
    private var requestedAt: [String: Date] = [:]
    /// A programme read this recently is still what is on (a channel's "now" is asked again after a few minutes).
    private func isFresh(_ id: String) -> Bool { requestedAt[id].map { Date().timeIntervalSince($0) < 300 } ?? false }
    private var pending = Set<String>()
    private var guideTask: Task<Void, Never>?
    /// The inputs the list on screen was loaded for (see LibraryModel.loadedKey): a screen built again over this model reuses the list instead of reading page one.
    @ObservationIgnored var loadedKey = ""

    /// How many channels match the current filters in all, not just those loaded so far (nil until counted).
    private(set) var total: Int?

    private func pageQuery(offset: Int) -> ChannelQuery {
        var q = ChannelQuery(sourceID: source, categoryID: categoryID, favoritesOnly: favouritesOnly, search: searchUsed)
        q.limit = Self.pageSize; q.offset = offset
        return q
    }

    func load(_ c: AppContainer, source: UUID?) async {
        if Perf.collecting { Perf.bump("LiveModelLoad") }
        container = c; self.source = source
        gate.reset()                                               // a page still being read for the old query is dropped, and the flag cleared
        let gen = generation
        loading = true; failed = false; pageFailed = false
        let q0 = pageQuery(offset: 0).with(search: query)
        let result = await Task.detached { [query, listID] () -> ([CatalogCategory], [Channel], String?)? in
            let cats = (try? c.catalog.categories(sourceID: source, kind: .channel, includeHidden: false)) ?? []
            var list: [Channel]
            do { list = try c.catalog.channels(q0) } catch { return nil }
            var fixed: String?
            if list.isEmpty, listID == nil, !query.trimmingCharacters(in: .whitespaces).isEmpty, let alt = c.spelling.correct(query) {
                let again = (try? c.catalog.channels(q0.with(search: alt))) ?? []
                if !again.isEmpty { list = again; fixed = alt }
            }
            if let listID {                                   // a named list: its channels, in the order they were added
                let ids = ((try? c.favoritesRepo.collectionItems(id: listID)) ?? []).filter { $0.kind == .channel }.map(\.itemID)
                var lq = ChannelQuery(); lq.collapseVariants = false; lq.ids = ids; lq.search = query
                let byID = Dictionary(((ids.isEmpty ? [] : (try? c.catalog.channels(lq))) ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                list = ids.compactMap { byID[$0] }
            }
            return (cats, list, fixed)
        }.value
        guard gen == generation else { return }                    // a newer load replaced this one
        loading = false
        guard let (cats, list, fixed) = result else { failed = true; return }          // the old channels stay; the screen offers a retry
        categories = cats; channels = list; correctedTo = fixed
        searchUsed = fixed ?? query
        more = listID == nil && list.count >= Self.pageSize
        if listID == nil {
            var cq = pageQuery(offset: 0); cq.limit = nil
            total = await Task.detached { try? c.catalog.countChannels(cq) }.value
        } else { total = list.count }
        flushGuide(soon: false)
        lists = await Task.detached { (try? c.favoritesRepo.channelListCollections()) ?? [] }.value          // one query for all the lists
    }

    /// Called as a row appears: asks for its guide, and for the next page when the end is near.
    func appeared(_ id: String) {
        visible.insert(id)
        if !isFresh(id) { pending.insert(id); flushGuide(soon: true) }
        // Only the last rows can ask for the next page, so only they are looked at (the whole list used to be searched for every row that appeared).
        if more, !loadingMore, !pageFailed, channels.suffix(Self.prefetchDistance).contains(where: { $0.id == id }) { Task { await loadMore() } }
    }

    func disappeared(_ id: String) { visible.remove(id); pending.remove(id) }

    func loadMore() async {
        guard more, let c = container, listID == nil, let gen = gate.begin() else { return }
        pageFailed = false
        let q = pageQuery(offset: channels.count)
        let page = await Task.detached { try? c.catalog.channels(q) }.value
        guard gate.end(gen) else { return }                        // the list was reloaded while this page was being read
        guard let page else { pageFailed = true; return }
        let seen = Set(channels.map(\.id))
        let fresh = page.filter { !seen.contains($0.id) }
        channels += fresh
        more = page.count >= Self.pageSize && !fresh.isEmpty
    }

    func retryPage() { pageFailed = false; Task { await loadMore() } }

    private func flushGuide(soon: Bool) {
        guideTask?.cancel()                                        // a newer request replaces one that has not run yet
        guideTask = Task { [weak self] in
            if soon { try? await Task.sleep(nanoseconds: 120_000_000) }
            guard !Task.isCancelled, let self, let c = self.container else { return }
            if !soon { self.pending.formUnion(self.visible.filter { !self.isFresh($0) }) }
            let ids = Array(self.pending.prefix(80)); self.pending.subtract(ids)
            guard !ids.isEmpty else { return }
            let at = Date()
            let found = await Task.detached { (try? c.epgRepo.lookup(channelIDs: ids, at: at)) ?? [:] }.value
            guard !Task.isCancelled else { self.pending.formUnion(ids); return }
            for id in ids { self.requestedAt[id] = at }
            if self.requestedAt.count > 3_000 { self.requestedAt = self.requestedAt.filter { self.visible.contains($0.key) || at.timeIntervalSince($0.value) < 300 } }          // bounded: a long scroll through a big list does not keep every row it passed
            var now: [String: [EPGProgram]] = [:]
            for (id, g) in found { if let p = g.now { now[id] = [p] } }
            self.nowNext.publish(ids, now)                         // only a box whose value changed is written
            if !self.pending.isEmpty { self.flushGuide(soon: true) }
        }
    }
}

private extension ChannelQuery {
    func with(search: String) -> ChannelQuery { var q = self; q.search = search; return q }
}

struct LiveTVView: View {
    @Environment(AppState.self) private var state
    @Environment(\.container) private var container
    @State private var model: LiveTVModel
    @Environment(\.folderColumn) private var folderColumn
    /// On iPad the folder column beside the screen owns the model too, so a folder chosen there changes this list.
    init(model: LiveTVModel = LiveTVModel()) { _model = State(initialValue: model) }
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(IOSRouter.self) private var router
    @State private var lockedPick: String?
    /// The search text the last load used (see the load task).
    @State private var loadedQuery = ""
    @State private var askNumber = false
    @State private var renaming: Channel?
    @State private var newName = ""
    @State private var number = ""
    /// Small tiles instead of rows. A per-device choice; tiles are the default.
    @AppStorage("liveTV.tiles") private var tiles = true
    @State private var creatingGroup = false
    @State private var viewMode: FolderViewMode = .folders
    /// The place of the channel grid, by everything that orders or filters it.
    private func placeKey(_ mode: String) -> String { "live/\(mode)/\(model.categoryID ?? "all")/\(model.favouritesOnly)/\(model.listID ?? "")/\(model.query)" }
    /// Nothing is being read: the place can be kept and put back. (The loaded pages stay with the model, so a place beyond the first page is there to
    /// return to; asking for every channel to be loaded meant a long list never kept a place at all.)
    private var gridReady: Bool { !model.loading && !model.loadingMore && !model.channels.isEmpty }
    private var showsFolders: Bool { viewMode == .folders && model.categoryID == nil && !model.favouritesOnly && model.listID == nil && model.query.isEmpty }
    @State private var groupName = ""
    /// The inputs the last load was started for (see HomeView.loadedKey): a hidden tab loads a library change when it comes back into view.
    @State private var loadedKey = ""
    @Environment(\.tabActive) private var tabActive
    private var loadKey: String { "\(model.query)|\(state.activeSourceID?.uuidString ?? "")-\(state.catalogVersion)-\(model.categoryID ?? "")-\(model.favouritesOnly)-\(model.listID ?? "")" }


    private func open(_ c: Channel) { if let container { Play.channel(c, queue: model.channels, container) } }

    @ViewBuilder private var empty: some View {
        if model.failed {
            EmptyState(symbol: "exclamationmark.triangle", title: "Channels could not be loaded", message: "Pull down to try again, or tap Retry.")
            Button("Retry") { if let c = container { Task { await model.load(c, source: state.activeSourceID) } } }.buttonStyle(.borderedProminent).atlas("control.ios.live.retry")
        } else { noChannels }
    }

    private var noChannels: some View {
        let text = EmptyStateText.liveTV(favouritesOnly: model.favouritesOnly, query: model.query, syncing: state.isSyncing)
        return EmptyState(symbol: text.symbol, title: text.title, message: text.message).frame(maxWidth: .infinity, minHeight: 320)
    }

    @ViewBuilder private func menu(_ c: Channel) -> some View {
        ChannelMenuContent(channel: c, onPlay: { open(c) }, onMultiView: {
            if container?.multiView.add(c) != .full { router.showMultiView = true } else { state.toasts.show("Multi-View is full (4 channels)", symbol: "rectangle.split.2x2") }
        }, onRename: { newName = c.name; renaming = c })          // the one shared builder (TileMenu.entries, kind .channel)
    }

    private func pick(_ cat: CatalogCategory?) {
        guard let cat else { model.categoryID = nil; return }
        if let p = container?.parental, p.isLocked(cat.id), p.isRestricting { lockedPick = cat.id } else { model.categoryID = cat.id }
    }

    /// iPhone: a plain list with swipe-to-favourite.
    private var list: some View {
        List {
            GroupChips(model: model) { creatingGroup = true }.listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
            if let fixed = model.correctedTo { CorrectedNote(original: model.query, corrected: fixed).listRowBackground(Color.clear).listRowSeparator(.hidden) }
            if model.channels.isEmpty, !model.loading { empty.listRowBackground(Color.clear).listRowSeparator(.hidden) }
            ForEach(model.channels.indexedElements, id: \.element.id) { i, c in
                LiveChannelState(channel: c, order: i + 1, model: model) { programme, playing, favourite in
                    Button { open(c) } label: { ChannelRow(channel: c, programme: programme, isPlaying: playing, isFavorite: favourite, number: i + 1) }
                        .buttonStyle(.press)
                        .swipeActions(edge: .leading) { Button { state.toggleFavorite(c.id, kind: .channel) } label: { Label(favourite ? "Unfavourite" : "Favourite", systemImage: "heart") }.tint(.pink) }
                        .atlas("context.channel.menu")
                }
                    .equatable()
                    .contextMenu { menu(c) }
                    .onAppear { model.appeared(c.id) }.onDisappear { model.disappeared(c.id) }
                    .atlas("context.channel.menu")
            }
            PageFooter(model: model).listRowBackground(Color.clear).listRowSeparator(.hidden)
        }
        .listStyle(.plain)
    }

    /// iPad: channels as cards in as many columns as fit.
    private var grid: some View {
        ScrollView {
            GroupChips(model: model) { creatingGroup = true }
            if model.channels.isEmpty, !model.loading { empty }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 340), spacing: 12)], spacing: 12) {
                ForEach(model.channels) { c in
                    LiveChannelState(channel: c, model: model) { programme, playing, favourite in
                        Button { open(c) } label: {
                            ChannelRow(channel: c, programme: programme, isPlaying: playing, isFavorite: favourite)
                                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                                .background(ColorTokens.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.press)
                        .atlas("context.channel.menu")
                    }
                    .equatable()
                    .contextMenu { menu(c) }
                    .onAppear { model.appeared(c.id) }.onDisappear { model.disappeared(c.id) }
                    .atlas("context.channel.menu")
                }
            }.reportsGrid(itemWidth: 340).padding(16)
            PageFooter(model: model).padding(.bottom, 16)
        }
        .keepsGridPlace(placeKey("grid"), ids: model.channels.map(\.id), ready: gridReady)
    }

    /// Channels as small tiles: logo, name and what is on now, in as many columns as fit.
    private var tileGrid: some View {
        let _ = Perf.collecting ? Perf.bump("LiveGridBody") : ()
        return ScrollView {
            GroupChips(model: model) { creatingGroup = true }
            if model.channels.isEmpty, !model.loading { empty }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 92, maximum: 128), spacing: 10)], spacing: 10) {
                ForEach(model.channels) { c in
                    LiveChannelState(channel: c, model: model) { programme, playing, favourite in
                        Button { open(c) } label: {
                            ChannelTile(channel: c, programme: programme, isPlaying: playing, isFavorite: favourite)
                        }
                        .buttonStyle(.press)
                        .atlas("context.channel.menu")
                    }
                    .equatable()
                    .contextMenu { menu(c) }
                    .onAppear { model.appeared(c.id) }.onDisappear { model.disappeared(c.id) }
                    .atlas("context.channel.menu")
                }
            }.reportsGrid(itemWidth: 92).padding(12)
            PageFooter(model: model).padding(.bottom, 16)
        }
        .keepsGridPlace(placeKey("tiles"), ids: model.channels.map(\.id), ready: gridReady)
    }

    var body: some View {
        let _ = Perf.collecting ? Perf.bump("LiveTVBody") : ()
        RetainedStack(tab: .live) {
            Group {
                if showsFolders {
                    LiveFolderRowsView(play: { c, queue in if let container { Play.channel(c, queue: queue, container) } }, open: { row in
                        if let cat = model.categories.first(where: { $0.id == row.id }) { pick(cat) } else { pick(CatalogCategory(id: row.id, sourceID: row.sourceID, kind: .channel, providerID: row.id, name: row.name, sortOrder: 0)) }
                    })
                } else if tiles { tileGrid } else if sizeClass == .regular { grid } else { list }
            }
            .background(LiveRowPlayingSync())          // keeps each row's playing flag current without any row reading the playing channel
            .navigationTitle("Live TV").atlasScreen("screen.ios.tab.live").themed("Live TV", tabRoot: true)
            .titleAndPersonDestinations()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { SyncIndicator() }
                TrailingPills {
                    NavigationLink(value: ToolRoute.search(.liveTV)) { Image(systemName: "magnifyingglass").pillIcon() }.accessibilityLabel("Search").atlas("control.ios.live.search")
                    NavigationLink(value: ToolRoute.guide) { Image(systemName: "calendar").pillIcon() }.accessibilityLabel("TV Guide").atlas("control.ios.live.guide")
                    Button { viewMode = viewMode == .folders ? .grid : .folders; FolderViewMode.save(viewMode, .channel, profile: container?.profiles.activeID ?? "main") } label: { Image(systemName: viewMode == .folders ? "square.grid.3x3.square" : "folder").pillIcon() }.accessibilityLabel(viewMode == .folders ? "Show all channels" : "Show folders").atlas("control.ios.live.viewMode")
                    Button { tiles.toggle() } label: { Image(systemName: tiles ? "list.bullet" : "square.grid.3x3").pillIcon() }.accessibilityLabel(tiles ? "Show as list" : "Show as tiles").atlas("control.ios.live.tiles")
                    Button { askNumber = true } label: { Image(systemName: "number").pillIcon() }.accessibilityLabel("Go to channel number").atlas("control.ios.live.goToNumber")
                    Button { router.showMultiView = true } label: { Image(systemName: "rectangle.split.2x2").pillIcon() }.accessibilityLabel("Multi-View").atlas("control.ios.live.multiView")
                    Button { model.favouritesOnly.toggle() } label: { Image(systemName: model.favouritesOnly ? "heart.fill" : "heart").pillIcon().foregroundStyle(model.favouritesOnly ? Color.pink : ColorTokens.textPrimary) }.accessibilityLabel("Favourites only").atlas("control.ios.live.favouritesOnly")
                    if !model.lists.isEmpty {
                        Menu {
                            Button { model.listID = nil } label: { Label("All Channels", systemImage: model.listID == nil ? "checkmark" : "") }
                            Divider()
                            ForEach(model.lists) { l in Button { model.listID = l.id } label: { Label(l.name, systemImage: model.listID == l.id ? "checkmark" : "") } }
                        } label: { Image(systemName: "list.star").pillIcon() }.accessibilityLabel("Lists")
                        .atlas("control.ios.live.lists")
                    }
                    if let folderColumn { FolderColumnButton(shown: folderColumn) } else { Menu {
                        Button { pick(nil) } label: { Label("All Channels", systemImage: model.categoryID == nil ? "checkmark" : "") }
                        Divider()
                        ForEach(model.categories) { cat in
                            Button { pick(cat) } label: { Label(cat.name, systemImage: model.categoryID == cat.id ? "checkmark" : (container?.parental.isLocked(cat.id) == true ? "lock" : "")) }
                        }
                    } label: { Image(systemName: "line.3.horizontal.decrease.circle").pillIcon() }.accessibilityLabel("Folders").atlas("control.ios.live.categories") }
                }
            }
            .refreshable { state.syncAll() }
            .miniPlayerInset()
            .alert("Rename Channel", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $newName)
                Button("Save") {
                    if let c = renaming, let repo = container?.favoritesRepo {
                        let name = newName.trimmingCharacters(in: .whitespaces).isEmpty ? nil : newName, id = c.id
                        Task {
                            await Task.detached { try? repo.setOverride(itemID: id, displayName: name, categoryName: nil, epgID: nil) }.value          // written off the main thread
                            state.catalogVersion += 1
                        }
                    }
                    renaming = nil
                }
                Button("Cancel", role: .cancel) { renaming = nil }
            }
            .alert("New Group", isPresented: $creatingGroup) {
                TextField("Name, for example Cricket", text: $groupName)
                Button("Create") {
                    let name = groupName.trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty, let c = container {
                        groupName = ""
                        let repo = c.favoritesRepo
                        Task {
                            guard let col = await Task.detached(operation: { try? repo.createCollection(name: name) }).value else { return }
                            state.catalogVersion += 1          // menus keep the list of groups until the version moves
                            await model.load(c, source: state.activeSourceID); model.listID = col.id
                        }
                    }
                }
                Button("Cancel", role: .cancel) { groupName = "" }
            } message: { Text("Add channels to it from a channel's menu, or from the ⋯ button while watching.") }
            .alert("Go to channel", isPresented: $askNumber) {
                TextField("Number", text: $number).keyboardType(.numberPad)
                Button("Go") { if let n = Int(number), model.channels.indices.contains(n - 1) { open(model.channels[n - 1]) }; number = "" }
                Button("Cancel", role: .cancel) { number = "" }
            } message: { Text("Channels are numbered by their place in the list on screen (1–\(model.channels.count)).") }
            .sheet(isPresented: Binding(get: { lockedPick != nil }, set: { if !$0 { lockedPick = nil } })) { UnlockSheet { model.categoryID = lockedPick } }
        }
        .onAppear { viewMode = FolderViewMode.load(.channel, profile: container?.profiles.activeID ?? "main") }
        .task(id: tabActive || loadedKey.isEmpty ? loadKey : loadedKey) {
            // One load for every input, including the search text. Only a change of the text waits for a pause in typing; any other change loads at once.
            guard let c = container else { return }
            loadedKey = loadKey
            if model.loadedKey == loadKey, !model.channels.isEmpty, !model.loading, !model.failed { return }          // opened again with the list already loaded for these inputs (the iPad builds the screen again)
            if model.query != loadedQuery { try? await Task.sleep(nanoseconds: 250_000_000) }
            guard !Task.isCancelled else { return }
            loadedQuery = model.query
            model.loadedKey = loadKey          // only once the load really starts, so a load given up while typing is never taken for a finished one
            await model.load(c, source: state.activeSourceID)
        }
        // A folder chosen in Search: Live TV shows it (a locked folder still asks for the PIN first).
        .onChange(of: router.pendingFolder?.id, initial: true) { _, _ in
            guard let pending = router.pendingFolder, pending.kind == .channel else { return }
            router.pendingFolder = nil
            if let p = container?.parental, p.isLocked(pending.id), p.isRestricting { lockedPick = pending.id } else { model.categoryID = pending.id }
        }
    }
}


/// One channel's changing state: what is on now, whether it is playing, whether it is a favourite. Read here rather than in the screen's body, so a batch of guide
/// entries landing, a channel starting or a heart changing redraws the rows on screen instead of building the whole channel list (hundreds of rows) again.
private struct LiveChannelState<Content: View>: View, Equatable {
    /// Compared on the channel and the model only: the row reads its own playing flag, heart and programme itself, so a parent that is laid out or built
    /// again (the mini player appearing when a channel starts or stops) leaves an unchanged row alone instead of building every row on screen again.
    nonisolated static func == (a: Self, b: Self) -> Bool { a.channel == b.channel && a.order == b.order && a.model === b.model }
    let channel: Channel
    /// The row's place in the list when the row shows a number (0 otherwise), so a reordered list draws its numbers again.
    var order = 0
    let model: LiveTVModel
    @ViewBuilder let content: (_ programme: EPGProgram?, _ playing: Bool, _ favourite: Bool) -> Content
    @Environment(AppState.self) private var state
    @Environment(\.container) private var container
    var body: some View {
        // the row's own flags and mark (shared with the Mac): a channel starting redraws the old and the new channel's rows, a heart only that channel's rows
        let _ = Perf.collecting ? Perf.bump("LiveRow#" + channel.name) : ()
        content(model.nowNext.box(for: channel.id).programs?.first, LiveRowFlags.shared.flag(channel.id).playing, TitleMarksStore.shared.marks(for: channel.id, state: state, queue: nil).values.isFavorite)
    }
}

/// The end of the channel list: a spinner while the next page is read, and a retry when it could not be.
struct PageFooter: View {
    let model: LiveTVModel
    var body: some View {
        if !model.loadingMore, !model.pageFailed, let total = model.total, total > 0 {
            Text(total > model.channels.count ? "\(model.channels.count) of \(total) channels" : "\(Localized.plural(total, one: "%@ channel", other: "%@ channels"))")
                .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 12)
                .accessibilityLabel("\(total) channels in all")
        }
        if model.loadingMore {
            BrandLoader(size: 32).frame(maxWidth: .infinity).padding(.vertical, 12)
        } else if model.pageFailed {
            VStack(spacing: 6) {
                Text("More channels could not be loaded.").font(.caption).foregroundStyle(.secondary)
                Button("Retry") { model.retryPage() }.buttonStyle(.bordered).atlas("control.ios.live.retryPage")
            }.frame(maxWidth: .infinity).padding(.vertical, 12)
        }
    }
}

/// The channel groups as a row of chips: everything, favourites, and the person's own groups (Cricket, News…), plus a way to make one.
struct GroupChips: View {
    @Bindable var model: LiveTVModel
    var newGroup: () -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("All", symbol: "square.grid.2x2", on: !model.favouritesOnly && model.listID == nil) { model.favouritesOnly = false; model.listID = nil }
                chip("Favourites", symbol: "heart.fill", on: model.favouritesOnly) { model.favouritesOnly = true; model.listID = nil }
                ForEach(model.lists) { l in
                    chip(l.name, symbol: "folder", on: model.listID == l.id) { model.favouritesOnly = false; model.listID = l.id }
                }
                Button { newGroup() } label: {
                    Label("New Group", systemImage: "plus").appFont(13, .medium).padding(.horizontal, 12).frame(minHeight: 36)
                        .overlay(Capsule().strokeBorder(.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4])))
                }.buttonStyle(.plain).foregroundStyle(.secondary)
                .atlas("control.ios.live.newGroup")
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
        }
    }

    private func chip(_ title: String, symbol: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).appFont(13, .medium).lineLimit(1).padding(.horizontal, 12).frame(minHeight: 36)
                .background(on ? AnyShapeStyle(ColorTokens.accentDefault) : AnyShapeStyle(.thinMaterial), in: Capsule())
                .foregroundStyle(on ? Color.white : Color.primary)
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
        .atlas("control.ios.live.group")
    }
}

/// Reads the playing channel in one small view and passes changes to `LiveRowFlags`, so no channel row has to read it.
private struct LiveRowPlayingSync: View {
    @Environment(\.container) private var container
    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .onChange(of: container?.playback.currentChannel?.id, initial: true) { _, id in LiveRowFlags.shared.setPlaying(id) }
            .accessibilityHidden(true)
    }
}

