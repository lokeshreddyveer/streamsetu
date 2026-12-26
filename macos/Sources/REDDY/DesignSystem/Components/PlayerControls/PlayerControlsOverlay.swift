import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Controls shown over the video (inline and fullscreen). Fades out after a few seconds of inactivity while playing.
struct PlayerControlsOverlay: View {
    let playback: PlaybackCoordinator
    var program: EPGProgram?
    var nextProgram: EPGProgram?
    var isFullscreenPlayer = false
    var onToggleFullscreen: () -> Void = {}
    var onChannelList: (() -> Void)?
    var onClose: (() -> Void)?
    /// In a window whose video runs under a transparent title bar: the room the window's own buttons (close, minimise, zoom) take on the leading side of the top row.
    /// The title then sits in the same row as those buttons. Zero elsewhere.
    var titlebarInset: CGFloat = 0
    /// Told whenever the controls appear or fade, so a window can show and hide its own buttons with them.
    var onChromeVisible: ((Bool) -> Void)?

    @Environment(AppSettings.self) private var settings
    @Environment(\.container) private var container
    @Environment(AppState.self) private var appState: AppState?          // the separate player window has none
    @State private var visible = true
    @State private var hideTask: Task<Void, Never>?
    @State private var lastReveal = Date.distantPast
    @State private var showDiagnostics = false
    /// The playlist whose login is being edited from the failure card (when the saved login is missing).
    @State private var editingSource: PlaylistSource?
    @State private var showPicture = false
    @State private var showSearch = false
    @State private var showOnlineSubs = false
    @State private var showGoTo = false
    @State private var dismissedBufferingHint = false
    @State private var size: CGSize = .zero
    @State private var lastDrag: CGSize = .zero
    @State private var overControls = false
    /// A–B repeat points, in seconds (MPV).
    @State private var loopA: Double?
    @State private var loopB: Double?
    /// "Resumed at 42:10 · Start over", shown for a few seconds when a movie continues where it stopped.
    @State private var resumedAt: Double?
    @State private var resumeShownFor: String?
    @State private var upNextDismissedFor: String?
    /// True while any menu is open, so the controls never vanish from under it.
    @State private var menuOpen = false
    /// A seek or a refill has lasted long enough to show the loader (see `PlayerLoaderTiming`).
    @State private var loaderDue = false
    @State private var loaderTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { g in content.background { if playback.isAudioOnly { AudioOnlyBackdrop(playback: playback, program: program) } }.onAppear { size = g.size }.onChange(of: g.size) { _, n in size = n } }
            .sheet(item: $editingSource) { source in if let appState { EditSourceSheet(source: source).environment(appState) } }
    }

    private var content: some View {
        ZStack {
            Color.clear.contentShape(Rectangle())
                .onContinuousHover { phase in if case .active = phase { reveal() } }
                .onTapGesture(count: 2) { onToggleFullscreen() }
                .onTapGesture { playback.togglePause() }
                .gesture(DragGesture(minimumDistance: 4).onChanged { v in
                    guard playback.videoLayout.zoom > 1 else { return }
                    playback.panVideo(by: CGSize(width: v.translation.width - lastDrag.width, height: v.translation.height - lastDrag.height), container: size)
                    lastDrag = v.translation
                }.onEnded { _ in lastDrag = .zero }).atlas("control.player.surface")
            statusLayer.animation(BrandMotion.emphasized, value: failureShown).animation(reduceMotion ? nil : AnimationTokens.quick, value: loaderDue)
            if !playback.numberEntry.isEmpty { numberBadge.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(24).allowsHitTesting(false).transition(.opacity) }
            if playback.repeatedBuffering, !dismissedBufferingHint {
                bufferingHint.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).padding(.top, 70)
            }
            if showDiagnostics || settings.showDiagnosticsOverlay { ObservedScope { DiagnosticsOverlay(metrics: playback.metrics) }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(.top, 56).padding(Spacing.lg).allowsHitTesting(false) }
            if !(visible || !playback.state.isPlaying), playback.state.isPlaying { ObservedScope { detailsLine }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).padding(10).allowsHitTesting(false).transition(.opacity) }
            if let at = resumedAt, !playback.isLive { resumeCard(at).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(.top, 70).padding(.trailing, 16).transition(.opacity) }
            let dismissedNext = upNextDismissedFor          // read here so dismissing the card redraws it
            ObservedScope {          // reads the position every tick: only this child is redrawn by it
                if let next = playback.upNext, !playback.isLive, let d = playback.duration, d > 60, d - playback.position < 30, dismissedNext != playback.current?.itemID, playback.state.isPlaying {
                    upNextCard(next).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(.bottom, 110).padding(.trailing, 16).transition(.opacity)
                }
            }
            if playback.state.isPlaying, let button = skipButton {
                Button { button.action() } label: { Label(button.title, systemImage: "forward.end.fill").font(.system(size: 13, weight: .semibold)).padding(.horizontal, 14).padding(.vertical, 9) }
                    .buttonStyle(.plain).foregroundStyle(.white).background(.black.opacity(0.65), in: Capsule()).overlay(Capsule().strokeBorder(.white.opacity(0.3)))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(.bottom, 110).padding(.trailing, 16).transition(.opacity).atlas("control.player.skipButton")
            }
            VStack(spacing: 0) {
                topBar
                Spacer()
                bottomBar
            }
            .opacity(chromeShown ? 1 : 0)
            .animation(reduceMotion ? nil : AnimationTokens.standard, value: visible)
            .onChange(of: chromeShown, initial: true) { _, shown in onChromeVisible?(shown) }
            if isFullscreenPlayer, playback.isLive, playback.showChannelSwitcher {
                // Opened with Tab, C or Return, or the list button. Esc, a choice or the X button closes it.
                ChannelSwitcherPanel(playback: playback).frame(maxWidth: .infinity, alignment: .leading).transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : AnimationTokens.page, value: playback.showChannelSwitcher)
        .onAppear { reveal() }
        .onChange(of: playback.state) { old, new in
            loaderTask?.cancel()
            switch PlayerLoaderTiming.next(from: old, to: new, shown: loaderDue) {
            case .show: loaderDue = true
            case .hide: loaderDue = false
            case .after: loaderDue = false; loaderTask = Task { try? await Task.sleep(nanoseconds: PlayerLoaderTiming.delayNanoseconds); if !Task.isCancelled { loaderDue = true } }
            }
            reveal()
            if new == .playing, !playback.isLive, let r = playback.current, r.startPosition > 5, resumeShownFor != r.itemID {
                resumeShownFor = r.itemID; withAnimation { resumedAt = r.startPosition }
                Task { try? await Task.sleep(nanoseconds: 7_000_000_000); withAnimation { resumedAt = nil } }
            }
        }
        .onChange(of: playback.current?.itemID) { _, _ in loopA = nil; loopB = nil; resumedAt = nil }
        .sheet(isPresented: $showOnlineSubs) { OnlineSubtitleSheet() }
        .sheet(isPresented: $showGoTo) { GoToTimeSheet { playback.goTo($0) } }
        .sheet(isPresented: $showSearch) {
            PlayerSearchSheet(onChannel: { playback.play(channel: $0, queue: playback.queue) }, onMovie: { playback.play(movie: $0) }, onEpisode: { playback.play(episode: $0, series: $1) })
                .frame(width: 520, height: 520)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { _ in menuOpen = true; visible = true }
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didEndTrackingNotification)) { _ in menuOpen = false; reveal() }
    }

    // MARK: layers

    /// The channel number being typed, with the channel it would open.
    private var numberBadge: some View {
        let n = Int(playback.numberEntry) ?? 0
        let target = PlaybackCoordinator.channel(number: n, in: playback.queue)
        return VStack(alignment: .trailing, spacing: 4) {
            Text(playback.numberEntry).font(.system(size: 56, weight: .bold, design: .rounded)).monospacedDigit()
            Text(target?.name ?? "No channel \(playback.numberEntry)").font(.system(size: 14, weight: .medium)).opacity(0.85).lineLimit(1)
        }
        .foregroundStyle(.white).padding(.horizontal, 20).padding(.vertical, 12)
        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityLabel("Channel \(playback.numberEntry)\(target.map { ", " + $0.name } ?? ", not available")")
    }

    /// Shown once a stream has stalled three times: two one-click ways to a steadier picture.
    private var bufferingHint: some View {
        HStack(spacing: 12) {
            Image(systemName: "wifi.exclamationmark").foregroundStyle(ColorTokens.warning)
            VStack(alignment: .leading, spacing: 2) {
                Text("This stream keeps buffering").font(.system(size: 12, weight: .semibold))
                Text("Your connection or the provider can't keep up. A bigger buffer or the other player may help.").font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
            }
            Button("Use bigger buffer") { dismissedBufferingHint = true; playback.useStabilityBufferingForThisPlaylist() }.buttonStyle(.bordered).controlSize(.small).atlas("control.player.bufferingHint")
            if let alt = playback.availableEngines.first(where: { $0 != playback.activeEngine }) {
                Button("Try \(alt.rawValue)") { dismissedBufferingHint = true; playback.switchEngine(alt) }.buttonStyle(.bordered).controlSize(.small).atlas("control.player.bufferingHint")
            }
            if AssistantFeature.isOn { Button { AssistantLauncher.shared.ask("Why does this stream keep buffering? Diagnose it.") } label: { Label("Ask Setu", systemImage: "sparkles") }.buttonStyle(.bordered).controlSize(.small).atlas("control.player.bufferingHint") }
            Button { dismissedBufferingHint = true } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.7)).accessibilityLabel("Dismiss this hint").help("Dismiss this hint").atlas("control.player.bufferingHint")
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.14)))
        .transition(.opacity)
    }

    @ViewBuilder private var statusLayer: some View {
        switch playback.state {
        case .buffering where !loaderDue, .seeking where !loaderDue:
            EmptyView()                 // a short wait (most seeks, a brief refill) shows no loader: it would only flash
        case .resolving, .preparing, .buffering, .seeking, .recovering:
            VStack(spacing: Spacing.sm) {
                BrandLoader(size: 52, tint: .white)
                if let m = playback.statusMessage { Text(m).font(Typography.bodyMedium).foregroundStyle(.white.opacity(0.85)) }
                else if playback.state == .recovering { Text("Reconnecting…").font(Typography.bodyMedium).foregroundStyle(.white.opacity(0.85)) }
            }.padding(Spacing.xl).background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: LayoutTokens.radius)).allowsHitTesting(false)
        case .failed(let e):
            VStack(spacing: Spacing.md) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 30)).foregroundStyle(ColorTokens.warning)
                Text(e.message).font(Typography.bodyMedium).multilineTextAlignment(.center).frame(maxWidth: 360)
                Text(e.advice).font(Typography.caption).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center).frame(maxWidth: 360)
                HStack {
                    // A missing login is fixed by entering it again, not by retrying: that comes first.
                    if e.kind == .loginMissing, appState != nil, let id = playback.current?.sourceID, let source = try? container?.catalog.source(id: id) {
                        PrimaryButton(title: "Edit Login", symbol: "key") { editingSource = source }.atlas("control.player.errorCard")
                    }
                    PrimaryButton(title: "Try again", symbol: "arrow.clockwise") { playback.retryNow() }.atlas("control.player.errorCard")
                    if let alt = playback.availableEngines.first(where: { $0 != playback.activeEngine }) {
                        SecondaryButton(title: "Use \(alt.rawValue)") { playback.switchEngine(alt) }.atlas("control.player.errorCard")
                    }
                    if AssistantFeature.isOn { SecondaryButton(title: "Ask Setu", symbol: "sparkles") { AssistantLauncher.shared.ask("Why did this fail? Diagnose it and tell me what to do.") }.atlas("control.player.errorCard") }
                }
            }.padding(Spacing.xl).background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: LayoutTokens.radiusLarge))
            .transition(.move(edge: .bottom).combined(with: .opacity))          // the error card rises into place
        case .ended:
            if playback.upNext != nil {
                VStack(spacing: Spacing.sm) {
                    Text("Up next").font(Typography.caption).foregroundStyle(.white.opacity(0.7))
                    PrimaryButton(title: "Play next episode", symbol: "forward.end.fill") { playback.playNextEpisode() }.atlas("menu.playback.nextEpisode")
                }.padding(Spacing.xl).background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: LayoutTokens.radiusLarge))
            }
        default: EmptyView()
        }
    }

    private var failureShown: Bool { if case .failed = playback.state { true } else { false } }

    // MARK: structured overlay regions

    private var showStreamInfo: Bool { showDiagnostics || settings.showDiagnosticsOverlay }

    private var chromeShown: Bool { visible || !playback.state.isPlaying }

    /// Top region: what is playing. One line, never wider than the video.
    private var topBar: some View {
        HStack(spacing: 10) {
            if let onClose { IconButton(symbol: "chevron.down", help: "Back", action: onClose).atlas("control.player.back") }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(playback.title).font(Typography.heading).lineLimit(1).truncationMode(.tail)
                    if playback.isLive { LiveBadge() }
                    if playback.isPrivate {
                        Label("Private", systemImage: "eye.slash.fill").font(.system(size: 11, weight: .semibold)).padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Color.white.opacity(0.18), in: Capsule()).accessibilityLabel("Private viewing: nothing from this is saved")
                    }
                }
                ObservedScope {          // the summary reads the live metrics
                    if showStreamInfo, !technicalSummary.isEmpty {
                        Text(technicalSummary).font(Typography.caption).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                    } else if let program {
                        Text("Now: \(program.title)").font(Typography.caption).foregroundStyle(.white.opacity(0.8)).lineLimit(1).truncationMode(.tail)
                    } else if let s = playback.subtitle, !s.isEmpty {
                        Text(s).font(Typography.caption).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                    }
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            IconButton(symbol: "magnifyingglass", help: "Search the catalog") { showSearch = true; visible = true }.atlas("control.player.search")
        }
        .padding(.horizontal, 14).padding(.leading, titlebarInset).padding(.top, titlebarInset > 0 ? 3 : 10).padding(.bottom, titlebarInset > 0 ? 40 : 24)
        // a soft fall-off rather than a band: dark enough at the top for the title and the window's buttons on any picture, gone well before the picture's middle
        .background(LinearGradient(stops: [.init(color: .black.opacity(0.72), location: 0), .init(color: .black.opacity(0.38), location: 0.45), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
    }

    /// Bottom region: progress on the first row, controls on the second. The second row picks the richest layout that fits
    /// the width it is given, so controls are never squeezed or stacked on top of each other.
    private var bottomBar: some View {
        VStack(spacing: 8) {
            ObservedScope { progressRow }
            ViewThatFits(in: .horizontal) {
                controlsRow(.full)
                controlsRow(.medium)
                controlsRow(.compact)
            }
        }
        .padding(.horizontal, 14).padding(.top, 24).padding(.bottom, 10)
        .contentShape(Rectangle())            // no shade behind the row (the picture shows through), but the whole strip still counts as "over the controls"
        .onHover { overControls = $0 }
    }

    @ViewBuilder private var progressRow: some View {
        if playback.isLive {
            if let p = program {
                HStack(spacing: 8) {
                    Text(TimeFormatter.time(p.start)).font(Typography.timestamp).foregroundStyle(.white.opacity(0.7))
                    ProgressBar(fraction: p.progress(), height: 3)
                    Text(TimeFormatter.time(p.end)).font(Typography.timestamp).foregroundStyle(.white.opacity(0.7))
                }
            }
        } else if let d = playback.duration {
            HStack(spacing: 10) {
                // Each time label keeps the width of its longest value, so the bar never changes length as the numbers change (a skip across 9:59 → 10:00 moved everything).
                SteadyLabel(text: DurationFormatter.clock(playback.position), widest: DurationFormatter.clock(d), alignment: .trailing)
                SeekBar(position: playback.position, duration: d, bufferedAhead: playback.isLive ? 0 : playback.metrics.bufferedAheadSeconds) { playback.seek(to: $0) }
                SteadyLabel(text: "Ends " + Date().addingTimeInterval(max(0, d - playback.position) / max(0.25, playback.rate)).formatted(date: .omitted, time: .shortened), widest: "Ends 12:00 PM", alignment: .leading).foregroundStyle(.white.opacity(0.7))
                SteadyLabel(text: "-" + DurationFormatter.clock(max(0, d - playback.position)), widest: "-" + DurationFormatter.clock(d), alignment: .leading)
            }.foregroundStyle(.white.opacity(0.85))
        }
    }

    private enum RowStyle { case full, medium, compact }

    private func controlsRow(_ style: RowStyle) -> some View {
        HStack(spacing: 8) {
            transport
            volume(slider: style == .full ? 84 : style == .medium ? 56 : nil)
            Spacer(minLength: 8)
            audioMenu
            subtitleMenu
            if style != .compact { ObservedScope { qualityMenu }; sizeMenu }
            switch style {
            case .full: extras
            case .medium: overflowMenu(includeTracks: false)
            case .compact: overflowMenu(includeTracks: true)
            }
            IconButton(symbol: isFullscreenPlayer ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                       help: isFullscreenPlayer ? "Exit full screen" : "Full screen", action: onToggleFullscreen).atlas("shortcut.player.fullscreen")
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var transport: some View {
        HStack(spacing: 6) {
            if playback.isCatchup { Button { playback.goLiveFromCatchup() } label: { Label("Back to live", systemImage: "dot.radiowaves.left.and.right").font(.system(size: 12, weight: .semibold)).padding(.horizontal, 12).frame(height: 30).background(ColorTokens.accentDefault, in: Capsule()) }.buttonStyle(.plain).help("Return to the live stream").atlas("control.player.backToLive") }
            if playback.isLive, isFullscreenPlayer, playback.queue.count > 1 { IconButton(symbol: "list.bullet", help: "Channels and guide (Tab)", active: playback.showChannelSwitcher) { playback.toggleChannelSwitcher() }.atlas("control.player.channelPanel") }
            if playback.isLive { IconButton(symbol: "backward.end.fill", help: "Previous channel") { playback.previousChannelInList() }.atlas("menu.playback.previousChannel") }
            if playback.liveRewindAvailable {
                IconButton(symbol: "gobackward.10", help: "Back 10 seconds") { playback.rewindLive(by: 10) }.atlas("menu.playback.skipBack")
                ObservedScope { livePill }
            }
            else { IconButton(symbol: "gobackward.10", help: "Back 10 seconds") { playback.seek(by: -10) }.atlas("menu.playback.skipBack") }
            IconButton(symbol: playback.state == .playing || playback.state == .buffering ? "pause.fill" : "play.fill", help: "Play / Pause", size: 38) { playback.togglePause() }.atlas("menu.playback.playPause")
            if playback.isLive { IconButton(symbol: "forward.end.fill", help: "Next channel") { playback.nextChannel() }.atlas("menu.playback.nextChannel") }
            else {
                IconButton(symbol: "goforward.10", help: "Forward 10 seconds") { playback.seek(by: 10) }.atlas("menu.playback.skipForward")
                if playback.upNext != nil { IconButton(symbol: "forward.end.alt.fill", help: "Next episode") { playback.playNextEpisode() }.atlas("menu.playback.nextEpisode") }
            }
        }
    }

    /// "LIVE" at the live edge; otherwise how far behind, and a click to jump back.
    @ViewBuilder private var livePill: some View {
        let behind = playback.behindLive
        if behind > 4 {
            Button { playback.goToLiveEdge() } label: {
                Text("−\(Int(behind) / 60):\(String(format: "%02d", Int(behind) % 60)) · Go live").font(.system(size: 11, weight: .semibold)).padding(.horizontal, 10).frame(height: 26)
                    .background(Color.white.opacity(0.14), in: Capsule())
            }.buttonStyle(.plain).help("Jump to the live broadcast").atlas("control.player.goLive")
        } else {
            HStack(spacing: 5) { Circle().fill(ColorTokens.live).frame(width: 7, height: 7); Text("LIVE").font(.system(size: 11, weight: .bold)).tracking(0.5) }.padding(.horizontal, 6)
        }
    }

    private var audioMenu: some View {
        ReddyAudioMenu(tracks: playback.audioTracks, delay: playback.audioDelay, delaySupported: playback.capabilities.audioDelay,
                       processing: playback.audioProcessing, processingSupported: playback.capabilities.audioProcessing,
                       onTrack: { playback.selectAudio($0) }, onDelay: { playback.setAudioDelay($0) }, onProcessing: { playback.setAudioProcessing($0) },
                       channelTrim: playback.isLive && playback.currentChannel != nil ? playback.channelVolumeTrim : nil, onTrim: { playback.setChannelVolumeTrim($0) })
    }

    private var subtitleMenu: some View {
        ReddySubtitleMenu(tracks: playback.subtitleTracks, delay: playback.subtitleDelay, delaySupported: playback.capabilities.subtitleDelay,
                          onTrack: { playback.selectSubtitle($0) }, onDelay: { playback.setSubtitleDelay($0) },
                          onLoadFile: playback.capabilities.externalSubtitles ? { chooseSubtitleFile() } : nil,
                          encoding: playback.externalSubtitle?.encoding, encodingChosen: playback.externalSubtitle?.chosen ?? false,
                          encodingUncertain: playback.externalSubtitle?.ambiguous ?? false, encodingFileName: playback.externalSubtitle?.source.lastPathComponent, onEncoding: { playback.setSubtitleEncoding($0) })
    }

    private var qualityMenu: some View {
        ReddyQualityMenu(options: playback.qualityOptions, selectedID: playback.selectedQualityID, supported: playback.capabilities.qualitySelection,
                         technical: technicalSummary, onSelect: { playback.selectQuality($0) })
    }

    private var sizeMenu: some View {
        ReddyVideoSizeMenu(layout: playback.videoLayout, hasOverride: playback.hasItemLayoutOverride,
                           onMode: { playback.setVideoSizeMode($0) }, onAspect: { playback.setAspectRatio($0) }, onZoom: { playback.setZoom($0) },
                           onReset: { playback.resetVideoLayout() }, onRemember: { playback.rememberLayoutForThisItem() },
                           onForget: { playback.removeItemLayoutOverride() }, onApplyGlobal: { playback.applyLayoutAsGlobalDefault() })
    }

    /// Less-used controls, shown inline when there is room.
    @ViewBuilder private var extras: some View {
        if !playback.isLive { speedMenu }
        if playback.availableEngines.count > 1 { engineMenu }
        if playback.activeEngine == .avPlayer, PiPManager.shared.isSupported { IconButton(symbol: "pip.enter", help: "Picture in Picture") { PiPManager.shared.toggle() }.atlas("control.player.pip") }
        if playback.activeEngine == .avPlayer { AirPlayButton().frame(width: 32, height: 32) }
        extrasMenu
        sleepMenu
        if playback.capabilities.pictureAdjustments { pictureButton }
        if hasTools { toolsMenu }
        if playback.canRecord || playback.recording != nil { recordChip }
        if !playback.isLive, let q = container?.watchQueue, !q.items.isEmpty { queueMenu(q) }
        if playback.screenshotSupported { IconButton(symbol: "camera", help: "Save screenshot") { saveScreenshot() }.atlas("control.player.screenshot") }
        IconButton(symbol: "info.circle", help: "Stream info", active: showDiagnostics) { showDiagnostics.toggle() }.atlas("setting.showDiagnosticsOverlay")
    }

    /// The same controls gathered into one menu when the row is narrow. It is its own (equatable) view on purpose: this overlay
    /// re-renders on every playback tick, and rebuilding an open menu's items closed the submenu under the pointer
    /// (Sleep Timer, More Tools, Open In) before anything in it could be chosen.
    private func overflowMenu(includeTracks: Bool) -> some View {
        PlayerOverflowMenu(playback: playback, includeTracks: includeTracks, showsStreamInfo: showDiagnostics, loopA: $loopA, loopB: $loopB,
                           goToTime: { showGoTo = true }, findSubtitles: { showOnlineSubs = true },
                           saveScreenshot: { saveScreenshot() }, toggleStreamInfo: { showDiagnostics.toggle() })
            .equatable()
    }

    // MARK: tools only some players have

    /// The one skip button offered right now: the recap, the opening or the credits.
    private var skipButton: (title: String, action: () -> Void)? {
        if playback.startOverOffer != nil { return ("Start from the beginning", { playback.startOver() }) }
        if playback.recapEnd != nil { return ("Skip Recap", { playback.skipRecap() }) }
        if playback.introEnd != nil { return ("Skip Intro", { playback.skipIntro() }) }
        if playback.creditsShowing { return ("Skip Credits", { playback.skipCredits() }) }
        return nil
    }

    private var hasTools: Bool { PlayerToolItems.available(for: playback) }

    /// The red dot that starts and stops recording the channel being watched; while it records it shows how long.
    private var recordChip: some View {
        Button {
            if playback.recording != nil { playback.stopRecording(); appState?.toasts.show("Recording saved. Find it in Settings > Library > Recordings.", symbol: "record.circle") }
            else { playback.startRecording { appState?.toasts.show($0, symbol: "exclamationmark.triangle.fill", kind: .warning) } }
        } label: {
            if let r = playback.recording {
                TimelineView(.periodic(from: r.since, by: 1)) { ctx in
                    HStack(spacing: 5) { Circle().fill(.red).frame(width: 8, height: 8); Text(DurationFormatter.clock(ctx.date.timeIntervalSince(r.since))).font(.system(size: 12, weight: .semibold).monospacedDigit()) }
                        .padding(.horizontal, 8).frame(height: 28)
                }
            } else { chip("record.circle") }
        }
        .buttonStyle(.plain).help(playback.recording != nil ? "Stop recording" : "Record this channel").accessibilityLabel(playback.recording != nil ? "Stop recording" : "Record this channel").atlas("control.player.record")
    }

    /// What is lined up to play next: each title can be taken out, or played now.
    private func queueMenu(_ q: WatchQueue) -> some View {
        Menu {
            Section("Up next (\(q.items.count))") {
                ForEach(q.items) { item in
                    Menu(item.title) {
                        Button("Play Now") { q.remove(item.id); if let c = container { PlayActions(container: c, toasts: appState?.toasts ?? ToastCenter()).play(item) } }
                        Button("Remove from Queue") { q.remove(item.id) }
                    }
                }
            }
            Button("Clear Queue", role: .destructive) { q.clear() }
        } label: { chip("list.bullet") }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("Up next: \(q.items.count) in the queue").accessibilityLabel("Queue").atlas("control.player.queue")
    }

    private var toolsMenu: some View {
        Menu { toolItems } label: { chip("wand.and.stars") }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("Chapters, repeat, frame step, volume boost").accessibilityLabel("More tools").atlas("control.player.tools")
    }

    private var toolItems: some View { PlayerToolItems(playback: playback, loopA: $loopA, loopB: $loopB) }

    // MARK: cards and the quiet line

    /// One small faint line along the bottom edge while the controls are hidden: picture size, format and sound.
    private var detailsLine: some View {
        let m = playback.metrics
        let audio = playback.audioTracks.first(where: { $0.isSelected }) ?? playback.audioTracks.first
        let name: String? = audio.flatMap { PlayerMath.isGenericTrackLabel($0.label) ? nil : $0.label } ?? m.audioCodec.map { PlayerMath.audioCodecLabel($0) }
        let parts: [String?] = [m.height > 0 ? PlayerMath.qualityLabel(width: m.width, height: m.height) : nil, m.videoCodec.map { PlayerMath.videoCodecLabel($0) }, name]
        return Text(parts.compactMap { $0 }.joined(separator: " · ")).font(.system(size: 11, weight: .medium)).monospacedDigit()
            .foregroundStyle(.white.opacity(0.7)).padding(.horizontal, 8).padding(.vertical, 3).background(.black.opacity(0.35), in: Capsule())
    }

    private func resumeCard(_ at: Double) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.clockwise.circle")
            Text("Resumed at \(DurationFormatter.clock(at))").font(Typography.bodyMedium)
            Button("Start over") { playback.seek(to: 0); withAnimation { resumedAt = nil } }.buttonStyle(.plain).foregroundStyle(ColorTokens.accentDefault).font(Typography.bodyMedium).atlas("control.player.resumeCard")
            Button { withAnimation { resumedAt = nil } } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.7)).accessibilityLabel("Dismiss").help("Dismiss").atlas("control.player.resumeCard")
        }
        .foregroundStyle(.white).padding(.horizontal, 14).padding(.vertical, 8).background(.black.opacity(0.72), in: Capsule())
    }

    private func upNextCard(_ e: Episode) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Up next").font(Typography.caption).foregroundStyle(.white.opacity(0.7))
                Text("S\(e.seasonNumber) E\(e.episodeNumber) · \(e.title)").font(Typography.bodyMedium).lineLimit(1)
            }
            PrimaryButton(title: "Play now", symbol: "play.fill") { playback.playNextEpisode() }.atlas("control.player.upNextCard")
            Button { upNextDismissedFor = playback.current?.itemID } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.7)).accessibilityLabel("Dismiss").help("Dismiss").atlas("control.player.upNextCard")
        }
        .foregroundStyle(.white).padding(.horizontal, 14).padding(.vertical, 10).background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func chip(_ symbol: String) -> some View { PlayerChip(symbol: symbol) }

    @ViewBuilder private func volume(slider width: CGFloat?) -> some View {
        HStack(spacing: 6) {
            IconButton(symbol: playback.isMuted || playback.volume == 0 ? "speaker.slash.fill" : playback.volume < 0.5 ? "speaker.wave.1.fill" : "speaker.wave.2.fill", help: playback.isMuted ? "Unmute" : "Mute") { playback.isMuted.toggle() }.atlas("setting.volume")
            if let width {
                Slider(value: Binding(get: { playback.isMuted ? 0 : playback.volume }, set: { playback.volume = $0; playback.isMuted = false }), in: 0...1)
                    .frame(width: width).controlSize(.small).accessibilityLabel("Volume")
            }
        }
    }

    private var technicalSummary: String {
        let m = playback.metrics
        var parts: [String] = []
        if m.width > 0 { parts.append(m.resolution) }
        if let f = m.frameRate, f > 0 { parts.append(String(format: "%.0f fps", f)) }
        if let v = m.videoCodec { parts.append(v) }
        if m.observedBitrate > 0 { parts.append(m.bitrateText) }
        return parts.joined(separator: " · ")
    }

    /// "Stop playback after…". While one is running the icon is lit and the menu says how long is left.
    private var extrasItems: some View { PlayerTitleItems(playback: playback, goToTime: { showGoTo = true }, findSubtitles: { showOnlineSubs = true }) }

    private var extrasMenu: some View {
        Menu { extrasItems } label: { chip("slider.horizontal.3") }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("Go to a time, subtitles online, remembered settings").accessibilityLabel("Title options").atlas("control.player.extras")
    }

    private var sleepMenu: some View {
        Menu {
            if let t = playback.sleepTimer {
                TimelineView(.periodic(from: .now, by: 1)) { _ in Text("Stops in \(SleepTimer.label(forRemaining: t.remaining()))") }
                Button("Cancel Sleep Timer") { playback.cancelSleepTimer() }
                Divider()
            }
            ForEach(SleepTimer.presets, id: \.self) { m in Button("Stop after \(m) minutes") { playback.startSleepTimer(minutes: m) } }
            if !playback.isLive, playback.duration != nil { Button("Stop at the end") { playback.startSleepTimerAtEndOfItem() } }
        } label: {
            Image(systemName: playback.sleepTimer == nil ? "moon.zzz" : "moon.zzz.fill").font(.system(size: 14, weight: .semibold)).frame(width: 32, height: 32)
                .background(Color.white.opacity(0.08), in: Circle()).foregroundStyle(playback.sleepTimer == nil ? ColorTokens.textPrimary : ColorTokens.accentDefault)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("Sleep timer").accessibilityLabel("Sleep timer").atlas("menu.playback.sleepTimer")
    }

    private var pictureButton: some View {
        IconButton(symbol: "slider.horizontal.3", help: "Picture: brightness, contrast, colour", active: !playback.picture.isDefault) { showPicture.toggle() }
            .popover(isPresented: $showPicture, arrowEdge: .top) { ReddyPicturePanel(picture: playback.picture) { playback.setPicture($0) } }.atlas("setting.picture")
    }

    /// Opens a file chooser for a subtitle file and hands the choice to the player.
    private func chooseSubtitleFile() {
        let panel = NSOpenPanel()
        panel.title = "Choose a Subtitle File"
        panel.allowedContentTypes = ["srt", "ass", "ssa", "vtt", "sub", "sup"].compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = false; panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let failed: () -> Void = {
            NSSound.beep()
            if let note = playback.subtitleNotice { let alert = NSAlert(); alert.messageText = "This subtitle file can't be loaded"; alert.informativeText = note; alert.runModal() }
        }
        if !playback.loadSubtitleFile(url, completion: { if !$0 { failed() } }) { NSSound.beep() }
    }

    private var engineMenu: some View {
        Menu {
            ForEach(Array(playback.availableEngines).sorted { $0.rawValue < $1.rawValue }) { e in
                Button { playback.switchEngine(e) } label: { Label(e.rawValue, systemImage: e == playback.activeEngine ? "checkmark" : "") }
            }
            if playback.isLive, playback.currentChannel != nil {
                Divider()
                Section("Always use for this channel") {
                    ForEach(PlaybackEnginePreference.allCases) { pref in
                        Button { playback.setChannelEnginePreference(pref == .automatic ? nil : pref) } label: {
                            Label(pref == .automatic ? "Follow playlist and app setting" : pref.rawValue, systemImage: (playback.channelEnginePreference ?? .automatic) == pref ? "checkmark" : "")
                        }
                    }
                }
            }
        } label: { Image(systemName: "cpu").font(.system(size: 14, weight: .semibold)).frame(width: 32, height: 32).background(Color.white.opacity(0.08), in: Circle()) }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("Player engine").atlas("control.player.engineSwitch")
    }

    private var speedMenu: some View {
        Menu {
            ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { r in
                Button { playback.setRate(r) } label: { Label(r == 1 ? "Normal" : "\(r.formatted())×", systemImage: playback.rate == r ? "checkmark" : "") }
            }
        } label: {
            Text(playback.rate == 1 ? "1×" : "\(playback.rate.formatted())×").font(Typography.captionMedium).frame(width: 40, height: 32).background(Color.white.opacity(0.08), in: Capsule())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("Playback speed").atlas("control.player.speed")
    }

    // MARK: helpers

    private func reveal() {
        // The mouse reports many times a second: once the controls are up, the 3 s hide timer is restarted at most every 0.25 s, not per move.
        let now = Date()
        if visible, hideTask != nil, now.timeIntervalSince(lastReveal) < 0.25 { return }
        lastReveal = now
        visible = true
        NSCursor.setHiddenUntilMouseMoves(false)
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if !Task.isCancelled, !overControls, !menuOpen, !NSWorkspace.shared.isVoiceOverEnabled, !NSApplication.shared.isFullKeyboardAccessEnabled {
                visible = false
                if playback.state == .playing && isFullscreenPlayer { NSCursor.setHiddenUntilMouseMoves(true) }
            }
        }
    }

    private func saveScreenshot() {
        guard let img = playback.screenshot() else { return }
        let dir = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0].appendingPathComponent("StreamSetu", isDirectory: true)
        StorageService.ensure(dir)
        let name = "\(playback.title) \(Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false))).png".replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let rep = NSBitmapImageRep(cgImage: img)
        if let data = rep.representation(using: .png, properties: [:]) { try? data.write(to: dir.appendingPathComponent(name)) }
    }
}

