import SwiftUI

/// One titled shelf of Explore: a title (and a quiet line under it when it helps), a "Show all" at the end of the same line, and the content. Every screen's shelves share this header, so titles and "Show all" sit in
/// the same place everywhere. A shelf with nothing to show is not drawn by its caller (an empty optional shelf collapses).
///
/// A shelf whose state is `.unavailable` or `.empty` draws nothing at all, title included.
/// A Discover shelf also hands over its `state` and a refresh: the shelf then draws its own loading, empty and failed rows, says where its content comes from, and offers to ask again for itself alone.
struct ExploreShelf<Content: View>: View {
    let title: String
    var subtitle: String?
    var onShowAll: (() -> Void)?
    var showAllTitle: String?
    /// The shelf's own state. Nil for a shelf that draws its own states (the older shelves outside Discover).
    var state: DiscoverSectionState?
    /// Asks again for this shelf only. Offered as "Try again" when the shelf failed; there is no always-on refresh button (the one Refresh is in the header).
    var onRefresh: (() -> Void)?
    @ViewBuilder let content: () -> Content
    @Environment(\.exploreLayout) private var layout

    private var quietLine: String? { subtitle?.nilIfEmpty }

    var body: some View {
        // A shelf no source can fill, or one the sources answered with nothing, is not drawn: no title over an empty row.
        if state != .unavailable && state != .empty { shelf }
    }

    private var shelf: some View {
        VStack(alignment: .leading, spacing: MusicSpace.sm) {
            HStack(alignment: .firstTextBaseline, spacing: MusicSpace.sm) {
                VStack(alignment: .leading, spacing: 2) {
                    MusicSectionTitle(title: title)
                    if let quietLine { Text(verbatim: quietLine).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary) }
                }
                Spacer(minLength: MusicSpace.sm)
                if let onShowAll {
                    Button(action: onShowAll) {
                        HStack(spacing: 4) { Text(showAllTitle ?? Localized.string("Show all")); Image(systemName: "chevron.forward").font(.caption2) }
                    }
                    .buttonStyle(.plain).foregroundStyle(ColorTokens.accentText).exploreKeyboardFocus(corner: 6, action: onShowAll).atlas("control.music.exploreShowAll")
                    .accessibilityLabel(Localized.string("Show all %@", title))
                }
            }
            body(for: state)
        }
    }

    @ViewBuilder private func body(for state: DiscoverSectionState?) -> some View {
        switch state {
        case .loading?: ExploreShelfSkeleton()
        case .empty?: Text(Localized.string("Nothing here right now.")).font(Typography.body).foregroundStyle(ColorTokens.textSecondary)
        case .failed?:
            HStack(spacing: MusicSpace.sm) {
                Text(Localized.string("Could not be loaded.")).font(Typography.body).foregroundStyle(ColorTokens.textSecondary)
                if let onRefresh { Button(Localized.string("Try again"), action: onRefresh).musicButton(.secondary, size: .compact).atlas("control.music.exploreShelfRetry") }
            }
        case .unavailable?: EmptyView()
        default: content()
        }
    }
}

/// A row of quiet blocks the size of cards, while a shelf waits for its first answer.
struct ExploreShelfSkeleton: View {
    var body: some View {
        HStack(spacing: MusicSpace.md) { ForEach(0..<4, id: \.self) { _ in MusicSkeletonBlock(width: 190, height: 115) } }
    }
}
