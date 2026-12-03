import SwiftUI
import AppKit

/// The Explore page: four tabs (Discover, Charts, Browse, Worldwide), a country pill, a language pill, a genre pill and a filters pill. Every list shows the source's own ranks; a choice with no list says so and
/// offers other lists only as buttons the person presses. A control appears only when a source that is on supports it for the place chosen.
struct ExploreScreen: View {
    @Bindable var hub: MusicHub
    @State private var model: ExploreModel
    @State private var choice = MusicRegionChoice.shared
    @State private var showAll: Set<String> = []
    @State private var seeAll = MusicExploreSeeAll.shared

    /// The app's screen builds its own model; a snapshot or a test hands one in (with sources of its own).
    init(hub: MusicHub, model: ExploreModel? = nil) { self.hub = hub; _model = State(initialValue: model ?? ExploreModelStore.model(for: hub)) }

    var body: some View {
        // The lazy shelves of Browse open their "See all" page over the screen (as before): the screen stays in the tree beneath it, so its place and what it loaded are kept, and Back uncovers it.
        ZStack {
            screen.opacity(seeAll.section == nil ? 1 : 0).allowsHitTesting(seeAll.section == nil).accessibilityHidden(seeAll.section != nil)
            if let all = seeAll.section { MusicExploreSeeAllPage(section: all, hub: hub) { seeAll.section = nil }.background(ColorTokens.background) }
        }
        .onChange(of: hub.nav.section) { _, s in if s != .explore { seeAll.section = nil } }
        .onChange(of: choice.region) { _, _ in seeAll.section = nil; model.syncRegion() }
    }

    @State private var available: CGFloat = 1_000
    /// With a mouse the system draws a scroll bar that takes room beside the page's content; the fixed header gives up the same room so the two stay in one column.
    @State private var scrollerInset = ExploreScreen.currentScrollerInset()
    @Environment(\.layoutDirection) private var layoutDirection
    static func currentScrollerInset() -> CGFloat { NSScroller.preferredScrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0 }
    @Environment(\.musicTopReserve) private var topReserve

    /// The fixed header sits above the scrolling column, in the same margins as the column; each destination keeps its own scroll place.
    private var screen: some View {
        let frame = MusicPageFrame.resolve(available: available)
        return MusicOverlayHostView(hub: .shared) {
            VStack(spacing: 0) {
                ExploreHeader(model: model, hub: hub).exploreMeasured()
                    .padding(.top, MusicSpace.sm + topReserve)
                    .padding(.horizontal, frame.margin)
                    .frame(maxWidth: MusicLayoutGrid.maxContentWidth + frame.margin * 2, alignment: .leading).frame(maxWidth: .infinity)
                    .padding(layoutDirection == .rightToLeft ? .leading : .trailing, scrollerInset)   // the scroll bar is on the physical right in both directions
                MusicPageColumn(memoryKey: "screen:explore.new:" + model.selection.tab.rawValue + ":" + model.routes.map { String(describing: $0) }.joined(separator: ">")) { content }.id(model.selection.tab.rawValue + ":" + model.routes.map { String(describing: $0) }.joined(separator: ">"))
            }
            .onGeometryChange(for: CGFloat.self) { ($0.size.width / 8).rounded() * 8 } action: { w in if abs(w - available) > 0.5 { available = w } }
        }
        .task { model.reload() }
        #if DEBUG
        .onAppear { ExploreTestDriver.active = model }
        #endif
        .onReceive(NotificationCenter.default.publisher(for: NSScroller.preferredScrollerStyleDidChangeNotification)) { _ in scrollerInset = Self.currentScrollerInset() }
        .onDisappear { model.suspend() }
    }

    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: MusicSpace.lg) {
            if hub.gated {
                MusicEmptyState(glyph: .emptySearch, title: Localized.string("Music is not online right now."), message: Localized.string("Explore comes back when Music is online again."))
            } else if model.capabilities.capabilities.isEmpty && hub.registry.activeMetadata == nil {
                MusicEmptyState(glyph: .emptySearch, title: Localized.string("No music source is switched on"), message: Localized.string("Switch a source on in Settings to browse charts here."),
                                actionTitle: Localized.string("Open Settings")) { hub.nav.select(.settings) }
            } else if let route = model.routes.last {
                ExploreRouteView(model: model, hub: hub, route: route)
            } else {
                switch model.selection.tab {
                case .discover: ExploreDiscoverTab(model: model, hub: hub)
                case .charts: ExploreChartsTab(model: model, hub: hub, showAll: $showAll)
                case .browse: ExploreBrowseTab(model: model, hub: hub)
                case .worldwide: ExploreWorldwideTab(model: model, hub: hub)
                }
            }
        }
        .exploreMeasured()
    }
}

/// Keeps the app's Explore model for as long as the app runs, so that leaving Explore for an Artist, Album, Film or Playlist and pressing Back returns to the page, tab, filters, loaded content and scroll place
/// it was left on (the screen is rebuilt on return; the model is not). A snapshot or a test passes its own model and never touches this.
@MainActor enum ExploreModelStore {
    private static var models: [ObjectIdentifier: ExploreModel] = [:]
    static func model(for hub: MusicHub) -> ExploreModel {
        if let kept = models[ObjectIdentifier(hub)] { return kept }
        let made = ExploreModel(hub: hub)
        models[ObjectIdentifier(hub)] = made
        return made
    }
}
