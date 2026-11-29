import Testing
import Foundation
@testable import REDDY

/// Every screen's data, from every source that can give it, side by side: how much each source returns, how much of it is dated to the day, how much has artwork and whether the artwork address loads,
/// what each source gives that no other does, and where two sources disagree or repeat each other. The same checks run on the hard cases (namesakes, common film names, scripts that look alike,
/// titles with symbols, a source that is slow or lies). Off unless STREAMSETU_LIVE_LANG=1 (and STREAMSETU_LIVE_TMDB_TOKEN for the film posters). Prints a table; asserts the rules that must always hold.
private enum Board {
    static let on = ProcessInfo.processInfo.environment["STREAMSETU_LIVE_LANG"] != nil
    static let day: TimeInterval = 86_400
    static let tmdbToken = ProcessInfo.processInfo.environment["STREAMSETU_LIVE_TMDB_TOKEN"]

    struct Item: Sendable { var title: String; var artist: String; var date: String?; var cover: String?; var source: String }

    static func key(_ title: String) -> String { MusicText.normalize(MusicLanguageHub.coreTitle(MusicCandidateRules.cleanTitle(JioSaavnProvider.clean(title)))) }

    static func days(_ d: String?, from now: Date = Date()) -> Double? { MusicReleaseDate.parse(d).map { now.timeIntervalSince($0.start) / day } }

    /// One line per source: count, in the last 30 days, dated to the day, with artwork, artwork that loads (a sample), and what no other source has.
    static func table(_ title: String, _ rows: [String: [Item]], sample: Int = 5) async -> String {
        var out = ["LIVE board \(title)"]
        var keysBySource: [String: Set<String>] = [:]
        for (s, items) in rows { keysBySource[s] = Set(items.map { key($0.title) }.filter { !$0.isEmpty }) }
        for s in rows.keys.sorted() {
            let items = rows[s] ?? []
            let others = keysBySource.filter { $0.key != s }.reduce(into: Set<String>()) { $0.formUnion($1.value) }
            let unique = (keysBySource[s] ?? []).subtracting(others).count
            let recent = items.filter { (days($0.date) ?? 999) <= 30 }.count
            let dayDated = items.filter { MusicReleaseDate.parse($0.date)?.precision == .day }.count
            let covers = items.compactMap(\.cover).filter { !$0.isEmpty }
            let loads = await loadsOK(Array(covers.prefix(sample)))
            out.append("   \(s.padding(toLength: 16, withPad: " ", startingAt: 0)) n=\(items.count) last30=\(recent) day=\(dayDated) art=\(covers.count)/\(items.count) loads=\(loads.ok)/\(loads.total) unique=\(unique)")
        }
        return out.joined(separator: "\n")
    }

    /// Releases two sources both name whose days differ by more than a day (or whose years differ).
    static func conflicts(_ rows: [String: [Item]]) -> [String] {
        // One date per source and exact title (its earliest), so two editions of a title inside one source are not read as a disagreement between sources.
        var byKey: [String: [String: (date: String, parsed: MusicReleaseDate.Parsed)]] = [:]
        for (_, items) in rows { for i in items {
            let k = MusicText.normalize(i.title); guard !k.isEmpty, let p = MusicReleaseDate.parse(i.date) else { continue }
            if let have = byKey[k]?[i.source], have.parsed.start <= p.start { continue }
            byKey[k, default: [:]][i.source] = (i.date ?? "", p)
        } }
        var out: [String] = []
        for (k, per) in byKey where per.count >= 2 {
            let ps = Array(per.values.map(\.parsed))
            let years = Set(ps.map { MusicReleaseDate.calendar.component(.year, from: $0.start) })
            let exact = ps.filter { $0.precision == .day }
            let daysApart = (exact.map(\.start).max() ?? .distantPast).timeIntervalSince(exact.map(\.start).min() ?? .distantPast)
            if years.count > 1 || (exact.count >= 2 && daysApart > 1.5 * day) { out.append("\(k): " + per.map { "\($0.key)=\($0.value.date)" }.sorted().joined(separator: " ")) }
        }
        return out.sorted()
    }

