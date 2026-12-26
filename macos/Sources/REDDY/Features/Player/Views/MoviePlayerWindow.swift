import SwiftUI
import AppKit

/// The window's content: the same video surface and the same controls the pop-up player has, in a window of any size. The one addition is the existing "Back" button,
/// which collapses the player to the bottom bar (Close, the red button, is what ends the video).
struct MoviePlayerWindowRoot: View {
    let container: AppContainer
    var body: some View {
        let p = container.playback
        ZStack {
            Color.black
            VideoSurface(playback: p, owner: .expanded)
            PlayerCinematicIntro(playback: p)          // fades up from black, with a short title card
            PlayerControlsOverlay(playback: p, onToggleFullscreen: { p.isFullscreen = true }, onClose: { p.isExpanded = false },
                                  titlebarInset: MoviePlayerNSWindow.trafficLightRoom, onChromeVisible: { MoviePlayerNSWindow.current?.setChrome(visible: $0) })
        }
        .ignoresSafeArea()                            // the picture and the controls run under the transparent title bar, not below it
        .atlas("control.player.expanded")
        .environment(container.settings).environment(\.container, container)
        .reddyTheme(container.settings)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Video player")
    }
}

/// The real window for a movie or an episode. A titled, resizable, miniaturizable window: the yellow button is the normal Dock minimise, the red button ends the video,
/// and the green button hands over to the existing full-screen player (so there is one full-screen path, not two).
/// The picture runs under a transparent title bar (no grey strip, no line): the title is drawn by the player's own top row beside the window's buttons, and the buttons
/// fade out and back in with the player's controls.
@MainActor
final class MoviePlayerNSWindow: NSWindow, NSWindowDelegate, PlayerWindowing {
    var onUserClose: (() -> Void)?
    var onFrameChange: ((NSRect) -> Void)?
    var onFullscreenRequest: (() -> Void)?
    private var dismissing = false
    /// The player window on screen (there is one at a time), for the controls to show and hide its buttons.
    static weak var current: MoviePlayerNSWindow?
    /// The leading room the close, minimise and zoom buttons take, with a gap after them.
    static let trafficLightRoom: CGFloat = 64

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    init(content: MoviePlayerWindowRoot) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 960, height: 540),
                   styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        backgroundColor = .black
        appearance = NSAppearance(named: .darkAqua)
        titlebarAppearsTransparent = true
        titleVisibility = .hidden                     // the title stays the window's (Window menu, Mission Control) but is drawn by the player's top row
        titlebarSeparatorStyle = .none
        collectionBehavior = [.fullScreenPrimary, .fullScreenDisallowsTiling]
        let host = NSHostingView(rootView: content)
        host.sizingOptions = []                       // the SwiftUI content must not decide the window's minimum or maximum: the window keeps its own
        contentView = host
        contentMinSize = PlayerWindowGeometry.minimumContent      // set after the content is in, so nothing replaces it
        delegate = self
        tabbingMode = .disallowed
        // Not a document window: no restoration by the system, since the app keeps its own validated frame.
        isRestorable = false
        Self.current = self
    }

    private static let chromeButtons: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]

    /// Shows or fades the close, minimise and zoom buttons with the player's controls. The pointer over them keeps the controls (and so them) shown.
    func setChrome(visible: Bool) {
        let views = Self.chromeButtons.compactMap { standardWindowButton($0) }
        let target: CGFloat = visible ? 1 : 0
        guard views.contains(where: { $0.alphaValue != target }) else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            views.forEach { $0.alphaValue = target }
        } else {
            NSAnimationContext.runAnimationGroup { ctx in ctx.duration = 0.25; views.forEach { $0.animator().alphaValue = target } }
        }
    }

    var frameForSaving: NSRect { frame }

    /// A frame set from code or by accessibility (not only by dragging an edge) never goes below the smallest usable size.
    override func setFrame(_ proposed: NSRect, display flag: Bool) {
        let minFrame = frameRect(forContentRect: NSRect(origin: .zero, size: PlayerWindowGeometry.minimumContent)).size
        var r = proposed
        let w = max(r.width, minFrame.width), h = max(r.height, minFrame.height)
        r.origin.y -= h - r.height; r.size = NSSize(width: w, height: h)
        super.setFrame(r, display: flag)
    }

    func show(frame r: NSRect, title: String) {
        self.title = title
        if isMiniaturized { deminiaturize(nil) }
        setFrame(r, display: true)
        makeKeyAndOrderFront(nil)
    }
    func setTitle(_ t: String) { if title != t { title = t } }
    func setMaximum(_ size: CGSize) { maxSize = CGSize(width: max(size.width, PlayerWindowGeometry.minimumContent.width), height: max(size.height, PlayerWindowGeometry.minimumContent.height)) }
    func hide() { orderOut(nil) }
    func dismiss() { dismissing = true; orderOut(nil); close(); if Self.current === self { Self.current = nil } }

    // The green button and View > Enter Full Screen reach here: route to the existing full-screen player instead of the system's own.
    override func toggleFullScreen(_ sender: Any?) { onFullscreenRequest?() }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if dismissing { return true }
        onUserClose?()
        return false                    // the controller dismisses the window after saving the frame and stopping the session
    }
    func windowDidMove(_ notification: Notification) { if !isMiniaturized { onFrameChange?(frame) } }
    func windowDidEndLiveResize(_ notification: Notification) { if !isMiniaturized { onFrameChange?(frame) } }
}