/// The round icon a player menu opens from.
/// Draws its content in a body of its own, so what that content reads from the playback model (position, metrics: they change every tick)
/// invalidates this small view and not the whole controls overlay.
private struct ObservedScope<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
}

private struct PlayerChip: View {
    let symbol: String
    var body: some View {
        Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).frame(width: 32, height: 32).background(Color.white.opacity(0.08), in: Circle())
    }
}

/// Chapters, repeat a part, frame by frame and volume boost: in the tools menu, and under More Tools in the narrow-row menu.
private struct PlayerToolItems: View {
    let playback: PlaybackCoordinator
    @Binding var loopA: Double?
    @Binding var loopB: Double?

    static func available(for p: PlaybackCoordinator) -> Bool { p.capabilities.chapters || p.capabilities.abLoop || p.capabilities.frameStep || p.capabilities.volumeBoost }

    var body: some View {
        if !playback.chapters.isEmpty {
            Section("Chapters") { ForEach(playback.chapters) { c in Button("\(c.title)  \(DurationFormatter.clock(c.time))") { playback.seek(to: c.time) } } }
        }
        if !playback.isLive, playback.capabilities.abLoop {
            Section("Repeat a part") {
                Button(loopA == nil ? "Set start here" : "Start: \(DurationFormatter.clock(loopA!))") { loopA = playback.position; applyLoop() }
                Button(loopB == nil ? "Set end here" : "End: \(DurationFormatter.clock(loopB!))") { loopB = playback.position; applyLoop() }.disabled(loopA == nil)
                if loopA != nil || loopB != nil { Button("Clear repeat") { loopA = nil; loopB = nil; applyLoop() } }
            }
        }
        if playback.capabilities.frameStep {
            Section("Frame by frame") {
                Button("Back one frame") { playback.frameStep(forward: false) }
                Button("Forward one frame") { playback.frameStep(forward: true) }
            }
        }
        if playback.capabilities.volumeBoost {
            Toggle("Volume boost (up to 130%)", isOn: Binding(get: { playback.volumeBoost }, set: { playback.volumeBoost = $0 }))
        }
    }

