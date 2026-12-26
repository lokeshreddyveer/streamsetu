import SwiftUI
import AppKit

/// TV Guide. Finds the model kept for this profile and playlist (the time window, scope and channels survive a tab switch) and shows it.
struct GuideScreen: View {
    @Environment(\.container) private var container
    @Environment(AppState.self) private var state

    var body: some View {
        if let c = container {
            GuideScreenContent(vm: c.screens.model(ScreenKey(screen: .guide, profile: c.profiles.activeID, source: state.activeSourceID), revision: c.parental.restrictionRevision) { GuideViewModel() })
        } else {
            GuideScreenContent(vm: GuideViewModel())
        }
    }
}

/// Fixed channel labels on the left, a time grid on the right that moves horizontally.
/// The screen is split by what each part reads: the toolbar and the ruler read the time window, the now line reads its own clock, the list reads the
/// channels and each row reads its own programmes. A horizontal scroll, a batch of programmes or the clock moving re-draws those parts, never the
/// thousands-long channel list around them.
private struct GuideScreenContent: View {
    @Environment(\.container) private var container
    @Environment(AppState.self) private var state
    @Environment(AppRouter.self) private var router
    @Environment(AppSettings.self) private var settings
    @Bindable var vm: GuideViewModel

    private var reloadKey: String { "\(vm.uid)-\(state.catalogVersion)-\(String(describing: scope))-\(state.activeSourceID?.uuidString ?? "")" }

    private var scope: GuideScope {
        switch router.selection {
        case .shortcut(.favorites): .favorites
        case .folder(let id): .category(id)
        default: .withGuide
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            GuideToolbar(vm: vm)
            Rectangle().fill(ColorTokens.line).frame(height: 1)
            GuideFreshnessBanner()
            if !state.hasLibrary {
                EmptyStateView(symbol: "list.bullet.rectangle", title: "No playlist", message: "Add a playlist to see its guide.", actionTitle: "Add playlist") { router.modal = .addPlaylist }
            } else if vm.loading { LoadingView(label: "Loading guide…") }
            else if vm.channels.isEmpty { empty }
            else { grid }
        }
        .focusable().focusEffectDisabled()
        .onKeyPress(.leftArrow) { vm.shift(hours: -0.5); return .handled }
        .onKeyPress(.rightArrow) { vm.shift(hours: 0.5); return .handled }
        .task { vm.hours = settings.guideHoursVisible }
        .task(id: reloadKey) {
            vm.scope = scope; vm.sourceID = state.activeSourceID
            guard let c = container else { return }
            // Same catalog, scope and playlist as the last read, and the window not stale: keep the grid as it was.
            if vm.loadedKey == reloadKey, !vm.channels.isEmpty, vm.isFresh(maxAge: ScreenRetention.guideMaxAge) { return }
            if vm.loadedKey != nil, !vm.isFresh(maxAge: ScreenRetention.guideMaxAge) { vm.windowStart = GuideViewModel.snap(Date().addingTimeInterval(-30 * 60)) }          // a stale window starts at "now" again, as a fresh screen would
            await vm.reload(c)
            if !Task.isCancelled { vm.markLoaded(reloadKey) }
        }
        .onDisappear { vm.trimForRetention() }
        .onChange(of: settings.guideHoursVisible) { _, v in vm.hours = v }
    }

    // MARK: grid

    private var grid: some View {
        GeometryReader { g in
            let track = max(300, g.size.width - LayoutTokens.guideChannelWidth)
            VStack(spacing: 0) {
                GuideRuler(vm: vm)
                ZStack(alignment: .topLeading) {
                    GuideChannelList(vm: vm)
                    GuideNowMarker(vm: vm)
                }
            }
            .onAppear { vm.trackWidth = track }
            .onChange(of: track) { _, t in vm.trackWidth = t }
            // Horizontal scrolling moves the time window only over the timeline itself: the monitor checks that the pointer is inside this area, so the toolbar and every other control
            // in the window keep their own scroll events.
            .background(TimelineScrollArea { dx in vm.scroll(points: dx) })
        }
    }

    private var empty: some View {
        let favorites = scope == .favorites
        return EmptyStateView(symbol: "calendar.badge.exclamationmark", title: favorites ? "No favorite channels" : "No programme guide for this view",
                              message: favorites ? "Favorite a few channels to see their schedules here."
                                                 : "Your provider hasn't supplied guide data for these channels, or it is still downloading. You can add a guide (XMLTV) address under Account → Manage playlists.",
                              actionTitle: favorites ? nil : "Manage playlists") { router.modal = .playlists }
    }
}

/// Title, earlier/later, day menu, Now and hours visible. Reads the time window (for the day label), so it is re-drawn as the window moves, on its own.
private struct GuideToolbar: View {
    @Environment(AppSettings.self) private var settings
    let vm: GuideViewModel

