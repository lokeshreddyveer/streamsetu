import SwiftUI

/// A stable colour for an item with no picture of its own: the same item always gets the same hue, so a cover is recognisable without any artwork.
enum ExploreCardStyle {
    /// The design system's own stable hue for a name (0…360), the same one a missing poster takes.
    static func hue(_ seed: String) -> Double { PosterTint.hue(for: seed) }
    static func gradient(_ seed: String) -> LinearGradient {
        let h = hue(seed)
        return LinearGradient(colors: [PosterTint.color(hue: h, saturation: 0.42, lightness: 0.40), PosterTint.color(hue: (h + 22).truncatingRemainder(dividingBy: 360), saturation: 0.50, lightness: 0.20)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// A row of cards that scrolls sideways, one row high.
struct ExploreCardRow<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @Environment(\.exploreLayout) private var layout
    var body: some View {
        MusicHorizontalScroll {
            LazyHStack(alignment: .top, spacing: layout.cardSpacing) { content() }.scrollTargetLayout()
        }
        // cards stop on their own edge, never cut through the middle, and the last one has room beyond it
        .scrollTargetBehavior(.viewAligned).contentMargins(.trailing, 24, for: .scrollContent)
    }
}

/// A picture for a card that has none of its own: the cover of a real public playlist for the card's words, through the app's keyless cover finder (`MusicGenreArtwork`,
/// the same one Search's genre tiles use, cached on disk). Nothing is drawn until a picture arrives, so the card's own colour shows while it loads and stays when none is found.
/// With a picture it adds a scrim on the side the card's words sit, so they stay readable on any image.
struct ExploreCardArt: View {
    let category: MusicCategory
    /// Where the card's words sit: the scrim darkens that side.
    var wordsAtTop = false
    @State private var image: MusicDecodedImage?
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Color.clear
            .overlay {
                if let image {
                    ZStack {
                        Image(decorative: image.cg, scale: 1).resizable().scaledToFill()
                        LinearGradient(colors: wordsAtTop ? [Color.black.opacity(0.66), Color.black.opacity(0.18)] : [.clear, Color.black.opacity(0.66)],
                                       startPoint: wordsAtTop ? .top : .center, endPoint: .bottom)
                    }
                    .transition(.opacity)
                }
            }
            .clipped().allowsHitTesting(false).accessibilityHidden(true)
            .task(id: category.id) { await load() }
    }

    private func load() async {
        let px = MusicArtworkClass.tile.pixels(scale: displayScale)
        let service = MusicArtworkService.shared
        if let url = MusicGenreArtwork.shared.cachedURL(for: category), let hit = service.cachedImage(url, targetPixelSize: px) { image = hit; return }
        guard let url = await MusicGenreArtwork.shared.cover(for: category), !Task.isCancelled else { return }
        if let hit = service.cachedImage(url, targetPixelSize: px) { image = hit; return }
        let img = await service.load(url, targetPixelSize: px)
        guard !Task.isCancelled, let img else { return }
        withAnimation(MusicMotion.animation(.artwork, reduce: reduceMotion)) { image = img }
    }

    /// The words a card's cover is looked up by, from what the card already shows (nothing is listed here). A language card asks by its language.
    static func category(title: String, seed: String, kind: ExploreCardKind, coverWords: String? = nil) -> MusicCategory {
        if kind == .language, let l = MusicLanguage(rawValue: seed) { return ExploreTabs.languageTile(l) }
        let words = coverWords ?? title
        return MusicCategory(name: title, kind: .genre, target: .search(words), language: nil, stableName: words)
    }
}

/// A chart as a cover: its name over the cover of a real playlist for its place (see `ExploreCardArt`), or with none, a colour taken from its name.
struct ExploreChartCard: View {
    let chart: ExploreFeaturedChart
    let action: () -> Void
    static let size = CGSize(width: 220, height: 130)

    /// The place's English name for the cover lookup ("United Kingdom"); a region that is not a country code is used as it is.
    static func placeWords(_ region: String) -> String {
        Locale(identifier: "en_US").localizedString(forRegionCode: region.uppercased()) ?? region
    }

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .bottomLeading) {
                ExploreCardStyle.gradient(chart.id)
                ExploreCardArt(category: ExploreCardArt.category(title: chart.title, seed: chart.id, kind: .generic, coverWords: Self.placeWords(chart.region)))
                VStack(alignment: .leading, spacing: 2) {
                    Spacer(minLength: 0)
                    Text(verbatim: chart.title).font(Typography.bodyMedium).fontWeight(.semibold).lineLimit(2).multilineTextAlignment(.leading)
                }.padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(width: Self.size.width, height: Self.size.height).foregroundStyle(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: MusicCorner.panel, style: .continuous)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).exploreKeyboardFocus(corner: MusicCorner.panel, action: action).accessibilityLabel(Localized.string("%1$@, %2$@", chart.title, chart.source)).atlas("control.music.exploreChartCard")
    }
}

