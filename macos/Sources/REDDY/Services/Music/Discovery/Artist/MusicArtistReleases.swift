import Foundation

// An artist's albums and related artists across the sources the person has switched on. One source rarely has everything: a source may give only the year of an album (an exact day is what "new" needs), or
// have no related artists at all (JioSaavn and Audius have none). The same artist is looked up by name on the other enabled sources, and what they add is joined to what the artist's own source gave. Nothing here names a
// source, an artist or a language: which source helps is found by asking them all at once and taking the first, in the registry's order, that does.

enum MusicArtistReleases {
    /// The title as written, with a store's HTML escapes undone and case, accents and punctuation ignored. An edition ("Deluxe") or a language version ("(Telugu)") is part of the title, so it is another release.
    static func titleKey(_ title: String) -> String { MusicText.normalize(JioSaavnProvider.clean(title)) }

    static func year(_ a: MusicAlbum) -> Int? { MusicReleaseDate.parse(a.releaseDate).map { MusicReleaseDate.calendar.component(.year, from: $0.start) } }

    /// The albums of `primary` with what `extras` add: a release both name (the same title in the same year) takes the more exact date and, if it has none, the other's cover; a recent release only the extras
    /// have, dated to the day, is added (a source that lags). Releases are never merged across different years or different titles.
    static func merge(primary: [MusicAlbum], extras: [MusicAlbum], now: Date = Date(), recentDays: Double = 400) -> [MusicAlbum] {
        var out = primary
        var used = Set<Int>()
        for i in out.indices {
            let key = titleKey(out[i].title), py = year(out[i])
            guard !key.isEmpty, let j = extras.indices.first(where: { !used.contains($0) && titleKey(extras[$0].title) == key && (year(extras[$0]) == nil || py == nil || year(extras[$0]) == py) }) else { continue }
            used.insert(j)
            let e = extras[j]
            let have = MusicReleaseDate.parse(out[i].releaseDate), more = MusicReleaseDate.parse(e.releaseDate)
            if let more, have == nil || more.precision > have!.precision { out[i].releaseDate = e.releaseDate }
            if out[i].thumbnails.isEmpty { out[i].thumbnails = e.thumbnails }
        }
        let since = now.addingTimeInterval(-recentDays * 86_400)
        for j in extras.indices where !used.contains(j) {
            let e = extras[j]
            guard !e.title.isEmpty, !e.thumbnails.isEmpty, let d = MusicReleaseDate.parse(e.releaseDate), d.precision == .day, d.start >= since else { continue }
            if out.contains(where: { titleKey($0.title) == titleKey(e.title) && year($0) == year(e) }) { continue }
            out.append(e)
        }
        return out
    }

    /// The newest release that has a title and a picture, by the earliest moment its date can mean (a day beats a year of the same year).
    static func newest(_ albums: [MusicAlbum]) -> MusicAlbum? {
        albums.filter { !$0.title.isEmpty && !$0.thumbnails.isEmpty }.max { a, b in
            let x = MusicReleaseDate.sortKey(a.releaseDate), y = MusicReleaseDate.sortKey(b.releaseDate)
            return x.0 != y.0 ? x.0 < y.0 : x.1 < y.1
        }
    }

    static func hasExactNewest(_ albums: [MusicAlbum]) -> Bool { newest(albums).flatMap { MusicReleaseDate.parse($0.releaseDate)?.precision } == .day }

    /// The artist on another source, found by name (spellings of initials and punctuation count as the same name), or nil. Answers are remembered for the session, misses included.
    static func find(named name: String, in p: any MusicMetadataProvider) async -> MusicArtist? {
        let key = p.id + "|" + MusicText.normalize(name)
        if let known = await MusicArtistLookupCache.shared.get(key) { return known.artist }
        // Only an answer is remembered: a source that timed out or failed says nothing about whether it knows the artist, so the next ask tries again.
        guard let hits = try? await p.searchArtists(name, page: nil).items else { return nil }
        let hit = hits.first { MusicTransliterationKey.similarity($0.name, name) >= 0.95 }
        if !Task.isCancelled { await MusicArtistLookupCache.shared.set(key, hit) }
        return hit
    }

