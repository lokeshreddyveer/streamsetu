import SwiftUI

extension View {
    /// Runs `action` when artwork or details for this title were written down (by the background matcher or by opening the title), so a page already on screen picks them up.
    /// One shared observer serves every tile (see `MetadataLandedHub`); a tile only registers while it is on screen.
    func onMetadataLanded(for id: String, perform action: @escaping () -> Void) -> some View { modifier(MetadataLandedModifier(id: id, action: action)) }

    /// Tells the background matcher these titles are on screen, so they are matched first. Cheap and debounced; only titles without a poster are worth sending.
    func prioritizesArtwork(_ ids: [String]) -> some View { modifier(PrioritizeArtwork(ids: ids)) }
}

private struct MetadataLandedModifier: ViewModifier {
    let id: String
    let action: () -> Void
    @State private var token = UUID()
    func body(content: Content) -> some View {
        content
            .onAppear { MetadataLandedHub.shared.register(id: id, token: token, action: action); MetadataLandedHub.shared.noteActivity() }
            .onDisappear { MetadataLandedHub.shared.unregister(id: id, token: token) }
            .onChange(of: id) { old, new in MetadataLandedHub.shared.unregister(id: old, token: token); MetadataLandedHub.shared.register(id: new, token: token, action: action) }
    }
}

/// The single subscriber to `titleMetadataLanded` for all tiles. It keeps callbacks only for the titles on screen, so an event costs one dictionary lookup per id in it
/// (not one closure, one main-queue hop and one linear search per tile). It also notes when tiles come and go, which is a cheap "the list is being scrolled" signal.
@MainActor final class MetadataLandedHub {
    static let shared = MetadataLandedHub()
    private var handlers: [String: [UUID: () -> Void]] = [:]
    private var observer: NSObjectProtocol?
    private var lastActivity: TimeInterval = -.infinity
    /// Injected in tests.
    var clock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    /// How long after the last tile appeared the list still counts as scrolling.
    var scrollQuietPeriod: TimeInterval = 0.8

    init() {}

    func register(id: String, token: UUID, action: @escaping () -> Void) {
        guard !id.isEmpty else { return }
        handlers[id, default: [:]][token] = action
        startObserving()
    }

    func unregister(id: String, token: UUID) {
        guard var h = handlers[id] else { return }
        h[token] = nil
        handlers[id] = h.isEmpty ? nil : h
    }

    /// Tiles appear and disappear all the time while a list scrolls.
    func noteActivity() { lastActivity = clock() }
    var isScrolling: Bool { clock() - lastActivity < scrollQuietPeriod }

    /// True when a tile showing one of these ids is on screen.
    func hasVisible(anyOf ids: [String]) -> Bool { ids.contains { handlers[$0] != nil } }
    var visibleCount: Int { handlers.count }

    /// Calls the handlers of the tiles showing these ids; ids nobody shows cost one lookup.
    func deliver(_ ids: [String]) {
        for id in ids {
            guard let h = handlers[id] else { continue }
            for action in h.values { action() }
        }
    }

    private func startObserving() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: .titleMetadataLanded, object: nil, queue: .main) { n in
            let ids = TitleMetadataEvent(n).ids
            MainActor.assumeIsolated { MetadataLandedHub.shared.deliver(ids) }
        }
    }
}

/// Posters and ratings the background matcher found after a list was built. Lists are not reloaded when artwork lands (that reloaded every screen, Home's whole mix
/// included, up to every 30 seconds while matching ran): a tile on screen patches itself (`onMetadataLanded`), and a tile that appears later reads its new poster and
/// rating here. Bounded (NSCache evicts under memory pressure); thread-safe.
enum LandedArtwork {
    private nonisolated(unsafe) static let posters: NSCache<NSString, NSString> = { let c = NSCache<NSString, NSString>(); c.countLimit = 20_000; return c }()
    private nonisolated(unsafe) static let ratings: NSCache<NSString, NSNumber> = { let c = NSCache<NSString, NSNumber>(); c.countLimit = 20_000; return c }()
    nonisolated static func poster(for id: String?) -> String? { id.flatMap { posters.object(forKey: $0 as NSString) as String? } }
    nonisolated static func rating(for id: String?) -> Double? { id.flatMap { ratings.object(forKey: $0 as NSString)?.doubleValue } }
    nonisolated static func set(poster: String?, rating: Double?, for id: String) {
        if let poster, !poster.isEmpty { posters.setObject(poster as NSString, forKey: id as NSString) }
        if let rating { ratings.setObject(NSNumber(value: rating), forKey: id as NSString) }
    }
    nonisolated static func removeAll() { posters.removeAllObjects(); ratings.removeAllObjects() }
}

private struct PrioritizeArtwork: ViewModifier {
    let ids: [String]
    @Environment(\.container) private var container
    func body(content: Content) -> some View { content.onAppear { if !ids.isEmpty { container?.artworkMatcher.prioritize(ids) } }.onDisappear { if !ids.isEmpty { container?.artworkMatcher.cancelPriority(ids) } } }
}


// MARK: Go to Cast

extension View {
    /// When "Go to Cast" opened this title's page, the cast row is scrolled to the top of the page once it has its size.
    func castRowFocus(_ itemID: String) -> some View { modifier(CastRowFocus(itemID: itemID)) }
}

private struct CastRowFocus: ViewModifier {
    let itemID: String
    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content.id(CastFocus.rowID)
                .task(id: itemID) {
                    guard CastFocus.consume(itemID) else { return }
                    try? await Task.sleep(nanoseconds: 450_000_000)          // the row is drawn and sized first
                    if !Task.isCancelled { withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(CastFocus.rowID, anchor: .top) } }
                }
        }
    }
}

// MARK: express lane for tiles that are not poster cards (hero, search results, person tiles)

extension View {
    /// A title on screen outside the poster cards: without a poster it is matched first (express lane); with `needsBackdrop`, a title with no backdrop gets match + details at once (the open-title fast path).
    func expressArtwork(_ item: LibraryItem, needsBackdrop: Bool = false) -> some View { modifier(ExpressArtwork(item: item, needsBackdrop: needsBackdrop)) }
}

private struct ExpressArtwork: ViewModifier {
    let item: LibraryItem
    let needsBackdrop: Bool
    @Environment(\.container) private var container
    func body(content: Content) -> some View {
        content
            .onAppear {
                guard let c = container else { return }
                if (item.posterURL ?? "").isEmpty { c.artworkMatcher.prioritize([item.id]) }
                if needsBackdrop, (item.backdropURL ?? "").isEmpty {
                    let cand = MetadataMatchService.Candidate(id: item.id, isSeries: item.isSeries, title: item.title, year: item.year)
                    Task.detached(priority: .userInitiated) { _ = await c.metadata.details(for: cand) }          // match + one details call; stored, and the page or tile refreshes when it lands
                }
            }
            .onDisappear { container?.artworkMatcher.cancelPriority([item.id]) }
    }
}
