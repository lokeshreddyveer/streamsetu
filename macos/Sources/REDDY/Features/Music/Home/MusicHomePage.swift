import SwiftUI

/// Listen Now: a personal front page, top to bottom: greeting with Refresh and quick actions, Continue listening, one hero, Made for you, New for you, On
/// repeat, Rediscover, Artists you love, Because you play X, the films-and-people block, a real top-tracks list, and Explore more. A new listener gets a
/// welcome card instead (no charts: those live in Explore). A section with fewer than three good items is not there. Nothing here is labelled by country.
/// The feed is composed off the main thread (`HomeEngine`, `MusicHomeFeedModel`) and the last one is painted at once; nothing is composed in `body`.
struct MusicHomePage: View {
    let hub: MusicHub
    private let model = MusicHomeFeedModel.shared
    @Environment(\.musicLayoutClass) private var layoutClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showImport = false

    var body: some View {
        let spec = MusicHomeLayout.spec(for: layoutClass)
        MusicScreen(title: Localized.string("Listen Now"), trailing: { EmptyView() }, content: {
            // lazy: a section is built when it nears the screen
            LazyVStack(alignment: .leading, spacing: spec.sectionGap) {
                MusicHomeHeader(hub: hub, refreshing: model.refreshing, onRefresh: refresh)
                if let feed = model.feed { loaded(feed) } else { skeleton }
            }
        })
        .sheet(isPresented: $showImport) {
            MusicImportPage(hub: hub, onClose: { showImport = false }).frame(minWidth: 560, minHeight: 520).atlasScreen("screen.music.import")
        }
        .task {
            let refresh = hub.userRefreshToken != model.handledRefreshToken
            model.handledRefreshToken = hub.userRefreshToken
            // Composing the first feed takes a while on a slow network; it carries on if the person leaves the page (the result and the caches are kept).
            let work = Task { await model.open(hub: hub, refresh: refresh) }
            await work.value
        }
        .task(id: model.feed == nil) {
            // After a reset or a wipe the feed is gone while this page is still on screen: compose it again instead of leaving the skeleton.
            if model.feed == nil { Task { await model.open(hub: hub, refresh: false) } }
        }
        .task(id: hub.library.blacklist.count) { if model.feed != nil { model.refreshContinue(hub: hub) } }
        // Locked or unlocked, another language or source, or a first like, follow or import while on screen: a feed that no longer fits is made again
        // (one that fits stays as it is). Its own task, so a later change does not cancel the compose half way.
        .task(id: feedInputs) { Task { await model.reconcile(hub: hub) } }
        .task(id: hub.library.historyRevision) { model.refreshContinue(hub: hub) }
        .task(id: hub.player.current?.uid) { model.refreshContinue(hub: hub) }
    }

    private var feedInputs: String {
        "\(hub.gated)|\(hub.networkRevision)|\(MusicNetwork.watch.isOnline)|\(hub.library.likedRevision)|\(hub.library.playlistsRevision)|\(hub.library.followedRevision)|\(Localized.activeCode)|\(hub.registry.feedSources)|\(Self.playsWatched(newUser: model.feed?.mode == .newUser, revision: hub.library.historyRevision))"
    }

    /// A welcome page also ends with the first plays, so the play log is watched while it is shown (not otherwise: a play must not rebuild a full page).
    nonisolated static func playsWatched(newUser: Bool, revision: Int) -> Int { newUser ? revision : -1 }

    private func refresh() {
        MusicDebugLog.log("home", "refresh button tapped")
        Task { await model.open(hub: hub, refresh: true) }
    }

    // MARK: the page

