import SwiftUI

extension View {
    /// A font size that follows the person's Text Size setting (Settings > Display), like the system's own text styles.
    func appFont(_ size: CGFloat, _ weight: Font.Weight = .regular) -> some View { modifier(ScaledFont(size: size, weight: weight)) }
}

/// Side by side at ordinary text sizes; stacked at the accessibility sizes, so large text gets the full width instead of being squeezed or cut off.
struct ReflowStack<Content: View>: View {
    var alignment: VerticalAlignment = .center
    var spacing: CGFloat = 12
    @ViewBuilder var content: Content
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        if size.isAccessibilitySize { VStack(alignment: .leading, spacing: spacing / 2) { content } }
        else { HStack(alignment: alignment, spacing: spacing) { content } }
    }
}

private struct ScaledFont: ViewModifier {
    @ScaledMetric private var scaled: CGFloat
    let weight: Font.Weight
    init(size: CGFloat, weight: Font.Weight) { _scaled = ScaledMetric(wrappedValue: size, relativeTo: .body); self.weight = weight }
    func body(content: Content) -> some View { content.font(.system(size: scaled, weight: weight)) }
}

extension LibraryItem {
    /// The title as shown on a banner or a detail page: without a "(2026)" in it, since the year is shown beside it.
    var cleanTitle: String {
        DisplayTitle.clean(title)          // the same cleaning the tiles and the artwork search use (never empty)
    }
    /// The provider's rating as a number worth showing, or nil.
    var ratingValue: Double? {
        let r: String? = { switch self { case .movie(let m): m.rating; case .series(let s): s.rating } }()
        return RatingRule.credible(r)          // the ranking's rule: 0, 10, 10.0 and unreadable ratings show no badge
    }
    /// "2025 · Thriller"
    /// The year is left out when the title already carries it, e.g. "Only Me (2026)".
    var detailLine: String { quietLine }
    var titleHasYear: Bool { year.map { title.contains(String($0)) } ?? false }
}

/// The thin "how far you have watched" bar along the bottom of a card.
/// The resume bar of a poster: a fixed fraction when the list knows it, else the title's saved resume point from its own cell (`AppState.partialProgress`).
struct PosterProgressStrip: View {
    let id: String
    let fixed: Double?
    @Environment(AppState.self) private var state
    var body: some View {
        if let shown = fixed ?? state.partialProgress(id), shown > 0 { ProgressStrip(fraction: shown) }
    }
}

struct ProgressStrip: View {
    let fraction: Double
    var body: some View {
        // The bar fills in to how far was watched when the card appears (at once with Reduce Motion).
        EmptyView().modifier(ProgressFillIn(fraction: fraction) { shown in
            AnyView(GeometryReader { g in
                Rectangle().fill(.black.opacity(0.5)).overlay(alignment: .leading) { Rectangle().fill(ColorTokens.accentDefault).frame(width: g.size.width * min(1, shown)) }
            }.frame(height: 3))
        })
    }
}

/// A poster with its title underneath. The whole card is a button; the caller decides what a tap does.
struct PosterCard: View {
    let item: LibraryItem
    var width: CGFloat = 120
    var progress: Double?
    /// Why a search found it when its own name does not say ("Cast: Mahesh Babu"); shown where the year and genre would be.
    var note: String?
    /// Folder rows: the quiet line is a short genre or the year only (never the folder's own name), the title keeps room for two lines and the second line is always reserved, so every tile in a row is the same height.
    var folderLine: String??
    /// What the tile calls the title (the cleaned name); the original is used when nil.
    var displayTitle: String?
    /// Shelves: the title keeps room for two lines and the quiet line is always there, so every tile of a row is the same height and nothing is clipped at any text size.
    var uniformHeight = false
    @Environment(AppState.self) private var state
    @Environment(\.container) private var container
    @State private var landed: String?
    @State private var landedRating: Double?

