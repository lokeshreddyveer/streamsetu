import SwiftUI
import CoreSpotlight
import AppKit

struct RootView: View {
    let coordinator: AppCoordinator
    @State private var picked = ProfilePicked.done
    @State private var confirmFresh = false
    @State private var inventory = DatabaseRecovery.Inventory()

    var body: some View {
        // The opening sits beside the content, not on it, and is owned by OpeningCoordinator (one per process), so neither the content
        // changing from "starting" to "ready" nor the window being rebuilt can restart it or keep it on screen.
        ZStack {
            content
            OpeningOverlay().zIndex(10)
        }
        .onChange(of: destination, initial: true) { _, d in
            guard d != .starting else { return }
            OpeningCoordinator.shared.destinationReady(ok: d == .ready, hasSources: !(coordinator.state?.sources.isEmpty ?? true))
        }
    }

    private enum Destination { case starting, ready, failed }
    private var destination: Destination {
        switch coordinator.phase { case .starting: .starting; case .ready: .ready; case .failed: .failed }
    }

    private func choosing(_ c: AppContainer) -> Bool { !picked && c.profiles.isShared }

    @ViewBuilder private var content: some View {
        switch coordinator.phase {
        case .starting:
            BrandLoader(size: 56, label: "Opening your library…")
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(ColorTokens.background).preferredColorScheme(.dark)
        case .failed(let message):
            VStack(spacing: Spacing.lg) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 40)).foregroundStyle(ColorTokens.warning)
                Text("StreamSetu couldn't open its library").font(Typography.title)
                Text(message).font(Typography.body).foregroundStyle(ColorTokens.textSecondary).frame(maxWidth: 480).multilineTextAlignment(.center)
                HStack {
                    SecondaryButton(title: "Show Data Folder", symbol: "folder") { WindowManager.revealInFinder(StorageService.applicationSupport) }
                    SecondaryButton(title: "Start Fresh…", symbol: "trash") { inventory = coordinator.inventoryOfDamagedLibrary(); confirmFresh = true }
                    PrimaryButton(title: "Repair Library", symbol: "wrench.and.screwdriver") { Task { await coordinator.recoverLibrary(keepPersonalData: true) } }
                }
                Text("Repair keeps your playlists, favourites, lists, profiles, locks and watch history and reads the channels again from your playlists. The damaged library is never deleted: it is kept in the Recovery folder.").font(Typography.caption).foregroundStyle(ColorTokens.textTertiary).frame(maxWidth: 480).multilineTextAlignment(.center)
                    .confirmationDialog("Start with an empty library?", isPresented: $confirmFresh, titleVisibility: .visible) {
                        Button("Start Fresh", role: .destructive) { Task { await coordinator.recoverLibrary(keepPersonalData: false) } }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("Your playlists, favourites, lists, profiles, folder locks, watch history and resume points will no longer be in the app. Passwords stay in your Keychain, but you will need to add the playlists again.\n\nIn the damaged library: " + inventory.lines.joined(separator: ", ") + ".\n\nThe old library is kept in the Recovery folder, so it can still be recovered by hand.")
                    }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).background(ColorTokens.background).preferredColorScheme(.dark)
        case .ready:
            if let container = coordinator.container, let state = coordinator.state {
                MainShell(router: coordinator.router, keys: coordinator.keys, container: container, state: state, services: coordinator.services, hosts: coordinator.hosts)
                    .overlay { if choosing(container) { ProfilePicker(service: container.profiles) { withAnimation(.easeOut(duration: 0.3)) { picked = true } } } }
                    .overlay { ViewingBlockOverlay(container: container) }
                    .animation(.easeInOut(duration: 0.3), value: container.playback.viewingBlock)
            }
        }
    }
}

/// The bottom bar with its own observation of the playback session (position, volume, state), kept out of `MainShell.body`.
private struct BottomPlayerHost: View {
    let playback: PlaybackCoordinator
    let program: EPGProgram?
    let surface: PrimaryPlayerSurface
    let onTitle: () -> Void

    var body: some View {
        if let bar = BottomPlayerAdapter.state(playback, program: program) {
            ReddyBottomPlayer(state: bar,
                              onTitle: onTitle,
                              onTogglePlay: { if bar.failed { playback.retryNow() } else { playback.togglePause() } },
                              onToggleMute: { playback.isMuted.toggle() },
                              onVolume: { playback.isMuted = false; playback.volume = $0 },
                              onSeek: { playback.seek(to: $0) },
                              onExpand: { playback.isExpanded = true },          // the bar hands over to the popup; it disappears while the popup is up
                              onStop: { playback.stop() },
                              videoPlayback: bar.isLive || !PlayerSurfaceModel.barHoldsVideo(surface) ? nil : playback,
                              onSkip: { playback.seek(by: $0) })
        }
    }
}

struct MainShell: View {
    let router: AppRouter
    let keys: PlayerKeyMonitor
    let container: AppContainer
    let state: AppState
    let services: ServiceNavigation
    let hosts: ServiceHostRegistry
    private let podcasts = PodcastsHub.shared
    /// Music is made when it is first needed (see `startMusic`), not while the first window is being built: building it reads the whole music library from disk
    /// (liked songs, playlists, up to 50,000 history entries) and starts its services, all on the main thread.
    private var music: MusicHub { MusicHub.shared }
    @State private var servicePrefs = ServicePreferences.load()
    @State private var tabModes = TopBarTabModes.load()
    @State private var switchingProfile = false
    @State private var addingProfile = false
    @State private var program: EPGProgram?
    @State private var nextProgram: EPGProgram?
    @State private var folderQuery = ""
    /// A folder whose Unlock was asked while restricted content was locked: unlocked when the PIN is accepted, so the person need not ask again.
    @State private var pendingUnlockFolder: String?
    /// A playlist the person asked to remove from the playlist menu; the same confirmation as in the playlist manager.
    @State private var removing: PlaylistSource?
    @State private var width: CGFloat = 1440
    @State private var search: GlobalSearchModel
    @State private var dropTargeted = false
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(router: AppRouter, keys: PlayerKeyMonitor, container: AppContainer, state: AppState, services: ServiceNavigation = ServiceNavigation(), hosts: ServiceHostRegistry = ServiceHostRegistry(ownership: .shared)) {
        self.router = router; self.keys = keys; self.container = container; self.state = state; self.services = services; self.hosts = hosts
        _search = State(initialValue: GlobalSearchModel(service: container.globalSearch))
    }

