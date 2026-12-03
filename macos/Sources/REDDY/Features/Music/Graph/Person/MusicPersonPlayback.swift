import Foundation
import Observation

/// What the person page's buttons do: Play, Shuffle, Start radio, Follow. It turns the graph's recordings into playable tracks through the providers'
/// own ids (the same ones the rest of Music plays), and keeps the provider's top tracks for this artist ready, so Play works the moment the page is open
/// even before the graph has loaded a single section. Playing replaces the queue only here, on the person's own press; opening a page never does.
@MainActor @Observable
final class MusicPersonPlayback {
    let hub: MusicHub
    let person: MusicEntityID
    let graph: any MusicGraphStoring
    private(set) var fallback: [MusicTrack] = []
    private(set) var providerArtist: (providerID: String, id: String)?
    private(set) var busy = false
    /// The person's display name, set by the page once the header is known: the queue's "Playing from" shows it.
    @ObservationIgnored var sourceName: String?
    /// The provider artist's own top tracks stand in only for a musical role; an actor or director never gets someone's singing as their own music.
    var allowsProviderFallback = true
    @ObservationIgnored private var prefetch: Task<Void, Never>?
    @ObservationIgnored private var prefetchFinished = false
    /// Counts row plays, so a slow earlier tap never replaces a later one and a repeated tap queues the rest once.
    @ObservationIgnored private var songPlayGeneration = 0
    /// Counts plays started from this page, so an earlier press that is still resolving never starts over a later one.
    @ObservationIgnored private var playGeneration = 0
    private struct PressKey: Hashable { let source: MusicPersonPlaySource; let shuffle: Bool }
    /// The press that has not started playing yet, so an identical repeat is recognised.
    @ObservationIgnored private var starting: PressKey?

    init(hub: MusicHub, person: MusicEntityID, graph: any MusicGraphStoring) { self.hub = hub; self.person = person; self.graph = graph }

    // MARK: ready before the graph is

    /// Looks up the person's provider artist (from the `provider` alias) and fetches its top tracks, once.
    /// `retry` is for a page that learned more about the person since (a provider alias lands after enrichment): it looks again only when the first look found no provider artist and has finished.
    func prefetchFallback(retry: Bool = false) {
        guard Self.shouldPrefetch(started: prefetch != nil, retry: retry, hasProviderArtist: providerArtist != nil, finished: prefetchFinished) else { return }
        prefetchFinished = false
        let hub = self.hub, person = self.person, graph = self.graph
        prefetch = Task { [weak self] in
            defer { Task { @MainActor in self?.prefetchFinished = true } }
            let uids = MusicProviderUID.uids(in: (try? await graph.externalIDs(of: person)) ?? [])
            // A person known under two provider ids, followed under one of them, keeps showing that one: Follow, Share and the listening stats use it.
            let followed = Set(hub.library.followedArtists.map(\.uid))
            let preferred = MusicProviderUID.followedArtist(in: uids, followed: followed)
            if let preferred { self?.providerArtist = preferred }
            for uid in uids {
                guard let (pid, aid) = MusicProviderUID.split(uid), let provider = hub.registry.metadataProvider(id: pid) else { continue }
                if preferred == nil { self?.providerArtist = (pid, aid) }
                if let tracks = try? await MusicStreamResolver.withDeadline(8, { try await provider.artistTopTracks(id: aid) }), !tracks.isEmpty { self?.fallback = tracks; return }
            }
            // A person the graph knows only by name has no provider id, and neither do its recordings. A provider's artist of the same name is used only when the graph's own songs of this
            // person agree with what that artist is known for (`MusicPersonNameMatch`): two artists can share a name. The match is held for this page only (it is not saved as an identity and
            // does not offer Follow), and an ambiguous or unconfirmed name plays nothing.
            if let found = await Self.providerArtist(named: person, hub: hub, graph: graph) { self?.fallback = found }
        }
    }

    /// Top tracks of the one provider artist that the graph's evidence confirms for this person; nil when none does or the name is ambiguous.
    private nonisolated static func providerArtist(named person: MusicEntityID, hub: MusicHub, graph: any MusicGraphStoring) async -> [MusicTrack]? {
        guard let name = (try? await graph.entity(person))?.name, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        let known = await knownTitles(of: person, graph: graph)
        guard !known.isEmpty else { return nil }            // nothing to confirm a name against: a name alone is not an identity
        let providers = await MainActor.run { hub.registry.metadata }
        for provider in providers where provider.capabilities.contains(.artists) {
            if Task.isCancelled { return nil }
            guard let page = try? await MusicStreamResolver.withDeadline(8, { try await provider.searchArtists(name, page: nil) }) else { continue }
            var candidates: [MusicPersonNameMatch.Candidate] = []
            for hit in page.items where !hit.id.isEmpty && MusicRelatedMatch.nameScore(name, hit.name) >= MusicRelatedMatch.accept && candidates.count < MusicPersonNameMatch.maxCandidates {
                guard let tracks = try? await MusicStreamResolver.withDeadline(8, { try await provider.artistTopTracks(id: hit.id) }), !tracks.isEmpty else { continue }
                candidates.append(.init(providerID: provider.info.id, artistID: hit.id, tracks: tracks))
            }
            if let chosen = MusicPersonNameMatch.choose(candidates, knownTitles: known) { return chosen.tracks }
        }
        return nil
    }