    var body: some View {
        let _ = Perf.collecting ? Perf.bump("TileBody#" + item.title) : ()
        let _ = Perf.event("TileBody", item.id)
        card.onMetadataLanded(for: item.id) {
            guard let c = container else { return }
            let id = item.id, needsPoster = (item.posterURL ?? "").isEmpty, needsRating = item.ratingValue == nil
            Task.detached {
                let p = needsPoster ? c.metadata.posterURL(for: id) : nil, r = needsRating ? c.metadata.ratingValue(for: id) : nil
                await MainActor.run { withAnimation(.easeIn(duration: 0.25)) { if let p, !p.isEmpty { landed = p }; if let r { landedRating = r } } }
            }
        }.prioritizesArtwork((item.posterURL ?? "").isEmpty || item.ratingValue == nil ? [item.id] : [])          // a tile without a poster that is on screen is matched first
        #if STREAMSETU_PERFTEST
        .onAppear { PerfTestDriver.shown[item.title, default: 0] += 1 }          // test copy only: which titles have a poster on screen now
        .onDisappear { PerfTestDriver.shown[item.title, default: 1] -= 1 }
        #endif
    }

    private var card: some View {
        let text = PosterText.of(item)
        // This title's own marks (NEW, watched): the card depends on this title only, not on the app-wide sets, so one change redraws one title's cards.
        let marks = TitleMarksStore.shared.marks(for: item.id, state: state, queue: container?.watchQueue).values
        return VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottom) {
                ArtworkImage(url: (item.posterURL.nilIfEmpty ?? landed) ?? item.backdropURL, kind: .poster, contentMode: .fill, symbol: item.isSeries ? "rectangle.stack" : "film",
                             tile: .init(title: text.clean, detail: text.detail, showsTitle: false))
                    .frame(width: width, height: width * 1.5)
                PosterProgressStrip(id: item.id, fixed: progress)          // its own view: a resume point saved during playback redraws only this bar
            }
            .overlay(alignment: .topLeading) {
                if item.isSeries, marks.isNew {
                    Text("NEW").appFont(9, .heavy).foregroundStyle(.white).padding(.horizontal, 6).padding(.vertical, 3)
                        .background(ColorTokens.accentDefault, in: RoundedRectangle(cornerRadius: 4)).padding(6).accessibilityLabel("New episode")
                }
            }
            .overlay(alignment: .bottomTrailing) {
                HStack(spacing: 4) {
                    DownloadCornerBadge(titleID: item.id)
                    if marks.isWatched {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 18)).symbolRenderingMode(.palette).foregroundStyle(.white, Color(red: 0.2, green: 0.72, blue: 0.4))
                            .shadow(color: .black.opacity(0.5), radius: 3).accessibilityLabel("Watched")
                    }
                }.padding(6)
            }
            .overlay(alignment: .topTrailing) {
                if let r = item.ratingValue ?? landedRating {
                    Label(String(format: "%.1f", r), systemImage: "star.fill").labelStyle(.titleAndIcon)
                        .appFont(10, .bold).padding(.horizontal, 6).padding(.vertical, 3)
                        .background(.black.opacity(0.65), in: Capsule()).foregroundStyle(.yellow).padding(6)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.white.opacity(0.08)))
            Text(displayTitle ?? item.title).appFont(12, .semibold).lineLimit(2, reservesSpace: folderLine != nil || uniformHeight).multilineTextAlignment(.leading).frame(width: width, alignment: .leading)
            if let folderLine {
                Text(folderLine ?? " ").appFont(11).foregroundStyle(.secondary).lineLimit(1).frame(width: width, alignment: .leading).accessibilityHidden(folderLine == nil)
            } else if let note { Text(note).appFont(11, .medium).foregroundStyle(ColorTokens.accentDefault).lineLimit(1).frame(width: width, alignment: .leading) }
            else if !text.quiet.isEmpty || uniformHeight { Text(text.quiet.isEmpty ? " " : text.quiet).appFont(11).foregroundStyle(.secondary).lineLimit(1).frame(width: width, alignment: .leading).accessibilityHidden(text.quiet.isEmpty) }
        }
        .contentShape(.hoverEffect, RoundedRectangle(cornerRadius: 8, style: .continuous))
        .hoverEffect(.lift)          // an iPad pointer lifts the poster
        .accessibilityElement(children: .combine)
    }
}

