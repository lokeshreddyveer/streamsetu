import Foundation

/// What Listen Now asks the music sources for, each part on its own with a short time limit, so one slow source never holds the page back. Only artist
/// ids, artist names and genre names go out as searches: never the plays, the likes or an account. Answers are kept in memory for a while, so opening Home again asks nothing.
/// Everything here is skipped when Music is gated or the device is offline.
@MainActor
enum MusicHomeSignalLoader {
    private static var releasesCache: (key: String, at: Date, albums: [MusicAlbum])?
    /// Related artists and their songs, kept per seed artist, so a page that picks other seed artists each visit does not fetch the same ones again.
    private static var adjacentByArtist: [String: (at: Date, items: [HomeItem], source: String)] = [:]
    static let releasesLifetime: TimeInterval = 12 * 3600
    static let adjacentLifetime: TimeInterval = 6 * 3600
    static let searchLifetime: TimeInterval = 20 * 60
    static let providerDeadline: TimeInterval = 4
    static let searchDeadline: TimeInterval = 8
    /// Releases and neighbours give what they have by this time, inside the page's own budget (`MusicHomeFeedModel.composeBudget`).
    static let releasesBudget: TimeInterval = 7.5

    static func forget() { languageSongsFlight?.task.cancel(); languageSongsFlight = nil; releasesCache = nil; adjacentByArtist = [:]; genreShelvesCache = nil; playlistsCache = nil; languageSongsCache = nil; languageFreshCache = nil; trackLanguageCache = [:] }

    private static func provider(_ id: String, hub: MusicHub) -> (any MusicMetadataProvider)? { hub.registry.metadataProvider(id: id) }

    /// A remembered answer is used only for sources that are still on: one switched off since must feed nothing, however fresh the cache is.
    nonisolated static func fromSourcesOn(_ albums: [MusicAlbum], isOn: (String) -> Bool) -> [MusicAlbum] { albums.filter { isOn($0.providerID) } }

    /// The artists worth asking about: the ones followed first, then the strongest by play weight; each with a usable id and provider.
    static func seedArtists(taste: HomeTaste, followed: [MusicArtist], limit: Int) -> [MusicArtist] {
        var out: [MusicArtist] = []
        var seen = Set<String>()
        for f in followed where !f.id.isEmpty && seen.insert(HomeKeys.fold(f.name)).inserted { out.append(f) }
        for a in taste.artists where !a.ref.id.isEmpty && seen.insert(a.key).inserted {
            out.append(MusicArtist(id: a.ref.id, providerID: a.providerID, name: a.name, thumbnails: a.ref.thumbnails))
        }
        return Array(out.prefix(limit))
    }

    // MARK: new releases

    /// The newest album of each seed artist (any age; the engine decides what is new).
    static func releases(hub: MusicHub, seeds: [MusicArtist]) async -> [MusicAlbum] {
        guard !seeds.isEmpty else { return [] }
        let key = seeds.map(\.uid).joined(separator: ",")
        if let c = releasesCache, c.key == key, Date().timeIntervalSince(c.at) < releasesLifetime {
            MusicDebugLog.log("home", "releases cache hit: \(c.albums.count)")
            return fromSourcesOn(c.albums) { provider($0, hub: hub) != nil }
        }
        let pairs = seeds.compactMap { a in provider(a.providerID, hub: hub).map { (a, $0) } }
        let others = hub.registry.metadata          // the other sources the person has on: asked for an exact day when an artist's own source gives only a year
        let sink = PartialSink<MusicAlbum>()
        let deadline = providerDeadline
        // Each artist's answer goes into the sink as it arrives; when the time is up the page gets what has come, not nothing.
        _ = await MusicHomeFeedModel.within(releasesBudget, ()) {
            await withTaskGroup(of: MusicAlbum?.self) { group in
                var running = 0
                for (artist, p) in pairs {
                    if running >= 4, let r = await group.next() { if let r { sink.append(r) }; running -= 1 }
                    group.addTask {
                        let list = await MusicArtistReleases.albums(for: artist, primary: p, extras: others, deadline: deadline)
                        return MusicArtistReleases.newest(list)
                    }
                    running += 1
                }
                for await r in group { if let r { sink.append(r) } }
            }
        }
        let found = sink.items
        // Only a mostly complete answer is remembered for hours: one artist answering out of eight would otherwise hide the rest all day.
        if !found.isEmpty, !Task.isCancelled, found.count * 2 >= pairs.count { releasesCache = (key, Date(), found) }
        let foundCount = found.count, pairCount = pairs.count
        MusicDebugLog.log("home", "releases loaded: \(foundCount) from \(pairCount) artists")
        return found
    }