    /// The feed as shown now: what the person hid, and any song marked Never Play after the feed was made, leave at once (not at the next compose).
    private func visible(_ composed: HomeFeed) -> HomeFeed {
        HomeFeed.rendered(
            MusicHiddenRecommendations.shared.set.filter(composed),
            trackBlocked: { hub.library.isBlacklisted($0) },
            artistBlocked: { hub.library.isBlacklisted(artist: $0) },
            // The person's own playlists are shown as they are now: a renamed one under its name, a deleted or emptied one not at all.
            localPlaylist: { id in
                guard let p = hub.library.playlist(id: id), !p.tracks.isEmpty else { return nil }
                return HomeItem.make(p, count: Localized.plural(p.tracks.count, one: "%@ song", other: "%@ songs"))
            })
    }

    @ViewBuilder private func loaded(_ composed: HomeFeed) -> some View {
        let feed = visible(composed)
        // What is drawn, and in what order, is decided by `MusicHomeRowPlan` (a pure function the tests read too); this only turns each row into its view.
        // the films and people block weighs the shelves it really draws; while it loads it holds the space of one
        let drawn = MusicConnectedHomeBlock.shown(MusicConnectedHomeBlock.withoutHidden(model.graph, hidden: MusicHiddenRecommendations.shared.set)).count
        let graphShelves = drawn > 0 ? drawn : ((model.graphPhase == .loading || model.graphPhase == .idle) && !hub.gated ? 1 : 0)
        let rows = MusicHomeRowPlan.rows(for: feed, continueCount: model.continueItems.count, graphShelves: graphShelves)
        ForEach(rows.filter { $0.kind.isLead }) { row in rowView(row, feed) }
        Group {
            ForEach(rows.filter { !$0.kind.isLead }) { row in rowView(row, feed) }
        }
        // a refresh dims the page a little while the new feed is composed; the layout does not change, so the scroll position stays
        .opacity(model.refreshing ? 0.55 : 1)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: model.refreshing)
    }

    @ViewBuilder private func rowView(_ row: MusicHomeRow, _ feed: HomeFeed) -> some View {
        switch row.kind {
        case .note: if let note = note(for: feed.mode) { MusicHomeNote(symbol: note.symbol, text: note.text) }
        case .welcome: MusicHomeWelcomeCard(hub: hub, onImport: { showImport = true })
        case .continueListening: MusicHomeContinue(items: model.continueItems, hub: hub)
        case .hero: if let hero = feed.hero { MusicHomeHeroCard(hero: hero, hub: hub).id(hero.id) }
        case .graph: MusicConnectedHomeBlock(hub: hub, model: model)
        case .quickPicks: if let section = feed.sections.first(where: { $0.id == row.sectionID }) { MusicHomeQuickPicks(section: section, hub: hub) }
        case .shelf: if let section = feed.sections.first(where: { $0.id == row.sectionID }) { MusicHomeShelf(section: section, hub: hub) }
        case .topTracks: MusicHomeTopTracks(tracks: feed.topTracks, hub: hub)
        case .exploreMore: MusicHomeExploreMore(hub: hub)
        }
    }

    /// The first run with nothing saved: the hero and two shelves at their final size.
    private var skeleton: some View {
        VStack(alignment: .leading, spacing: MusicHomeLayout.spec(for: layoutClass).sectionGap) {
            MusicHomeHeroSkeleton()
            MusicHomeShelfSkeleton()
            MusicHomeShelfSkeleton()
        }
    }

    private func note(for mode: HomeFeed.Mode) -> (symbol: String, text: String)? {
        switch mode {
        case .offline: ("wifi.slash", Localized.string("You are offline. Showing what is on this Mac."))
        case .gated: ("lock", Localized.string("Playback is paused for this profile. Showing your library."))
        default: nil
        }
    }
}

/// A calm one-line note under the greeting (offline, paused).
struct MusicHomeNote: View {
    let symbol: String
    let text: String
    var body: some View {
        Label { Text(verbatim: text).musicText(.body) } icon: { Image(systemName: symbol) }
            .foregroundStyle(ColorTokens.textSecondary)
            .padding(.horizontal, MusicSpace.md).padding(.vertical, MusicSpace.xs)
            .background(ColorTokens.elevated, in: Capsule())
            .accessibilityElement(children: .combine)
    }
}
