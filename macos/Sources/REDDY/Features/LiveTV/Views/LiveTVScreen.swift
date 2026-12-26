import SwiftUI

/// Live TV. Finds the model kept for this profile and playlist (search, list, selection and the loaded channels survive a tab switch) and shows it.
struct LiveTVScreen: View {
    /// The Guide understands a group and Favorites; any other Live TV row (Recently Added, Recently Watched...) opens it on all channels.
    nonisolated static func guideSelection(from s: SidebarSelection) -> SidebarSelection {
        switch s {
        case .folder: s
        case .shortcut(let sc): sc == .favorites ? s : .shortcut(.allChannels)
        }
    }

    @Environment(\.container) private var container
    @Environment(AppState.self) private var state

    var body: some View {
        if let c = container {
            LiveTVScreenContent(vm: c.screens.model(ScreenKey(screen: .liveTV, profile: c.profiles.activeID, source: state.activeSourceID), revision: c.parental.restrictionRevision) { LiveTVViewModel() })
        } else {
            LiveTVScreenContent(vm: LiveTVViewModel())
        }
    }
}

/// Sidebar (groups) | channel list | player and programme info. Exactly three functional columns.
private struct LiveTVScreenContent: View {
    @Environment(\.container) private var container
    @Environment(AppState.self) private var state
    @Environment(AppRouter.self) private var router
    @Environment(AppSettings.self) private var settings
    @Bindable var vm: LiveTVViewModel
    @AppStorage("live.channelListWidth") private var storedListWidth: Double = 300
    @AppStorage("live.channelListCollapsed") private var listCollapsed = false

    private var playback: PlaybackCoordinator? { container?.playback }
    private var currentChannel: Channel? { playback?.currentChannel }
    private var filter: LiveFilter { LiveFilter(router.selection) }
    private var taskKey: String { "\(vm.uid)-\(filter)-\(vm.listID ?? "")-\(state.activeSourceID?.uuidString ?? "")-\(state.catalogVersion)-\(settings.collapseDuplicates)-\(settings.defaultChannelSort.rawValue)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PageHead(title: "Live TV")
            LiveToolbar(label: folderLabel, listCollapsed: $listCollapsed, search: Binding(get: { vm.search }, set: { vm.search = $0; if let c = container { vm.scheduleSearch(c) } }),
                        count: vm.channels.count, searching: !vm.search.isEmpty, focusToken: router.focusSearch,
                        lists: vm.lists, activeListID: Binding(get: { vm.listID }, set: { vm.listID = $0 }))
            // Each column is its own view with only the model as input: a keystroke in the search box, a new channel playing or the player's once-a-second
            // statistics re-draw the part that shows them, and never walk the whole channel list again.
            LiveSplit(listWidth: $storedListWidth, collapsed: $listCollapsed) {
                LiveChannelColumn(vm: vm)
            } player: {
                LivePlayerColumn(vm: vm)
            }
            .surface(radius: 10)
        }
        .padding(.horizontal, LayoutTokens.gutter).padding(.top, 10).padding(.bottom, 12)
        .task(id: taskKey) {
            vm.sourceID = state.activeSourceID; vm.filter = filter
            guard let c = container else { return }
            // Back on a list read for exactly this state (all channels or one group): keep it. Favourites, recents and named lists change as channels are played or saved, so they are read again.
            if vm.loadedKey == taskKey, !vm.channels.isEmpty, vm.isStaticListing(filter) { return }
            await vm.reload(c)
            if !Task.isCancelled { vm.loadedKey = taskKey }
        }
        // A sidebar click leaves the toolbar's own list, so the click shows what was chosen.
        .onChange(of: router.selectionTick) { _, _ in vm.listID = nil }   // a click on the row that is already selected also leaves the toolbar's list
        .onAppear { takeScreenQuery() }
        .onChange(of: router.screenQuery) { _, _ in takeScreenQuery() }
        .onDisappear { vm.trimForRetention() }
        .task(id: "\(playback?.current?.itemID ?? "")-\(state.catalogVersion)") { if let c = container { await vm.loadDetails(for: currentChannel, c) } }
        .task { while !Task.isCancelled { try? await Task.sleep(nanoseconds: 60_000_000_000); if let c = container { await vm.refreshNowNext(c); await vm.loadDetails(for: currentChannel, c) } } }
    }

    /// A command typed in the top search put words for this list's own search box: they are used once.
    private func takeScreenQuery() {
        guard let q = router.takeScreenQuery(for: .liveTV) else { return }
        vm.listID = nil
        vm.search = q
        if let c = container { vm.scheduleSearch(c) }
    }

    private var folderLabel: String { liveFolderLabel(vm: vm, router: router, state: state) }
}