    // MARK: next to what they play

    /// Related artists of two of the person's artists, and a few songs of some of them: unfamiliar to the person, tied to the artist they sit next to. The two are drawn anew
    /// for each visit (an artist the person plays more is likelier), so the shelf is not the same two artists every time.
    static func adjacent(hub: MusicHub, taste: HomeTaste, seeds: [MusicArtist], visit: UInt64) async -> [HomeItem] {
        guard !seeds.isEmpty else { return [] }
        var rng = HomeRandom.child(of: visit, "adjacent-lead")
        let lead = HomeRandom.sample(Array(seeds.prefix(16)), count: 2, weight: { 1 + taste.artistWeight(named: $0.name) }, using: &rng)
        // Both artists, and the songs of each one's related artists, are asked together: the page waits for the slowest answer, not for the sum of them.
        let sink = PartialSink<(Int, [HomeItem])>()
        _ = await MusicHomeFeedModel.within(releasesBudget, ()) {
            await withTaskGroup(of: (Int, [HomeItem]).self) { group in
                for (index, seed) in lead.enumerated() {
                    group.addTask { (index, await adjacentItems(hub: hub, taste: taste, seed: seed)) }
                }
                for await r in group { sink.append(r) }
            }
        }
        let out = sink.items.sorted { $0.0 < $1.0 }.flatMap(\.1)
        let outCount = out.count, leadNames = lead.map(\.name).joined(separator: ", ")
        MusicDebugLog.log("home", "adjacent loaded: \(outCount) items next to \(leadNames)")
        return out
    }

    /// Related artists of one seed artist and a few songs of some of them (answers kept per seed). The related artists' songs are asked together.
    private static func adjacentItems(hub: MusicHub, taste: HomeTaste, seed: MusicArtist) async -> [HomeItem] {
        // The source is asked about before the cache: a seed whose source is switched off gives nothing, remembered or not.
        guard let p = provider(seed.providerID, hub: hub) else { return [] }
        // A kept answer is served only while the source it came from (the artist's own, or the other one that knew the artist) is still on.
        if let c = adjacentByArtist[seed.uid], Date().timeIntervalSince(c.at) < adjacentLifetime, provider(c.source, hub: hub) != nil { return c.items }
        let deadline = providerDeadline
        var related = (try? await MusicStreamResolver.withDeadline(deadline) { try await p.relatedArtists(id: seed.id) }) ?? []
        var source = p          // the source the related artists (and their songs) are asked of
        // This artist's own source has no neighbours for it (some have none at all): another source the person has on, that knows the same artist, is asked.
        if related.isEmpty, let alt = await MusicArtistReleases.related(for: seed, using: hub.registry.metadata, deadline: deadline) { related = alt.artists; source = alt.provider }
        let fresh = related.filter { !$0.name.isEmpty && !taste.isFamiliar(artistKey: HomeKeys.fold($0.name)) && !MusicCompilationArtist.isCompilation($0.name) }.prefix(10)
        var mine: [HomeItem] = fresh.map { HomeItem.make($0).adjacent(to: seed.name) }
        let songSource = source
        let songs = await withTaskGroup(of: (Int, [MusicTrack]).self) { group -> [(Int, [MusicTrack])] in
            for (i, a) in fresh.prefix(4).enumerated() {
                group.addTask { (i, (try? await MusicStreamResolver.withDeadline(deadline) { try await songSource.artistTopTracks(id: a.id) }) ?? []) }
            }
            var all: [(Int, [MusicTrack])] = []
            for await r in group { all.append(r) }
            return all.sorted { $0.0 < $1.0 }
        }
        for (_, tracks) in songs { for t in tracks.prefix(3) where !t.title.isEmpty && !hub.library.isBlacklisted(t) { mine.append(HomeItem.make(t).adjacent(to: seed.name)) } }
        // Albums too (the page's "Albums like those of ..." shelf): the newest two of each of the first three related artists, from the same source, with a picture.
        let albums = await withTaskGroup(of: (Int, [MusicAlbum]).self) { group -> [(Int, [MusicAlbum])] in
            for (i, a) in fresh.prefix(3).enumerated() {
                group.addTask { (i, (try? await MusicStreamResolver.withDeadline(deadline) { try await songSource.artistAlbums(id: a.id, page: nil) })?.items ?? []) }
            }
            var all: [(Int, [MusicAlbum])] = []
            for await r in group { all.append(r) }
            return all.sorted { $0.0 < $1.0 }
        }
        for (_, list) in albums {
            let usable = list.filter { !$0.title.isEmpty && !$0.thumbnails.isEmpty && !$0.artists.contains { hub.library.isBlacklisted(artist: $0) } }
            for al in usable.sorted(by: { ($0.releaseDate ?? "") > ($1.releaseDate ?? "") }).prefix(2) { mine.append(HomeItem.make(al).adjacent(to: seed.name)) }
        }
        // One entry for each thing, however many related artists list it (a song on two artists' pages, an album under two spellings).
        var seenKeys = Set<String>()
        mine = mine.filter { item in
            let ks = item.keys.isEmpty ? [item.id] : item.keys
            guard ks.allSatisfy({ !seenKeys.contains($0) }) else { return false }
            seenKeys.formUnion(ks)
            return true
        }
        if !mine.isEmpty, !Task.isCancelled { adjacentByArtist[seed.uid] = (Date(), mine, source.id) }   // a cancelled run holds half an answer
        return mine
    }

