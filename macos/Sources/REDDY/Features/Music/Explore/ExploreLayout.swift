import SwiftUI

/// What Explore's layout depends on: the width of the area it really has (the page's own width, after the sidebars and the margins), measured where the content is drawn. Never the width of the window.
struct ExploreLayout: Equatable {
    var contentWidth: CGFloat

    /// Narrow: one column and compact controls. Medium: some two-column previews. Wide: two-column previews and every table column.
    enum Size { case compact, medium, wide }
    var size: Size { contentWidth < 700 ? .compact : (contentWidth < 1050 ? .medium : .wide) }
    var isCompact: Bool { size == .compact }
    var cardSpacing: CGFloat { isCompact ? 12 : 16 }
    var sectionSpacing: CGFloat { isCompact ? 24 : 32 }
    /// Two ranked previews side by side only when each is wide enough to read.
    var rankedPreviewColumns: Int { contentWidth >= 1050 ? 2 : 1 }
    /// The album column of a table appears only when there is room for it beside the title and the artist.
    var showsAlbumColumn: Bool { contentWidth >= 820 }
    /// How many cards of `minimum` width fit in a row of the area (at least one), for a shelf that shows one row.
    func cards(minimum: CGFloat) -> Int { max(1, Int((contentWidth + cardSpacing) / (minimum + cardSpacing))) }
}

private struct ExploreLayoutKey: EnvironmentKey { static let defaultValue = ExploreLayout(contentWidth: 1000) }

extension EnvironmentValues {
    var exploreLayout: ExploreLayout { get { self[ExploreLayoutKey.self] } set { self[ExploreLayoutKey.self] = newValue } }
}

private struct ExploreMeasured: ViewModifier {
    @State private var width: CGFloat = 1000
    func body(content: Content) -> some View {
        content
            .environment(\.exploreLayout, ExploreLayout(contentWidth: width))
            .background(GeometryReader { proxy in Color.clear.preference(key: ExploreWidthKey.self, value: proxy.size.width) })
            .onPreferenceChange(ExploreWidthKey.self) { if abs($0 - width) > 0.5, $0 > 0 { width = $0 } }
    }
}
private struct ExploreWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

extension View {
    /// Measures the width this content is really given and passes it down as `exploreLayout`.
    func exploreMeasured() -> some View { modifier(ExploreMeasured()) }
}

extension EnvironmentValues {
    /// A full chart opens already comparing two sources. Off in the app (a person opens the comparison with its button); a test can turn it on to render that view.
}
