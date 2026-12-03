import Foundation
import Observation
import os
#if canImport(CoreFoundation)
import CoreFoundation
#endif

// A built-in responsiveness meter for the targets the owner set: a page opens in under 200 ms, a play press answers in under 100 ms, and the main thread never
// stalls for more than 50 ms (a dropped frame at 60 FPS is 16.7 ms). It watches the main run loop: each pass is timed, a long one is a "slow moment", and an
// action marked at its start (opening a page, pressing play) is finished at the next moment the main thread is idle. Numbers stay on this device and are only
// shown in Settings or copied by the person. The arithmetic is plain functions so it is tested without a screen.

enum MusicPerfBudget {
    static let pageOpenMs = 200.0
    static let playPressMs = 100.0
    static let slowMomentMs = 50.0
    static let frameMs = 1000.0 / 60.0

    enum Kind: String, Sendable, CaseIterable { case pageOpen, playPress, slowMoment }

    static func limit(_ k: Kind) -> Double {
        switch k { case .pageOpen: pageOpenMs; case .playPress: playPressMs; case .slowMoment: slowMomentMs }
    }

    static func exceeds(_ k: Kind, ms: Double) -> Bool { ms > limit(k) }
}

struct MusicPerfSample: Identifiable, Equatable, Sendable {
    var id = UUID()
    var kind: MusicPerfBudget.Kind
    var label: String
    var ms: Double
    var at: Date
}

struct MusicPerfSummary: Equatable, Sendable {
    var count = 0
    var overBudget = 0
    var median = 0.0
    var p95 = 0.0
    var worst = 0.0
}

enum MusicPerfStats {
    /// The value at fraction `p` (0...1) of the sorted list, by nearest rank. Zero for an empty list.
    static func percentile(_ values: [Double], _ p: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let s = values.sorted()
        let i = Int((Double(s.count) * min(1, max(0, p))).rounded(.up)) - 1
        return s[min(s.count - 1, max(0, i))]
    }

    static func summary(_ samples: [MusicPerfSample], kind: MusicPerfBudget.Kind) -> MusicPerfSummary {
        let ms = samples.filter { $0.kind == kind }.map(\.ms)
        return MusicPerfSummary(count: ms.count, overBudget: ms.filter { MusicPerfBudget.exceeds(kind, ms: $0) }.count,
                                median: percentile(ms, 0.5), p95: percentile(ms, 0.95), worst: ms.max() ?? 0)
    }

    static func report(_ samples: [MusicPerfSample]) -> String {
        func line(_ title: String, _ k: MusicPerfBudget.Kind) -> String {
            let s = summary(samples, kind: k)
            return "\(title): \(s.count) measured, \(s.overBudget) over \(Int(MusicPerfBudget.limit(k))) ms, median \(Int(s.median)) ms, 95th \(Int(s.p95)) ms, worst \(Int(s.worst)) ms"
        }
        var out = [line("Page opens", .pageOpen), line("Play presses", .playPress), line("Slow moments", .slowMoment)]
        let worst = samples.sorted { $0.ms > $1.ms }.prefix(10)
        if !worst.isEmpty { out.append("Slowest:"); out += worst.map { "  \($0.kind.rawValue) \($0.label) \(Int($0.ms)) ms" } }
        return out.joined(separator: "\n")
    }
}

/// Everything the run-loop callback touches. The callback runs on the main thread inside a Core Foundation observer, and it must not make Swift's actor-executor check on the way in:
/// a closure that inherits main-actor isolation does that check in its first instructions, and in a run-loop callout that check crashed the app (EXC_BAD_ACCESS inside the runtime's
/// executor identity test). So the callback is `@Sendable` and works only on this lock-protected value; the probe reads the finished samples back outside the callback.
/// `Sendable` is real, not asserted: the one mutable `State` lives behind the lock and every access goes through it.
final class MusicPerfMeter: Sendable {
    struct Mark: Sendable { var kind: MusicPerfBudget.Kind; var label: String; var start: CFAbsoluteTime }
    struct State: Sendable {
        var passStart: CFAbsoluteTime = 0
        var pending: [Mark] = []
        var done: [MusicPerfSample] = []
        var passes = 0
    }
    private let state = OSAllocatedUnfairLock(initialState: State())

    var passCount: Int { state.withLock { $0.passes } }

