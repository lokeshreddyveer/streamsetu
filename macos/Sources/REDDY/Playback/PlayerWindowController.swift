import AppKit
import Observation

// The movie and episode player as its own native window. The window is only another view of the one playback session
// (`PlaybackCoordinator`): nothing here loads, restarts or reconnects a stream. Opening, collapsing to the bottom bar and
// restoring only show or hide the window; the red Close button is the one thing that stops the session.

/// Where the player window goes and how big it is: pure, so the rules are table-tested without a screen.
struct PlayerWindowGeometry {
    /// The smallest content size at which the existing controls stay usable (the pop-out window uses the same).
    static let minimumContent = CGSize(width: 480, height: 270)
    /// Roughly the height of a standard title bar, so a "16:9 video" window frame is a little taller than its picture.
    static let titleBar: CGFloat = 28

    /// The first opening: about 80% of the display's usable area, in a 16:9 shape that fits, centred.
    static func initial(in visible: NSRect) -> NSRect {
        let w = (visible.width * 0.8).rounded(), h = min((visible.height * 0.8).rounded(), (w * 9 / 16 + titleBar).rounded())
        let width = max(w, minimumContent.width), height = max(h, minimumContent.height + titleBar)
        return NSRect(x: (visible.midX - width / 2).rounded(), y: (visible.midY - height / 2).rounded(), width: width, height: height)
    }

    /// The saved frame when it still makes sense on the displays that are connected now; otherwise a fresh centred one on `preferred`
    /// (the display the person is working on). A frame that left with a disconnected display, or that is mostly off every screen, is never used.
    static func restore(saved: NSRect?, screens: [NSRect], preferred: NSRect?) -> NSRect {
        let fallbackScreen = preferred ?? screens.first ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        guard let s = saved, s.width.isFinite, s.height.isFinite, s.origin.x.isFinite, s.origin.y.isFinite,
              s.width >= minimumContent.width, s.height >= minimumContent.height, !screens.isEmpty else { return initial(in: fallbackScreen) }
        let best = screens.map { ($0, $0.intersection(s)) }.max { area($0.1) < area($1.1) }
        guard let (screen, overlap) = best, area(overlap) >= 0.25 * area(s) else { return initial(in: fallbackScreen) }
        // Fits the display it is on: never bigger than the usable area, and never hanging off an edge.
        let w = min(s.width, screen.width), h = min(s.height, screen.height)
        let x = min(max(s.minX, screen.minX), screen.maxX - w), y = min(max(s.minY, screen.minY), screen.maxY - h)
        return NSRect(x: x, y: y, width: w, height: h)
    }

    private static func area(_ r: NSRect) -> CGFloat { r.isNull || r.isEmpty ? 0 : r.width * r.height }
}

/// The last normal (windowed) frame, kept in the app's preferences (a throwaway suite under test). Full-screen and minimised geometry is never stored.
struct PlayerWindowFrameStore {
    static let key = "player.window.frame"
    let defaults: UserDefaults
    var frame: NSRect? {
        guard let s = defaults.string(forKey: Self.key) else { return nil }
        let r = NSRectFromString(s)
        return r.width > 0 && r.height > 0 ? r : nil
    }
    func save(_ r: NSRect) {
        guard r.width >= PlayerWindowGeometry.minimumContent.width, r.height >= PlayerWindowGeometry.minimumContent.height else { return }
        defaults.set(NSStringFromRect(r), forKey: Self.key)
    }
}

/// The window side, so the lifecycle can be tested without a window server.
@MainActor
protocol PlayerWindowing: AnyObject {
    /// The red Close button, or Close Window: the person ended the video.
    var onUserClose: (() -> Void)? { get set }
    /// The window was moved or resized by the person (a normal-window frame, never full screen).
    var onFrameChange: ((NSRect) -> Void)? { get set }
    /// The green button or the full-screen menu item: the existing full-screen player takes over.
    var onFullscreenRequest: (() -> Void)? { get set }
    var frame: NSRect { get }
    var isMiniaturized: Bool { get }
    func show(frame: NSRect, title: String)
    func setTitle(_ title: String)
    func setMaximum(_ size: CGSize)
    /// Takes the window off screen without ending anything (Collapse to the bar).
    func hide()
    /// Tears the window down for good; it must not call `onUserClose`.
    func dismiss()
}