/// What a poster tile prints, worked out once per title. Cleaning a provider's title runs several regular expressions, and a tile's body runs again whenever
/// the watched ticks, the progress bars or a landed poster change, so the same title is not cleaned again on every one of those passes.
@MainActor enum PosterText {
    struct Entry { let clean: String; let detail: String?; let quiet: String }
    private static var memo: [String: Entry] = [:]
    /// Plenty for every tile of a long scroll; cleared as a whole when full (the next pass simply works them out again).
    private static let limit = 4000

    static func of(_ item: LibraryItem) -> Entry {
        let key = "\(item.id)\u{1F}\(item.title)\u{1F}\(item.year ?? -1)\u{1F}\(item.providerGenre ?? "")\u{1F}\(item.isSeries)"
        if let hit = memo[key] { return hit }
        if Perf.collecting { Perf.bump("PosterTextWork") }          // a title cleaned again (the memo missed)
        let entry = Entry(clean: item.cleanTitle,
                          detail: ArtworkTile.Content.detail(year: item.year, quality: item.isSeries ? "Series" : MetadataNormalizer.qualityLabel(MetadataNormalizer.normalize(item.title))),
                          quiet: item.detailLine)
        if memo.count >= limit { memo.removeAll(keepingCapacity: true) }
        memo[key] = entry
        return entry
    }
}

/// A wide card for "continue watching" and similar.
struct WideCard: View {
    let title: String
    let subtitle: String?
    let imageURL: String?
    var progress: Double?
    var width: CGFloat = 240
    var rating: Double? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottom) {
                ArtworkImage(url: imageURL, kind: .backdrop, contentMode: .fill, symbol: "play.rectangle")
                    .frame(width: width, height: width * 9 / 16)
                    .overlay(alignment: .topTrailing) { if let rating { RatingBadge(value: rating).padding(6) } }
                if let progress, progress > 0 { ProgressStrip(fraction: progress) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.white.opacity(0.08)))
            Text(title).appFont(13, .medium).lineLimit(1).frame(width: width, alignment: .leading)
            if let subtitle { Text(subtitle).appFont(11).foregroundStyle(.secondary).lineLimit(1).frame(width: width, alignment: .leading) }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The side inset shared by a shelf's heading and its first card, on every device.
enum ShelfLayout { static let inset: CGFloat = 16 }

/// Where each shelf of a page was scrolled to sideways, kept by the page (`.environment(memory)`): the shelves sit in a lazy stack, which lets go of a shelf far out of
/// view and its scroll place with it, so a shelf scrolled back into view would start again at its first card. Nothing here is observed: writing it redraws nothing.
@MainActor @Observable final class ShelfMemory {
    @ObservationIgnored private var offsets: [String: CGFloat] = [:]
    init() {}
    func offset(_ shelf: String) -> CGFloat { offsets[shelf] ?? 0 }
    func setOffset(_ x: CGFloat, for shelf: String) { offsets[shelf] = x }
    func clear() { offsets = [:] }
}

