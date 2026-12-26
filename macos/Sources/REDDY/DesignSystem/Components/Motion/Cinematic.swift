import SwiftUI

// The cinematic layer of the app, shared by the Mac and the iPhone and iPad: a vignette behind the browsing screens, titles that rise into place, and a player
// that fades up from black with a short title card. Everything here is a still gradient or a one-shot animation, so nothing costs work frame after frame; every
// motion is skipped with Reduce Motion (the system's or the app's own).
//
// No film grain and no blend modes: a blended layer behind a scrolling page can stop the system from moving what it already drew, so a scroll frame redraws
// the window. A grain layer was removed for that on 2026-12-04, after scrolling was reported slow in every app.

enum Cinematic {
    /// How dark the vignette's edges are behind the browsing screens. Title pages and the player use a stronger one of their own.
    static let pageVignette: Double = 0.28
    /// The player's fade up from black, and how long its title card stays.
    static let fadeUpSeconds: Double = 0.9
    static let titleCardSeconds: Double = 3.2
}

/// Darker edges and a clear middle, the way a lens frames a picture.
struct CinematicVignette: View {
    var strength: Double = Cinematic.pageVignette
    var body: some View {
        GeometryReader { g in
            let r = max(g.size.width, g.size.height)
            RadialGradient(stops: [.init(color: .clear, location: 0.0), .init(color: .clear, location: 0.45), .init(color: .black.opacity(strength), location: 1.0)],
                           center: .center, startRadius: 0, endRadius: r * 0.75)
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// The page's own background with the cinematic vignette between the colour and the content, so text and pictures stay clean. Drawn once: it never changes
/// while the page scrolls.
struct CinematicBackground: View {
    var color: Color
    var body: some View {
        ZStack { color; CinematicVignette() }.ignoresSafeArea()
    }
}

/// A title that rises into place: up from a few points below, out of nothing, once, when it appears.
private struct CinematicRise: ViewModifier {
    var delay: Double
    var distance: CGFloat
    @Environment(\.accessibilityReduceMotion) private var systemReduce
    @State private var shown = false
    func body(content: Content) -> some View {
        let still = BrandMotion.reduced(systemReduce)
        content
            .opacity(shown || still ? 1 : 0)
            .offset(y: shown || still ? 0 : distance)
            .onAppear { if !still { withAnimation(.timingCurve(0.16, 1, 0.3, 1, duration: 0.9).delay(delay)) { shown = true } } else { shown = true } }
    }
}

extension View {
    /// Rises into place once when it appears (a title, the first line of a page). Still with Reduce Motion.
    func cinematicRise(delay: Double = 0, distance: CGFloat = 14) -> some View { modifier(CinematicRise(delay: delay, distance: distance)) }
}

/// The start of a film or an episode: the picture fades up from black when it first plays, and a title card (name, then the line under it) holds for a moment
/// at the lower left, then fades. Once per title; a pause, a seek or a refill never brings either back. Live channels get the fade only.
struct PlayerCinematicIntro: View {
    let playback: PlaybackCoordinator
    @Environment(\.accessibilityReduceMotion) private var systemReduce
    @State private var blackout: Double = 0
    @State private var card = false
    /// The title introduced last, for every player surface at once: moving the same title between the window, full screen and the bottom bar never replays it.
    /// Cleared when playback stops, so playing the title again later introduces it again.
    @MainActor static var introducedID: String?
    private var introducedID: String? {
        get { Self.introducedID }
        nonmutating set { Self.introducedID = newValue }
    }

    private var itemID: String? { playback.current?.itemID }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color.black.opacity(blackout).allowsHitTesting(false)
            if card {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: playback.title).font(.system(size: 30, weight: .heavy)).tracking(-0.4).lineLimit(2)
                    if let s = playback.subtitle, !s.isEmpty { Text(verbatim: s).font(.system(size: 15, weight: .medium)).opacity(0.78).lineLimit(1) }
                }
                .foregroundStyle(.white).shadow(color: .black.opacity(0.6), radius: 14, y: 2)
                .padding(.leading, 40).padding(.bottom, 120).frame(maxWidth: 640, alignment: .leading)
                .transition(.opacity.combined(with: .offset(y: 10)))
                .allowsHitTesting(false)
            }
        }
        .accessibilityHidden(true)
        .onChange(of: itemID, initial: true) { _, id in
            // a new title starts dark, before its first frame, so the fade begins from black and not from the previous picture
            guard let id, id != introducedID, !BrandMotion.reduced(systemReduce) else { return }
            blackout = 1; card = false
        }
        .onChange(of: playback.state, initial: true) { _, s in
            guard s == .playing || s == .paused, let id = itemID, id != introducedID else { return }          // a title that opens paused still comes up out of black
            introducedID = id
            if BrandMotion.reduced(systemReduce) { blackout = 0; return }
            withAnimation(.easeOut(duration: Cinematic.fadeUpSeconds)) { blackout = 0 }
            guard !playback.isLive, !playback.title.isEmpty else { return }
            withAnimation(.easeOut(duration: 0.7).delay(0.35)) { card = true }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64((Cinematic.titleCardSeconds + 0.35) * 1_000_000_000))
                if introducedID == id { withAnimation(.easeIn(duration: 0.6)) { card = false } }
            }
        }
        .onChange(of: playback.state) { _, s in
            if case .failed = s { blackout = 0; card = false }          // a failure card is never hidden behind black
            if s == .idle { Self.introducedID = nil; blackout = 0; card = false }
        }
    }
}