    /// Titles of the recordings and albums the graph credits to this person (at most `MusicPersonNameMatch.maxKnown`), folded for comparison.
    private nonisolated static func knownTitles(of person: MusicEntityID, graph: any MusicGraphStoring) async -> Set<String> {
        guard let edges = try? await graph.edges(of: person, predicate: .performedBy, direction: .incoming, limit: MusicPersonNameMatch.maxKnown) else { return [] }
        var out = Set<String>()
        for e in edges.prefix(MusicPersonNameMatch.maxKnown) {
            if let n = (try? await graph.entity(e.subject))?.name { let f = MusicPersonNameMatch.fold(n); if !f.isEmpty { out.insert(f) } }
        }
        return out
    }

    /// The first call always looks; a retry looks again only when the earlier look has finished without finding a provider artist.
    nonisolated static func shouldPrefetch(started: Bool, retry: Bool, hasProviderArtist: Bool, finished: Bool) -> Bool {
        !started || (retry && !hasProviderArtist && finished)
    }

    func cancel() { prefetch?.cancel(); prefetch = nil; prefetchFinished = false }

    /// The provider artist as the library knows it, for Follow. Nil for a person with no provider id (nothing to follow on a service).
    func followTarget(name: String, imageRef: String?) -> MusicArtist? {
        guard let (pid, aid) = providerArtist else { return nil }
        var a = MusicArtist(id: aid, providerID: pid, name: name)
        if let url = MusicPersonImage.address(imageRef) { a.thumbnails = [MusicThumbnail(url: url, width: 300, height: 300)] }
        return a
    }

    // MARK: graph to tracks

    /// Playable tracks for these recordings, in order (at most `limit`): each one's provider uid, fetched through that provider. A recording with no
    /// provider id (a name-only credit from a film database) is skipped; it has nothing to play.
    func tracks(forSongs ids: [MusicEntityID], limit: Int = MusicPersonPlaySource.maxSongs) async -> [MusicTrack] {
        let hub = self.hub, graph = self.graph
        var out: [Int: MusicTrack] = [:]
        await withTaskGroup(of: (Int, MusicTrack?).self) { group in
            var next = 0, inFlight = 0
            func launch(_ i: Int) {
                let id = ids[i]
                group.addTask {
                    for uid in MusicProviderUID.uids(in: (try? await graph.externalIDs(of: id)) ?? []) {
                        guard let (pid, tid) = MusicProviderUID.split(uid), let provider = await hub.registry.metadataProvider(id: pid) else { continue }
                        if let t = try? await MusicStreamResolver.withDeadline(8, { try await provider.track(id: tid) }) { return (i, t) }
                    }
                    return (i, nil)
                }
            }
            let cap = min(ids.count, limit)
            while next < cap && inFlight < 5 { launch(next); next += 1; inFlight += 1 }
            for await (i, t) in group {
                inFlight -= 1
                if let t { out[i] = t }
                if next < cap { launch(next); next += 1; inFlight += 1 }
            }
        }
        return out.keys.sorted().compactMap { out[$0] }
    }

    /// The first album with a provider tracklist, played from the provider's own list.
    func tracks(forAlbums ids: [MusicEntityID]) async -> [MusicTrack] {
        for id in ids {
            for uid in MusicProviderUID.uids(in: (try? await graph.externalIDs(of: id)) ?? []) {
                guard let (pid, aid) = MusicProviderUID.split(uid), let provider = hub.registry.metadataProvider(id: pid) else { continue }
                if let t = try? await provider.albumTracks(id: aid, page: nil).items, !t.isEmpty { return t }
            }
        }
        return []
    }

    /// The tracks of a play source; falls back to the provider's artist tracks when the graph gives none.
    func tracks(for source: MusicPersonPlaySource) async -> [MusicTrack] {
        var list: [MusicTrack] = []
        switch source {
        case .songs(let ids): list = await tracks(forSongs: ids)
        case .albums(let ids): list = await tracks(forAlbums: ids)
        case .providerArtist: break
        }
        if list.isEmpty, allowsProviderFallback { list = fallback }
        return list
    }