struct Shelf<Content: View>: View {
    let title: String
    var caption: String?
    /// Shelves with the "All time top / Trending this week" pair in the header: the view that is on, and what a tap does.
    var mode: SMShelfMode? = nil
    var onMode: ((SMShelfMode) -> Void)? = nil
    /// Genre shelves: the title becomes a link to the full list.
    var seeAll: AnyView? = nil
    @ViewBuilder var content: Content
    @Environment(ShelfMemory.self) private var memory: ShelfMemory?
    /// Where the row is, as a point and never as a card id: `scrollPosition(id:)` searches the lazy row for that card on every layout pass,
    /// and on iPad Home those passes did not stop (main thread at 100% until the app was killed).
    @State private var place = ScrollPosition()
    /// The tallest the row has been. A lazy row is as tall as the cards it has built, so inside the page's lazy stack its height moved as cards came and went,
    /// and each move asked for another layout pass (the page then never settled). Held at the largest height seen, it can only grow, which ends the loop.
    @State private var rowHeight: CGFloat = 0
    /// A place (how far the row has been moved from its start, which is also where `scrollTo(x:)` counts from) waiting for the row to be wide enough to go back to.
    @State private var restoring: CGFloat?
    /// The finger has moved this row since it was built.
    @State private var moved = false
    /// How far the row can be scrolled as it is laid out now.
    @State private var reach: CGFloat = 0

    var body: some View {
        let _ = Perf.collecting ? Perf.bump("ShelfBody") : ()
        VStack(alignment: .leading, spacing: HomeLayout.headerGap) {
            ShelfHeader(shelfTitle: title, title: Text(title.loc).appFont(18, .semibold).accessibilityAddTraits(.isHeader), caption: caption, mode: mode, onMode: onMode,
                        trailing: Group { if let seeAll { seeAll } })
            .padding(.horizontal, ShelfLayout.inset)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: HomeLayout.tileGap) { content }.padding(.horizontal, ShelfLayout.inset)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in if h > rowHeight { rowHeight = h } }
            }
            .frame(height: rowHeight > 0 ? rowHeight : nil)
            .scrollPosition($place)
            // A finger on the row starts keeping its place; the place is read from the scroll geometry as it moves, not from the phase change
            // (the geometry a phase change reports is the one before the last frames of the movement).
            .onScrollPhaseChange { _, phase in if phase == .interacting { restoring = nil; moved = true } }
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x + $0.contentInsets.leading } action: { _, x in if moved { memory?.setOffset(x, for: title) } }
            .onAppear { if let x = memory?.offset(title), x > 0 { restoring = x; goBack() } }
            // Back in view after the page let it go: the row goes back to where it was once it is long enough to be scrolled that far
            // (a lazy row has no width yet when it first appears, and a scroll asked for then is cut to nothing).
            .onScrollGeometryChange(for: CGFloat.self) { max(0, $0.contentSize.width - $0.containerSize.width + $0.contentInsets.leading) } action: { _, now in reach = now; goBack() }
        }
    }

    private func goBack() {
        if let x = restoring, reach >= x { restoring = nil; place.scrollTo(x: x) }
    }
}

struct EmptyState: View {
    let symbol: String
    let title: String
    var message: String?
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 10) {
            // Drawn, gently moving art chosen from the symbol the screen asks for (a television tuning, a magnifier, a bookmark …).
            BrandEmptyArt(symbol: symbol, size: 80)
            Text(title.loc).font(.headline)
            if let message { Text(message.loc).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center) }
            if let actionTitle, let action { Button(actionTitle, action: action).buttonStyle(.borderedProminent).padding(.top, 4).atlas("control.ios.emptyState.action") }
        }
        .padding(32).frame(maxWidth: .infinity)
    }
}

struct ChannelRow: View {
    let channel: Channel
    var programme: EPGProgram?
    var isPlaying = false
    var isFavorite = false
    /// Position in the list, shown so a channel can be reached by typing its number.
    var number: Int?

