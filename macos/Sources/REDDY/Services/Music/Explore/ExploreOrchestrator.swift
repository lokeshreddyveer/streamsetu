import Foundation

// Asks the sources for what a plan names, with the app's own limits: a few requests at a time, one request for the same thing however many ask, answers kept for as long as their kind
// stays fresh, a failure not repeated at once, and a stored copy shown (with its date) when a source is down. It never decides what a list is; the resolver did.

protocol ExploreFetching: Sendable {
    /// The rows of one source's list, in its order. Throws when the source cannot answer.
    func rows(for plan: ExploreSourcePlan) async throws -> [MusicBrowseItem]
    func sourceName(_ providerID: String) -> String
}

actor ExploreChartCache {
    struct Entry: Sendable { let fetchedAt: Date; let tracks: [MusicBrowseItem]; let kind: ExploreDataKind }
    /// The most answers kept: the oldest go first.
    static let limit = 64

    private var entries: [String: Entry] = [:]
    private var failures: [String: (count: Int, until: Date)] = [:]

    func fresh(_ key: String, now: Date) -> Entry? {
        guard let e = entries[key], ExploreCachePolicy.isFresh(fetchedAt: e.fetchedAt, now: now, kind: e.kind, key: key) else { return nil }
        return e
    }
    /// A stored answer however old (for a source that is down).
    func stored(_ key: String) -> Entry? { entries[key] }

    func store(_ key: String, kind: ExploreDataKind, tracks: [MusicBrowseItem], now: Date) {
        entries[key] = Entry(fetchedAt: now, tracks: tracks, kind: kind)
        failures[key] = nil
        if entries.count > Self.limit, let oldest = entries.min(by: { $0.value.fetchedAt < $1.value.fetchedAt })?.key { entries[oldest] = nil }
    }

    func isBlocked(_ key: String, now: Date) -> Bool { (failures[key]?.until ?? .distantPast) > now }

    @discardableResult func noteFailure(_ key: String, now: Date) -> Date {
        let n = (failures[key]?.count ?? 0) + 1
        let until = now.addingTimeInterval(ExploreCachePolicy.failureWait(afterFailures: n))
        failures[key] = (n, until)
        return until
    }

    func clear() { entries = [:]; failures = [:] }
    var count: Int { entries.count }
}

/// One request for the same thing at a time: a second asker waits for the first one's answer. A caller that is cancelled stops waiting; the request goes on for the others.
actor ExploreInFlight {
    private var tasks: [String: Task<[MusicBrowseItem], Error>] = [:]

    func run(_ key: String, _ work: @escaping @Sendable () async throws -> [MusicBrowseItem]) async throws -> [MusicBrowseItem] {
        if let running = tasks[key] { return try await running.value }
        let task = Task { try await work() }
        tasks[key] = task
        defer { tasks[key] = nil }
        return try await task.value
    }

    var running: Int { tasks.count }
}

