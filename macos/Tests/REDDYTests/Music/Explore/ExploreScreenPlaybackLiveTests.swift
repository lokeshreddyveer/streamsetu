import Testing
import Foundation
@testable import REDDY

/// Songs of the Explore page's lists, played the way a row plays them: resolved to a playable copy by the chart path the rows use, the stream's address asked for its first bytes, and one real start through
/// `hub.play` (the one entry every page uses) watched until it plays. Countries, languages and songs are drawn at random (STREAMSETU_LIVE_SEED fixes the draw); nothing is named here, and no song, artist or
/// address is printed. Off unless STREAMSETU_LIVE_EXPLORE is set. The player is the app's own and is never changed; the test only presses what a person presses.
private struct Pick: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

@MainActor @Suite("Explore: songs of the page play, on live data", .enabled(if: ProcessInfo.processInfo.environment["STREAMSETU_LIVE_EXPLORE"] != nil), .serialized)
struct ExploreScreenPlaybackLiveTests {
    private let seed = UInt64(ProcessInfo.processInfo.environment["STREAMSETU_LIVE_SEED"] ?? "") ?? UInt64(Date().timeIntervalSince1970)

    /// Every chart id of this test starts with its own run id, and the answers are removed afterwards: a live test leaves nothing in the person's chart cache.
    private let run = UUID().uuidString.prefix(8)

    private struct Rig { let model: ExploreModel; let hub: MusicHub; let cleanup: () -> Void }

