import Foundation

/// Keeps Music's data fresh while the app is open: every few hours (the person's choice: 4 or 6, or off) it asks every source again for what changes by itself, so a page
/// opens with this morning's releases instead of asking then. Not a daemon (macOS gives no post-quit execution): like the catalog scheduler, a loop that looks at the clock every
/// quarter hour and runs when something is due. It never runs on a locked profile, offline, on a metered link, in low-power mode, or while a song is starting; in a private session it
/// refreshes only public lists. Each step is bounded and isolated, and nothing it fetches is written anywhere but the in-memory lists the pages already use.
@MainActor
final class MusicRefreshScheduler {
    static let shared = MusicRefreshScheduler()

    struct Report: Equatable, Sendable {
        var ranAt: Date
        var steps: [String: Int] = [:]
        var skipped: String?
    }

    private(set) var lastReport: Report?
    private var loop: Task<Void, Never>?
    private var running = false
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// Starts the loop (once). The first look is after a short wait, so the launch is not competing with it.
    func start(hub: MusicHub, firstLook: TimeInterval = 90) {
        guard loop == nil else { return }
        loop = Task { [weak self, weak hub] in
            try? await Task.sleep(nanoseconds: UInt64(firstLook * 1_000_000_000))
            while !Task.isCancelled {
                guard let self, let hub else { return }
                await self.tick(hub: hub)
                try? await Task.sleep(nanoseconds: UInt64(MusicRefreshPlan.checkEvery * 1_000_000_000))
            }
        }
    }

    func stop() { loop?.cancel(); loop = nil }

    /// What the plan says about this moment.
    func context(hub: MusicHub, now: Date = Date()) -> MusicRefreshPlan.Context {
        MusicRefreshPlan.Context(hours: MusicRefreshSettings.hours(defaults), now: now, lastRun: MusicRefreshSettings.lastRun(defaults),
                                 gated: hub.gated, offline: !MusicNetwork.watch.isOnline,
                                 constrained: MusicNetwork.watch.link == .cellular || ProcessInfo.processInfo.isLowPowerModeEnabled,
                                 playbackBusy: hub.player.isBuffering, privateSession: MusicPrivateListening.shared.isOn, notSetUp: hub.needsConsent)
    }

    func tick(hub: MusicHub) async {
        guard !running else { return }
        switch MusicRefreshPlan.decide(context(hub: hub)) {
        case .skip(let why): MusicDebugLog.log("refresh", "skipped: \(why)")
        case .run(let personal): _ = await refresh(hub: hub, personal: personal)
        }
    }

    /// The Refresh now button: runs whatever the person's state allows, due or not.
    @discardableResult
    func refreshNow(hub: MusicHub) async -> Report {
        var c = context(hub: hub); c.lastRun = nil; c.hours = max(c.hours, 4)
        switch MusicRefreshPlan.decide(c) {
        case .skip(let why): let r = Report(ranAt: Date(), skipped: why); lastReport = r; return r
        case .run(let personal): return await refresh(hub: hub, personal: personal)
        }
    }

    // MARK: the steps

    private func refresh(hub: MusicHub, personal: Bool) async -> Report {
        guard !running else { return lastReport ?? Report(ranAt: Date(), skipped: "already running") }
        running = true
        defer { running = false }
        let started = Date()
        var report = Report(ranAt: started)
        let region = MusicRegionChoice.shared.region
        let chosen = MusicTastePreferences.shared.prefs.languages.compactMap { MusicLanguage(rawValue: $0) }.sorted { $0.rawValue < $1.rawValue }
        let languages = MusicRefreshPlan.languages(chosen: chosen, region: region)

        // 1. The feeds that date releases: asked again, so nothing older than this refresh is served from their shared copies.
        await ListenBrainzFeedCache.shared.forget()
        // A feed whose source the person has switched off is not downloaded.
        let on = hub.registry.enabledIDs
        report.steps["listenbrainz"] = MusicLanguageHub.isOn(MusicLanguageHub.listenBrainzIDs, in: on) ? ((try? await Self.bounded(20) { try await MusicFreshReleases().listenBrainz().count }) ?? 0) : 0
        var chartRows = 0
        for l in languages where MusicLanguageHub.isOn(MusicLanguageHub.appleIDs, in: on) {
            chartRows += await withTaskGroup(of: Int.self) { group -> Int in
                for c in MusicFreshReleases.chartCountries(for: l) { group.addTask { (try? await Self.bounded(12) { try await MusicFreshReleases().appleCharts(country: c).count }) ?? 0 } }
                var n = 0
                for await k in group { n += k }
                return n
            }
        }
        report.steps["charts"] = chartRows
        if Task.isCancelled { return finish(report, started) }

        // 2. The release pool of each language, found again and kept where the pages look for it.
        if let source = hub.registry.activeMetadata {
            await MusicFreshPoolStore.shared.forgetAll()
            var pools = 0
            for l in languages {
                let found = await MusicLanguageHub.forApp(provider: source, timeout: 14, sourcesOn: hub.registry.enabledIDs).freshReleases(for: l)
                if !found.isEmpty { pools += 1 }
                if Task.isCancelled { break }
            }
            report.steps["language pools"] = pools
        }
        if Task.isCancelled { return finish(report, started) }

        // 3. Explore: every source's lists for the chosen country, put where Explore reads them.
        report.steps["explore"] = await warmExplore(hub: hub, region: region)
        if Task.isCancelled { return finish(report, started) }

        // 4. Listen Now: what it was built from is asked again, and the page is composed again when it is not the one on screen (a page being read is never reshuffled).
        if personal {
            MusicHomeSignalLoader.forget()
            if hub.nav.section != .home { await MusicHomeFeedModel.shared.open(hub: hub, refresh: true); report.steps["listen now"] = 1 }
        }
        return finish(report, started)
    }

    private func finish(_ report: Report, _ started: Date) -> Report {
        if !Task.isCancelled { MusicRefreshSettings.setLastRun(started, defaults) }
        lastReport = report
        MusicDebugLog.log("refresh", "done in \(Int(Date().timeIntervalSince(started))) s: \(report.steps.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ", "))")
        return report
    }

    /// Each source of Explore on its own, with its own time; the answers go where the page reads them. Returns how many sources answered.
    private func warmExplore(hub: MusicHub, region: String) async -> Int {
        let sources = hub.registry.discovery.filter { $0.id != JioSaavnDiscoveryProvider.id }
        var answered = 0
        for p in sources {
            if Task.isCancelled { break }
            let key = p.id + "|" + (p is any MusicRegionalDiscovery ? region : "") + "|" + Localized.activeCode
            let fetched = try? await MusicStreamResolver.withDeadline(MusicHomeLoaders.sourceDeadline) { () -> [MusicBrowseSection] in
                if let regional = p as? any MusicRegionalDiscovery { return try await MusicDiscoveryFetch.regional(regional, providerID: p.id, region: region) }
                return try await MusicDiscoveryFetch.featured(p)
            }
            guard let raw = fetched, !raw.isEmpty else { continue }
            let resolved = try? await MusicStreamResolver.withDeadline(MusicHomeLoaders.secondChance) { await MusicHomeLoaders.resolve(raw, from: p, strict: false) }
            MusicExploreMemory.setSections(resolved ?? raw, key: key)
            answered += 1
        }
        return answered
    }

    /// One step's answer, or nothing when it takes longer than `seconds`.
    nonisolated private static func bounded<T: Sendable>(_ seconds: TimeInterval, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try await MusicStreamResolver.withDeadline(seconds, work)
    }
}