    var body: some View {
        @Bindable var router = router
        let playback = container.playback
        let surface = playback.primarySurface
        ZStack {
            if state.needsOnboarding {
                OnboardingView().atlasScreen("screen.onboarding")
            } else {
                VStack(spacing: 0) {
                    topBar
                        .zIndex(3)
                    HStack(spacing: 0) {
                        // The native sidebar and screens belong to StreamSetu; while a service shows, the destination state (not a flag of its own) removes them.
                        if services.showsTabs { sidebar }
                        ZStack {
                            mainContent
                            // Results replace the content while searching. The screen underneath stays alive, so clearing the
                            // search returns to exactly where you were; playback is never touched.
                            if router.isSearching {
                                searchResultsPage
                            }
                        }
                    }
                    .zIndex(1)
                    if services.navExpanded, PlayerSurfaceModel.showsBar(surface), playback.current != nil {          // no native bar under a service's page
                        // The bar reads position, volume and state itself, so a playback tick redraws the bar and not this whole shell.
                        BottomPlayerHost(playback: playback, program: program, surface: surface, onTitle: { openPlayingItem(playback) })
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    if services.navExpanded, podcasts.player.current != nil, playback.current == nil { PodcastPlayerBar(hub: podcasts) }          // a podcast: its own audio bar
                }
                .animation(reduceMotion ? nil : AnimationTokens.standard, value: surface)
                .overlayPreferenceValue(PlaylistMenuBoundsKey.self) { menu in playlistClickAway(menu) }
                overlays
            }
            if !state.needsOnboarding && services.navExpanded {          // the Setu button would sit over the service's own controls
                AssistantBubble(container: container, bottomInset: max(20, PlayerSurfaceModel.reservedBottom(surface, isLive: playback.isLive) + podcastBarInset(playback) + musicBarInset(playback)),
                                trailingInset: musicPanelInset,
                                open: { PlayActions.open($0, router: router) },
                                look: { (screen: assistantScreenName, item: router.movie.map { .movie($0) } ?? router.series.map { .series($0) }, search: router.searchQuery) },
                                perform: { p in
                                    switch p.kind {
                                    case .command, .playItem, .toggleList, .openAtlas: return await SearchCommandRunner.execute(p.kind, container: container, router: router, state: state)
                                    default: return await container.perform(p, state: state)
                                    }
                                })
            }
            VStack { Spacer(); HStack { Spacer(); ToastHost(center: state.toasts) } }.padding(.bottom, services.navExpanded && PlayerSurfaceModel.showsBar(surface) ? PlayerSurfaceModel.reservedBottom(surface, isLive: playback.isLive) + 8 : 12 + podcastBarInset(playback))
        }
        // The root shell owns the top edge: the bar starts at the window's top in every window state, so it is never pushed
        // by the title bar's safe-area inset, and it is never inside a scroll view.
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 1024, minHeight: 680)
        .background(GeometryReader { g in Color.clear.onAppear { width = g.size.width }.onChange(of: g.size.width) { _, w in width = w } })
        .background(WindowChrome(barHeight: LayoutTokens.headerHeight))
        .overlay(alignment: .topLeading) { TrafficLights().ignoresSafeArea(.container, edges: .top) }
        .background(ThemeBackdrop().ignoresSafeArea())
        .environment(state).environment(router).environment(container.settings)
        .onChange(of: playback.startFailure) { _, f in
            if let f { state.toasts.show(f.message + " " + f.advice, symbol: "exclamationmark.triangle.fill", kind: .error, duration: 10) }
        }
        // Panels, menus and dialogs fade and settle instead of popping in. Opacity and a slight scale only: nothing moves the layout.
        .animation(AnimationTokens.page, value: router.modal)
        .animation(AnimationTokens.page, value: router.movie?.id)
        .animation(AnimationTokens.page, value: router.series?.id)
        .animation(AnimationTokens.hover, value: router.accountMenuOpen)
        .animation(AnimationTokens.hover, value: router.playlistMenuOpen)
        .animation(AnimationTokens.page, value: router.isSearching)
        .environment(\.container, container).environment(\.artwork, container.artwork)
        .reddyTheme(container.settings)
        .loggingNotice()
        .onChange(of: router.tab) { _, _ in folderQuery = "" }
        // a folder that was hidden or emptied must not stay selected: the list would show nothing
        .background(StaleFolderGuard(state: state, router: router))
        .background(PendingFolderUnlock(parental: container.parental, pending: $pendingUnlockFolder))
        .background(ServiceWebParkingAnchor().frame(width: 1, height: 1))
        .overlay { FirstRunSetupHost(services: services, state: state, blocked: { container.parental.kidsMode || container.appLock.isLocked }) }
        .background(ServiceGuards(services: services, hosts: hosts, router: router, playback: playback, lock: container.appLock, podcast: podcasts.player, music: { MusicHub.shared }, profileID: container.profiles.activeID))
        .onAppear {
            PodcastGlobalSearch.install(service: container.podcasts, allowed: { services.podcastsAllowed })
            podcasts.attach(container: container, ownership: hosts.ownership)
            services.onShowPodcastsInMusic = { music.openPodcasts() }          // Podcasts is a page of Music: every old way in lands there
            if services.active == .music { startMusic() }          // the app reopened on Music: it is needed now
            // The native video player is one participant of the audio coordinator (Podcasts and every service register themselves). It claims before it starts
            // (`PlaybackCoordinator.claimAudio`); another source taking the audio pauses it, or stops it for Podcasts as before.
            hosts.ownership.register(ClosureAudioParticipant(.nativePlayer,
                isPlaying: { playback.state == .playing || playback.state == .buffering },
                pause: { if playback.isActive { playback.pause() } },
                yieldAudio: { claimant in
                    switch claimant {
                    case .podcasts, .music: if playback.current != nil { playback.stop() }
                    default: if playback.isActive { playback.pause() }
                    }
                }))
        }
        .onChange(of: AtlasNavRequests.shared.window) { _, id in if let id { openWindow(id: id); AtlasNavRequests.shared.window = nil } }          // Setu opening a window
        .onChange(of: container.settings.hideEmptyFolders) { _, _ in state.reloadFolders() }
        // Navigation ends a search in the router itself; the results model is emptied when the search ends.
        .onChange(of: router.isSearching) { _, searching in if !searching { search.clear() } }
        .onChange(of: state.activeSourceID) { _, new in container.screens.removeAll { $0.source != new }; container.filterOptionsStore.invalidate(); folderQuery = ""; router.closeDetail(); router.clearSearch(); search.clear(); pruneFolderSelections() }
        .modifier(PlaylistScopeEffects(state: state, router: router, removing: $removing))
        .onOpenURL { handleOpen($0) }
        .onContinueUserActivity(CSSearchableItemActionType) { activity in          // a Spotlight result for a screen or a setting
            if let id = AtlasSpotlight.atlasID(fromActivityIdentifier: activity.userInfo?[CSSearchableItemActivityIdentifier] as? String), let url = DeepLink.link(atlas: id) { handleOpen(url) }
        }
        .onChange(of: container.appLock.isLocked) { _, locked in if locked { container.screens.clear() }; if !locked, let url = container.appLock.takeHeldLink() { handleOpen(url) } }          // what was opened while locked runs now
        .onDrop(of: [.fileURL, .url, .plainText], isTargeted: $dropTargeted) { providers in handleDrop(providers) }
        .overlay { if dropTargeted { dropHint.allowsHitTesting(false).transition(.opacity).zIndex(20) } }
        .animation(AnimationTokens.standard, value: dropTargeted)
        .onChange(of: router.sidebarCollapsed) { _, c in container.settings.sidebarWasCollapsed = c }
        .onChange(of: container.settings.rememberFolders) { _, on in router.rememberFolders = on }
        .onAppear {
            ShowMeController.shared.opener = { id in AtlasOpener.open(id, container: container, router: router, state: state).isDone }
            let settings = openSettings
            AtlasNavRequests.shared.settingsOpener = { NSApp.activate(); settings() }
            router.rememberFolders = container.settings.rememberFolders
            if router.isSearching { search.term = router.searchQuery; search.schedule() }
        }
        .onChange(of: playback.isFullscreen) { _, on in container.fullscreen.request(on) }
        // Music starts once the opening is gone (at most ten seconds), or at once when the person goes to it: its global search results, media keys, remote-control host,
        // refresh and import schedules all run from then on, as before, without holding up the first frames.
        .modifier(MusicStartup(showingMusic: services.active == .music, start: startMusic))
        #if DEBUG
        .onAppear { PerfLogWriter.startIfRequested(); ExploreTestDriver.container = container; ExploreTestDriver.router = router; ExploreTestDriver.state = state }
        .task { if ProcessInfo.processInfo.environment["STREAMSETU_TESTING"] != nil { await ExploreTestDriver.run(hub: music) } }          // the Debug driver belongs to the app shell, so it keeps answering on every screen (test runs only, so a plain Debug run builds Music as a release run does)
        #endif
        #if os(macOS)
        .onChange(of: playback.wantsPlayerWindow, initial: true) { _, _ in container.playerWindow.sync() }
        .onChange(of: playback.title) { _, _ in container.playerWindow.sync() }
        #endif
        .task(id: playback.currentChannel?.id) { await loadProgram(playback) }
        .task { while !Task.isCancelled { try? await Task.sleep(nanoseconds: 60_000_000_000); await loadProgram(playback) } }
        .onAppear {
            keys.handler = { event in handleKey(event, playback) }
            keys.install()
        }
        .onDisappear { keys.remove() }
        .onReceive(NotificationCenter.default.publisher(for: StreamingServicesSettingsModel.preferencesDidChange)) { _ in servicePrefs = ServicePreferences.load() }
        .onReceive(NotificationCenter.default.publisher(for: TopBarTabModes.didChange)) { _ in tabModes = TopBarTabModes.load() }
        .atlasShowMeHost()
    }

