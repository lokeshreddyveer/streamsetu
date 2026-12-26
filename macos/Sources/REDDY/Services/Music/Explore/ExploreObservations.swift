import Foundation

// What each source has actually answered, kept so Explore can tell a place a source does not serve (the source said so) from a source that is down for a while. The static capability table says what a
// source is known to be able to give; this says what was seen the last time it was asked. Nothing here names a country or a language: the key is built from the plan.

enum ExploreSupport: String, Codable, Sendable {
    /// The source gave a list for this (and may have since failed for a while).
    case supported
    /// The source said it has none (not found, or an empty list from a source that answers): not asked again until `ExploreObservation.recheckAfter`.
    case unsupported
    /// The source did not answer (network, timeout, server error): says nothing about whether it has the list.
    case temporarilyUnavailable
    /// Never asked.
    case unverified
}

enum ExploreFailureKind: Sendable, Equatable {
    /// The source answered that it does not have this.
    case definitive
    /// The source answered with an empty list.
    case empty
    /// The source did not answer.
    case transient

    static func classify(_ error: Error) -> ExploreFailureKind {
        if let e = error as? MusicError {
            switch e {
            case .notFound, .unsupported: return .definitive
            default: return .transient
            }
        }
        return .transient
    }
}

struct ExploreObservation: Codable, Equatable, Sendable {
    var support: ExploreSupport
    var lastSuccess: Date?
    var lastCheck: Date
    /// Failures in a row since the last success.
    var failures: Int
    /// When an `unsupported` answer may be checked again.
    var recheckAfter: Date?
}

/// How long a "this source has none" answer is believed. An empty list is believed for less time than a source saying "not found": a feed can be empty for a day.
enum ExploreObservationPolicy {
    static let definitive: TimeInterval = 14 * 86_400
    static let empty: TimeInterval = 3 * 86_400
    /// A success older than this no longer makes a source "supported" while it is failing.
    static let successStaleAfter: TimeInterval = 30 * 86_400
}

actor ExploreObservations {
    private var itemsStore: [String: ExploreObservation] = [:]
    private var loaded = false
    /// Read from the file the first time it is needed, on the actor's own thread (creating this never touches the disk).
    private var items: [String: ExploreObservation] {
        get { loadIfNeeded(); return itemsStore }
        set { loaded = true; itemsStore = newValue }
    }
    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        if let file, let data = try? Data(contentsOf: file), let stored = try? JSONDecoder().decode([String: ExploreObservation].self, from: data) { itemsStore = stored }
    }
    private let file: URL?
    private let now: @Sendable () -> Date
    private var dirty = false

    init(file: URL? = ExploreObservations.defaultFile, now: @escaping @Sendable () -> Date = { Date() }) {
        self.file = file; self.now = now
    }

    static var defaultFile: URL? {
        guard !TestIsolation.isIsolated else { return nil }
        return MusicStorage.subfolder("Explore").appendingPathComponent("observations.json")
    }

    /// The key of what was asked: every parameter that changes whether a source has it, and none that only changes how many rows.
    static func key(for plan: ExploreSourcePlan) -> String {
        let language: String
        switch plan.languageMode { case .collection(let l): language = "c:" + l; case .verifyRows: language = "v"; case .none: language = "" }
        return [plan.providerID, plan.region, plan.type.rawValue, plan.window?.rawValue ?? "", plan.genre ?? "", language].joined(separator: "|")
    }

    func observation(_ key: String) -> ExploreObservation? { items[key] }

    /// What is known now: a source that said "none" recently is `unsupported`; one that failed after a success is still `supported` unless the success is old.
    func support(_ key: String) -> ExploreSupport {
        guard let o = items[key] else { return .unverified }
        let t = now()
        switch o.support {
        case .unsupported: if let r = o.recheckAfter, t >= r { return .unverified }; return .unsupported
        case .supported: return .supported
        case .temporarilyUnavailable:
            if let s = o.lastSuccess, t.timeIntervalSince(s) < ExploreObservationPolicy.successStaleAfter { return .supported }
            return .temporarilyUnavailable
        case .unverified: return .unverified
        }
    }

    /// True when the source recently said it has none: it is not asked again until the recheck date.
    func shouldSkip(_ key: String) -> Bool { support(key) == .unsupported }

    func recordSuccess(_ key: String) {
        items[key] = ExploreObservation(support: .supported, lastSuccess: now(), lastCheck: now(), failures: 0, recheckAfter: nil)
        dirty = true; save()
    }

    func recordFailure(_ key: String, kind: ExploreFailureKind) {
        let t = now()
        var o = items[key] ?? ExploreObservation(support: .unverified, lastSuccess: nil, lastCheck: t, failures: 0, recheckAfter: nil)
        o.lastCheck = t; o.failures += 1
        switch kind {
        case .definitive: o.support = .unsupported; o.recheckAfter = t.addingTimeInterval(ExploreObservationPolicy.definitive)
        case .empty:
            // An empty list from a source that has answered before is a bad moment, not a missing list; only a source never seen to answer is believed.
            if o.lastSuccess == nil { o.support = .unsupported; o.recheckAfter = t.addingTimeInterval(ExploreObservationPolicy.empty) } else { o.support = .temporarilyUnavailable }
        case .transient: if o.support != .supported { o.support = .temporarilyUnavailable }
        }
        items[key] = o; dirty = true; save()
    }

    /// Forgets one answer, so the next ask is a fresh look.
    func forget(_ key: String) { if items.removeValue(forKey: key) != nil { dirty = true; save() } }

    /// Forgets what was seen (a person's reset, or a test).
    func clear() { items = [:]; dirty = true; save() }

    var count: Int { items.count }

    private func save() {
        guard dirty, let file else { return }
        dirty = false
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(items) { try? data.write(to: file, options: .atomic) }
    }
}
