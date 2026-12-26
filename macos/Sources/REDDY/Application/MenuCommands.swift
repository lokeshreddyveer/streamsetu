import SwiftUI
import UniformTypeIdentifiers

struct MenuCommands: Commands {
    let router: AppRouter
    let playback: PlaybackCoordinator?
    let state: AppState?
    /// While the app is locked no command acts (nothing is opened, navigated to or controlled); only the system's own items (About, Quit, updates) stay.
    let lock: AppLock?
    /// The destination state (the Services commands exist only where the platform's capabilities have services).
    var services: ServiceNavigation?
    /// The host of the service on screen (the generic web model resolves it).
    var activeCommands: (any ActiveServiceCommands)?
    /// Pin state for the Pin/Unpin command; presentation only.
    var servicePins: ServiceMenuPinning?
    private var activeHost: (any ActiveServiceCommands)? {
        guard let services, services.activeService != nil else { return nil }
        return activeCommands
    }
    private var locked: Bool { lock?.isLocked == true }
    /// A service is on screen: ⌘R and ⌘← / ⌘→ belong to it (Reload, Back, Forward), so the playlist refresh and the 10-second skips step aside.
    private var serviceShowing: Bool { services?.activeService != nil }
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openURL) private var openURL

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { AppUpdater.shared.checkForUpdates() }.disabled(!AppUpdater.shared.isAvailable).atlas("menu.app.checkForUpdates")
        }
        CommandGroup(replacing: .newItem) {
            Button("Add Playlist…") { router.modal = .addPlaylist }.keyboardShortcut("n").disabled(locked).atlas("menu.file.addPlaylist")
            Button("Open Video File…") { openVideoFile() }.keyboardShortcut("o").disabled(locked).atlas("menu.file.openVideoFile")
            Button("Files and Servers…") { openWindow(id: "files") }.disabled(locked).atlas("menu.file.filesAndServers")
            Button("Refresh All Playlists") { state?.syncAll() }.keyboardShortcut("r").disabled(locked || serviceShowing).atlas("menu.file.refreshAll")
        }
        CommandGroup(replacing: .help) {
            Button("Send Feedback…") { openWindow(id: "feedback") }.disabled(locked).atlas("menu.help.sendFeedback")
            Button("Get Set Up…") { NotificationCenter.default.post(name: .openFirstRunSetup, object: nil) }.disabled(locked || serviceShowing).atlas("menu.help.getSetUp")
            Button("Keyboard Shortcuts") { openWindow(id: "shortcuts") }.keyboardShortcut("/", modifiers: .command).disabled(locked).atlas("menu.help.keyboardShortcuts")
            Divider()
            Button("StreamSetu Support") { openURL(AppLinks.support) }.atlas("menu.help.support")
            Button("User Guide") { openURL(AppLinks.guide) }.atlas("menu.help.userGuide")
            Button("Release Notes") { openURL(AppLinks.releaseNotes) }.atlas("menu.help.releaseNotes")
            Button("Privacy Policy") { openURL(AppLinks.privacy) }.atlas("menu.help.privacyPolicy")
            Button("Report a Security Issue…") { openURL(AppLinks.securityReport) }.atlas("menu.help.reportSecurity")
            Divider()
            if AssistantFeature.isOn { Button("Ask Setu") { AssistantLauncher.shared.ask(nil) }.keyboardShortcut("/", modifiers: [.command, .option]).disabled(locked || serviceShowing).atlas("menu.help.askSetu") }
        }
        // View menu: the Music sidebar and details panel (HIG: a menu command and a shortcut for hidden panes; titles say Show or Hide; items are greyed out, not hidden).
        CommandGroup(after: .sidebar) {
            let chrome = MusicChromeState.shared
            let musicOn = services?.active == .music
            Button(chrome.sidebarIsExpanded ? "Collapse Music Sidebar" : "Expand Music Sidebar") { chrome.sidebarToggleRequest += 1 }
                .keyboardShortcut("s", modifiers: [.control, .command]).disabled(locked || !musicOn || !chrome.canToggleSidebar).atlas("menu.view.musicSidebar")
            Button(chrome.panelShown ? "Hide Details Panel" : "Show Details Panel") { chrome.panelToggleRequest += 1 }
                .keyboardShortcut("i", modifiers: [.control, .command]).disabled(locked || !musicOn || !chrome.canTogglePanel).atlas("menu.view.musicPanel")
        }
        CommandGroup(after: .toolbar) {
            let musicOn = services?.active == .music
            Button("Music Command Palette") { MusicChromeState.shared.paletteOpen = true }
                .keyboardShortcut("k", modifiers: [.command, .shift]).disabled(locked || !musicOn).atlas("menu.view.musicPalette")
        }
        CommandMenu("Navigate") {
            ForEach(Array(AppTab.allCases.enumerated()), id: \.offset) { i, tab in
                Button(tab.title) { router.navigate(tab) }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)"))).disabled(locked).atlasCovers("menu.navigate.home")
            }
            if let services, !services.isKidsProfile {
                // ⌘7 opens Podcasts in the main window, whether or not it has its place in the top bar.
                Button("Podcasts") { services.selectPodcasts() }.keyboardShortcut("7").disabled(locked).atlas("menu.navigate.podcasts")
                Button("Music") { services.selectMusic() }.keyboardShortcut("8").disabled(locked).atlas("menu.navigate.music")
            }
            if let services, !services.services.isEmpty {
                // ⌘6 opens the Services list in the top bar (never one particular service; there are no per-service shortcuts). ⌘0 goes back to StreamSetu, to the section that was open (⌘1 to ⌘5 also leave the service and open that tab).
                Button("Services") { NotificationCenter.default.post(name: .openServicesList, object: nil) }.keyboardShortcut("6").disabled(locked).atlas("menu.navigate.services")
                Button("StreamSetu") { services.returnToStreamSetu() }.keyboardShortcut("0").disabled(locked || services.navExpanded).atlas("menu.navigate.streamsetu")
            }
            Divider()
            // Music has its own Search (⌘F) and Quick Search (⌘K): while it is open these two would take the keys first and search the rest of the app instead.
            Button("Search") { router.focusTopSearch() }.keyboardShortcut("k").disabled(locked || services?.active == .music).atlas("menu.navigate.search")
            Button("Search in This Screen") { router.focusCurrentScreenSearch() }.keyboardShortcut("f").disabled(locked || serviceShowing || services?.active == .music).atlas("menu.navigate.searchThisScreen")
            Divider()
            Button("Shuffle Recommendations") { state?.shuffleRecommendations() }.keyboardShortcut("r", modifiers: [.command, .shift]).disabled(locked).atlas("menu.navigate.shuffle")
        }
        if let services, !services.services.isEmpty {
            // One Services menu. It acts on the service that is showing; nothing here opens a particular service, and every command is off when none is showing.
            CommandMenu("Services") {
                let host = activeHost
                let on = host != nil && !locked
                Button("Back") { host?.goBack() }.keyboardShortcut(.leftArrow, modifiers: .command).disabled(!on || host?.canGoBack != true).atlas("menu.services.back")
                Button("Forward") { host?.goForward() }.keyboardShortcut(.rightArrow, modifiers: .command).disabled(!on || host?.canGoForward != true).atlas("menu.services.forward")
                Button("Reload") { host?.reload() }.keyboardShortcut("r").disabled(!on).atlas("menu.services.reload")
                Divider()
                Button("Zoom In") { host?.zoomIn() }.keyboardShortcut("=").disabled(!on || host?.canZoomIn != true).atlas("menu.services.zoomIn")
                Button("Zoom Out") { host?.zoomOut() }.keyboardShortcut("-").disabled(!on || host?.canZoomOut != true).atlas("menu.services.zoomOut")
                Button("Actual Size") { host?.resetZoom() }.keyboardShortcut("0", modifiers: [.command, .option]).disabled(!on || host?.isZoomDefault != false).atlas("menu.services.actualSize")
                Divider()
                Button("Open in Default Browser") { host?.openInDefaultBrowser() }.keyboardShortcut("o", modifiers: [.command, .option, .shift]).disabled(!on || host?.canOpenInBrowser != true).atlas("menu.services.openInBrowser")
                if let id = services.activeService, let pins = servicePins {
                    Button(pins.isPinned(id) ? "Unpin from Top Bar" : "Pin to Top Bar") { pins.toggle(id) }.disabled(locked).atlas("menu.services.pin")
                } else {
                    Button("Pin to Top Bar") {}.disabled(true).atlas("menu.services.pin")
                }
                Divider()
                Button("Hide Element on This Page…") { host?.startPickMode() }.disabled(!on || host?.canPickElement != true).atlas("menu.services.hideElement")
                Button("Clear Data…") { if let id = services.activeService, let host { confirmClearData(id, host) } }.disabled(!on).atlas("menu.services.clearData")
            }
        }
        CommandMenu("Playback") {
            Button("Open Multi-View") { openWindow(id: "multiview") }.keyboardShortcut("m", modifiers: [.command, .shift]).disabled(locked).atlas("menu.playback.openMultiView")
            Button("Open Player in New Window") { openWindow(id: "player") }.keyboardShortcut("p", modifiers: [.command, .shift]).disabled(locked || (playback?.current == nil)).atlas("menu.playback.openPlayerWindow")
            Button("Play / Pause") { playback?.togglePause() }.disabled(locked || (playback?.isActive != true)).atlas("menu.playback.playPause")
            Button("Next Channel") { playback?.nextChannel() }.keyboardShortcut("]").disabled(locked || (playback?.isLive != true)).atlas("menu.playback.nextChannel")
            Button("Previous Channel") { playback?.previousChannelInList() }.keyboardShortcut("[").disabled(locked || (playback?.isLive != true)).atlas("menu.playback.previousChannel")
            Button("Last Channel") { playback?.lastChannel() }.keyboardShortcut("l").disabled(locked || (playback?.isLive != true)).atlas("menu.playback.lastChannel")
            Divider()
            Button("Skip Forward 10 Seconds") { playback?.seek(by: 10) }.keyboardShortcut(.rightArrow, modifiers: .command).disabled(locked || serviceShowing).atlas("menu.playback.skipForward")
            Button("Skip Back 10 Seconds") { playback?.seek(by: -10) }.keyboardShortcut(.leftArrow, modifiers: .command).disabled(locked || serviceShowing).atlas("menu.playback.skipBack")
            Button("Next Episode") { playback?.playNextEpisode() }.keyboardShortcut("e").disabled(locked || (playback?.upNext == nil)).atlas("menu.playback.nextEpisode")
            Divider()
            Menu("Sleep Timer") {
                ForEach(SleepTimer.presets, id: \.self) { m in Button("Stop after \(m) minutes") { playback?.startSleepTimer(minutes: m) }.atlas("menu.playback.sleepTimer") }
                Button("Stop at the End of This Episode or Movie") { playback?.startSleepTimerAtEndOfItem() }.disabled(playback?.isLive != false || playback?.duration == nil).atlas("menu.playback.sleepTimerEndOfItem")
                if playback?.sleepTimer != nil { Divider(); Button("Cancel Sleep Timer") { playback?.cancelSleepTimer() }.atlas("menu.playback.sleepTimerCancel") }
            }.disabled(locked || playback?.isActive != true).atlas("menu.playback.sleepTimer")
            Divider()
            Button("Stop") { playback?.stop() }.keyboardShortcut(".").disabled(locked || (playback?.isActive != true)).atlas("menu.playback.stop")
        }
    }

    /// Asks first; clears only the website data of the service on screen (sign-in, cookies, caches), nothing else in the app.
    private func confirmClearData(_ id: ProviderID, _ host: any ActiveServiceCommands) {
        let alert = NSAlert()
        alert.messageText = ServiceDataClearing.confirmationTitle(id.title)
        alert.informativeText = ServiceDataClearing.confirmationMessage(id.title)
        alert.addButton(withTitle: Localized.string("Clear Data")); alert.addButton(withTitle: Localized.string("Cancel"))
        alert.alertStyle = .warning
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task {
            let report = await host.clearServiceDataReporting()
            guard report.remainingRecordCount > 0 else { return }
            let a = NSAlert(); a.alertStyle = .warning
            a.messageText = ServiceDataClearing.resultMessage(.failed, name: id.title)
            a.addButton(withTitle: Localized.string("OK")); a.runModal()
        }
    }

    private func openVideoFile() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false; panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.movie, .audiovisualContent, .item]
        guard panel.runModal() == .OK, let url = panel.url, let playback else { return }
        playback.play(file: url, title: LocalMedia.title(fromFileName: url.lastPathComponent), subtitles: LocalMedia.sidecarURLs(for: url))
        playback.isExpanded = true
    }
}