    // MARK: actions

    func play(_ source: MusicPersonPlaySource, shuffle: Bool) async {
        // The same press repeated while it is still starting changes nothing; a different one (Shuffle after Play, another set) takes over from the earlier one.
        let key = PressKey(source: source, shuffle: shuffle)
        guard starting != key else { return }
        starting = key
        busy = true
        let hint = pendingHint()
        defer { hint.cancel(); if starting == key { starting = nil; busy = false } }
        // Explicit playback starts from the first playable recording; the rest of the list follows while it plays (see `startProgressively`).
        switch source {
        case .songs(let ids):
            if await startProgressively(ids, shuffle: shuffle, cap: MusicPersonPlaySource.maxSongs, onStart: { [weak self] in hint.cancel(); self?.busy = false; if self?.starting == key { self?.starting = nil } }) { return }
        case .albums(let ids):
            let list = await tracks(forAlbums: ids)
            if !list.isEmpty { begin(list, shuffle: shuffle); return }
        case .providerArtist: break
        }
        // The provider's own top tracks stand in when the graph gives none. If they are still being looked up, wait for that one lookup instead of reporting "nothing".
        if allowsProviderFallback {
            if fallback.isEmpty, let lookup = prefetch { await lookup.value }
            if !fallback.isEmpty { begin(fallback, shuffle: shuffle); return }
        }
        MusicToasts.shared.show(MusicPersonWording.nothingToPlay)
    }

    private func begin(_ list: [MusicTrack], shuffle: Bool) {
        playGeneration += 1
        if shuffle { hub.playShuffled(list, sourceName: sourceName) } else { hub.play(list, at: 0, sourceName: sourceName) }
    }