    private func rig(region: String = "us") -> Rig {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("exploreliveplay-\(UUID().uuidString)", isDirectory: true)
        let suite = "exploreliveplay.\(UUID().uuidString)"
        let defaults = UserDefaults.test(suiteName: suite)!
        defaults.set(region, forKey: MusicDiscoveryRegion.defaultsKey)
        let hub = MusicHub(directory: root, defaults: defaults)
        for id in [ITunesChartsDiscoveryProvider.id, JioSaavnDiscoveryProvider.id, DeezerDiscoveryProvider.id, ListenBrainzDiscoveryProvider.id, AudiusTrendingDiscoveryProvider.id, ExploreCapabilityRegistry.spotifyRegistryID] { hub.registry.setEnabled(true, id: id) }
        // What a person has on: every source that can give audio (the page's lists are metadata; the songs are played from these).
        for p in hub.registry.all where p is any MusicAudioProvider { hub.registry.setEnabled(true, id: p.id) }
        let model = ExploreModel(hub: hub, defaults: defaults, choice: MusicRegionChoice(defaults: defaults))
        _ = MusicChartBinding.resolver(for: hub)
        return Rig(model: model, hub: hub) { hub.player.stop(); MusicCatalogRuntime.shared.charts.cache.discard(chartIDPrefix: "explorelive:"); try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
    }

    private func settle(_ m: ExploreModel) async {
        try? await Task.sleep(nanoseconds: 300_000_000)
        let end = Date().addingTimeInterval(40)
        while Date() < end, m.chart.isLoading || m.preview.isLoading || m.community.isLoading { try? await Task.sleep(nanoseconds: 100_000_000) }
    }

    private func songs(_ list: ExploreRankedList<MusicBrowseItem>?) -> [MusicTrack] {
        (list?.rows ?? []).compactMap { if case .track(let t) = $0.item { t } else { nil } }
    }

    /// The first bytes of a stream: a progressive file answers 200/206 with audio bytes, a playlist starts with its tag. Returns a short reason when it does not.
    private func probe(_ stream: MusicStream) async -> String? {
        guard let url = URL(string: stream.url) else { return "bad address" }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue("bytes=0-2047", forHTTPHeaderField: "Range")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200...299).contains(code), !data.isEmpty else { return "status \(code), \(data.count) bytes" }
            if stream.proto == .hls || stream.container.lowercased().contains("m3u8") { return String(decoding: data.prefix(7), as: UTF8.self) == "#EXTM3U" ? nil : "not a playlist" }
            return nil
        } catch { return "request failed" }
    }

    /// Resolves `picked` the way the rows do, then asks each playable copy's stream for bytes. Returns (playable, reachable, asked).
    private func checkPlayable(_ rig: Rig, all: [MusicTrack], picked: [MusicTrack], chartID: String, label: String) async -> (playable: [MusicTrack], reachable: Int) {
        let session = MusicChartBinding.session(hub: rig.hub, chartID: chartID, tracks: all)
        session.eager = true; session.setActive(true); session.start()
        let end = Date().addingTimeInterval(60)
        let uids = Set(picked.map(\.uid))
        while Date() < end, session.entries.contains(where: { uids.contains($0.original.uid) && !$0.isFinal }) { try? await Task.sleep(nanoseconds: 200_000_000) }
        let entries = session.entries.filter { uids.contains($0.original.uid) }
        let playable = entries.filter(\.isPlayable).compactMap(\.resolved)
        var reachable = 0
        for t in playable {
            do {
                let stream = try await rig.hub.resolver.resolve(t, quality: rig.hub.library.settings.audioQuality)
                if let why = await probe(stream) { print("LIVE explore play \(label): a stream did not answer (\(why))") } else { reachable += 1 }
            } catch { print("LIVE explore play \(label): a song did not resolve") }
        }
        let reasons = Dictionary(grouping: entries.compactMap { e -> String? in if case .unavailable(let why) = e.state { why.rawValue } else { nil } }, by: { $0 }).mapValues(\.count)
        print("LIVE explore play \(label): audio sources on \(rig.hub.registry.audio.count), reasons \(reasons)")
        print("LIVE explore play \(label): asked \(picked.count), playable \(playable.count), streams answering \(reachable), unavailable \(entries.filter(\.isUnavailable).count)")
        // Why a row did not play: the player's own resolver asked directly, the kind of failure only (never a song or an address).
        for e in entries.filter({ !$0.isPlayable }).prefix(2) {
            let t = e.original, resolver = rig.hub.resolver, quality = rig.hub.library.settings.audioQuality
            do { _ = try await MusicStreamResolver.withDeadline(15) { try await resolver.resolve(t, quality: quality) }
                 print("LIVE explore play \(label): a row marked unplayable resolves when asked directly (provider \(t.providerID), state \(e.state))") }
            catch { print("LIVE explore play \(label): direct resolve fails, provider \(t.providerID), \(type(of: error)), \(String(describing: error).prefix(70)), direct streams \(t.directStreams?.count ?? 0)") }
        }
        session.cancel()
        return (playable, reachable)
    }

    /// 1. Random countries: random songs from each country's own chart play.
    @Test(.timeLimit(.minutes(10))) func randomSongsOfRandomCountryChartsPlay() async {
        var rng = Pick(state: seed)
        let places = MusicDiscoveryRegion.supported.map(\.code).shuffled(using: &rng).prefix(14).map { $0 }
        print("LIVE explore play countries: seed \(seed), \(places)")
        let r = rig(); defer { r.cleanup() }
        r.model.choose(tab: .charts)
        var tried = 0, good = 0, asked = 0
        for code in places where tried < 5 {
            r.model.choose(region: code); await settle(r.model)
            let all = songs(r.model.chart.result?.primary)
            guard all.count >= 5 else { continue }
            tried += 1
            let picked = Array(all.shuffled(using: &rng).prefix(4))
            asked += picked.count
            let out = await checkPlayable(r, all: all, picked: picked, chartID: "explorelive:\(run):\(code)", label: code)
            good += out.reachable > 0 ? 1 : 0
        }
        print("LIVE explore play countries total: \(asked) songs asked in \(tried) charts")
        #expect(asked >= 16, "at least 16 random country-chart songs (asked \(asked))")
        #expect(tried >= 2, "at least two of the drawn countries have a chart of songs")
        #expect(good >= max(1, tried - 1), "most charts give songs that play")
    }

    /// 2. Random languages: songs of a language's own list play.
    @Test(.timeLimit(.minutes(10))) func randomSongsOfRandomLanguageListsPlay() async {
        var rng = Pick(state: seed &+ 1)
        let named = ExploreCapabilityRegistry.builtIn().capabilities.flatMap(\.languageCollections)
        let langs = Array(Set(named)).sorted().shuffled(using: &rng).prefix(7).map { $0 }
        print("LIVE explore play languages: seed \(seed &+ 1), \(langs)")
        let r = rig(region: ""); defer { r.cleanup() }
        r.model.choose(tab: .charts)
        var tried = 0, good = 0, asked = 0
        for l in langs where tried < 5 {
            r.model.choose(languages: [l]); await settle(r.model)
            let list = r.model.chart.result?.primary
            let all = songs(list)
            guard all.count >= 5 else { print("LIVE explore play \(l): no song list (\(String(describing: r.model.chart.result?.noData)))"); continue }
            tried += 1
            let pick = Array(all.shuffled(using: &rng).prefix(4))
            asked += pick.count
            let out = await checkPlayable(r, all: all, picked: pick, chartID: "explorelive:\(run):lang:\(l)", label: "\(l) from \(list?.providerID ?? "?")")
            good += out.reachable > 0 ? 1 : 0
        }
        print("LIVE explore play languages total: \(asked) songs asked in \(tried) lists")
        #expect(asked >= 16, "at least 16 random language-list songs (asked \(asked))")
        #expect(tried >= 1)
        #expect(good >= max(1, tried - 1))
    }

    /// 3. The community list's songs (music a source knows only by name) are matched to a playable copy.
    @Test(.timeLimit(.minutes(6))) func randomCommunitySongsPlay() async {
        var rng = Pick(state: seed &+ 2)
        let r = rig(); defer { r.cleanup() }
        r.model.loadCommunity(); await settle(r.model)
        let all = songs(r.model.community.result?.primary)
        #expect(all.count >= 10)
        let out = await checkPlayable(r, all: all, picked: Array(all.shuffled(using: &rng).prefix(8)), chartID: "explorelive:\(run):community", label: "community")
        print("LIVE explore play community total: 8 songs asked")
        #expect(out.reachable >= 4, "at least half of eight random community songs have a playable copy that answers (\(out.reachable))")
    }

    /// 4. A real start: a random visible row played through the app's own entry, from its place in the visible list, until it plays; then stopped.
    @Test(.timeLimit(.minutes(6))) func aRandomRowStartsPlayingFromItsPlaceInTheList() async {
        var rng = Pick(state: seed &+ 3)
        let r = rig(); defer { r.cleanup() }
        r.model.choose(tab: .charts); await settle(r.model)
        let visible = Array(songs(r.model.chart.result?.primary).prefix(10))
        guard visible.count >= 5 else { Issue.record("no songs to play"); return }
        let session = MusicChartBinding.session(hub: r.hub, chartID: "explorelive:\(run):play", tracks: visible)
        session.eager = true; session.setActive(true); session.start()
        let ready = Date().addingTimeInterval(90)
        while Date() < ready, !(session.entries.count == visible.count && (session.entries.contains(where: \.isPlayable) || !session.isResolving)) { try? await Task.sleep(nanoseconds: 250_000_000) }
        let playable = session.entries.filter(\.isPlayable)
        guard let chosen = playable.shuffled(using: &rng).first else { Issue.record("none of the first ten songs resolved to a playable copy"); return }
        // The row's own tap: the chart session plays from that row through the app's player hooks.
        await session.play(from: chosen.original.uid, player: MusicChartBinding.playerHooks(r.hub, chartID: "explorelive:\(run):play"))
        let end = Date().addingTimeInterval(30)
        var played = false
        while Date() < end {
            if r.hub.player.isPlaying, r.hub.player.position > 1.0 { played = true; break }
            if let e = r.hub.player.error { print("LIVE explore play start: the player reported an error (\(e.prefix(60)))"); break }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        print("LIVE explore play start: row \(chosen.rank) of \(visible.count), playing \(r.hub.player.isPlaying), position \(String(format: "%.1f", r.hub.player.position)) s, queue \(r.hub.player.queue.count)")
        #expect(played, "the chosen row played for at least a second")
        #expect(r.hub.player.current?.uid != nil)
        r.hub.player.stop()
        session.cancel()
    }
}