/// What the Services menu does to the service on screen. Each web model conforms; the menu never sees a particular service.
@MainActor protocol ActiveServiceCommands: AnyObject {
    var canGoBack: Bool { get }
    var canGoForward: Bool { get }
    var canZoomIn: Bool { get }
    var canZoomOut: Bool { get }
    var isZoomDefault: Bool { get }
    func goBack()
    func goForward()
    func reload()
    func zoomIn()
    func zoomOut()
    func resetZoom()
    /// Only a service whose links are confirmed first (Netflix) can open its page in the default browser.
    var canOpenInBrowser: Bool { get }
    func openInDefaultBrowser()
    /// Pick mode ("Hide Element on This Page…"): works even where the page cancels its own right-click menu. Always ends in a notice.
    var canPickElement: Bool { get }
    func startPickMode()
    func clearServiceData() async
    func clearServiceDataReporting() async -> SessionClearing.ClearReport
}

extension ServiceWebModel: ActiveServiceCommands {
    var canZoomIn: Bool { zoom.canZoomIn }
    var canZoomOut: Bool { zoom.canZoomOut }
    var isZoomDefault: Bool { zoom.isDefault }
}

struct ServiceMenuPinning {
    var isPinned: (ProviderID) -> Bool
    var toggle: (ProviderID) -> Void
}