    // MARK: the person's languages and folders

    private static var genreShelvesCache: (key: String, at: Date, sections: [HomeSection])?

    /// A shelf for each of the two genres the person listens to most: songs the active source returns for that genre that the person has not played (so it is new to them).
    static func genreShelves(hub: MusicHub, taste: HomeTaste, wording: MusicFillWording) async -> [HomeSection] {
        var weight: [String: Double] = [:], shown: [String: String] = [:]
        for s in taste.tracks where s.plays > 0 || s.liked {
            // A source that labels a song's genre with a language ("Tamil") says nothing about the person's genre, and a "More <that language>" built from it would search for a language they may not play at
            // all: languages have their own shelf, drawn from the language the person's songs are really in. Any language the app knows is left out, none named here.
            for g in MusicInsightsEngine.genreLabels(s.track) where MusicLanguage(stated: g) == nil { let k = MusicText.normalize(g); weight[k, default: 0] += s.weight; shown[k] = g }
        }
        let top = weight.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(2).compactMap { shown[$0.key] }
        guard !top.isEmpty, let source = hub.registry.activeMetadata else { return [] }
        let played = Set(taste.tracks.map(\.key))
        let key = source.id + "|" + top.joined(separator: ",") + "|\(played.count)|" + Localized.activeCode   // titles are worded in the app's language
        if let c = genreShelvesCache, c.key == key, Date().timeIntervalSince(c.at) < searchLifetime { return c.sections }
        var out: [HomeSection] = []
        for g in top {
            let page = try? await MusicStreamResolver.withDeadline(searchDeadline) { try await source.searchTracks(g + " songs", page: nil) }
            let items = (page?.items ?? []).filter { !$0.thumbnails.isEmpty && !hub.library.isBlacklisted($0) && !played.contains(HomeKeys.recording($0)) }.map { HomeItem.make($0) }
            guard items.count >= HomeEngine.minItems else { continue }
            out.append(HomeSection(id: "genrePicks-" + MusicLibraryFacets.foldKey(g), kind: .genrePicks, title: wording.f("More %@", g), reason: wording.f("Because you listen to %@", g), items: Array(items.prefix(16))))
        }
        if !out.isEmpty, !Task.isCancelled { genreShelvesCache = (key, Date(), out) }
        return out
    }

    // MARK: the languages the person's songs are in