    /// The albums of an artist: its own source's, and, when the newest of them has no exact day, what the other sources know of the same artist. The other sources are asked in waves of three, together within a wave (a source that
    /// fails or is slow costs only itself, and none is skipped for being late in the registry's list), and what they give is joined in the registry's order.
    static func albums(for artist: MusicArtist, primary: any MusicMetadataProvider, extras: [any MusicMetadataProvider], deadline: TimeInterval) async -> [MusicAlbum] {
        var list = (try? await MusicStreamResolver.withDeadline(deadline) { try await primary.artistAlbums(id: artist.id, page: nil) })?.items ?? []
        guard !hasExactNewest(list) else { return list }
        let others = extras.filter { $0.id != primary.id }.prefix(maxAsked)
        for wave in stride(from: 0, to: others.count, by: waveSize).map({ Array(others[$0..<min($0 + waveSize, others.count)]) }) {
            if Task.isCancelled { break }
            let answers = await inOrder(wave) { p in
                (try? await MusicStreamResolver.withDeadline(deadline) { () -> [MusicAlbum] in
                    guard let a = await find(named: artist.name, in: p) else { return [] }
                    return try await p.artistAlbums(id: a.id, page: nil).items
                }) ?? []
            }
            for found in answers where !found.isEmpty { list = merge(primary: list, extras: found) }
            if hasExactNewest(list) { break }
        }
        return list
    }

    /// The most other sources asked about one artist in all, and how many at once: a wave of sources is asked together, the next wave only when the one before did not settle it (so a source with a
    /// request limit is not asked when an earlier one already answered, and no source is out of reach for being late in the registry's list).
    static let maxAsked = 9
    static let waveSize = 3

    /// `work` for each provider, all at the same time, the answers in the providers' own order.
    static func inOrder<T: Sendable>(_ providers: [any MusicMetadataProvider], _ work: @escaping @Sendable (any MusicMetadataProvider) async -> [T]) async -> [[T]] {
        await withTaskGroup(of: (Int, [T]).self) { group -> [[T]] in
            for (i, p) in providers.enumerated() { group.addTask { (i, await work(p)) } }
            var all = [[T]](repeating: [], count: providers.count)
            for await (i, items) in group { all[i] = items }
            return all
        }
    }

    /// Related artists from the first other source (in the registry's order) that has the artist and knows its neighbours, with that source (the ids of the artists it gives belong to it). The sources are asked in waves of three,
    /// together within a wave, so the one that has neighbours is found however late it is listed.
    static func related(for seed: MusicArtist, using providers: [any MusicMetadataProvider], deadline: TimeInterval) async -> (artists: [MusicArtist], provider: any MusicMetadataProvider)? {
        let others = Array(providers.filter { $0.id != seed.providerID }.prefix(maxAsked))
        for start in stride(from: 0, to: others.count, by: waveSize) {
            if Task.isCancelled { return nil }
            let wave = Array(others[start..<min(start + waveSize, others.count)])
            let answers = await inOrder(wave) { p in
                (try? await MusicStreamResolver.withDeadline(deadline) { () -> [MusicArtist] in
                    guard let a = await find(named: seed.name, in: p) else { return [] }
                    return try await p.relatedArtists(id: a.id)
                }) ?? []
            }
            for (i, found) in answers.enumerated() where !found.isEmpty { return (found, wave[i]) }
        }
        return nil
    }
}

actor MusicArtistLookupCache {
    static let shared = MusicArtistLookupCache()
    private var kept: [String: MusicArtist?] = [:]
    private let limit = 600
    func get(_ key: String) -> (artist: MusicArtist?, hit: Bool)? { kept.index(forKey: key).map { (kept[$0].value, true) } }
    func set(_ key: String, _ artist: MusicArtist?) {
        if kept.count >= limit, let drop = kept.keys.first { kept[drop] = nil }
        kept[key] = .some(artist)
    }
    func forget() { kept = [:] }
}