/// The label of what the channel list shows: the named list being viewed, else the sidebar choice.
@MainActor private func liveFolderLabel(vm: LiveTVViewModel, router: AppRouter, state: AppState) -> String {
    if let id = vm.listID, let l = vm.lists.first(where: { $0.id == id }) { return Localized.string("List") + " · " + l.name }
    switch router.selection {
    case .folder(let id): return state.folderName(id) ?? Localized.string("Group")
    case .shortcut(let s): return Localized.string(s.title)
    }
}

/// The channel list column. Its only input is the model, so it is re-drawn when the list, the loading state or the filter changes, not when the
/// search text, the playing channel or the player's statistics change (each row reads what it shows itself).
private struct LiveChannelColumn: View {
    @Environment(\.container) private var container
    @Environment(AppState.self) private var state
    @Environment(AppRouter.self) private var router
    @Environment(AppSettings.self) private var settings
    let vm: LiveTVViewModel

    var body: some View {
        VStack(spacing: 0) {
            if !state.hasLibrary {
                EmptyStateView(symbol: "list.bullet.rectangle", title: "No playlist", message: "Add a playlist to watch live TV.", actionTitle: "Add playlist") { router.modal = .addPlaylist }
            } else if vm.loading {
                VStack(spacing: 6) { ForEach(0..<9, id: \.self) { _ in SkeletonBlock(height: 40, radius: 7) } }.padding(.horizontal, 8)
                Spacer()
            } else if vm.channels.isEmpty {
                EmptyStateView(symbol: vm.filter == .favorites ? "heart" : "tv", title: emptyTitle, message: emptyMessage)
            } else {
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(vm.channels) { ch in
                            LiveRowHost(channel: ch, vm: vm, onClick: { clicked(ch) }, onPlay: { play(ch) })
                        }
                    }
                    .background(LiveRowFlagsSync(vm: vm))          // keeps the per-row playing and selected flags current
                    .padding(.horizontal, 6).padding(.vertical, 6)
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private var emptyTitle: String {
        if !vm.search.isEmpty { return "No matches" }
        switch vm.filter { case .favorites: return "No favorite channels"; case .recent: return "Nothing watched yet"; case .added: return "Nothing new"; default: return "No channels" }
    }
    private var emptyMessage: String {
        if !vm.search.isEmpty { return "Nothing in “\(liveFolderLabel(vm: vm, router: router, state: state))” matches “\(vm.search)”." }
        switch vm.filter {
        case .favorites: return "Tap the heart on a channel to keep it here."
        case .recent: return "Channels you actually watch appear here."
        default: return "This group is empty, or the playlist is still updating."
        }
    }

    /// A click. With "Single click plays" it starts the channel; with "Double click plays" it only selects it.
    private func clicked(_ ch: Channel) {
        if settings.clickBehavior == .singleClick { play(ch) } else { vm.selectedID = ch.id }
    }

    private func play(_ ch: Channel) {
        vm.selectedID = ch.id
        container?.playback.play(channel: ch, queue: vm.channels)
    }
}

/// The player column: the video box at the stream's own aspect ratio, the channel's actions and its programmes. It reads the playback state
/// (including the statistics refreshed once a second) by itself, so those changes re-draw this column only.
private struct LivePlayerColumn: View {
    @Environment(\.container) private var container
    @Environment(AppState.self) private var state
    @Environment(AppRouter.self) private var router
    let vm: LiveTVViewModel

    private var playback: PlaybackCoordinator? { container?.playback }

    /// The player column. The video box takes the full width of the column whenever the height allows, at the stream's own
    /// aspect ratio (16:9 only until it reports one); the compact information area sits below and scrolls if needed.
    var body: some View {
        GeometryReader { g in
            if let p = playback, p.currentChannel != nil, let ch = p.currentChannel {
                let aspect = LivePlayerLayout.displayAspect(width: Int(p.videoSize.width), height: Int(p.videoSize.height))
                let inner = CGSize(width: max(0, g.size.width - 24), height: max(0, g.size.height - 24))
                let stage = LivePlayerLayout.stageSize(available: inner, aspect: aspect, reservedBelow: vm.upcoming.isEmpty ? 96 : 210)
                VStack(alignment: .leading, spacing: 10) {
                    LivePlayerStage(playback: p, program: vm.upcoming.first { $0.isLive() }, nextProgram: vm.upcoming.first { $0.start > Date() })
                        .frame(width: stage.width, height: stage.height)
                        .frame(maxWidth: .infinity)                                   // centred when the height is the limit
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            channelHeader(ch)
                            if vm.upcoming.isEmpty {
                                Text("No programme information for this channel.").font(Typography.caption).foregroundStyle(ColorTokens.textTertiary)
                            } else {
                                CurrentProgramCard(channel: ch, upcoming: vm.upcoming, past: vm.past, onCatchup: { p in playback?.playCatchup(channel: ch, program: p) })
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                }
                .padding(12)
            } else {
                EmptyStateView(symbol: "play.tv", title: "Pick a channel", message: "Choose a channel to start watching. It keeps playing while you browse.")
            }
        }
    }

    private func channelHeader(_ ch: Channel) -> some View {
        HStack(spacing: 8) {
            Button { state.toggleFavorite(ch.id, kind: .channel) } label: {
                Label(state.isFavorite(ch.id) ? "Favorited" : "Favorite", systemImage: state.isFavorite(ch.id) ? "heart.fill" : "heart")
            }.buttonStyle(SecondaryButtonStyle()).atlas("control.liveTV.favorite")
            Button { router.navigate(.guide, LiveTVScreen.guideSelection(from: router.selection)) } label: { Label("TV Guide", systemImage: "calendar") }.buttonStyle(SecondaryButtonStyle()).atlas("screen.tab.guide")
            Button { playback?.isFullscreen = true } label: { Label("Full screen", systemImage: "arrow.up.left.and.arrow.down.right") }.buttonStyle(SecondaryButtonStyle()).atlas("control.liveTV.fullScreen")
            if vm.variants.count > 1 {
                Menu {
                    ForEach(vm.variants, id: \.variant.id) { v in Button { play(v.variant) } label: { if v.variant.id == ch.id { Label(v.label, systemImage: "checkmark") } else { Text(verbatim: v.label) } } }
                } label: { Label("Streams", systemImage: "square.stack.3d.up") }.menuStyle(.button).buttonStyle(SecondaryButtonStyle()).fixedSize().atlas("control.liveTV.streams")
            }
            Spacer(minLength: 0)
        }
    }

    private func play(_ ch: Channel) {
        vm.selectedID = ch.id
        playback?.play(channel: ch, queue: vm.channels)
    }
}

/// One row of the channel list. It reads its own state (now/next, favorite, playing, selected) so the list's body does not depend on any of it:
/// a guide fetch or a heart tap re-draws the rows concerned, not the whole list.
private struct LiveRowHost: View {
    let channel: Channel
    let vm: LiveTVViewModel
    let onClick: () -> Void
    let onPlay: () -> Void
    @Environment(\.container) private var container
    @Environment(AppState.self) private var state
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let ch = channel
        let box = vm.nowNext.box(for: ch.id)
        // Only this row's own flags and marks are read: a channel change, a selection move or a heart redraws the rows it concerns (two for a change of channel),
        // not every visible row, as reading the playing channel, the selection and the favourites set here did.
        let flags = LiveRowFlags.shared.flag(ch.id)
        let favorite = TitleMarksStore.shared.marks(for: ch.id, state: state, queue: nil).values.isFavorite
        RowBody(channel: ch, box: box, isPlaying: flags.playing, isSelected: flags.selected, isFavorite: favorite,
                onFavorite: { state.toggleFavorite(ch.id, kind: .channel); if vm.filter == .favorites, let c = container { Task { await vm.reload(c) } } },
                onClick: onClick, onPlay: onPlay, doubleClickPlays: settings.clickBehavior == .doubleClick,
                want: { if let c = container { vm.want(ch.id, c) } },
                changed: { if let c = container { Task { await vm.reload(c) } } })
    }

    /// Reads the box, so only this row re-draws when its programme changes.
    private struct RowBody: View {
        let channel: Channel
        let box: NowNextBox
        let isPlaying: Bool, isSelected: Bool, isFavorite: Bool
        let onFavorite: () -> Void, onClick: () -> Void, onPlay: () -> Void
        let doubleClickPlays: Bool
        let want: () -> Void, changed: () -> Void
        var body: some View {
            let _ = Perf.bump("LiveRowBody")          // counted only while a benchmark or the debug driver collects (see Perf)
            let ch = channel
            Button(action: onClick) {
                LiveChannelRow(channel: ch, nowNext: box.programs, isPlaying: isPlaying, isSelected: isSelected, isFavorite: isFavorite, onFavorite: onFavorite)
            }
            .buttonStyle(.plain)
            .simultaneousGesture(TapGesture(count: 2).onEnded { if doubleClickPlays { onPlay() } })
            .onKeyPress(.return) { onPlay(); return .handled }
            .task { want() }
            .contextMenu { ChannelContextMenu(channel: ch, onPlay: onPlay, onChanged: changed) }
            .accessibilityLabel("\(ch.name)\(box.programs?.first(where: { $0.isLive() }).map { ", now \($0.title)" } ?? "")")
            .accessibilityAddTraits(isPlaying ? .isSelected : []).atlas("context.liveTV.channel")
        }
    }
}

/// Compact glass bar above the channels: search on the left, group label and count on the right.
struct LiveToolbar: View {
    let label: String
    @Binding var listCollapsed: Bool
    @Binding var search: String
    let count: Int
    let searching: Bool
    var focusToken = 0
    /// The person's own named lists that hold channels, and the one being viewed.
    var lists: [CatalogCollection] = []
    @Binding var activeListID: String?
    @FocusState private var focused: Bool
    @Environment(\.reddyAccent) private var accent

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(ColorTokens.textTertiary)
                TextField("Search channels or programmes…", text: $search).textFieldStyle(.plain).font(Typography.row).focused($focused)
                    .accessibilityLabel("Search channels in \(label)")
                if searching {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 12)) }
                        .buttonStyle(.plain).foregroundStyle(ColorTokens.textSecondary).accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 10).frame(height: 30).frame(maxWidth: 450)
            .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(focused ? accent.opacity(0.55) : ColorTokens.glassEdge.opacity(0.7)))
            Button { listCollapsed.toggle() } label: {
                Image(systemName: listCollapsed ? "sidebar.left" : "sidebar.squares.left").font(.system(size: 13)).frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(ColorTokens.textSecondary).help(listCollapsed ? "Show channel list" : "Hide channel list")
            .accessibilityLabel(listCollapsed ? "Show channel list" : "Hide channel list").atlas("setting.storage.liveChannelListCollapsed")
            if !lists.isEmpty || activeListID != nil {
                Menu {
                    Button { activeListID = nil } label: { if activeListID == nil { Label("Everything in this view", systemImage: "checkmark") } else { Text("Everything in this view") } }
                    Divider()
                    ForEach(lists) { l in Button { activeListID = l.id } label: { if activeListID == l.id { Label("\(l.name) (\(l.itemCount))", systemImage: "checkmark") } else { Text(verbatim: "\(l.name) (\(l.itemCount))") } } }
                } label: { Label(activeListID == nil ? "Lists" : "List on", systemImage: "list.star") }
                    .menuStyle(.button).fixedSize().help("Your own channel lists, like Sports or Kids").atlas("control.liveTV.listFilter")
            }
            Spacer(minLength: 8)
            Text(label).font(Typography.rowMedium).lineLimit(1).truncationMode(.tail).frame(maxWidth: 200, alignment: .trailing)
            Rectangle().fill(ColorTokens.line).frame(width: 1, height: 14)
            Text(verbatim: searching ? Localized.plural(count, one: "%@ match", other: "%@ matches") : Localized.plural(count, one: "%@ channel", other: "%@ channels"))
                .font(Typography.caption).monospacedDigit().foregroundStyle(ColorTokens.textSecondary).lineLimit(1)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(GlassBackground(radius: 10))
        .onChange(of: focusToken) { _, _ in focused = true }
    }
}