    private static var trackLanguageCache: [String: (language: String?, at: Date)] = [:]
    private static let trackLanguageRetry: TimeInterval = 900

    /// The language of the person's songs beyond their titles' script (a source's statement, or the graph's record of the song's film or album), by track uid. Answers are remembered, and a
    /// song with none is asked again only after a while, so opening Listen Now does not walk the graph for every song each time.
    /// What is already known of these songs' languages, with no lookup (the answer to give when the lookup runs out of time).
    static func knownTrackLanguages(of tracks: [MusicTrack]) -> [String: String] {
        var out: [String: String] = [:]
        for t in tracks { if let l = trackLanguageCache[t.uid]?.language { out[t.uid] = l } }
        return out
    }

    static func trackLanguages(of tracks: [MusicTrack]) async -> [String: String] {
        let now = Date()
        var out: [String: String] = [:]
        var todo: [MusicTrack] = []
        for t in tracks {
            if let c = trackLanguageCache[t.uid] {
                if let l = c.language { out[t.uid] = l } else if now.timeIntervalSince(c.at) < trackLanguageRetry { continue } else { todo.append(t) }
            } else { todo.append(t) }
        }
        let asked = Array(todo.prefix(150))
        let found = await MusicGraphLanguage.languages(of: asked, store: MusicEntityRuntime.shared.store.graph)
        guard !Task.isCancelled else { return out }
        for t in asked { trackLanguageCache[t.uid] = (found[t.uid]?.rawValue, now); if let l = found[t.uid] { out[t.uid] = l.rawValue } }
        return out
    }

    private static var languageSongsCache: (key: String, at: Date, pool: [String: [MusicTrack]])?

    /// Songs in the languages the person plays most (the top ones that are not plain Latin script), from every source the person has on that can speak to language: each is searched for "<language> songs" and
    /// "latest <language> songs" together, and the answers are put together round-robin (see `HomeLanguageSongs`). Songs the person has played are left out.
    static func languageSongPool(hub: MusicHub, taste: HomeTaste) async -> [String: [MusicTrack]] {
        let top = topLanguages(taste)
        guard !top.isEmpty, let active = hub.registry.activeMetadata else { return [:] }
        // The sources that state a song's language and its date come first; the YouTube family (one source under several ids) is asked only when they answer too little.
        let named = hub.registry.metadata.filter { !HomeLanguageSongs.isYouTube($0.id) }
        let sources = named
        let played = Set(taste.tracks.map(\.key))
        let key = sources.map(\.id).joined(separator: "+") + ">" + active.id + "|" + top.joined(separator: ",") + "|\(played.count)"
        if let c = languageSongsCache, c.key == key, Date().timeIntervalSince(c.at) < searchLifetime { return c.pool }
        // "More <language>" and "New songs in <language>" ask for the same answers at the same moment: one request serves both.
        if let running = languageSongsFlight, running.key == key { return await running.task.value }
        let task = Task { await fetchLanguageSongs(sources: sources, fallback: active, top: top, played: played, hub: hub, key: key) }
        languageSongsFlight = (key, task)
        let pool = await task.value
        if languageSongsFlight?.key == key { languageSongsFlight = nil }
        return pool
    }

    private static var languageSongsFlight: (key: String, task: Task<[String: [MusicTrack]], Never>)?