    @Environment(\.dynamicTypeSize) private var typeSize
    private var lines: Int { typeSize.isAccessibilitySize ? 3 : 1 }
    var body: some View {
        ReflowStack {
            if let number { Text("\(number)").appFont(12, .medium).monospacedDigit().foregroundStyle(.tertiary).frame(minWidth: 26, alignment: .trailing) }
            ChannelLogo(url: channel.logoURL, name: channel.name, size: 48)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(channel.name).appFont(15, .medium).lineLimit(lines)
                    if isFavorite { Image(systemName: "heart.fill").appFont(10).foregroundStyle(.pink) }
                    GuideDot(availability: programme == nil ? .none : .nowNext)
                }
                if let p = programme {
                    Text(p.title).appFont(12).foregroundStyle(.secondary).lineLimit(lines)
                    ProgressView(value: min(1, max(0, Date().timeIntervalSince(p.start) / max(1, p.end.timeIntervalSince(p.start))))).tint(ColorTokens.accentDefault).frame(maxWidth: 140)
                } else if let c = channel.categoryName {
                    Text(c).appFont(12).foregroundStyle(.tertiary).lineLimit(lines)
                }
            }
            Spacer(minLength: 0)
            if isPlaying { Image(systemName: "waveform").foregroundStyle(ColorTokens.accentDefault).symbolEffect(.variableColor.iterative) }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A channel as a small tile: its logo (or initials), name and what is on now.
struct ChannelTile: View {
    let channel: Channel
    var programme: EPGProgram?
    var isPlaying = false
    var isFavorite = false