/// How a category looks: a language is its own name in its own writing, large; an era is its numerals; anything else is its title over its artwork or, with none, a quiet colour.
enum ExploreCardKind: Equatable { case generic, language, era }

/// A language, a genre, a mood, an era or a place as a landscape card. Wraps long names; never clips them. With a `category` that has artwork the artwork is the card (through the app's own artwork
/// pipeline); without it a colour taken from the name stands in.
struct ExploreCategoryCard: View {
    let title: String
    var subtitle: String?
    let seed: String
    let action: () -> Void
    /// A fixed width on a shelf; nil in a grid, where the card takes the width of its column.
    var width: CGFloat? = 190
    var kind: ExploreCardKind = .generic
    /// The category the card stands for. Its own picture is used when the source gave one; otherwise (and for a card with no category) a cover is looked up by the card's words.
    var category: MusicCategory?

    private var hasArt: Bool { !(category?.thumbnails.isEmpty ?? true) }
    private var artCategory: MusicCategory { category ?? ExploreCardArt.category(title: title, seed: seed, kind: kind) }

    var body: some View {
        Button(action: action) {
            ZStack(alignment: kind == .generic ? .bottomLeading : .topLeading) {
                if hasArt, let category {
                    ExploreCardStyle.gradient(seed)
                    MusicCategoryArt(category: category)
                    LinearGradient(colors: [.clear, Color.black.opacity(0.62)], startPoint: .center, endPoint: .bottom)
                } else {
                    ExploreCardStyle.gradient(seed)
                    ExploreCardArt(category: artCategory, wordsAtTop: kind != .generic)
                }
                label
            }
            .frame(width: width, height: width.map { $0 / 1.65 }).frame(maxWidth: width == nil ? .infinity : nil).aspectRatio(width == nil ? 1.65 : nil, contentMode: .fit).foregroundStyle(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: MusicCorner.panel, style: .continuous)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).exploreKeyboardFocus(corner: MusicCorner.panel, action: action).accessibilityLabel(subtitle.map { "\(title), \($0)" } ?? title).atlas("control.music.exploreCategoryCard")
    }

    @ViewBuilder private var label: some View {
        switch kind {
        case .language:
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(.system(size: 26, weight: .semibold)).minimumScaleFactor(0.6).lineLimit(2)
                Spacer(minLength: 0)
                if let subtitle, !subtitle.isEmpty { Text(verbatim: subtitle).font(Typography.caption).opacity(0.9).lineLimit(2) }
            }.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        case .era:
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: title).font(.system(size: 34, weight: .heavy, design: .rounded)).monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
                Spacer(minLength: 0)
                if let subtitle, !subtitle.isEmpty { Text(verbatim: subtitle).font(Typography.caption).opacity(0.85).lineLimit(1) }
            }.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        case .generic:
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(Typography.bodyMedium).fontWeight(.semibold).lineLimit(2).multilineTextAlignment(.leading)
                if let subtitle, !subtitle.isEmpty { Text(verbatim: subtitle).font(Typography.caption).opacity(0.85).lineLimit(1) }
            }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A rank on a cover: a small dark pill with the number the source gave the item.
/// How an entry moved since a comparable earlier reading of the chart: new, up or down by some places, or unchanged. Shown only when such a reading exists.
struct ExploreRankMovementBadge: View {
    let movement: ExploreChartMovement
    private var label: String {
        switch movement {
        case .new: Localized.string("New in this chart")
        case .up(let n): Localized.plural(n, one: "Up %@ place", other: "Up %@ places")
        case .down(let n): Localized.plural(n, one: "Down %@ place", other: "Down %@ places")
        case .same: Localized.string("Unchanged")
        }
    }
    var body: some View {
        Group {
            switch movement {
            case .new: Text(Localized.string("New")).font(Typography.captionMedium).foregroundStyle(ColorTokens.accentText)
            case .up(let n): HStack(spacing: 2) { Image(systemName: "arrowtriangle.up.fill").font(.system(size: 8)); Text(verbatim: String(n)).monospacedDigit() }.font(Typography.caption).foregroundStyle(ColorTokens.accentText)
            case .down(let n): HStack(spacing: 2) { Image(systemName: "arrowtriangle.down.fill").font(.system(size: 8)); Text(verbatim: String(n)).monospacedDigit() }.font(Typography.caption).foregroundStyle(ColorTokens.textSecondary)
            case .same: Text(verbatim: "–").font(Typography.caption).foregroundStyle(ColorTokens.textTertiary)
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(label).help(label)
    }
}

struct ExploreRankBadge: View {
    let rank: Int
    var movement: ExploreChartMovement?
    var body: some View {
        HStack(spacing: 4) { Text(verbatim: "\(rank)"); if let movement { ExploreRankMovementBadge(movement: movement) } }
            .font(Typography.captionMedium).monospacedDigit().foregroundStyle(Color.white)
            .padding(.horizontal, 7).padding(.vertical, 3).background(Capsule().fill(Color.black.opacity(0.55))).padding(8)
    }
}