    /// Connects Music to the app (safe to call again: the hub's first attach wins). The assistant's Music handler is set with it.
    private func startMusic() {
        MusicAssistantRegistry.handler = MusicAssistantBridge(hub: music, showMusic: { services.selectMusic() })
        music.attach(ownership: hosts.ownership, allowed: services.musicAllowed)
        // The language table is built on first use (a few hundred locale lookups); build it now, off the main thread, so no screen pays for it.
        Task.detached(priority: .utility) { _ = MusicLanguageCatalog.all }
    }

    /// Room the podcast bar takes at the bottom (nothing while the library's own bar or popup is the player).
    private func podcastBarInset(_ playback: PlaybackCoordinator) -> CGFloat {
        services.navExpanded && podcasts.player.current != nil && playback.current == nil ? PodcastPlayerBar.height : 0
    }

    /// Room Music's player bar takes at the bottom, so the assistant button sits above its volume slider and icons.
    private func musicBarInset(_ playback: PlaybackCoordinator) -> CGFloat {
        // What the bar takes now: the full bar, the thin line, or the small "Show player" pill, as the Music shell reports it.
        services.navExpanded && services.active == .music && music.player.current != nil && playback.current == nil ? MusicChromeState.shared.barInset + 8 : 0
    }

    /// Room the Music side panel takes at the right, so the Setu button sits beside it and not over its lyrics, rows and volume.
    private var musicPanelInset: CGFloat {
        services.navExpanded && services.active == .music && music.player.current != nil ? MusicChromeState.shared.panelOccupiedWidth : 0
    }