actor ExploreOrchestrator {
    /// At most this many sources are asked at once.
    static let concurrency = 3
    /// The longest one source is waited for.
    static let defaultDeadline: TimeInterval = 8

    private let fetcher: any ExploreFetching
    private let cache: ExploreChartCache
    private let inFlight = ExploreInFlight()
    private let now: @Sendable () -> Date
    private let capabilities: ExploreCapabilityRegistry
    private let corrections: @Sendable () -> [String: String]
    private let deadline: TimeInterval

    init(fetcher: any ExploreFetching, cache: ExploreChartCache = ExploreChartCache(), capabilities: ExploreCapabilityRegistry = .builtIn(),
         now: @escaping @Sendable () -> Date = { Date() }, corrections: @escaping @Sendable () -> [String: String] = { [:] }, deadline: TimeInterval = ExploreOrchestrator.defaultDeadline) {
        self.fetcher = fetcher; self.cache = cache; self.capabilities = capabilities; self.now = now; self.corrections = corrections; self.deadline = deadline
    }

    /// What kind of data a plan asks for, which sets how long its answer stays fresh.
    static func dataKind(for plan: ExploreSourcePlan, capabilities: ExploreCapabilityRegistry) -> ExploreDataKind {
        if case .collection = plan.languageMode { return .editorialCollection }
        if let cap = capabilities.capability(plan.providerID), cap.providesTrending, plan.window != nil { return .trendingChart }
        return plan.window == .week || plan.window == .month ? .weeklyChart : .dailyRegionalChart
    }

    /// The key an answer is kept and shared under: the source and every parameter that changes what it returns (the language check and the person's filters are applied after).
    static func key(for plan: ExploreSourcePlan) -> String {
        let language: String
        switch plan.languageMode { case .collection(let l): language = "c:" + l; default: language = "" }
        return [plan.providerID, plan.region, plan.type.rawValue, plan.window?.rawValue ?? "", plan.genre ?? "", language, String(plan.limit)].joined(separator: "|")
    }

    func load(_ plan: ExplorePlan, preferences: ExplorePreferences = ExplorePreferences(), offline: Bool = false,
              isPlayable: @escaping @Sendable (MusicTrack) -> Bool = { _ in true }) async -> ExploreResolver.Result<MusicBrowseItem> {
        let asked = plan.plans
        var answers: [(ExploreSourcePlan, ExploreRankedList<MusicBrowseItem>?)] = []
        var unknown = 0
        // the sources are asked together, a few at a time; the answers come back in the plan's order
        let results = await withTaskGroup(of: (Int, [MusicBrowseItem]?, Date).self) { group -> [(Int, [MusicBrowseItem]?, Date)] in
            var out: [(Int, [MusicBrowseItem]?, Date)] = []
            var next = 0
            func start() {
                guard next < asked.count else { return }
                let i = next; next += 1
                group.addTask { let r = await self.read(asked[i], offline: offline); return (i, r.tracks, r.asOf) }
            }
            for _ in 0..<min(Self.concurrency, asked.count) { start() }
            while let done = await group.next() { out.append(done); start() }
            return out.sorted { $0.0 < $1.0 }
        }
        let corrected = corrections()
        for (i, tracks, asOf) in results {
            let p = asked[i]
            guard let tracks else { answers.append((p, nil)); continue }
            var list = ExploreRankedList(providerID: p.providerID, title: ExploreTitles.title(for: p, sourceName: fetcher.sourceName(p.providerID)), scope: p.scope, items: tracks, asOf: asOf)
            if case .verifyRows(let wanted) = p.languageMode {
                // The songs of the chart that are verified to be in the language keep the places they have in the chart: the chart's ranking is never renumbered.
                var verdicts: [String: Bool] = [:]
                for t in tracks {
                    let v = ExploreLanguageEvidence.verdict(for: t, corrections: corrected)
                    verdicts[ExploreItemKey.key(t)] = ExploreLanguageEvidence.matches(v, wanted: wanted)
                    if !v.isVerified { unknown += 1 }
                }
                list = list.filtered { verdicts[ExploreItemKey.key($0)] ?? false }
            }
            answers.append((p, preferences.apply(list, isPlayable: isPlayable)))
        }
        return ExploreResolver.assemble(plan, answers: answers, unknownLanguage: unknown, offline: offline && results.allSatisfy { $0.1 == nil })
    }

    /// One source's rows: a fresh stored answer, else a request (shared with any other asker of the same thing), else a stored copy of any age when the source is down.
    private func read(_ plan: ExploreSourcePlan, offline: Bool) async -> (tracks: [MusicBrowseItem]?, asOf: Date) {
        let key = Self.key(for: plan)
        let kind = Self.dataKind(for: plan, capabilities: capabilities)
        let t = now()
        if let fresh = await cache.fresh(key, now: t) { return (fresh.tracks, fresh.fetchedAt) }
        func stale() async -> (tracks: [MusicBrowseItem]?, asOf: Date) {
            if let old = await cache.stored(key), !old.tracks.isEmpty { return (old.tracks, old.fetchedAt) }
            return (nil, t)
        }
        let blocked = await cache.isBlocked(key, now: t)
        if offline || blocked { return await stale() }
        let seconds = deadline, fetcher = self.fetcher
        do {
            // A source that does not answer in time is let go: the live run saw requests that took 22 s for a country with no chart.
            let rows = try await inFlight.run(key) { try await MusicStreamResolver.withDeadline(seconds) { try await fetcher.rows(for: plan) } }
            guard !Task.isCancelled else { return (nil, t) }
            if rows.isEmpty { await cache.noteFailure(key, now: now()); return await stale() }
            let at = now()
            await cache.store(key, kind: kind, tracks: rows, now: at)
            return (rows, at)
        } catch {
            if !(error is CancellationError) { await cache.noteFailure(key, now: now()) }
            return await stale()
        }
    }
}