    var body: some View {
        HStack(spacing: 8) {
            Text("TV Guide").font(.system(size: 23, weight: .semibold)).tracking(-0.6).lineLimit(1).accessibilityAddTraits(.isHeader)
                .layoutPriority(-1)                               // the title gives way, so the controls are never pushed off the edge
            Spacer(minLength: 8)
            IconButton(symbol: "chevron.left", help: "Earlier", size: 28) { vm.shift(hours: -vm.hours / 2) }.atlas("screen.guide.grid")
            Menu {
                ForEach(0..<7, id: \.self) { i in
                    let d = GuideViewModel.evening(daysFromNow: i)
                    Button(i == 0 ? "Today" : i == 1 ? "Tomorrow" : d.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))) { vm.jump(toDay: i) }
                }
            } label: { Label(vm.dayLabel, systemImage: "calendar") }.menuStyle(.button).fixedSize().atlas("screen.guide.grid")
            IconButton(symbol: "chevron.right", help: "Later", size: 28) { vm.shift(hours: vm.hours / 2) }.atlas("screen.guide.grid")
            Button { vm.jumpToNow() } label: { Label("Now", systemImage: "clock") }.fixedSize().atlas("screen.guide.grid")
            Picker("Hours visible", selection: Binding(get: { settings.guideHoursVisible }, set: { settings.guideHoursVisible = $0 })) {
                Text("2h").tag(2.0); Text("3h").tag(3.0); Text("4h").tag(4.0); Text("6h").tag(6.0)
            }.pickerStyle(.segmented).frame(width: 140).labelsHidden().atlas("setting.guideHoursVisible")
        }
        .padding(.horizontal, LayoutTokens.gutter).padding(.vertical, 10)
    }
}

/// The time ruler above the grid. It reads the time window, and is where a move to another two-hour bucket asks the rows on screen to read again.
private struct GuideRuler: View {
    let vm: GuideViewModel

    var body: some View {
        HStack(spacing: 0) {
            Text(vm.windowStart.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))).font(Typography.captionMedium).foregroundStyle(ColorTokens.textSecondary)
                .frame(width: LayoutTokens.guideChannelWidth, height: 28, alignment: .leading).padding(.leading, 12).background(ColorTokens.panel)
            ZStack(alignment: .topLeading) {
                Color.clear
                ForEach(ticks, id: \.self) { t in
                    Text(t.formatted(date: .omitted, time: .shortened)).font(Typography.micro).foregroundStyle(ColorTokens.textSecondary).offset(x: vm.x(for: t) + 4, y: 7)
                    Rectangle().fill(ColorTokens.line).frame(width: 1, height: 28).offset(x: vm.x(for: t))
                }
            }.frame(width: vm.trackWidth, height: 28).clipped()
        }
        .background(ColorTokens.background).overlay(alignment: .bottom) { Rectangle().fill(ColorTokens.line).frame(height: 1) }
        .onChange(of: vm.bucket) { _, _ in vm.windowMoved() }
    }

    private var ticks: [Date] {
        let first = GuideViewModel.snap(vm.windowStart)
        return stride(from: 0.0, through: vm.hours * 3600 + 1800, by: 1800).map { first.addingTimeInterval($0) }.filter { $0 >= vm.windowStart && $0 < vm.windowEnd }
    }
}

/// The channel rows. Reads only the channel list: what each row shows (its programmes, the time window, whether it is playing) is read by the row.
private struct GuideChannelList: View {
    @Environment(\.container) private var container
    let vm: GuideViewModel

    var body: some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 1) {
                ForEach(vm.channels) { ch in
                    GuideRow(channel: ch, vm: vm, onPlay: play)
                        .onAppear { vm.rowAppeared(ch.id) }
                        .onDisappear { vm.rowDisappeared(ch.id) }
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func play(_ ch: Channel) { container?.playback.play(channel: ch, queue: vm.channels) }
}

/// The line at the current time. It keeps its own clock (moved every 30 seconds), so the clock re-draws only this line.
private struct GuideNowMarker: View {
    @Environment(\.reddyAccent) private var accent
    let vm: GuideViewModel
    @State private var clock = Date()

    var body: some View {
        // The zero-size base keeps this view (and so its clock task) present while the line is outside the window.
        ZStack(alignment: .topLeading) { Color.clear.frame(width: 0, height: 0); marker }
            .task { clock = Date(); while !Task.isCancelled { try? await Task.sleep(nanoseconds: 30_000_000_000); clock = Date() } }
    }

    @ViewBuilder private var marker: some View {
        let x = vm.x(for: clock)
        if x >= 0 && x <= vm.trackWidth {
            VStack(spacing: 0) { PulsingDot(color: accent); Rectangle().fill(accent).frame(width: 2) }
                .offset(x: LayoutTokens.guideChannelWidth + x - 4).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}


/// Reports horizontal trackpad and wheel scrolling that happens over this area, and only over this area. A local event monitor sees every scroll in the window, so it checks the pointer
/// is inside before it consumes anything; a horizontal swipe over the toolbar or a menu is left alone, and vertical scrolling is never touched.
private struct TimelineScrollArea: NSViewRepresentable {
    let onScroll: (CGFloat) -> Void

    func makeNSView(context: Context) -> Tracker { let v = Tracker(); v.onScroll = onScroll; return v }
    func updateNSView(_ v: Tracker, context: Context) { v.onScroll = onScroll }

    final class Tracker: NSView {
        var onScroll: (CGFloat) -> Void = { _ in }
        private var monitor: Any?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }          // never takes clicks
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, event.window === self.window, abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) * 1.2 else { return event }
                let inside = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(inside) else { return event }
                MainActor.assumeIsolated { self.onScroll(event.scrollingDeltaX) }
                return nil
            }
        }
    }
}