    var body: some View {
        VStack(spacing: 6) {
            ZStack(alignment: .topTrailing) {
                ChannelLogo(url: channel.logoURL, name: channel.name, size: 56)
                if isFavorite { Image(systemName: "heart.fill").appFont(9).foregroundStyle(.pink).padding(2).offset(x: 6, y: -4) }
            }
            Text(channel.name).appFont(11, .medium).lineLimit(2).multilineTextAlignment(.center).frame(maxWidth: .infinity)
            if let p = programme { Text(p.title).appFont(9).foregroundStyle(.secondary).lineLimit(1) }
        }
        .padding(.vertical, 10).padding(.horizontal, 6)
        .frame(maxWidth: .infinity, minHeight: 112)
        .background(ColorTokens.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(isPlaying ? ColorTokens.accentDefault : Color.white.opacity(0.06), lineWidth: isPlaying ? 2 : 1))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Starting playback from anywhere in the app.
@MainActor enum Play {
    /// `privately` plays it as a private watch: nothing about it is recorded or shown outside the app.
    static func channel(_ c: Channel, queue: [Channel], _ container: AppContainer, privately: Bool = false) {
        container.playback.play(channel: c, queue: queue.isEmpty ? [c] : queue, privately: privately)
        container.playback.isExpanded = true
    }
    static func movie(_ m: Movie, _ container: AppContainer, privately: Bool = false) {
        container.playback.play(movie: m, privately: privately)
        container.playback.isExpanded = true
    }
    static func episode(_ e: Episode, _ s: Series, _ container: AppContainer, privately: Bool = false) {
        container.playback.play(episode: e, series: s, privately: privately)
        container.playback.isExpanded = true
    }
    /// A series: the episode the person would watch next (or the first).
    static func series(_ s: Series, _ container: AppContainer, privately: Bool) async {
        guard let detail = try? await container.details.series(id: s.id) else { return }
        let id = s.id
        let found = await Task.detached { (try? container.history.resumeTarget(seriesID: id)) ?? nil }.value          // read off the main thread
        let next = found ?? detail.episodes.sorted { ($0.seasonNumber, $0.episodeNumber) < ($1.seasonNumber, $1.episodeNumber) }.first
        if let next { episode(next, detail.series, container, privately: privately) }
    }
}

extension View {
    /// Keeps content clear of the mini player that sits above the tab bar.
    /// The mini player now lives once at the root, above the floating bar (see RootView), so screens no longer add their own.
    func miniPlayerInset() -> some View { self }
}

/// A screen that normally has its own navigation stack, or sits inside another one (the More tab on iPhone).
struct OptionalStack<Content: View>: View {
    let embedded: Bool
    /// The destination this screen is, when the iPad builds it again on each switch: its open pages are then kept (see `RetainedStack`).
    var tab: IOSRouter.Tab?
    @ViewBuilder var content: Content
    var body: some View {
        if embedded { content } else if let tab { RetainedStack(tab: tab) { content } } else { NavigationStack { content } }
    }
}

/// Paints a screen with the chosen theme: its background and its list rows, instead of the system's grey. There is no bar behind
/// the top of the screen (no blur); the screen's name floats over the content as a small pill.
struct Themed: ViewModifier {
    var title: String?
    /// One of the five main tab screens on iPhone: the bottom bar already says where you are, so the name is not drawn at the top (it is still the page's heading for VoiceOver).
    var tabRoot = false
    @Environment(ScrollChrome.self) private var chrome: ScrollChrome?
    /// Put the title pill in the left corner of the top bar instead of the system's centre slot (which squeezes it when there are many buttons).
    var corner = false
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .glossRow()
            .background(ColorTokens.background.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .clearTopBar()
            .modifier(DrivesChrome())
            .toolbar {
                if let title {
                    if corner {
                        if #available(iOS 26.0, *) { ToolbarItem(placement: .topBarLeading) { TitlePill(text: title, hidden: tabRoot && chrome != nil) }.sharedBackgroundVisibility(.hidden) }
                        else { ToolbarItem(placement: .topBarLeading) { TitlePill(text: title, hidden: tabRoot && chrome != nil) } }
                    } else { ToolbarItem(placement: .principal) { TitlePill(text: title, hidden: tabRoot && chrome != nil) } }
                }
            }
    }
}

// `.buttonStyle(.press)` is BrandPressStyle (DesignSystem/Components/Motion/BrandMotion.swift): the one press style, which honours Reduce Motion.

/// A screen's name, floating like a button.
struct TitlePill: View {
    let text: String
    var hidden = false
    /// The name of the screen goes too while the page moves, leaving only the small pill at the right.
    @Environment(ScrollChrome.self) private var chrome: ScrollChrome?
    var body: some View {
        let folded = chrome?.topMerged ?? false
        Text(text).font(.system(size: 14, weight: .semibold)).lineLimit(1)
            .foregroundStyle(ColorTokens.textPrimary)
            .padding(.horizontal, 16).frame(height: 32)
            .background(ColorTokens.card, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.1)))
            .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
            .accessibilityAddTraits(.isHeader)
            .scaleEffect(folded ? 0.6 : 1).opacity(folded || hidden ? 0 : 1)
    }
}

extension View {
    /// No bar, blur or edge fade behind the top of a screen: its content shows through.
    func clearTopBar() -> some View { toolbarBackground(.hidden, for: .navigationBar).noScrollEdgeEffect() }
    /// iOS 26 fades the content behind the bars as it scrolls. Not wanted here: the top is fully clear, the bottom bar floats.
    @ViewBuilder func noScrollEdgeEffect() -> some View {
        if #available(iOS 26.0, *) { self.scrollEdgeEffectHidden(true, for: .all) } else { self }
    }
    func themed(_ title: String? = nil, corner: Bool = false, tabRoot: Bool = false) -> some View { modifier(Themed(title: title, tabRoot: tabRoot, corner: corner)) }
}

/// How far a page has scrolled (negative while it is pulled down). The page writes it on every frame of a scroll, but only the banner that moves with it reads it,
/// so the rest of the page (its shelves, grid and sections) is not built again on every frame.
@MainActor @Observable final class ScrollOffset {
    var y: CGFloat = 0
}

/// A banner for the top of a scrolling page. The picture is taller than its frame, so as the page scrolls up it can slip down at
/// half speed (never leaving a gap), and when the page is pulled down it stays pinned and stretches. `scrollY` is how far the page
/// has scrolled (negative when pulled down).
struct ParallaxBanner<Content: View>: View {
    let height: CGFloat
    /// The page's scroll position. Read only here, so a scroll redraws this banner and not the page around it.
    let offset: ScrollOffset?
    /// Holds the picture still (Reduce Motion).
    var still = false
    @ViewBuilder var content: Content
    private let spare: CGFloat = 140