    /// The native screen, or the service that replaced it (the destination state decides; nothing else).
    @ViewBuilder private var mainContent: some View {
        Group {
            if services.showsTabs {
                ContentRouter()
                    .id(state.activeSourceID)       // a playlist switch rebuilds the screen: nothing carries over
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if services.active == .music, services.musicAllowed {
                MusicMainView().frame(maxWidth: .infinity, maxHeight: .infinity).transition(.opacity)
            } else if let id = services.activeService {
                // One host view for every embedded service; a disabled one shows the native unavailable screen. Both were checked by the same capability gate in `select`.
                if let model = hosts.model(for: id) {
                    ServiceHostView(model: model, onReturn: { services.returnToStreamSetu() }).id(id).transition(.opacity)
                } else if let def = hosts.registry.definition(for: id), def.presentation == .integrationUnavailable {
                    IntegrationUnavailableView(definition: def, onReturn: { services.returnToStreamSetu() }).id(id).transition(.opacity)
                }
            }
        }
        .animation(reduceMotion ? nil : AnimationTokens.standard, value: services.active)
    }

    // MARK: links and drops

    private var dropHint: some View {
        VStack(spacing: 10) {
            Image(systemName: "tray.and.arrow.down").font(.system(size: 38, weight: .light))
            Text("Drop a playlist here").font(Typography.title)
            Text("An .m3u or .m3u8 file, or a playlist link").font(Typography.caption).foregroundStyle(ColorTokens.textSecondary)
        }
        .padding(40).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(ColorTokens.accentDefault.opacity(0.7), style: StrokeStyle(lineWidth: 2, dash: [8, 6])))
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black.opacity(0.35))
    }

    /// Fills the Add Playlist form (never adds anything by itself).
    private func present(_ p: PendingAdd) {
        router.pendingAdd = p
        if !state.needsOnboarding { router.modal = .addPlaylist }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        if container.appLock.isLocked { return false }
        var handled = false
        for provider in providers {
            if SidebarFolderDrag.isFolder(provider) { continue }          // a sidebar folder being moved is not a playlist
            if provider.canLoadObject(ofClass: URL.self) {
                handled = true
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in
                        if url.isFileURL, LocalMedia.isVideo(url.lastPathComponent) { FilesPlayer.open(url, container: container); return }
                        if let p = PendingAdd.fromFile(url) ?? PendingAdd.fromText(url.absoluteString) { present(p) }
                        else { state.toasts.show("That isn't a playlist file or link.", symbol: "exclamationmark.triangle", kind: .warning) }
                    }
                }
            } else if provider.canLoadObject(ofClass: String.self) {
                handled = true
                _ = provider.loadObject(ofClass: String.self) { text, _ in
                    guard let text else { return }
                    Task { @MainActor in
                        if let p = PendingAdd.fromText(text) { present(p) }
                        else { state.toasts.show("That text isn't a playlist link.", symbol: "exclamationmark.triangle", kind: .warning) }
                    }
                }
            }
        }
        return handled
    }

    /// `streamsetu://…` links (also reachable from Shortcuts' "Open URL") and playlist files opened with StreamSetu.
    private func handleOpen(_ url: URL) {
        switch container.appLock.disposition(for: url) {        // nothing a link or a file asks for happens behind the lock
        case .runNow: break
        case .holdUntilUnlocked: container.appLock.hold(url); return
        case .drop: return
        }
        if url.isFileURL, LocalMedia.isVideo(url.lastPathComponent) { FilesPlayer.open(url, container: container); return }
        if url.isFileURL {
            if let p = PendingAdd.fromFile(url) { present(p) } else { state.toasts.show("StreamSetu can't open that kind of file.", symbol: "exclamationmark.triangle", kind: .warning) }
            return
        }
        if MusicAutomation.handle(url) { return }
        guard let link = DeepLink.parse(url) else { state.toasts.show("That link isn't one StreamSetu understands.", symbol: "link.badge.plus", kind: .warning); return }
        let playback = container.playback
        switch link {
        case .addPlaylist(let address, let name): present(.address(address, name: name))
        case .openTab(let tab): router.navigate(tab)
        case .openService(let service): services.select(service)          // refused where the platform or profile does not allow it
        case .search(let q): router.searchQuery = q; search.term = q; search.schedule()
        case .sleep(let m): playback.startSleepTimer(minutes: m); state.toasts.show("Sleep timer set for \(m) minutes.", symbol: "moon.zzz")
        case .remote(let c):
            switch c {
            case .pause: playback.pause()
            case .resume: playback.resume()
            case .stop: playback.stop()
            case .next: playback.isLive ? playback.nextChannel() : playback.playNextEpisode()
            case .previous: playback.isLive ? playback.previousChannelInList() : playback.seek(to: 0)
            case .last: playback.lastChannel()
            }
        case .playChannel(let name): playChannel(named: name)
        case .playMovie(let title): playMovie(titled: title)
        case .findSeries(let title): router.navigate(.series); router.searchQuery = title; search.term = title; search.schedule()
        case .atlas(let id): _ = AtlasOpener.open(id, container: container, router: router, state: state)
        case .music(let target): if services.selectMusic() { Task { await music.openLink(target) } }
        }
    }

    private func playMovie(titled title: String) {
        let sid = state.activeSourceID, c = container
        Task { @MainActor in
            let found = await Task.detached { () -> Movie? in
                let list = (try? c.catalog.movies(VODQuery(sourceID: sid, search: title, limit: 50))) ?? []
                let wanted = MetadataNormalizer.normalize(title)
                return list.first(where: { MetadataNormalizer.normalize($0.title) == wanted }) ?? list.first
            }.value
            if let movie = found { c.playback.play(movie: movie) }
            else { state.toasts.show("No movie named “\(title)”.", symbol: "magnifyingglass", kind: .warning) }
        }
    }

    private func playChannel(named name: String) {
        let sid = state.activeSourceID, c = container
        Task { @MainActor in
            let found = await Task.detached { () -> (Channel, [Channel])? in
                let list = (try? c.catalog.channels(ChannelQuery(sourceID: sid, search: name, collapseVariants: true, limit: 200))) ?? []
                let wanted = MetadataNormalizer.normalize(name)
                guard let best = list.first(where: { MetadataNormalizer.normalize($0.name) == wanted }) ?? list.first else { return nil }
                return (best, list)
            }.value
            if let (channel, queue) = found { c.playback.play(channel: channel, queue: queue); router.navigate(.liveTV) }
            else { state.toasts.show("No channel named “\(name)”.", symbol: "magnifyingglass", kind: .warning) }
        }
    }

    /// Forgets remembered folders of playlists that are gone or not in view.
    private func pruneFolderSelections() {
        router.pruneFolderSelections(scope: state.activeSourceID, validSources: Set(state.sources.filter(\.enabled).map(\.id)))
    }

    // MARK: sidebar

    private var sidebar: some View {
        let tab = router.tab
        let vs = SidebarViewState(
            title: tab.title,
            pinned: SidebarModel.pinned(for: tab),
            folders: state.folderEntries(for: tab),
            selection: router.selection,
            collapsed: router.sidebarCollapsed,
            playlistName: state.libraryName,
            playlists: (state.canCombinePlaylists ? [PlaylistEntry(id: AppState.allPlaylistsID, name: Localized.string("All Playlists"))] : []) + state.sources.filter(\.enabled).map { PlaylistEntry(id: $0.id, name: $0.name) },
            activePlaylistID: state.showsAllPlaylists ? AppState.allPlaylistsID : state.activeSourceID,
            playlistMenuOpen: router.playlistMenuOpen,
            folderSectionTitle: tab == .liveTV || tab == .guide ? "Groups" : "Folders",
            revealToken: router.folderReveal)
        return ReddySidebar(state: vs, folderQuery: $folderQuery,
                            onSelect: { router.select($0) },
                            onToggleCollapse: { router.closeMenus(); withAnimation(.smooth(duration: 0.28)) { router.sidebarCollapsed.toggle() } },
                            onTogglePlaylistMenu: { router.accountMenuOpen = false; router.playlistMenuOpen.toggle() },
                            onSwitchPlaylist: { router.playlistMenuOpen = false; if $0 == AppState.allPlaylistsID { state.switchToAllPlaylists() } else { state.switchPlaylist($0) } },
                            onAddPlaylist: { router.playlistMenuOpen = false; router.modal = .addPlaylist },
                            onRemovePlaylist: { id in router.playlistMenuOpen = false; removing = state.sources.first { $0.id == id } },
                            onRefreshPlaylist: { id in router.playlistMenuOpen = false; refreshLibrary(id == AppState.allPlaylistsID ? nil : id) },
                            onReorder: { state.reorderFolders(tab: tab, entryIDs: $0) },
                            onHideFolder: { state.hideFolder($0) },
                            lockedFolderIDs: container.parental.lockedCategoryIDs,
                            parentalAvailable: container.parental.canChangeFolderLocks,
                            onLockFolder: { id, locked in
                                router.closeMenus()
                                if locked || container.parental.isUnlocked { container.parental.setFolder(id, locked: locked) }
                                else { pendingUnlockFolder = id; router.modal = .unlockRestricted }   // the unlock is done once the PIN has been accepted
                            })
            .zIndex(2)
    }

    private var initials: String {
        let n = container.profiles.isShared ? container.profiles.active.name : (state.libraryName ?? "R")
        return String(n.prefix(2)).uppercased()
    }

    // MARK: overlays

    @ViewBuilder private var overlays: some View {
        @Bindable var router = router
        if router.accountMenuOpen {
            Color.clear.contentShape(Rectangle()).onTapGesture { router.closeMenus() }
                .zIndex(2)
        }
        if router.accountMenuOpen {
            VStack { HStack { Spacer(); ReddyAccountMenu(name: state.libraryName ?? "StreamSetu",
                                                         onChannelManager: { router.closeMenus(); router.modal = .channelManager },
                                                         onAbout: { router.closeMenus(); router.modal = .about },
                                                         restricted: container.parental.canChangeFolderLocks ? (container.parental.isUnlocked ? .unlocked : .locked) : nil,
                                                         onRestricted: { router.closeMenus(); if container.parental.isUnlocked { container.parental.lockNow() } else { router.modal = .unlockRestricted } },
                                                         profiles: container.profiles.profiles, activeProfileID: container.profiles.activeID, canAddProfile: container.profiles.canAdd,
                                                         onPickProfile: { p in
                                                             router.closeMenus()
                                                             if container.profiles.switchTo(p.id) == .needsPIN { switchingProfile = true }     // the picker asks for the PIN
                                                         },
                                                         onAddProfile: { router.closeMenus(); addingProfile = true }) }.padding(.trailing, 14); Spacer() }
                .padding(.top, LayoutTokens.headerHeight - 4).zIndex(4).transition(.opacity)
        }
        Color.clear.frame(width: 0, height: 0).sheet(isPresented: $addingProfile) { AddProfileSheet(service: container.profiles) }
        if switchingProfile { ProfilePicker(service: container.profiles) { withAnimation(.easeOut(duration: 0.3)) { switchingProfile = false } }.zIndex(12) }
        if let m = router.movie { scrim { router.closeDetail() } ; TitleDialogHost { MovieDetailView(movie: m).id(m.id).atlasScreen("screen.title.movie") }.transition(TitleDialogMotion.transition).zIndex(6) }
        if let s = router.series { scrim { router.closeDetail() } ; TitleDialogHost { SeriesDetailView(series: s).id(s.id).atlasScreen("screen.title.series") }.transition(TitleDialogMotion.transition).zIndex(6) }
        if let modal = router.modal { modalView(modal) }
        if podcasts.player.panelOpen, podcasts.player.current != nil {
            scrim { podcasts.player.panelOpen = false }
            ReddyDialog(title: "Now Playing", width: 900, onClose: { podcasts.player.panelOpen = false }) { PodcastNowPlayingPanel(hub: podcasts) }
                .zIndex(8).transition(.opacity.combined(with: .scale(scale: 0.98)))
        }
        if PlayerSurfaceModel.showsExpanded(container.playback.primarySurface), !container.playback.wantsPlayerWindow { scrim { container.playback.isExpanded = false }; expandedPlayer.zIndex(8) }
    }

    /// While the playlist menu is open, a click anywhere beside the sidebar and below the top bar closes it; the menu itself is left alone.
    @ViewBuilder private func playlistClickAway(_ menu: Anchor<CGRect>?) -> some View {
        if router.playlistMenuOpen {
            GeometryReader { g in
                Color.clear
                    .contentShape(PlaylistClickAwayShape(top: LayoutTokens.headerHeight, leading: ReddySidebar.sidebarWidth(collapsed: router.sidebarCollapsed), menu: menu.map { g[$0] }), eoFill: true)
                    .onTapGesture { router.closeMenus() }
            }
        }
    }

    private func scrim(_ close: @escaping () -> Void) -> some View {
        Color.black.opacity(0.55).ignoresSafeArea().contentShape(Rectangle()).onTapGesture(perform: close).zIndex(5)
    }

    @ViewBuilder private func modalView(_ modal: ModalRoute) -> some View {
        scrim { router.modal = nil }
        Group {
            switch modal {
            case .playlists: PlaylistManager().atlasScreen("screen.playlists")
            case .addPlaylist: AddPlaylistDialog()
            case .about: AboutDialog()
            case .unlockRestricted: UnlockDialog()
            case .channelManager: ReddyDialog(title: "Channel manager", width: 940, onClose: { router.modal = nil }) { ChannelCommandCenterView().atlasScreen("screen.settings.channelManager").frame(height: 640) }
            case .moviesManager: ReddyDialog(title: "Movies manager", width: 940, onClose: { router.modal = nil }) { TitleManagerView(kind: .movie).atlasScreen("screen.settings.moviesManager").frame(height: 640) }
            case .seriesManager: ReddyDialog(title: "Series manager", width: 940, onClose: { router.modal = nil }) { TitleManagerView(kind: .series).atlasScreen("screen.settings.seriesManager").frame(height: 640) }
            }
        }
        .zIndex(7).transition(.opacity.combined(with: .scale(scale: 0.98)))
    }

    private var expandedPlayer: some View {
        let p = container.playback
        return ReddyDialog(title: "Now Playing", width: 880, onClose: { p.isExpanded = false }) {
            ZStack {
                Color.black
                VideoSurface(playback: p, owner: .expanded)
                PlayerControlsOverlay(playback: p, program: program, nextProgram: nextProgram,
                                      onToggleFullscreen: { p.isFullscreen = true }, onChannelList: nil)
            }
            .atlas("control.player.expanded")
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .transition(.opacity)
    }

    // MARK: behaviour

    private func openPlayingItem(_ p: PlaybackCoordinator) {
        guard let req = p.current else { return }
        let c = container
        switch req.kind {
        case .movie: if let m = try? c.catalog.movie(id: req.itemID) { router.open(movie: m) } else { p.isExpanded = true }
        case .episode, .series:
            let sid = req.seriesID ?? req.itemID
            if let s = try? c.catalog.seriesItem(id: sid) { router.open(series: s) }
        default: p.isExpanded = true
        }
    }

    /// The name of the screen, for the assistant.
    private var assistantScreenName: String {
        if router.isSearching { return "Search results" }
        if router.movie != nil { return "A movie's page" }
        if router.series != nil { return "A series' page" }
        switch router.selection { case .shortcut(let sc): return router.tab.title + ": " + sc.title; case .folder: return router.tab.title + ": a folder" }
    }

    private func setQuery(_ q: String) {
        router.searchQuery = q
        search.term = q
        search.schedule()
    }

    /// What the top bar's pinned items and Services list read and call. Every choice goes through `services.select`, the one capability gate.
    private var servicesNav: ServicesNavigationBinding {
        ServicesNavigationBinding(
            listed: services.services,
            pinned: servicePrefs.pinned, recents: servicePrefs.recents, active: services.activeService,
            availability: { hosts.registry.definition(for: $0)?.availability ?? .registered },
            select: { id in
                guard services.select(id) else { return }
                servicePrefs.noteOpened(id); servicePrefs.save(); router.closeMenus()
            },
            togglePin: { id in
                if servicePrefs.isPinned(id) { servicePrefs.unpin(id) } else { servicePrefs.pin(id) }
                servicePrefs.save(); NotificationCenter.default.post(name: StreamingServicesSettingsModel.preferencesDidChange, object: nil)
            },
            move: { id, i in servicePrefs.move(id, to: i); servicePrefs.save() },
            canReload: { id in services.activeService == id && hosts.model(for: id) != nil },
            reload: { id in if services.activeService == id { hosts.model(for: id)?.reload() } },
            canClearData: { id in hosts.registry.definition(for: id)?.presentation == .embedded },
            clearData: { id in
                guard let def = hosts.registry.definition(for: id) else { return }
                Task { await ServiceDataClearing.confirmAndClear(id, name: def.displayName, hosts: hosts) }
            },
            tabModes: tabModes,
            setTabMode: { tab, mode in var m = tabModes; m.set(mode, for: tab); tabModes = m; m.save() },
            podcastsAvailable: services.podcastsAllowed,
            musicAvailable: services.musicAllowed,
            playing: hosts.backgroundPlayingIDs)
    }

    private var topBar: some View {
        @Bindable var router = router
        return ReddyTopBar(state: TopBarState(tab: router.tab, initials: initials, accountMenuOpen: router.accountMenuOpen, width: width,
                                               destination: services.active, services: [], servicesDisabled: services.isBlocked,
                                               showsServicesMenu: true, servicesNav: servicesNav, appReduceMotion: container.settings.reduceMotion, askEnabled: AssistantFeature.isOn && !container.parental.kidsMode),
            query: Binding(get: { router.searchQuery }, set: { setQuery($0) }),
            focusToken: router.topSearchFocus,
            titleOpen: router.movie != nil || router.series != nil,
            onSubmit: { submitSearch() },
            onSubmitMode: { submitSearch($0) },
            onResultsFocus: { router.searchResultsFocus += 1 },
            loadRecents: { let c = container; return await Task.detached { c.search.recent() }.value },
            onRemoveRecent: { t in let c = container; Task.detached { c.search.forget(t) } },
            onClearRecents: { let c = container; Task.detached { c.search.clearHistory() } },
            onLeave: { t in
                let q = t.trimmingCharacters(in: .whitespaces)
                if search.searched, !search.visible.isEmpty, !q.isEmpty { remember(q) }
            },
            onAsk: { askSetu($0) },
            onSelectTab: { router.navigate($0) },
            onTabAction: { tab, action in tabAction(tab, action) },
            onToggleAccount: { router.playlistMenuOpen = false; router.accountMenuOpen.toggle() },
            onSelectService: { servicesNav.select($0) },
            onSelectStreamSetu: { services.returnToStreamSetu() },
            onSelectMusic: { if services.selectMusic() { router.closeMenus() } })
    }

    private var searchResultsPage: some View {
        SearchResultsPage(model: search, focusToken: router.searchResultsFocus, isFavorite: { TitleMarksStore.shared.marks(for: $0, state: state, queue: nil).values.isFavorite }, onActivate: activate,
                          onAsk: { askSetu($0) }, onOpenAtlas: { openAtlas($0) }, onShowAtlas: { showAtlas($0) })
            .atlasScreen("screen.searchResults")
    }

    /// Return in the top search. A row the person highlighted always opens (a song called "How Deep Is Your Love" is never swallowed). With no row highlighted, `SearchIntent` picks the default: a question or
    /// request goes to Setu; anything else opens the best library result, then the best screen or setting, then (not in a kids profile) Setu. Shift+Return forces Setu, Option+Return forces a plain search.
    private func submitSearch(_ mode: SearchIntent.ReturnMode = .automatic) {
        let q = router.searchQuery.trimmingCharacters(in: .whitespaces)
        let kids = container.parental.kidsMode
        let action = SearchIntent.returnAction(query: q, mode: mode, hasHighlightedRow: search.userHighlighted && search.selected != nil)
        SetuRouterLog.searchReturn(query: q, mode: String(describing: mode), action: String(describing: action), kids: kids)
        switch action {
        case .nothing: return
        case .openHighlighted: if let r = search.selected { activate(r) }; return
        case .ask: if !kids, AssistantFeature.isOn { askSetu(q); return }
        case .search: break
        }
        if let r = search.selected ?? search.visible.first { activate(r); return }
        if search.searched, !q.isEmpty { remember(q) }
        guard search.searched, !q.isEmpty else { return }
        if let row = AtlasPaletteSource.rows(for: q, engine: Atlas.engine, platform: .mac, appStore: AtlasAssistant.appStore, limit: 1).first { row.canOpen ? openAtlas(row.id) : showAtlas(row.id); return }
        if !kids, AssistantFeature.isOn, mode != .forceSearch { askSetu(q) }
    }

    /// Refreshes the library of one playlist (nil: every playlist that is on) and says so; the guide too when asked for it.
    private func refreshLibrary(_ id: UUID?, guide: Bool = false) {
        let targets = id.map { [$0] } ?? state.sources.filter(\.enabled).map(\.id)
        guard !targets.isEmpty else { state.toasts.show("Add a playlist first", symbol: "exclamationmark.circle", kind: .info); return }
        for t in targets { state.sync(t, forceGuide: guide) }
        state.toasts.show(guide ? "Refreshing the TV guide…" : "Refreshing your library…", symbol: "arrow.clockwise", kind: .info)
    }

    /// What the right-click menu of a main tab asks for: refresh the library or the guide, or open the tab's manager.
    private func tabAction(_ tab: AppTab, _ action: TopBarTabAction) {
        switch action {
        case .refreshLibrary: refreshLibrary(nil)
        case .refreshGuide: refreshLibrary(nil, guide: true)
        case .manage:
            switch tab {
            case .movies: router.modal = .moviesManager
            case .series: router.modal = .seriesManager
            default: router.modal = .channelManager
            }
        }
    }

    private func askSetu(_ q: String) {
        router.clearSearch(); search.clear()
        AssistantLauncher.shared.ask(q.trimmingCharacters(in: .whitespaces))
    }

    private func openAtlas(_ id: String) {
        router.clearSearch(); search.clear()
        _ = AtlasOpener.open(id, container: container, router: router, state: state)
    }

    /// Opens the screen the entry lives on, then points at it.
    private func showAtlas(_ id: String) {
        router.clearSearch(); search.clear()
        guard ShowMeController.shared.start(entryID: id) else { return }
        ShowMeController.shared.openCurrentScreen()
    }

    /// Keeps a search that found something, so the empty box can offer it again.
    private func remember(_ term: String) {
        let c = container
        Task.detached { c.search.commit(term) }
    }

    private func activate(_ result: SearchResult) {
        remember(router.searchQuery)
        router.clearSearch(); search.clear()
        SearchActions.perform(result, container: container, router: router, state: state)
    }

    /// Runs every minute while the window is open: nothing is written when nothing changed, so an idle minute redraws nothing.
    private func loadProgram(_ playback: PlaybackCoordinator) async {
        guard let id = playback.currentChannel?.id else {
            if program != nil { program = nil }
            if nextProgram != nil { nextProgram = nil }
            return
        }
        let list = await Task.detached { [container] in (try? container.epgRepo.nowNext(channelIDs: [id], at: Date()))?[id] ?? [] }.value
        let now = list.first { $0.isLive() }, next = list.first { $0.start > Date() }
        if program != now { program = now }
        if nextProgram != next { nextProgram = next }
    }

    /// Plain-key shortcuts. Only called when the user is not typing in a text field (see PlayerKeyMonitor).
    private func handleKey(_ event: NSEvent, _ playback: PlaybackCoordinator) -> Bool {
        if container.appLock.isLocked { return false }          // locked: the keys do nothing (and are not swallowed)
        if let w = event.window, let main = NSApp.mainWindow, w !== main, services.activeService != nil { return false }          // a popover or panel over a service owns its own keys
        if event.keyCode == 53 {                               // Esc closes the topmost layer first (the popup sits above everything else)
            if podcasts.player.panelOpen { podcasts.player.panelOpen = false; return true }
            if playback.isExpanded && !playback.isFullscreen { playback.isExpanded = false; return true }
            if router.isSearching { router.clearSearch(); search.clear(); return true }
            if router.modal != nil { router.modal = nil; return true }
            if router.movie != nil || router.series != nil { router.closeDetail(); return true }
            if router.accountMenuOpen || router.playlistMenuOpen { router.closeMenus(); return true }
        }
        let ctx = PlayerShortcutContext(hasPlayback: playback.current != nil, isFullscreen: playback.isFullscreen, isLive: playback.isLive, switcherOpen: playback.showChannelSwitcher, numberEntryActive: !playback.numberEntry.isEmpty, isExpanded: playback.isExpanded)
        if ServiceKeyRouting.bypassesNativeKeys(serviceActive: services.activeService != nil, popupPlayerUp: playback.isExpanded) { return false }          // plain keys belong to the service's page, unless the popup player is up over it
        guard let command = PlayerShortcuts.resolve(keyCode: event.keyCode, characters: event.charactersIgnoringModifiers, ctx) else { return false }
        switch command {
        case .togglePause: playback.togglePause()
        case .toggleFullscreen: playback.isFullscreen.toggle()
        case .toggleMute: playback.isMuted.toggle()
        case .exitFullscreen: playback.isFullscreen = false
        case .seek(let d): playback.seek(by: d)
        case .adjustVolume(let d): playback.isMuted = false; playback.volume = min(1, max(0, playback.volume + d))
        case .channelUp: playback.previousChannelInList()
        case .channelDown: playback.nextChannel()
        case .digit(let d): playback.appendDigit(d)
        case .numberCommit: playback.commitNumberEntry()
        case .numberCancel: playback.cancelNumberEntry()
        case .toggleSwitcher: playback.toggleChannelSwitcher()
        case .closeSwitcher: playback.closeChannelSwitcher()
        case .switcherCommit: playback.commitChannelSwitcher()
        case .switcherMove(let d): playback.moveChannelSwitcher(by: d)
        }
        return true
    }
}