/// Channel list | divider | player. The divider can be dragged (or adjusted from the keyboard and VoiceOver) to resize the
/// list; the list can also be collapsed. Resizing only changes frames: the player column keeps its identity, so the video
/// surface and the playback session are untouched.
struct LiveSplit<List: View, Player: View>: View {
    @Binding var listWidth: Double
    @Binding var collapsed: Bool
    @ViewBuilder var list: List
    @ViewBuilder var player: Player
    @State private var dragStart: Double?
    /// The width while the divider is being dragged: the stored setting (a preference write per drag event) is written once, when the drag ends.
    @State private var dragWidth: Double?
    @State private var hovering = false

    var body: some View {
        GeometryReader { g in
            let width = LivePlayerLayout.channelListWidth(stored: CGFloat(dragWidth ?? listWidth), containerWidth: g.size.width)
            HStack(spacing: 0) {
                if !collapsed {
                    list.frame(width: width)
                    divider(container: g.size.width)
                }
                player.frame(maxWidth: .infinity)
            }
        }
    }

    private func divider(container: CGFloat) -> some View {
        Rectangle().fill(hovering || dragStart != nil ? ColorTokens.lineStrong : ColorTokens.line).frame(width: 1)
            .frame(width: 9).background(Color.clear).contentShape(Rectangle())
            .onHover { inside in
                hovering = inside
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { v in
                    if dragStart == nil { dragStart = listWidth }
                    dragWidth = Double(LivePlayerLayout.channelListWidth(stored: CGFloat((dragStart ?? listWidth) + v.translation.width), containerWidth: container))
                }
                .onEnded { _ in
                    if let w = dragWidth { listWidth = w }
                    dragStart = nil; dragWidth = nil
                })
            .accessibilityElement().accessibilityLabel("Channel list width")
            .accessibilityValue("\(Int(listWidth)) points")
            .accessibilityAdjustableAction { dir in
                switch dir {
                case .increment: listWidth = min(Double(LivePlayerLayout.listRange.upperBound), listWidth + 20)
                case .decrement: listWidth = max(Double(LivePlayerLayout.listRange.lowerBound), listWidth - 20)
                @unknown default: break
                }
            }
    }
}

/// Reads the playing channel and the selection in one small view and passes changes to `LiveRowFlags`, so no row has to read them.
private struct LiveRowFlagsSync: View {
    let vm: LiveTVViewModel
    @Environment(\.container) private var container
    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .onChange(of: container?.playback.currentChannel?.id, initial: true) { _, id in LiveRowFlags.shared.setPlaying(id) }
            .onChange(of: vm.selectedID, initial: true) { _, id in LiveRowFlags.shared.setSelected(id) }
            .accessibilityHidden(true)
    }
}