/// Shows and hides the player window to match the session. `sync()` is called whenever what the session wants changes; it is idempotent.
@MainActor @Observable
final class PlayerWindowController {
    private let playback: PlaybackCoordinator
    private let store: PlayerWindowFrameStore
    private let screens: () -> [NSRect]
    private let preferredScreen: () -> NSRect?
    private let makeWindow: () -> PlayerWindowing
    @ObservationIgnored private var window: PlayerWindowing?
    @ObservationIgnored private var lastFrame: NSRect?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    private(set) var isShown = false
    /// How many windows were ever created: a presentation change must reuse the one window, never make another.
    private(set) var windowsCreated = 0

    init(playback: PlaybackCoordinator, store: PlayerWindowFrameStore,
         screens: @escaping () -> [NSRect] = { NSScreen.screens.map(\.visibleFrame) },
         preferredScreen: @escaping () -> NSRect? = { (NSApplication.shared.mainWindow?.screen ?? NSScreen.main)?.visibleFrame },
         makeWindow: @escaping () -> PlayerWindowing) {
        self.playback = playback; self.store = store; self.screens = screens; self.preferredScreen = preferredScreen; self.makeWindow = makeWindow
        // Native events, no polling: displays changing and quitting are the only moments the geometry needs a second look.
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.displaysChanged() }
        })
        observers.append(nc.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveFrame() }
        })
    }

    // The controller lives as long as the app container, so the two observers need no removal.

    /// Reconciles the window with the session: shown while the session wants it, hidden (not closed, not stopped) otherwise.
    func sync() {
        let wants = playback.wantsPlayerWindow
        if wants {
            if isShown { window?.setTitle(title); return }
            let w = window ?? makeNewWindow()
            let size = screens().reduce(CGSize.zero) { CGSize(width: max($0.width, $1.width), height: max($0.height, $1.height)) }
            w.setMaximum(size)
            w.show(frame: PlayerWindowGeometry.restore(saved: lastFrame ?? store.frame, screens: screens(), preferred: preferredScreen()), title: title)
            isShown = true
        } else if isShown {
            saveFrame()
            window?.hide()
            isShown = false
        }
    }

    /// Collapse to the bottom bar: the session goes on, the window goes away, the frame is remembered.
    func collapse() { playback.isExpanded = false }

    /// The window as it is now (for tests and for the quit path).
    var currentFrame: NSRect? { window?.frame ?? lastFrame }

    private var title: String { playback.title.isEmpty ? "StreamSetu" : playback.title }

    private func makeNewWindow() -> PlayerWindowing {
        let w = makeWindow()
        windowsCreated += 1
        w.onUserClose = { [weak self, weak w] in
            // A callback from a window that has since been replaced must not end the newer session.
            guard let self, let w, self.window === w else { return }
            self.userClosed()
        }
        w.onFrameChange = { [weak self, weak w] r in
            guard let self, let w, self.window === w, !w.isMiniaturized else { return }
            self.lastFrame = r; self.store.save(r)
        }
        w.onFullscreenRequest = { [weak self] in self?.playback.isFullscreen = true }
        window = w
        return w
    }

    /// Close ends the video: the position is saved by `stop()`, the media is released, the window is gone. Calling it twice does nothing.
    private func userClosed() {
        guard let w = window else { return }
        saveFrame()
        window = nil; isShown = false
        w.dismiss()
        playback.stop()
    }

    private func saveFrame() {
        guard let w = window, isShown, !w.isMiniaturized else { return }
        lastFrame = w.frame; store.save(w.frame)
    }

    private func displaysChanged() {
        guard let w = window, isShown else { return }
        let size = screens().reduce(CGSize.zero) { CGSize(width: max($0.width, $1.width), height: max($0.height, $1.height)) }
        w.setMaximum(size)
        let fixed = PlayerWindowGeometry.restore(saved: w.frame, screens: screens(), preferred: preferredScreen())
        if fixed != w.frame { w.show(frame: fixed, title: title) }
    }
}