    private static func fetchLanguageSongs(sources: [any MusicMetadataProvider], fallback: any MusicMetadataProvider, top: [String], played: Set<String>, hub: MusicHub, key: String) async -> [String: [MusicTrack]] {
        let deadline = searchDeadline
        // Every language, every source and both searches are asked together; a source that is slow or fails gives nothing and costs the others nothing.
        let answers = await withTaskGroup(of: (String, Int, [MusicTrack]).self) { group -> [String: [[MusicTrack]]] in
            for bucket in top {
                guard let lang = MusicLanguage(rawValue: bucket) else { continue }
                for (index, source) in sources.enumerated() {
                    for query in [lang.englishName + " songs", "latest " + lang.englishName + " songs"] {
                        group.addTask { (bucket, index, (try? await SearchLimiter.shared.run { try await MusicStreamResolver.withDeadline(deadline) { try await source.searchTracks(query, page: nil) } })?.items ?? []) }
                    }
                }
            }
            var all: [String: [Int: [MusicTrack]]] = [:]
            for await (bucket, index, tracks) in group { all[bucket, default: [:]][index, default: []] += tracks }
            return all.mapValues { byIndex in byIndex.sorted { $0.key < $1.key }.map(\.value) }
        }
        var out: [String: [MusicTrack]] = [:]
        var thin: [String] = []
        for bucket in top {
            guard let lang = MusicLanguage(rawValue: bucket) else { continue }
            let merged = HomeLanguageSongs.merge(answers[bucket] ?? [], language: lang, played: played, isBlocked: { hub.library.isBlacklisted($0) })
            if !merged.isEmpty { out[bucket] = merged }
            if merged.count < HomeLanguageSongs.thin { thin.append(bucket) }
        }
        // The named sources answered too little for a language: the music source the page browses with (YouTube Music in most cases) is asked as the last resort, and what it gives goes after theirs.
        if !thin.isEmpty {
            let extra = await withTaskGroup(of: (String, [MusicTrack]).self) { group -> [String: [MusicTrack]] in
                for bucket in thin {
                    guard let lang = MusicLanguage(rawValue: bucket) else { continue }
                    for query in [lang.englishName + " songs", "latest " + lang.englishName + " songs"] {
                        group.addTask { (bucket, (try? await SearchLimiter.shared.run { try await MusicStreamResolver.withDeadline(deadline) { try await fallback.searchTracks(query, page: nil) } })?.items ?? []) }
                    }
                }
                var all: [String: [MusicTrack]] = [:]
                for await (bucket, tracks) in group { all[bucket, default: []] += tracks }
                return all
            }
            for bucket in thin {
                guard let lang = MusicLanguage(rawValue: bucket) else { continue }
                let merged = HomeLanguageSongs.merge([out[bucket] ?? [], extra[bucket] ?? []], language: lang, played: played, isBlocked: { hub.library.isBlacklisted($0) })
                if !merged.isEmpty { out[bucket] = merged }
            }
        }
        if !out.isEmpty, !Task.isCancelled { languageSongsCache = (key, Date(), out) }
        return out
    }

    /// "More <language>": songs in the language, 20 at most.
    static func languageSongs(hub: MusicHub, taste: HomeTaste) async -> [String: [HomeItem]] {
        let pool = await languageSongPool(hub: hub, taste: taste)
        var out: [String: [HomeItem]] = [:]
        for (bucket, tracks) in pool { out[bucket] = tracks.prefix(20).map { t in var i = HomeItem.make(t); i.bucket = bucket; return i } }
        return out
    }

    /// The languages the person plays most that are not plain Latin script (any language the app knows), as many as the page gives shelves to.
    static func topLanguages(_ taste: HomeTaste) -> [String] {
        taste.bucketShare.filter { !$0.key.isEmpty && $0.key != MusicLanguage.latin.rawValue && MusicLanguage(rawValue: $0.key) != nil }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(HomeEngine.languageShelves).map(\.key)
    }

    private static var languageFreshCache: (key: String, at: Date, albums: [String: [HomeItem]])?
    static let freshLifetime: TimeInterval = 6 * 3600

