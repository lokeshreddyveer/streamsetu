import Foundation

// Asks the sources for what a plan names, with the app's own limits: a few requests at a time, one request for the same thing however many ask, answers kept for as long as their kind
// stays fresh, a failure not repeated at once, and a stored copy shown (with its date) when a source is down. It never decides what a list is; the resolver did.

protocol ExploreFetching: Sendable {
    /// The rows of one source's list, in its order. Throws when the source cannot answer.
    func rows(for plan: ExploreSourcePlan) async throws -> [MusicBrowseItem]
    func sourceName(_ providerID: String) -> String
}

actor ExploreChartCache {
    struct Entry: Codable, Sendable { let fetchedAt: Date; let tracks: [MusicBrowseItem]; let kind: ExploreDataKind }
    /// The most answers kept: the oldest go first.
    static let limit = 64
    /// The most reporting windows of readings kept per chart.
    static let historyLimit = 10

    private struct Persisted: Codable { var entries: [String: Entry]; var history: [String: [ExploreChartSnapshot]] }

    private var entries: [String: Entry] = [:]
    private var history: [String: [ExploreChartSnapshot]] = [:]
    private var failures: [String: (count: Int, until: Date)] = [:]
    private let file: URL?
    private var saveTask: Task<Void, Never>?

    /// A cache that lives on disk when given a file (the app's Explore folder, `defaultFile`), so a chart opened before opens at once after a restart; without one it is in memory (tests).
    init(file: URL? = nil) {
        self.file = file
        loaded = file == nil
    }

    private var loaded: Bool
    /// The stored charts are read the first time any answer is asked, on the actor's own thread, so creating the cache (when Explore opens) never reads the file on the main thread.
    private func load() {
        guard !loaded else { return }
        loaded = true
        if let file, let data = try? Data(contentsOf: file), let p = try? JSONDecoder().decode(Persisted.self, from: data) { entries = p.entries; history = p.history }
    }

    static var defaultFile: URL? {
        guard !TestIsolation.isIsolated else { return nil }
        return MusicStorage.subfolder("Explore").appendingPathComponent("charts.json")
    }

    func fresh(_ key: String, now: Date) -> Entry? {
        load()
        guard let e = entries[key], ExploreCachePolicy.isFresh(fetchedAt: e.fetchedAt, now: now, kind: e.kind, key: key) else { return nil }
        return e
    }
    /// A stored answer however old (for a source that is down, or to show at once while a fresh one is asked).
    func stored(_ key: String) -> Entry? { load(); return entries[key] }

    /// Keeps an answer. An empty answer, or one that holds fewer than half the places of the one already kept, is not kept (a partial read must not replace a valid chart or enter the history).
    func store(_ key: String, kind: ExploreDataKind, tracks: [MusicBrowseItem], now: Date, period: ExploreChartPeriod = .daily) {
        load()
        guard !tracks.isEmpty else { return }
        if let kept = entries[key], tracks.count * 2 < kept.tracks.count { return }
        entries[key] = Entry(fetchedAt: now, tracks: tracks, kind: kind)
        failures[key] = nil
        record(key, keys: tracks.map(ExploreItemKey.key), now: now, period: period)
        if entries.count > Self.limit, let oldest = entries.min(by: { $0.value.fetchedAt < $1.value.fetchedAt })?.key { entries[oldest] = nil; history[oldest] = nil }
        scheduleSave()
    }

    /// One reading per reporting window (the latest of it), the newest `historyLimit` windows kept: reading a chart ten times in one week is one reading, and does not push earlier weeks out.
    private func record(_ key: String, keys: [String], now: Date, period: ExploreChartPeriod) {
        var list = (history[key] ?? []).filter { $0.period == period }
        let window = period.window(of: now)
        let snapshot = ExploreChartSnapshot(at: now, keys: keys, window: window, period: period)
        if let i = list.firstIndex(where: { $0.window == window }) { if list[i].at <= now { list[i] = snapshot } } else { list.append(snapshot) }
        list.sort { $0.window < $1.window }
        if list.count > Self.historyLimit { list.removeFirst(list.count - Self.historyLimit) }
        history[key] = list
    }

    /// How the entries of the chart read at `readAt` moved since the reading of the previous reporting window of the same chart; empty when there is none.
    func movements(_ key: String, keys: [String], readAt: Date, period: ExploreChartPeriod) -> [String: ExploreChartMovement] {
        load()
        guard let previous = ExploreChartComparison.previous(in: history[key] ?? [], readAt: readAt, period: period) else { return [:] }
        return ExploreChartComparison.movements(current: keys, previous: previous)
    }

    /// Marks an answer as old (so it is asked again) without losing it: it is still shown if the source is down. A recorded failure is forgotten, so a person's Refresh is not held back by it.
    func expire(_ key: String) {
        load()
        if let e = entries[key] { entries[key] = Entry(fetchedAt: .distantPast, tracks: e.tracks, kind: e.kind) }
        failures[key] = nil
    }

    func isBlocked(_ key: String, now: Date) -> Bool { (failures[key]?.until ?? .distantPast) > now }

    @discardableResult func noteFailure(_ key: String, now: Date) -> Date {
        let n = (failures[key]?.count ?? 0) + 1
        let until = now.addingTimeInterval(ExploreCachePolicy.failureWait(afterFailures: n))
        failures[key] = (n, until)
        return until
    }

    func clear() { loaded = true; entries = [:]; history = [:]; failures = [:]; scheduleSave() }
    var count: Int { load(); return entries.count }
    func readings(_ key: String) -> [ExploreChartSnapshot] { load(); return history[key] ?? [] }

    /// One write at most every few seconds, whatever the number of charts stored in between.
    private func scheduleSave() {
        guard file != nil, saveTask == nil else { return }
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            await self?.writeNow()
        }
    }

    func writeNow() {
        load()
        saveTask = nil
        guard let file else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(Persisted(entries: entries, history: history)) { try? data.write(to: file, options: .atomic) }
    }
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
    private var capabilities: ExploreCapabilityRegistry
    private let observations: ExploreObservations
    private let verifier: ExploreLanguageVerifier?
    private let genreName: @Sendable (String) -> String?
    private let corrections: @Sendable () -> [String: String]
    private let deadline: TimeInterval
    /// Live charts: a stored answer that is no longer fresh is shown at once while a new one is asked in the background (`onRefreshed` says when it arrived). Off by default (tests ask and wait).
    private var staleWhileRevalidate = false
    private var onRefreshed: (@Sendable () -> Void)?
    private var refreshing = Set<String>()

    init(fetcher: any ExploreFetching, cache: ExploreChartCache = ExploreChartCache(), capabilities: ExploreCapabilityRegistry = .builtIn(),
         now: @escaping @Sendable () -> Date = { Date() }, corrections: @escaping @Sendable () -> [String: String] = { [:] }, deadline: TimeInterval = ExploreOrchestrator.defaultDeadline,
         observations: ExploreObservations = ExploreObservations(file: nil), verifier: ExploreLanguageVerifier? = nil, genreName: @escaping @Sendable (String) -> String? = { _ in nil },
         retryPause: TimeInterval = 0.6) {
        self.retryPause = retryPause
        self.fetcher = fetcher; self.cache = cache; self.capabilities = capabilities; self.now = now; self.corrections = corrections; self.deadline = deadline
        self.observations = observations; self.verifier = verifier; self.genreName = genreName
    }

    func configure(staleWhileRevalidate: Bool, onRefreshed: (@Sendable () -> Void)?) { self.staleWhileRevalidate = staleWhileRevalidate; self.onRefreshed = onRefreshed }

    /// The capabilities change as the tables are learned.
    func update(capabilities: ExploreCapabilityRegistry) { self.capabilities = capabilities }

    /// A person's Refresh: the plan's answers are asked again (the old copies stay as the fallback), and what the sources recently said "none" to is asked again too.
    func refresh(_ plan: ExplorePlan) async {
        for p in plan.plans { await cache.expire(Self.key(for: p)); await observations.forget(ExploreObservations.key(for: p)) }
    }

    /// What was seen the last time each source was asked for this plan.
    func support(for plan: ExploreSourcePlan) async -> ExploreSupport { await observations.support(ExploreObservations.key(for: plan)) }

    /// The songs of a plan's chart whose language is not checked yet, in chart order (the first are the ones on screen).
    func unchecked(_ plan: ExploreSourcePlan) async -> [MusicTrack] {
        guard let verifier, case .verifyRows = plan.languageMode, let rows = await cache.stored(Self.key(for: plan))?.tracks else { return [] }
        let tracks = rows.compactMap { if case .track(let t) = $0 { t } else { nil } }
        return await verifier.unchecked(tracks)
    }

    /// How often the chart of a plan is published, which sets the reporting window a reading belongs to.
    static func period(for plan: ExploreSourcePlan) -> ExploreChartPeriod { plan.window == .week ? .weekly : (plan.window == .month || plan.window?.isLong == true) ? .monthly : .daily }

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

    /// A source that fails once is asked once more after this pause, inside the same deadline (a burst of requests can drop one; a source that has no list says so at once and is not asked again).
    private let retryPause: TimeInterval

    nonisolated static func once<T: Sendable>(more pause: TimeInterval, _ work: @Sendable () async throws -> T) async throws -> T {
        do { return try await work() }
        catch is CancellationError { throw CancellationError() }
        catch {
            // a source that says it has none is not asked again; anything else is tried once more
            if ExploreFailureKind.classify(error) == .definitive { throw error }
            try await Task.sleep(nanoseconds: UInt64(max(0, pause) * 1_000_000_000))
            return try await work()
        }
    }

    func load(_ plan: ExplorePlan, preferences: ExplorePreferences = ExplorePreferences(), offline: Bool = false,
              isPlayable: @escaping @Sendable (MusicTrack) -> Bool = { _ in true }) async -> ExploreResolver.Result<MusicBrowseItem> {
        let asked = plan.plans
        var answers: [(ExploreSourcePlan, ExploreRankedList<MusicBrowseItem>?)] = []
        var pending = 0
        // what each checked chart held, kept per chart so the page describes the list it shows and not the sum of every source's
        var held: [String: (unknown: Int, notes: ExploreLanguageNotes)] = [:]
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
            let chartKey = Self.key(for: p)
            var list = ExploreRankedList(providerID: p.providerID, title: ExploreTitles.title(for: p, sourceName: fetcher.sourceName(p.providerID), genreName: p.genre.flatMap { genreName($0) }), scope: p.scope, items: tracks, asOf: asOf)
            list.movements = await cache.movements(chartKey, keys: tracks.map(ExploreItemKey.key), readAt: asOf, period: Self.period(for: p))
            if case .verifyRows(let wanted) = p.languageMode {
                // The songs of the chart that are verified to be in the language keep the places they have in the chart: the chart's ranking is never renumbered.
                let songs = tracks.compactMap { if case .track(let t) = $0 { t } else { nil } }
                let evidence = await verifier?.evidence(for: songs) ?? [:]
                pending += await verifier?.unchecked(songs).count ?? 0
                var verdicts: [String: Bool] = [:]
                var unknown = 0
                var notes = ExploreLanguageNotes()
                for t in tracks {
                    let v: ExploreLanguageVerdict
                    if case .track(let song) = t { v = ExploreLanguageEvidence.verdict(for: song, evidence: evidence[song.uid], corrections: corrected) } else { v = ExploreLanguageEvidence.verdict(for: t, corrections: corrected) }
                    verdicts[ExploreItemKey.key(t)] = ExploreLanguageEvidence.matches(v, wanted: wanted)
                    if v.isVerified { if !ExploreLanguageEvidence.matches(v, wanted: wanted) { notes.other += 1 } }
                    else if v.special == .instrumental { notes.instrumental += 1 }
                    else if v.special == .multilingual { notes.multilingual += 1 }
                    else { unknown += 1 }
                }
                list = list.filtered { verdicts[ExploreItemKey.key($0)] ?? false }
                held[p.providerID + "|" + String(describing: p.scope)] = (unknown, notes)
            }
            answers.append((p, preferences.apply(list, isPlayable: isPlayable)))
        }
        let everyUnknown = held.values.reduce(0) { $0 + $1.unknown }   // decides which reason an empty answer gets; what the page shows is the shown list's own
        var result = ExploreResolver.assemble(plan, answers: answers, unknownLanguage: everyUnknown, offline: offline && results.allSatisfy { $0.1 == nil })
        result.pendingCheck = pending
        result.unknownLanguage = 0
        // the notes and the unknown count of the list that is shown; when none is, of the first chart that was checked
        if let primary = result.primary, let h = held[primary.providerID + "|" + String(describing: primary.scope)] { result.unknownLanguage = h.unknown; result.languageNotes = h.notes }
        else if let first = asked.first(where: { if case .verifyRows = $0.languageMode { true } else { false } }), let h = held[first.providerID + "|" + String(describing: first.scope)] { result.unknownLanguage = h.unknown; result.languageNotes = h.notes }
        // Several sources can chart one place: the lists after the first say which source they are.
        for i in result.additional.indices {
            if case .languageCollection = result.additional[i].scope { continue }
            result.additional[i].title += " · " + fetcher.sourceName(result.additional[i].providerID)
        }
        return result
    }

    private func revalidate(_ plan: ExploreSourcePlan, key: String, kind: ExploreDataKind) async {
        defer { refreshing.remove(key) }
        let seen = ExploreObservations.key(for: plan)
        let seconds = deadline, fetcher = self.fetcher, retryPause = self.retryPause
        do {
            let rows = try await inFlight.run(key) { try await MusicStreamResolver.withDeadline(seconds) { try await Self.once(more: retryPause) { try await fetcher.rows(for: plan) } } }
            guard !Task.isCancelled, !rows.isEmpty else { return }
            await observations.recordSuccess(seen)
            await cache.store(key, kind: kind, tracks: rows, now: now(), period: Self.period(for: plan))
            onRefreshed?()
        } catch { if !(error is CancellationError) { await cache.noteFailure(key, now: now()); await observations.recordFailure(seen, kind: ExploreFailureKind.classify(error)) } }
    }

    /// One source's rows: a fresh stored answer, else a request (shared with any other asker of the same thing), else a stored copy of any age when the source is down.
    private func read(_ plan: ExploreSourcePlan, offline: Bool) async -> (tracks: [MusicBrowseItem]?, asOf: Date) {
        let key = Self.key(for: plan)
        let kind = Self.dataKind(for: plan, capabilities: capabilities)
        let t = now()
        if let fresh = await cache.fresh(key, now: t) { return (fresh.tracks, fresh.fetchedAt) }
        // stale while revalidate: what is stored is shown now, and one request in the background brings the new answer (never while offline, blocked, or when the source said it has none)
        if staleWhileRevalidate, !offline, let old = await cache.stored(key), !old.tracks.isEmpty, !(await cache.isBlocked(key, now: t)), !(await observations.shouldSkip(ExploreObservations.key(for: plan))), !refreshing.contains(key) {
            refreshing.insert(key)
            Task { [weak self] in await self?.revalidate(plan, key: key, kind: kind) }
            return (old.tracks, old.fetchedAt)
        }
        func stale() async -> (tracks: [MusicBrowseItem]?, asOf: Date) {
            if let old = await cache.stored(key), !old.tracks.isEmpty { return (old.tracks, old.fetchedAt) }
            return (nil, t)
        }
        let blocked = await cache.isBlocked(key, now: t)
        if offline || blocked { return await stale() }
        // A source that recently said it has none is not asked again until its recheck date.
        let seen = ExploreObservations.key(for: plan)
        if await observations.shouldSkip(seen) { return await stale() }
        let seconds = deadline, fetcher = self.fetcher, retryPause = self.retryPause
        do {
            // A source that does not answer in time is let go: the live run saw requests that took 22 s for a country with no chart.
            let rows = try await inFlight.run(key) { try await MusicStreamResolver.withDeadline(seconds) { try await Self.once(more: retryPause) { try await fetcher.rows(for: plan) } } }
            guard !Task.isCancelled else { return (nil, t) }
            if rows.isEmpty { await cache.noteFailure(key, now: now()); await observations.recordFailure(seen, kind: .empty); return await stale() }
            let at = now()
            await observations.recordSuccess(seen)
            await cache.store(key, kind: kind, tracks: rows, now: at, period: Self.period(for: plan))
            return (rows, at)
        } catch {
            if !(error is CancellationError) { await cache.noteFailure(key, now: now()); await observations.recordFailure(seen, kind: ExploreFailureKind.classify(error)) }
            return await stale()
        }
    }

    #if DEBUG
    /// For the Debug driver only (in-memory, STREAMSETU_TESTING): puts deterministic readings of a chart into the cache, so rank movement can be seen on screen without any fabricated data reaching real content.
    func debugSeed(_ plan: ExplorePlan, readings: [[MusicBrowseItem]], now: Date = Date()) async {
        guard ProcessInfo.processInfo.environment["STREAMSETU_TESTING"] != nil, let p = plan.plans.first else { return }
        await cache.clear()
        let period = Self.period(for: p), kind = Self.dataKind(for: p, capabilities: capabilities)
        // the last reading is now; each earlier one is one reporting window of this chart before the next
        for (i, rows) in readings.enumerated() {
            await cache.store(Self.key(for: p), kind: kind, tracks: rows, now: period.shifted(now, windows: readings.count - 1 - i), period: period)
        }
    }
    #endif
}