    private func applyLoop() { playback.setLoop(start: loopA, end: loopA != nil && loopB != nil ? loopB : nil) }
}

/// Go to a time, subtitles online, remembered settings: the title options menu, and This Title in the narrow-row menu.
private struct PlayerTitleItems: View {
    let playback: PlaybackCoordinator
    let goToTime: () -> Void
    let findSubtitles: () -> Void
    var body: some View {
        if !playback.isLive { Button("Go to Time…", action: goToTime) }
        Button("Find Subtitles Online…", action: findSubtitles)
        Toggle("Remember Settings for This Title", isOn: Binding(get: { playback.remembersPerTitle }, set: { playback.remembersPerTitle = $0 }))
    }
}

/// The "…" menu of a narrow control row. Equality leaves out the actions (they only reach the overlay's state), so the overlay's
/// re-renders on every playback tick do not rebuild this menu; it updates only when something it lists changes.
private struct PlayerOverflowMenu: View, Equatable {
    let playback: PlaybackCoordinator
    let includeTracks: Bool
    let showsStreamInfo: Bool
    @Binding var loopA: Double?
    @Binding var loopB: Double?
    let goToTime: () -> Void
    let findSubtitles: () -> Void
    let saveScreenshot: () -> Void
    let toggleStreamInfo: () -> Void

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.playback === b.playback && a.includeTracks == b.includeTracks && a.showsStreamInfo == b.showsStreamInfo && a.loopA == b.loopA && a.loopB == b.loopB
    }

    var body: some View {
        Menu {
            if includeTracks {
                if playback.capabilities.qualitySelection, !playback.qualityOptions.isEmpty {
                    Section("Quality") { ForEach(playback.qualityOptions) { q in Button { playback.selectQuality(q.id) } label: { Label(q.label, systemImage: playback.selectedQualityID == q.id ? "checkmark" : "") } } }
                }
                Section("Video size") { ForEach(VideoSizeMode.allCases) { m in Button { playback.setVideoSizeMode(m) } label: { Label(m.rawValue, systemImage: playback.videoLayout.mode == m ? "checkmark" : "") } } }
            }
            if !playback.isLive {
                Section("Speed") { ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { r in Button { playback.setRate(r) } label: { Label(r == 1 ? "Normal" : "\(r.formatted())×", systemImage: playback.rate == r ? "checkmark" : "") } } }
            }
            if playback.availableEngines.count > 1 {
                Section("Engine") { ForEach(Array(playback.availableEngines).sorted { $0.rawValue < $1.rawValue }) { e in Button { playback.switchEngine(e) } label: { Label(e.rawValue, systemImage: e == playback.activeEngine ? "checkmark" : "") } } }
            }
            if playback.activeEngine == .avPlayer, PiPManager.shared.isSupported { Button("Picture in Picture") { PiPManager.shared.toggle() } }
            Section("This Title") { PlayerTitleItems(playback: playback, goToTime: goToTime, findSubtitles: findSubtitles) }
            Menu("Sleep Timer") {
                ForEach(SleepTimer.presets, id: \.self) { m in Button("Stop after \(m) minutes") { playback.startSleepTimer(minutes: m) } }
                if playback.sleepTimer != nil { Divider(); Button("Cancel Sleep Timer") { playback.cancelSleepTimer() } }
            }
            ExternalPlayerMenu(playback: playback)
            if PlayerToolItems.available(for: playback) { Menu("More Tools") { PlayerToolItems(playback: playback, loopA: $loopA, loopB: $loopB) } }
            if playback.screenshotSupported { Button("Save Screenshot", action: saveScreenshot) }
            Button(showsStreamInfo ? "Hide Stream Info" : "Show Stream Info", action: toggleStreamInfo)
        } label: { PlayerChip(symbol: "ellipsis") }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("More controls").accessibilityLabel("More controls").atlas("control.player.overflow")
    }
}