    /// One run-loop notification. `afterWaiting` starts a pass; anything else ends it (the main thread is about to be idle).
    func tick(afterWaiting: Bool, now: CFAbsoluteTime) {
        state.withLock { s in
            s.passes += 1
            if afterWaiting { s.passStart = now; return }
            if s.passStart > 0 {
                let ms = (now - s.passStart) * 1000
                if ms > MusicPerfBudget.slowMomentMs { Self.add(&s, .slowMoment, s.pending.first?.label ?? "", ms) }
            }
            guard !s.pending.isEmpty else { return }
            let marks = s.pending
            s.pending.removeAll()
            for m in marks { Self.add(&s, m.kind, m.label, (now - m.start) * 1000) }
        }
    }

    func mark(_ kind: MusicPerfBudget.Kind, _ label: String, now: CFAbsoluteTime) {
        guard kind != .slowMoment else { return }
        state.withLock { s in if s.pending.count < 8 { s.pending.append(Mark(kind: kind, label: label, start: now)) } }
    }

    /// The samples finished since the last call, oldest first.
    func takeCompleted() -> [MusicPerfSample] { state.withLock { s in let d = s.done; s.done.removeAll(); return d } }

    func reset() { state.withLock { s in s.pending.removeAll(); s.done.removeAll(); s.passStart = 0 } }

    private static func add(_ s: inout State, _ kind: MusicPerfBudget.Kind, _ label: String, _ ms: Double) {
        s.done.append(MusicPerfSample(kind: kind, label: label, ms: ms, at: Date()))
        if s.done.count > MusicPerfProbe.capacity { s.done.removeFirst(s.done.count - MusicPerfProbe.capacity) }   // never grows without a reader
    }
}

@MainActor @Observable
final class MusicPerfProbe {
    static let shared = MusicPerfProbe()
    nonisolated static let capacity = 400

    private(set) var samples: [MusicPerfSample] = []
    @ObservationIgnored private let meter = MusicPerfMeter()
    @ObservationIgnored private var observer: CFRunLoopObserver?
    /// How many times an observer was really registered (a repeated `start()` must not add one).
    @ObservationIgnored private(set) var registrations = 0

    var isRunning: Bool { observer != nil }
    /// Run-loop notifications seen since the probe started (a test waits on this instead of a delay).
    var passCount: Int { meter.passCount }

    /// Starts watching the main run loop. Safe to call again.
    func start() {
        guard observer == nil else { return }
        let activities: CFRunLoopActivity = [.afterWaiting, .beforeWaiting]
        let meter = meter
        // `@Sendable` keeps the callback nonisolated: no executor check at its entry (see MusicPerfMeter). It touches only the meter.
        let obs = CFRunLoopObserverCreateWithHandler(nil, activities.rawValue, true, 0) { @Sendable _, activity in
            meter.tick(afterWaiting: activity.contains(.afterWaiting), now: CFAbsoluteTimeGetCurrent())
        }
        observer = obs
        registrations += 1
        CFRunLoopAddObserver(CFRunLoopGetMain(), obs, .commonModes)
    }

    /// Stops watching: the observer is removed and invalidated, and what was in flight is dropped. Safe to call again, and to call before `start()`.
    func stop() {
        guard let obs = observer else { return }
        observer = nil
        CFRunLoopRemoveObserver(CFRunLoopGetMain(), obs, .commonModes)
        CFRunLoopObserverInvalidate(obs)
        meter.reset()
    }

    /// An action starts now (a page is asked for, play is pressed). It is finished the next time the main thread is idle.
    func mark(_ kind: MusicPerfBudget.Kind, _ label: String) { meter.mark(kind, label, now: CFAbsoluteTimeGetCurrent()) }

    /// Brings the samples the callback finished into `samples`. Called when the numbers are read, never from the callback.
    func refresh() {
        let fresh = meter.takeCompleted()
        guard !fresh.isEmpty else { return }
        samples.append(contentsOf: fresh)
        if samples.count > Self.capacity { samples.removeFirst(samples.count - Self.capacity) }
        for f in fresh where MusicPerfBudget.exceeds(f.kind, ms: f.ms) { MusicDebugLog.log("perf", "\(f.kind.rawValue) \(f.label) took \(Int(f.ms)) ms (limit \(Int(MusicPerfBudget.limit(f.kind))))") }
    }

    func clear() { _ = meter.takeCompleted(); meter.reset(); samples.removeAll() }
    func report() -> String { refresh(); return MusicPerfStats.report(samples) }
}
