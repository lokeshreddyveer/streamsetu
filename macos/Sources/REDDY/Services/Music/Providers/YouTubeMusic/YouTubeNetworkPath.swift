import Foundation

/// Which address family a call to YouTube goes out over. YouTube judges a connection per family: from one Mac the guest clients can be refused over IPv6 and answered over IPv4 (as measured), or the other
/// way round on another network. So a lookup asks over the family that last worked, and when that one is refused, slow or broken it asks over the other, and the family that gets an answer is the one used next.
enum IPFamily: String, Sendable { case v4, v6
    var other: IPFamily { self == .v4 ? .v6 : .v4 }
}

final class YouTubeNetworkPath: @unchecked Sendable {
    static let shared = YouTubeNetworkPath()
    /// The family the current call is made over; the transport reads it. Set only by `run`.
    @TaskLocal static var forced: IPFamily?

    /// How long the first family may take before the other one is asked.
    let firstTryTimeout: TimeInterval
    private let lock = NSLock()
    private var current: IPFamily
    private(set) var switches = 0

    init(preferred: IPFamily = .v4, firstTryTimeout: TimeInterval = 4) {
        self.current = preferred; self.firstTryTimeout = firstTryTimeout
    }

    var preferred: IPFamily { lock.withLock { current } }
    func prefer(_ f: IPFamily) { lock.withLock { if current != f { current = f; switches += 1 } } }

    struct Answer: @unchecked Sendable {
        var response: YTMResponse?
        /// The family that gave the answer that was used (nil when none did).
        var family: IPFamily?
        /// Both families were asked and YouTube turned each one away with its "not a bot" answer. Only then is it an IP-level block worth closing the gate for.
        var refusedEverywhere: Bool
        var requests: Int
    }

    /// YouTube's "confirm you're not a bot" answer to a player request.
    static func isBotRefusal(_ r: YTMResponse) -> Bool {
        let s = r.dict["playabilityStatus"] as? [String: Any]
        return YouTubeBotGate.isBotCheck(status: s?["status"] as? String ?? "", reason: s?["reason"] as? String ?? "")
    }

    private struct Attempt: @unchecked Sendable { var response: YTMResponse? }

    /// Asks over the preferred family first, then over the other when the first is refused, fails or takes longer than `firstTryTimeout`. At most two requests. The family that answers becomes the preferred one.
    /// `bothFamilies` false: the other family was already found refused during this lookup, so a refusal here is not asked again over it (an IP-level block hits every client alike).
    func run(bothFamilies: Bool = true, _ call: @escaping @Sendable () async throws -> YTMResponse) async -> Answer {
        let first = preferred
        let r1 = await attempt(first, call)
        if let r1, !Self.isBotRefusal(r1) { return Answer(response: r1, family: first, refusedEverywhere: false, requests: 1) }
        if !bothFamilies { return Answer(response: r1, family: nil, refusedEverywhere: r1.map(Self.isBotRefusal) == true, requests: 1) }
        if Task.isCancelled { return Answer(response: r1, family: nil, refusedEverywhere: false, requests: 1) }
        let second = first.other
        let r2 = await attempt(second, call)
        if let r2, !Self.isBotRefusal(r2) { prefer(second); return Answer(response: r2, family: second, refusedEverywhere: false, requests: 2) }
        // Neither family gave a usable answer. It is an IP-level block only when each of them said "not a bot" (a failed or slow family says nothing).
        let both = r1.map(Self.isBotRefusal) == true && r2.map(Self.isBotRefusal) == true
        return Answer(response: r2 ?? r1, family: nil, refusedEverywhere: both, requests: 2)
    }

    private func attempt(_ family: IPFamily, _ call: @escaping @Sendable () async throws -> YTMResponse) async -> YTMResponse? {
        let box = FirstResult<Attempt>()
        let work = Task { let r = try? await YouTubeNetworkPath.$forced.withValue(family) { try await call() }; box.resolve(Attempt(response: r)) }
        let timer = Task { try? await Task.sleep(nanoseconds: UInt64(firstTryTimeout * 1_000_000_000)); box.resolve(Attempt(response: nil)) }
        let got: Attempt = await withTaskCancellationHandler { await box.value() } onCancel: { work.cancel(); timer.cancel(); box.resolve(Attempt(response: nil)) }
        timer.cancel()
        work.cancel()          // a call still waiting when the time ran out is let go; one that finished is unaffected
        return got.response
    }
}