    /// New, dated albums in each of the person's languages: the language page's "New releases" engine (JioSaavn's launch data, ListenBrainz, the source's own search), asked for each language together.
    static func languageFresh(hub: MusicHub, taste: HomeTaste) async -> [String: [HomeItem]] {
        let top = topLanguages(taste)
        guard !top.isEmpty, let source = hub.registry.activeMetadata else { return [:] }
        let on = hub.registry.enabledIDs
        let key = source.id + "|" + top.joined(separator: ",") + "|" + on.sorted().joined(separator: ",")
        if let c = languageFreshCache, c.key == key, Date().timeIntervalSince(c.at) < freshLifetime { return c.albums }
        let found = await withTaskGroup(of: (String, [MusicAlbum]).self) { group -> [String: [MusicAlbum]] in
            for bucket in top {
                guard let lang = MusicLanguage(rawValue: bucket) else { continue }
                group.addTask { (bucket, await MusicLanguageHub.forApp(provider: source, timeout: 8, sourcesOn: on).freshReleases(for: lang)) }
            }
            var all: [String: [MusicAlbum]] = [:]
            for await (bucket, albums) in group { all[bucket] = albums }
            return all
        }
        var out: [String: [HomeItem]] = [:]
        for (bucket, pool) in found {
            // Only what is really new: the narrowest time frame that holds a few releases, never a guess from a year alone.
            let precise = HomeFreshAlbums.preciselyDated(pool)
            let window = MusicFreshPool.defaultWindow(precise)
            let items = MusicFreshPool.releases(precise, in: window).filter { !$0.thumbnails.isEmpty && !$0.artists.contains { hub.library.isBlacklisted(artist: $0) } }.prefix(16).map { var i = HomeItem.make($0); i.bucket = bucket; return i }
            if !items.isEmpty { out[bucket] = Array(items) }
        }
        if !out.isEmpty, !Task.isCancelled { languageFreshCache = (key, Date(), out) }
        return out
    }

    private static var playlistsCache: (key: String, at: Date, items: [HomeItem])?

    /// Playlists that feature the artists the person plays most: for each of the top three artists every source the person has on is searched together, and the answers are put together (see `HomePlaylists`).
    static func playlistsForYou(hub: MusicHub, taste: HomeTaste) async -> [HomeItem] {
        let seeds = Array(taste.artists.prefix(3))
        let names = seeds.map(\.name)
        guard !names.isEmpty, let active = hub.registry.activeMetadata else { return [] }
        // The page's own source first, then the others on.
        let sources = [active] + hub.registry.metadata.filter { $0.id != active.id && !(HomeLanguageSongs.isYouTube($0.id) && HomeLanguageSongs.isYouTube(active.id)) }
        let key = sources.map(\.id).joined(separator: "+") + "|" + names.joined(separator: ",")
        if let c = playlistsCache, c.key == key, Date().timeIntervalSince(c.at) < searchLifetime { return c.items }
        let deadline = searchDeadline
        let answers = await withTaskGroup(of: (Int, Int, [MusicPlaylist]).self) { group -> [Int: [[MusicPlaylist]]] in
            for (s, seed) in seeds.enumerated() {
                for (i, source) in sources.enumerated() {
                    group.addTask { (s, i, (try? await SearchLimiter.shared.run { try await MusicStreamResolver.withDeadline(deadline) { try await source.searchPlaylists(seed.name, page: nil) } })?.items ?? []) }
                }
            }
            var all: [Int: [Int: [MusicPlaylist]]] = [:]
            for await (s, i, items) in group { all[s, default: [:]][i, default: []] += items }
            return all.mapValues { $0.sorted { $0.key < $1.key }.map(\.value) }
        }
        var out: [HomeItem] = []
        for (s, seed) in seeds.enumerated() {
            let refs = taste.refs(for: seed, followed: hub.library.followedArtists)
            for pl in HomePlaylists.merge(answers[s] ?? [], artist: seed.name) where !out.contains(where: { $0.id == "playlist:" + HomeKeys.provider(pl.uid) }) {
                var item = HomeItem.make(pl)
                item.artistKey = MusicText.normalize(seed.name)
                item.seedArtists = refs
                out.append(item)
            }
        }
        if !out.isEmpty, !Task.isCancelled { playlistsCache = (key, Date(), out) }
        return out
    }

    /// A sample of songs from the person's own music folders (none when Local files is off or no folder is added).
    /// 80 of the person's own files, drawn with the visit's seed: the same seed gives the same sample, so a recompose of the same page does not reshuffle this shelf.
    static func localSample(hub: MusicHub, seed: UInt64) async -> [MusicTrack] {
        guard hub.registry.isEnabled(MusicStatsRules.localProviderID), let local = hub.registry.provider(id: MusicStatsRules.localProviderID) as? LocalFilesProvider else { return [] }
        let entries = await LocalLibraryStore.shared.currentIndex().entries
        guard entries.count >= 4 else { return [] }
        var rng = HomeRandom.child(of: seed, "local-sample")
        return entries.shuffled(using: &rng).prefix(80).map { local.track($0) }
    }
}