/// Where plain keys (Space, arrows, letters, Escape) go. Esc first closes a native layer that is open (popup, search, dialog, menu); every other plain key goes to the web page while a service shows, so typing, Space, arrows and the page's own full-screen exit work. Keys with Command are menu commands and are never seen here.
enum ServiceKeyRouting {
    static func bypassesNativeKeys(serviceActive: Bool, popupPlayerUp: Bool) -> Bool { serviceActive && !popupPlayerUp }
}

/// What must happen around an outside service, as plain functions so each rule is tested without a window.
@MainActor enum ServiceGuardActions {
    /// A service was selected: dialogs and sheets that would stay over it close, the popup player goes back to its bar, full screen ends, and the app's own player pauses (it is not resumed by itself).
    static func serviceEntered(router: AppRouter, collapsePlayer: () -> Void, pausePlayer: () -> Void) {
        router.closeDetail(); router.modal = nil; router.closeMenus()
        collapsePlayer(); pausePlayer()
    }
    // Changed: `playerStarted` is gone. The native player claims the audio itself, before it starts (`PlaybackCoordinator.claimAudio`); no view polls for it.
    /// A Kids profile, the lock or a block came on: back to StreamSetu and the service's media stops.
    static func leave(services: ServiceNavigation, pauseServiceMedia: () -> Void) { services.returnToStreamSetu(); pauseServiceMedia() }
    /// The person began a search: back to StreamSetu's results. A playing service is not stopped by that (media stops only when something else starts).
    static func searchStarted(services: ServiceNavigation) { services.returnToStreamSetu() }
}