    /// The same title written the same way twice in one list, in the same year: a repeat the person would see. Editions ("Deluxe", "Taylor's Version") and language versions have their own titles and
    /// are different releases, so they are not repeats.
    static func repeats(_ items: [Item]) -> [String] {
        func exact(_ i: Item) -> String { MusicText.normalize(i.title) + "|" + String((i.date ?? "").prefix(4)) }
        return Dictionary(grouping: items, by: exact).filter { !$0.key.hasPrefix("|") && $0.value.count > 1 }.map { "\($0.key)x\($0.value.count)" }.sorted()
    }

    /// Whether the artwork addresses answer with a picture (a few bytes are asked for, not the file).
    static func loadsOK(_ urls: [String]) async -> (ok: Int, total: Int) {
        var ok = 0
        for u in urls {
            guard let url = URL(string: u) else { continue }
            var r = URLRequest(url: url); r.timeoutInterval = 12; r.setValue("bytes=0-1023", forHTTPHeaderField: "Range")
            r.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            if let (data, resp) = try? await URLSession.shared.data(for: r), let h = resp as? HTTPURLResponse, [200, 206].contains(h.statusCode),
               (h.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased().hasPrefix("image/") || data.starts(with: [0xFF, 0xD8]) || data.starts(with: [0x89, 0x50]) { ok += 1 }
        }
        return (ok, urls.count)
    }

    static func items(_ albums: [MusicAlbum], _ source: String) -> [Item] {
        albums.map { Item(title: $0.title, artist: $0.artists.first?.name ?? "", date: $0.releaseDate, cover: $0.thumbnails.max { $0.width < $1.width }?.url ?? $0.thumbnails.first?.url, source: source) }
    }
    static func items(_ releases: [MusicFreshReleases.Release], _ source: String) -> [Item] {
        releases.map { Item(title: $0.title, artist: $0.artist, date: $0.date, cover: $0.cover, source: source) }
    }

    static func tmdb() -> MusicFilmTMDBGate.Fetch? {
        guard let token = tmdbToken, !token.isEmpty else { return nil }
        return { path, query in
            var c = URLComponents(string: "https://api.themoviedb.org" + path)!; c.queryItems = query
            var r = URLRequest(url: c.url!); r.timeoutInterval = 20; r.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            let (d, resp) = try await URLSession.shared.data(for: r)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw MusicError.network("film service \((resp as? HTTPURLResponse)?.statusCode ?? 0)") }
            return d
        }
    }
}

@Suite("Source scoreboard, live", .serialized, .enabled(if: Board.on))
struct MusicSourceScoreboardLiveTests {

    // MARK: languages, Recently Added and Listen Now (they share one engine)

