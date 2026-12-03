import SwiftUI
import AppKit

// The one sideways scroller of the music screens. It has no visible scroll bar and reserves no room for one; with the pointer over it, a quiet chevron appears at each end that has more to show (never at the
// start for the left one, never at the end for the right one) and a click moves by the cards that fit; a drag with the mouse moves the row too. A trackpad swipe, a horizontal wheel and Shift + wheel stay native.
// Shelves of cards, rows of chips and strips of tabs all use it, so they behave alike everywhere.

extension MusicShelfScroller {
    /// Scrolls by one page in `direction` (-1 back, +1 forward). With a card `step` the page is the cards that fit, landing on a card's edge; without one it is the visible width less one gap. Returns false at an end.
    @discardableResult func page(_ direction: Int, step: CGFloat?, items: Int? = nil, reduceMotion: Bool) -> Bool {
        let m = metrics
        let can = direction > 0 ? MusicShelfPaging.canPageForward(offset: m.offset, content: m.content, viewport: m.viewport) : MusicShelfPaging.canPageBack(offset: m.offset)
        guard can else { return false }
        let x: CGFloat
        if let step {
            let count = items ?? MusicShelfPaging.itemsPerPage(viewport: m.viewport, step: step)
            x = MusicShelfPaging.target(offset: m.offset, direction: direction, items: count, step: step, content: m.content, viewport: m.viewport)
        } else {
            x = min(max(0, m.offset + CGFloat(direction) * max(1, m.viewport - MusicCardGeometry.shelfSpacing)), MusicShelfPaging.maxOffset(content: m.content, viewport: m.viewport))
        }
        scroll(to: x, seconds: MusicMotion.seconds(.listChange, reduce: reduceMotion))
        return true
    }

}

struct MusicHorizontalScroll<Content: View>: View {
    /// The distance between two cards when the content is a row of equal cards; nil for chips and other rows, which page by the visible width.
    var step: CGFloat?
    /// A shelf that needs the row's offset and sizes (to hide "Show all" when everything fits, or to warm artwork) passes its own scroller and reads it.
    var scroller: MusicShelfScroller?
    @ViewBuilder var content: Content
    @State private var ownScroller = MusicShelfScroller()
    @State private var hovering = false
    @State private var canBack = false
    @State private var canForward = false
    @State private var fits = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(step: CGFloat? = nil, scroller: MusicShelfScroller? = nil, @ViewBuilder content: () -> Content) { self.step = step; self.scroller = scroller; self.content = content() }

    private var active: MusicShelfScroller { scroller ?? ownScroller }

    var body: some View {
        ScrollView(.horizontal) {
            content.background(MusicShelfScrollBridge(scroller: active))
        }
        .scrollIndicators(.hidden)
        .overlay(alignment: .leading) { chevron(forward: false) }
        .overlay(alignment: .trailing) { chevron(forward: true) }
        .onHover { hovering = $0 }
        // the arrow keys page the row, so the hidden chevrons are not the only way to move it
        .onKeyPress(.leftArrow) { active.page(-1, step: step, reduceMotion: reduceMotion) ? .handled : .ignored }
        .onKeyPress(.rightArrow) { active.page(1, step: step, reduceMotion: reduceMotion) ? .handled : .ignored }
        .onAppear { wire() }
        .onDisappear { active.onPaging = nil; active.detach() }
    }

    private func chevron(forward: Bool) -> some View {
        let available = MusicShelfFit.showsArrows(fits: fits, canPage: forward ? canForward : canBack)
        return Button { active.page(forward ? 1 : -1, step: step, reduceMotion: reduceMotion) } label: {
            Image(systemName: forward ? "chevron.right" : "chevron.left").font(MusicTokens.iconMedium).foregroundStyle(ColorTokens.textPrimary)
                .frame(width: MusicTokens.hitTarget + MusicSpace.xs, height: MusicTokens.hitTarget + MusicSpace.xs)
                .background(ColorTokens.elevated, in: Circle())
                .overlay(Circle().strokeBorder(ColorTokens.lineStrong, lineWidth: 0.75))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, MusicSpace.xxs)
        .opacity(hovering && available ? 1 : 0)
        .allowsHitTesting(hovering && available)
        .musicAnimation(.hover, reduce: reduceMotion, value: hovering && available)
        .accessibilityHidden(!(hovering && available))
        .accessibilityLabel(forward ? Localized.string("Show next") : Localized.string("Show previous"))
        .musicTooltip(forward ? "Next" : "Previous")
        .atlas(forward ? "control.music.shelfPageForward" : "control.music.shelfPageBack")
        .atlasCovers("control.music.shelfPageForward")
    }

    private func wire() {
        let s = active
        s.onPaging = { offset, viewport, contentWidth in
            let back = MusicShelfPaging.canPageBack(offset: offset), forward = MusicShelfPaging.canPageForward(offset: offset, content: contentWidth, viewport: viewport)
            let fit = MusicShelfFit.fits(content: contentWidth, viewport: viewport)
            if back != canBack { canBack = back }
            if forward != canForward { canForward = forward }
            if fit != fits { fits = fit }
        }
        s.report()
    }
}