/// Finishes an Unlock Folder that waited for the PIN: when restricted content becomes unlocked the folder is unlocked, once. Cancelling the PIN drops the request.
private struct PendingFolderUnlock: View {
    let parental: ParentalControls
    @Binding var pending: String?
    var body: some View {
        Color.clear.onChange(of: parental.isUnlocked) { _, unlocked in
            guard let id = pending else { return }
            pending = nil
            if unlocked { parental.setFolder(id, locked: false) }
        }
    }
}

/// A folder that was hidden or emptied must not stay selected.
private struct StaleFolderGuard: View {
    let state: AppState
    let router: AppRouter
    var body: some View {
        Color.clear.onChange(of: state.folders) { _, f in router.resetStaleFolderSelections(folders: f) }
    }
}

/// Keeps an outside service from running where it should not.
private struct ServiceGuards: View {
    let services: ServiceNavigation
    let hosts: ServiceHostRegistry
    let router: AppRouter
    let playback: PlaybackCoordinator
    let lock: AppLock
    let podcast: PodcastPlayer
    /// Read when a rule fires, so Music is not built just to watch for these changes.
    let music: () -> MusicHub
    var profileID: String? = nil
    var body: some View {
        Color.clear
            .onChange(of: services.podcastsAllowed) { _, allowed in if !allowed { podcast.close() } }
            .onChange(of: lock.isLocked) { _, locked in if locked { podcast.close() } }
            .onChange(of: services.musicAllowed) { _, allowed in if allowed { music().resumeAfterGate() } else { music().shutDown() } }
            .onChange(of: lock.isLocked) { _, locked in if locked { music().shutDown() } else if services.musicAllowed { music().resumeAfterGate() } }
            .onChange(of: services.isBlocked) { _, blocked in if blocked { ServiceGuardActions.leave(services: services, pauseServiceMedia: { hosts.safetyStop(.blocked) }) } }
            .onChange(of: profileID) { _, _ in hosts.safetyStop(.profileSwitched) }          // another profile never inherits a playing service
            .onChange(of: lock.isLocked) { _, locked in if locked { ServiceGuardActions.leave(services: services, pauseServiceMedia: { hosts.safetyStop(.locked) }) } }
            // typing in the top search shows native results, so the app returns to StreamSetu first: the selected item and the content always agree
            .onChange(of: router.isSearching) { _, searching in if searching, services.activeService != nil { ServiceGuardActions.searchStarted(services: services) } }
            // Music and Podcasts are not "services", so every way in (top bar, ⌘7, ⌘8, a link, Setu) is caught here: nothing of the native screens stays open over them.
            .onChange(of: services.active) { _, now in
                if now == .music { router.closeDetail(); router.modal = nil; router.closeMenus() }
            }
            .onChange(of: services.activeService) { _, now in
                // no pause on a switch: a service keeps playing in the background and stops only when something else starts. Only the native video player yields.
                if now != nil { ServiceGuardActions.serviceEntered(router: router, collapsePlayer: { playback.isExpanded = false; playback.isFullscreen = false }, pausePlayer: { if playback.isActive { playback.pause() } }) }
            }
    }
}