    /// The picture is taller than its frame by `spare`, kept below the visible part (not above it, which cut the top of the artwork off). As the page scrolls up the
    /// picture slides up a little faster than the page, using that spare; pulled down it stays pinned and stretches.
    var body: some View {
        let scrollY = still ? 0 : (offset?.y ?? 0)
        let up = max(0, scrollY), pull = max(0, -scrollY)
        Color.clear.frame(height: height)
            .overlay(alignment: .top) {
                content.frame(height: height + spare)
                    .scaleEffect(1 + pull / height, anchor: .top)
                    .offset(y: -min(up * 0.5, spare) - pull)
            }
            .clipped()
    }
}

/// A small icon button for the top bar, the same family as the bottom bar's pills.
extension View {
    func pillIcon() -> some View {
        self.font(.system(size: 14, weight: .semibold)).foregroundStyle(ColorTokens.textPrimary)
            .frame(width: 34, height: 30)
            .background(ColorTokens.card, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.1)))
            .contentShape(Capsule())
    }
}

/// The buttons at the top right of a screen: small pills, with none of the system's larger round backgrounds behind them.
struct TrailingPills<Content: View>: ToolbarContent {
    @ViewBuilder var content: Content
    var body: some ToolbarContent {
        if #available(iOS 26.0, *) {
            ToolbarItem(placement: .topBarTrailing) { HStack(spacing: 6) { content }.buttonStyle(.press).modifier(ChromeFold()) }.sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .topBarTrailing) { HStack(spacing: 6) { content }.buttonStyle(.press).modifier(ChromeFold()) }
        }
    }
}

/// A glossy surface, as glossy as the theme says. Everything comes from ColorTokens: the card colour (or the accent, for a main button), the theme's sheen, its diagonal
/// streak and its bright top edge. A flat theme gets almost none of it, a glossy one (Piano, Crimson) a lot. Solid colours only, no blur, so it scrolls cheaply.
struct GlossyBackground<S: InsettableShape>: View {
    var shape: S
    var fill: Color = ColorTokens.card
    var accent = false
    var body: some View {
        let sheen = ColorTokens.sheen, edge = ColorTokens.highlight
        ZStack {
            if accent { shape.fill(LinearGradient(colors: [ColorTokens.accentDefault, ColorTokens.accentDefault.opacity(0.8)], startPoint: .top, endPoint: .bottom)) }
            else { shape.fill(fill) }
            shape.fill(LinearGradient(colors: [Color.white.opacity(sheen * (accent ? 1.2 : 1)), .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.55)))
            if sheen > 0.1 {
                shape.fill(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: Color.white.opacity(sheen * 0.3), location: 0.2), .init(color: .clear, location: 0.45), .init(color: .clear, location: 1)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(0.06 + edge), Color.white.opacity(0.04)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
        }
    }
}

/// A plain filled capsule for chips and tags: no gloss, a hairline.
struct FlatChipBackground: View {
    var body: some View { Capsule().fill(ColorTokens.elevated.opacity(0.75)).overlay(Capsule().strokeBorder(ColorTokens.line)) }
}

extension View {
    /// A list row background. As in the release build: the theme's surface colour, nothing more.
    func glossRow() -> some View { listRowBackground(ColorTokens.surface) }
}

/// The small round buttons beside it (favourite, watch later, queue, download, trailer): all the same size and fill. `tint` colours the symbol when the thing is switched on.
struct ActionCircleStyle: ButtonStyle {
    var tint: Color?
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 18, weight: .medium)).foregroundStyle(tint ?? ColorTokens.textPrimary)
            .frame(width: 48, height: 48)
            .background(Circle().fill(ColorTokens.elevated))
            .overlay(Circle().strokeBorder(ColorTokens.line))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
