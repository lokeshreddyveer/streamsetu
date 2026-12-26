import SwiftUI

/// The shimmer of a loading placeholder: the motion kit's (still with Reduce Motion, stops off screen).
struct Shimmer: ViewModifier {
    func body(content: Content) -> some View { content.brandShimmer() }
}

struct SkeletonBlock: View {
    var width: CGFloat? = nil
    var height: CGFloat = 16
    var radius: CGFloat = LayoutTokens.radiusSmall
    /// Off for the small text lines under a poster: the poster's sweep carries the "loading" signal, and each running sweep is its own animation.
    var shimmer = true
    var body: some View {
        let block = RoundedRectangle(cornerRadius: radius, style: .continuous).fill(ColorTokens.card).frame(width: width, height: height)
        if shimmer { block.modifier(Shimmer()) } else { block }
    }
}

struct LoadingView: View {
    var label: String = "Loading…"
    var body: some View {
        BrandLoader(size: 48, label: label)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