struct DiagnosticsOverlay: View {
    let metrics: PlaybackMetrics
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Stream info").font(Typography.captionMedium)
            row("Engine", metrics.engine.rawValue); row("Container", metrics.container.rawValue.uppercased())
            row("Resolution", metrics.resolution); if let f = metrics.frameRate, f > 0 { row("Frame rate", String(format: "%.0f fps", f)) }
            row("Bitrate", metrics.bitrateText)
            if let v = metrics.videoCodec { row("Video", v) }; if let a = metrics.audioCodec { row("Audio", a) }
            row("Buffer", String(format: "%.1f s", metrics.bufferedAheadSeconds)); row("Stalls", "\(metrics.stallCount)")
            row("Dropped frames", "\(metrics.droppedFrames)")
            if let s = metrics.startupSeconds { row("Startup", String(format: "%.1f s", s)) }
            row("Host", metrics.host)
        }
        .font(Typography.mono).padding(Spacing.md)
        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: LayoutTokens.radius))
        .foregroundStyle(.white)
    }
    private func row(_ k: String, _ v: String) -> some View {
        HStack { Text(k).foregroundStyle(.white.opacity(0.6)).frame(width: 110, alignment: .leading); Text(v) }
    }
}

/// A time label that keeps the width of the widest value it can take, so what sits beside it never moves as the digits change.
struct SteadyLabel: View {
    let text: String
    let widest: String
    var alignment: Alignment = .leading
    var body: some View {
        Text(verbatim: widest).font(Typography.timestamp).hidden()
            .overlay(alignment: alignment) { Text(verbatim: text).font(Typography.timestamp).lineLimit(1).fixedSize() }
            .accessibilityElement(children: .ignore).accessibilityLabel(text)
    }
}