    @Test(.timeLimit(.minutes(3)), arguments: ["telugu", "tamil", "hindi", "kannada", "malayalam", "korean", "fr"])
    func everySourceForALanguageSideBySide(_ raw: String) async throws {
        let l = try #require(MusicLanguage(rawValue: raw))
        let feed = MusicFreshReleases()
        let ytm = YouTubeMusicFullProvider()
        var rows: [String: [Board.Item]] = [:]
        rows["jiosaavn"] = Board.items((try? await feed.jioSaavn(l)) ?? [], "jiosaavn")
        rows["spotify latest"] = Board.items((try? await feed.spotifyLatest(language: l)) ?? [], "spotify latest")
        rows["itunes"] = Board.items((try? await feed.itunes(language: l)) ?? [], "itunes")
        var charts: [MusicFreshReleases.Release] = []
        for c in MusicFreshReleases.chartCountries(for: l) { charts += (try? await feed.appleCharts(country: c)) ?? [] }
        rows["apple charts"] = Board.items(charts, "apple charts")
        if l.script != .latin {
            let lb = ((try? await feed.listenBrainz()) ?? []).filter { MusicLanguageFilter.fits($0.title + " " + $0.artist, language: l) && MusicLanguageDetector.language(of: $0.title + " " + $0.artist) != .latin }
            rows["listenbrainz"] = Board.items(lb, "listenbrainz")
        }
        let searched = (try? await ytm.searchAlbums("new \(l.englishName) albums", page: nil).items) ?? []
        rows["ytm search"] = Board.items(searched, "ytm search")
        print(await Board.table("language \(raw)", rows))
        let conflicts = Board.conflicts(rows)
        print("LIVE board language \(raw): \(conflicts.count) date conflicts between sources \(conflicts.prefix(3))")

        // The merged pool the pages show: repeats, artwork, dates.
        let pool = await MusicLanguageHub(provider: ytm, lastFM: nil, tmdb: nil, timeout: 30).freshReleases(for: l)
        let merged = Board.items(pool, "merged")
        let repeats = Board.repeats(merged)
        let withArt = pool.filter { !$0.thumbnails.isEmpty }.count
        let dayDated = pool.filter { MusicReleaseDate.parse($0.releaseDate)?.precision == .day }.count
        print("LIVE board language \(raw) MERGED: \(pool.count) releases, day \(dayDated), art \(withArt)/\(pool.count), repeats \(repeats.count) \(repeats.prefix(4)), month \(MusicFreshPool.releases(pool, in: .month).count)")
        #expect(repeats.count <= max(1, pool.count / 20), "\(raw): the same release listed twice: \(repeats)")
        #expect(pool.isEmpty || Double(withArt) / Double(pool.count) >= 0.9, "\(raw): \(pool.count - withArt) releases without artwork")
        for a in pool { #expect(!a.title.isEmpty && a.title.count < 300 && !a.id.isEmpty) }
    }

    // MARK: Explore by country

    @Test(.timeLimit(.minutes(3)), arguments: ["IN", "US", "FR", "BR", "KR", "JP", "TR"])
    func everyChartSourceForACountrySideBySide(_ region: String) async throws {
        var rows: [String: [Board.Item]] = [:]
        func take(_ name: String, _ sections: [MusicBrowseSection]) {
            var items: [Board.Item] = []
            for s in sections { for i in s.items {
                switch i {
                case .track(let t): items.append(.init(title: t.title, artist: t.artists.first?.name ?? "", date: t.album?.releaseDate, cover: t.thumbnails.first?.url ?? t.album?.thumbnails.first?.url, source: name))
                case .album(let a): items.append(.init(title: a.title, artist: a.artists.first?.name ?? "", date: a.releaseDate, cover: a.thumbnails.first?.url, source: name))
                default: break
                } } }
            rows[name] = items
        }
        let itunes = ITunesChartsDiscoveryProvider(), deezer = DeezerDiscoveryProvider()
        if let s = try? await MusicDiscoveryFetch.regional(itunes, providerID: ITunesChartsDiscoveryProvider.id, region: region) { take("itunes charts", s) }
        if let s = try? await MusicDiscoveryFetch.regional(deezer, providerID: DeezerDiscoveryProvider.id, region: region) { take("deezer", s) }
        let jio = JioSaavnDiscoveryProvider(), audius = AudiusTrendingDiscoveryProvider(), brainz = ListenBrainzDiscoveryProvider()
        if let s = try? await MusicDiscoveryFetch.regional(jio, providerID: JioSaavnDiscoveryProvider.id, region: region) { take("jiosaavn discovery", s) }
        if let s = try? await MusicDiscoveryFetch.featured(audius) { take("audius trending", s) }
        if let s = try? await MusicDiscoveryFetch.featured(brainz) { take("listenbrainz", s) }
        let apple = (try? await MusicFreshReleases().appleCharts(country: region)) ?? []
        rows["apple albums"] = Board.items(apple, "apple albums")
        print(await Board.table("explore \(region)", rows))
        // what each source says it is: the country's own chart or the world's, and whether two of them agree on the top
        let tops = rows.mapValues { $0.prefix(10).map { Board.key($0.title) } }
        print("LIVE board explore \(region): top-10 overlap " + rows.keys.sorted().flatMap { a in rows.keys.sorted().filter { $0 > a }.map { b in "\(a)/\(b)=\(Set(tops[a] ?? []).intersection(tops[b] ?? []).count)" } }.joined(separator: " "))
        #expect(rows.values.contains { !$0.isEmpty }, "\(region): no source answered")
        for (s, items) in rows { #expect(Board.repeats(items).count <= max(2, items.count / 10), "\(region) \(s): repeats \(Board.repeats(items).prefix(4))") }
    }

    // MARK: songs on Explore: the songs of every chart source, by themselves

    /// Songs only, from every source that charts them for a country: whether each song carries what a song needs (a title, an artist, a length, an album, an ISRC), whether its picture loads, repeats inside the list, and
    /// how much two sources agree on the same top songs (the same song by title and artist, versions such as "Remastered" ignored).
    @Test(.timeLimit(.minutes(4)), arguments: ["IN", "US", "FR", "BR", "KR", "TR"])
    func everySongSourceForACountrySideBySide(_ region: String) async throws {
        struct Song { var title: String; var artist: String; var durationMs: Int64; var album: String?; var isrc: String?; var cover: String?; var date: String? }
        var lists: [String: [Song]] = [:]
        func songs(_ sections: [MusicBrowseSection]) -> [Song] {
            sections.flatMap(\.items).compactMap { i in
                if case .track(let t) = i { return Song(title: t.title, artist: t.artistLine, durationMs: t.durationMs, album: t.album?.title, isrc: t.isrc, cover: t.thumbnails.first?.url ?? t.album?.thumbnails.first?.url, date: t.album?.releaseDate) }
                return nil
            }
        }
        if let s = try? await MusicDiscoveryFetch.regional(ITunesChartsDiscoveryProvider(), providerID: ITunesChartsDiscoveryProvider.id, region: region) { lists["itunes charts"] = songs(s) }
        if let s = try? await MusicDiscoveryFetch.regional(DeezerDiscoveryProvider(), providerID: DeezerDiscoveryProvider.id, region: region) { lists["deezer"] = songs(s) }
        if let s = try? await MusicDiscoveryFetch.regional(JioSaavnDiscoveryProvider(), providerID: JioSaavnDiscoveryProvider.id, region: region) { lists["jiosaavn"] = songs(s) }
        if let s = try? await MusicDiscoveryFetch.featured(AudiusTrendingDiscoveryProvider()) { lists["audius"] = songs(s) }
        if let s = try? await MusicDiscoveryFetch.featured(ListenBrainzDiscoveryProvider()) { lists["listenbrainz"] = songs(s) }
        if let data = try? await URLSession.shared.data(from: URL(string: "https://rss.marketingtools.apple.com/api/v2/\(region.lowercased())/music/most-played/50/songs.json")!).0,
           let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let rows = (root["feed"] as? [String: Any])?["results"] as? [[String: Any]] {
            lists["apple songs"] = rows.map { Song(title: $0["name"] as? String ?? "", artist: $0["artistName"] as? String ?? "", durationMs: 0, album: nil, isrc: nil, cover: MusicFreshReleases.bigCover($0["artworkUrl100"] as? String), date: ($0["releaseDate"] as? String).map { String($0.prefix(10)) }) }
        }
        func k(_ s: Song) -> String { Board.key(s.title) + "|" + MusicText.normalize(s.artist.split(separator: ",").first.map(String.init) ?? s.artist) }
        var out = ["LIVE board songs \(region)"]
        for name in lists.keys.sorted() {
            let l = lists[name] ?? []
            let covers = l.compactMap(\.cover).filter { $0.hasPrefix("http") }
            let loads = await Board.loadsOK(Array(covers.prefix(5)))
            let repeats = Dictionary(grouping: l, by: k).filter { $0.value.count > 1 }.count
            let others = lists.filter { $0.key != name }.reduce(into: Set<String>()) { $0.formUnion($1.value.map(k)) }
            let scripts = Dictionary(grouping: l, by: { MusicLanguageDetector.language(of: $0.title + " " + $0.artist)?.rawValue ?? "?" }).mapValues(\.count).sorted { $0.value > $1.value }.prefix(3).map { "\($0.key)=\($0.value)" }.joined(separator: ",")
            out.append("   \(name.padding(toLength: 14, withPad: " ", startingAt: 0)) n=\(l.count) title+artist=\(l.filter { !$0.title.isEmpty && !$0.artist.isEmpty }.count) length=\(l.filter { $0.durationMs > 0 }.count) album=\(l.filter { ($0.album ?? "") != "" }.count) isrc=\(l.filter { ($0.isrc ?? "") != "" }.count) art=\(covers.count) loads=\(loads.ok)/\(loads.total) repeats=\(repeats) unique=\(Set(l.map(k)).subtracting(others).count) scripts[\(scripts)]")
            #expect(repeats <= max(2, l.count / 10), "\(region) \(name): \(repeats) songs listed twice")
            #expect(l.allSatisfy { !$0.title.isEmpty }, "\(region) \(name): a song with no title")
        }
        let names = lists.keys.sorted()
        var agree: [String] = []
        for (i, a) in names.enumerated() { for b in names.dropFirst(i + 1) { agree.append("\(a)/\(b)=\(Set((lists[a] ?? []).prefix(25).map(k)).intersection((lists[b] ?? []).prefix(25).map(k)).count)") } }
        out.append("   top-25 songs in common: \(agree.joined(separator: " "))")
        print(out.joined(separator: "\n"))
        #expect(lists.values.contains { $0.count >= 10 }, "\(region): no source gave a chart of songs")
    }

    // MARK: artists

    @Test(.timeLimit(.minutes(4)), arguments: ["Sid Sriram", "Anirudh Ravichander", "A. R. Rahman", "Arijit Singh", "Taylor Swift", "BTS", "Prince", "అనిరుధ్ రవిచందర్"])
    func everySourceForAnArtistSideBySide(_ name: String) async throws {
        let sources: [(String, any MusicMetadataProvider)] = [("ytm", YouTubeMusicFullProvider()), ("itunes", ITunesProvider(country: { "IN" })), ("jiosaavn", JioSaavnProvider()), ("audius", AudiusProvider())]
        var rows: [String: [Board.Item]] = [:]
        var found: [String] = []
        for (label, p) in sources {
            guard let artists = try? await p.searchArtists(name, page: nil).items, !artists.isEmpty else { found.append("\(label)=none"); continue }
            let pick = artists.first { MusicText.normalize($0.name) == MusicText.normalize(name) } ?? artists[0]
            found.append("\(label)=\(pick.name)")
            let albums = ((try? await p.artistAlbums(id: pick.id, page: nil))?.items) ?? []
            rows[label] = Board.items(albums, label)
        }
        print("LIVE board artist '\(name)' resolved: \(found.joined(separator: ", "))")
        print(await Board.table("artist \(name)", rows))
        let all = rows.values.flatMap { $0 }
        let newest = Dictionary(grouping: all, by: \.source).mapValues { $0.compactMap(\.date).max() ?? "-" }
        print("LIVE board artist '\(name)': newest by source \(newest.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")); conflicts \(Board.conflicts(rows).prefix(3))")
        for (s, items) in rows {
            #expect(Board.repeats(items).count <= max(3, items.count / 8), "\(name) \(s): \(Board.repeats(items).prefix(4))")
            for i in items { #expect(!i.title.isEmpty, "\(name) \(s): an album with no title") }
        }
    }

    // MARK: films (soundtrack albums and posters)

    @Test(.timeLimit(.minutes(4)), arguments: [("Jailer", "ta", 2023), ("Pushpa 2: The Rule", "te", 2024), ("KGF: Chapter 2", "kn", 2022), ("RRR", "te", 2022), ("Leo", "ta", 2023), ("Animal", "hi", 2023), ("Love", "en", 2021), ("Aakasamlo Oka Tara", "te", 2026)])
    func everySourceForAFilmSideBySide(_ film: (String, String, Int)) async throws {
        let (title, lang, year) = film
        let sources: [(String, any MusicMetadataProvider)] = [("ytm", YouTubeMusicFullProvider()), ("itunes", ITunesProvider(country: { "IN" })), ("jiosaavn", JioSaavnProvider())]
        var rows: [String: [Board.Item]] = [:]
        for (label, p) in sources {
            let hits = ((try? await p.searchAlbums("\(title) soundtrack", page: nil))?.items) ?? []
            let mine = hits.filter { Board.key($0.title) == Board.key(title) || Board.key($0.title).hasPrefix(Board.key(title)) }
            rows[label] = Board.items(Array(mine.prefix(6)), label)
        }
        print(await Board.table("film \(title) (\(year))", rows))
        // posters and facts from the film service
        var line = "LIVE board film '\(title)': "
        if let fetch = Board.tmdb() {
            let service = MusicFilmService(sources: [MusicTMDBFilmSource(tmdb: fetch)], tmdb: fetch, cache: MusicFilmCache(directory: FileManager.default.temporaryDirectory.appendingPathComponent("board-\(UUID().uuidString)")))
            let info = await service.info(for: MusicFilmIdentity(title: title, year: year, language: lang, evidence: .titlePattern))
            let poster = info?.poster
            let loads = await Board.loadsOK([poster].compactMap { $0 })
            line += "tmdb found=\(info != nil) poster=\(poster != nil) loads=\(loads.ok)/\(loads.total) cast=\(info?.cast.count ?? 0) directors=\(info?.directors.count ?? 0) composers=\(info?.composers.count ?? 0)"
        } else { line += "tmdb skipped (no token)" }
        print(line)
        if let fetch = Board.tmdb() {
            let svc = MusicFilmService(sources: nil, tmdb: fetch, cache: MusicFilmCache(directory: FileManager.default.temporaryDirectory.appendingPathComponent("board-svc-\(UUID().uuidString)")))
            let t = Date()
            let full = await svc.info(for: MusicFilmIdentity(title: title, year: year, language: lang, evidence: .titlePattern))
            let loads = await Board.loadsOK([full?.poster].compactMap { $0 })
            print("LIVE board film '\(title)' FULL SERVICE (TMDB + IMDb + Wikidata + names) in \(Int(Date().timeIntervalSince(t) * 1000)) ms: found=\(full != nil) source=\(full?.source.rawValue ?? "-") imdb=\(full?.imdbID ?? "-") wikidata=\(full?.wikidataID ?? "-") poster=\(full?.poster != nil) loads=\(loads.ok)/\(loads.total) cast=\(full?.cast.count ?? 0) confidence=\(full?.provenance.map { String(format: "%.2f", $0.confidence) } ?? "-")")
            #expect(full != nil, "\(title): no source found the film")
            if let full { #expect(full.poster != nil, "\(title): found with no poster"); #expect(full.imdbID == nil || full.imdbID!.hasPrefix("tt")) }
        }
        let cover = rows.values.flatMap { $0 }.compactMap(\.cover).first
        print("LIVE board film '\(title)': soundtrack cover available as a poster fallback: \(cover != nil)")
        for (s, items) in rows { #expect(Board.repeats(items).count <= 2, "\(title) \(s): \(Board.repeats(items))") }
    }
}