    /// A press that is still working after a moment says so, so it is never mistaken for a press that did nothing.
    private func pendingHint() -> Task<Void, Never> {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            if !Task.isCancelled { MusicToasts.shared.show(MusicPersonWording.starting) }
        }
    }

    /// Recordings resolved one provider lookup each, five at a time, reported as each one finishes: `(position, track or nil when it has no playable form)`.
    private func resolutions(of ids: [MusicEntityID]) -> AsyncStream<(Int, MusicTrack?)> {
        let hub = self.hub, graph = self.graph
        return AsyncStream { continuation in
            let work = Task {
                await withTaskGroup(of: (Int, MusicTrack?).self) { group in
                    var next = 0, inFlight = 0
                    func launch(_ i: Int) {
                        let id = ids[i]
                        group.addTask {
                            for uid in MusicProviderUID.uids(in: (try? await graph.externalIDs(of: id)) ?? []) {
                                guard let (pid, tid) = MusicProviderUID.split(uid), let provider = await hub.registry.metadataProvider(id: pid) else { continue }
                                if let t = try? await MusicStreamResolver.withDeadline(8, { try await provider.track(id: tid) }) { return (i, t) }
                            }
                            return (i, nil)
                        }
                    }
                    while next < ids.count && inFlight < 5 { launch(next); next += 1; inFlight += 1 }
                    for await r in group {
                        inFlight -= 1
                        continuation.yield(r)
                        if next < ids.count && !Task.isCancelled { launch(next); next += 1; inFlight += 1 }
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in work.cancel() }
        }
    }

    /// Plays or shuffles recordings without waiting for all of them: playback starts as soon as the first ones, in list order, are known (one for Play; a few for Shuffle so the
    /// engine still has something to choose an opener from), and the rest join the playing list as they resolve, through the same `extendContext` a long chart uses.
    /// A newer press (or any other play from this page) makes this one stop. Returns false when none of the recordings could be played.
    private func startProgressively(_ ids: [MusicEntityID], shuffle: Bool, cap: Int, onStart: () -> Void) async -> Bool {
        let list = Array(ids.prefix(cap))
        guard !list.isEmpty else { return false }
        playGeneration += 1
        let generation = playGeneration
        let wanted = shuffle ? min(8, list.count) : 1
        var found: [Int: MusicTrack?] = [:]
        var firstAt: Date?
        var started = false
        var consumed = 0                 // how many positions, from the front, were in what started
        var playing = Set<String>()
        func prefix() -> (tracks: [MusicTrack], count: Int) {
            var out: [MusicTrack] = [], n = 0
            while n < list.count, let r = found[n] { if let t = r { out.append(t) }; n += 1 }
            return (out, n)
        }
        for await (i, t) in resolutions(of: list) {
            guard generation == playGeneration else { return started }
            found[i] = .some(t)
            if t != nil, firstAt == nil { firstAt = Date() }
            guard !started else { continue }
            let head = prefix()
            let waited = firstAt.map { Date().timeIntervalSince($0) > 1.2 } ?? false
            if !head.tracks.isEmpty, head.tracks.count >= wanted || waited || head.count == list.count {
                started = true; consumed = head.count; playing = Set(head.tracks.map(\.uid))
                begin(head.tracks, shuffle: shuffle)
                playGeneration = generation          // `begin` counts as a play of its own; this one is still the current
                onStart()
            }
        }
        guard generation == playGeneration else { return started }
        if !started {
            let head = prefix()
            guard !head.tracks.isEmpty else { return false }
            begin(head.tracks, shuffle: shuffle); playGeneration = generation; onStart()
            return true
        }
        let rest = (consumed..<list.count).compactMap { found[$0] ?? nil }.filter { !playing.contains($0.uid) }
        // Only while this list is still the one in the queue: the person may have started something else meanwhile.
        if !rest.isEmpty, hub.player.queue.contains(where: { playing.contains($0.uid) }) { hub.player.extendContext(rest, shuffled: shuffle) }
        return true
    }

    func radio(_ source: MusicPersonPlaySource) async {
        guard !busy else { return }
        busy = true; defer { busy = false }
        guard let seed = await tracks(for: source).first else { MusicToasts.shared.show(MusicPersonWording.nothingToPlay); return }
        await MusicQueueActions.startRadio(seed, hub: hub)
    }

    /// One song, from its row's play button.
    /// With `queue` (the list the row sits in, from this row onward) the rest of that list follows it, so a row inside Songs or Not played yet plays on instead of stopping after one.
    func playSong(_ id: MusicEntityID, queue: [MusicEntityID] = []) async {
        songPlayGeneration += 1
        let generation = songPlayGeneration
        let list = await tracks(forSongs: [id], limit: 1)
        guard generation == songPlayGeneration else { return }
        guard let t = list.first else { MusicToasts.shared.show(MusicPersonWording.nothingToPlay); return }
        hub.play([t], at: 0, sourceName: sourceName)
        let rest = Array(queue.filter { $0 != id }.prefix(MusicArtistPlayCap.songs))
        guard !rest.isEmpty else { return }
        let more = await tracks(forSongs: rest, limit: MusicArtistPlayCap.songs).filter { $0.uid != t.uid }
        // Only while this song is still the one playing: the person may have chosen something else meanwhile.
        guard !Task.isCancelled, generation == songPlayGeneration, !more.isEmpty, hub.player.current?.uid == t.uid else { return }
        hub.player.enqueue(more, quiet: true)
    }
    // MARK: bounded sets (the artist page's pills and radio modes)

    /// Plays or shuffles a bounded set of recordings through the same player calls every other page uses. The caller bounds the set (`MusicArtistPlayCap`); this cuts at the cap again.
    func playSet(_ ids: [MusicEntityID], shuffle: Bool) async {
        guard !ids.isEmpty else { return }
        let key = PressKey(source: .songs(ids), shuffle: shuffle)
        guard starting != key else { return }
        starting = key
        busy = true
        let hint = pendingHint()
        defer { hint.cancel(); if starting == key { starting = nil; busy = false } }
        if await startProgressively(ids, shuffle: shuffle, cap: MusicArtistPlayCap.songs, onStart: { [weak self] in hint.cancel(); self?.busy = false; if self?.starting == key { self?.starting = nil } }) { return }
        MusicToasts.shared.show(MusicPersonWording.nothingToPlay)
    }

    /// A new playlist of a bounded set of recordings (at most `MusicArtistPlayCap.songs`), each resolved through its own provider like every other play.
    func createPlaylist(name: String, ids: [MusicEntityID]) async {
        guard !busy, !ids.isEmpty else { return }
        busy = true; defer { busy = false }
        let list = await tracks(forSongs: ids, limit: MusicArtistPlayCap.songs)
        guard !list.isEmpty else { MusicToasts.shared.show(MusicPersonWording.nothingToPlay); return }
        _ = hub.library.createPlaylist(name: name, tracks: list)
        MusicToasts.shared.show(Localized.string("Playlist created: %1$@", name))
    }

    /// Puts a bounded set after the current song (`next`) or at the end of the queue. Never replaces the queue.
    func queueSet(_ ids: [MusicEntityID], next: Bool) async {
        guard !busy, !ids.isEmpty else { return }
        busy = true; defer { busy = false }
        let list = await tracks(forSongs: ids, limit: MusicArtistPlayCap.queue)
        guard !list.isEmpty else { MusicToasts.shared.show(MusicPersonWording.nothingToPlay); return }
        if next { hub.player.playNext(list) } else { hub.player.enqueue(list) }
    }
}