/// What follows from the set of playlists changing: folders of a playlist that is gone or off are forgotten, and the "Remove…" confirmation from the playlist menu.
private struct PlaylistScopeEffects: ViewModifier {
    let state: AppState
    let router: AppRouter
    @Binding var removing: PlaylistSource?

    func body(content: Content) -> some View {
        content
            .onChange(of: state.sources.filter(\.enabled).map(\.id)) { _, ids in router.pruneFolderSelections(scope: state.activeSourceID, validSources: Set(ids)) }
            .confirmationDialog("Remove \(removing?.name ?? "playlist")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { p in
                Button("Remove Playlist and Its Data", role: .destructive) { state.removePlaylist(p.id) }.atlas("screen.playlists")
            } message: { _ in Text("Its channels, movies, series, favorites and history are removed from this Mac. The provider's account is not affected.") }
    }
}

/// Starts Music once the opening is gone (at most ten seconds), or at once when the person goes to it. Its own modifier: added to MainShell's long
/// chain of modifiers, it made that expression too large for the compiler to type-check.
private struct MusicStartup: ViewModifier {
    let showingMusic: Bool
    let start: () -> Void
    func body(content: Content) -> some View {
        content
            .onChange(of: showingMusic) { _, now in if now { start() } }
            .task {
                for _ in 0..<100 where OpeningCoordinator.shared.isVisible { try? await Task.sleep(nanoseconds: 100_000_000) }
                if !MusicHub.sharedExists { await MusicLibrary.preload(directory: MusicHub.supportDirectory) }          // decode the library off main first
                if !Task.isCancelled { start() }
                MusicJSONPreload.discardAll()          // whatever the library did not take is not kept
            }
    }
}

