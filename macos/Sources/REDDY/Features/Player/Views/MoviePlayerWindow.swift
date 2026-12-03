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
            PlayerControlsOverlay(playback: p, onToggleFullscreen: { p.isFullscreen = true }, onClose: { p.isExpanded = false })
        }
        .atlas("control.player.expanded")
        .environment(container.settings).environment(\.container, container)
        .reddyTheme(container.settings)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Video player")
    }
}

/// The real window for a movie or an episode. A titled, resizable, miniaturizable window: the yellow button is the normal Dock minimise, the red button ends the video,
/// and the green button hands over to the existing full-screen player (so there is one full-screen path, not two).
@MainActor
final class MoviePlayerNSWindow: NSWindow, NSWindowDelegate, PlayerWindowing {
    var onUserClose: (() -> Void)?
    var onFrameChange: ((NSRect) -> Void)?
    var onFullscreenRequest: (() -> Void)?
    private var dismissing = false

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    init(content: MoviePlayerWindowRoot) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 960, height: 540),
                   styleMask: [.titled, .closable, .miniaturizable, .resizable],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        backgroundColor = .black
        appearance = NSAppearance(named: .darkAqua)
        collectionBehavior = [.fullScreenPrimary, .fullScreenDisallowsTiling]
        let host = NSHostingView(rootView: content)
        host.sizingOptions = []                       // the SwiftUI content must not decide the window's minimum or maximum: the window keeps its own
        contentView = host
        contentMinSize = PlayerWindowGeometry.minimumContent      // set after the content is in, so nothing replaces it
        delegate = self
        tabbingMode = .disallowed
        // Not a document window: no restoration by the system, since the app keeps its own validated frame.
        isRestorable = false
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
    func dismiss() { dismissing = true; orderOut(nil); close() }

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
