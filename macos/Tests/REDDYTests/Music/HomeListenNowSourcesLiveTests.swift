import Testing
import Foundation
@testable import REDDY

/// Listen Now, end to end, on LIVE data: the app's own loaders and engine run on the person's real history (read-only) against every source that can feed a shelf (YouTube Music, iTunes, Apple charts, JioSaavn,
/// Spotify, ListenBrainz, Audius), and every shelf the page produces is audited: what it holds, which source supplied each item, whether the metadata is complete, whether the artwork exists and loads, repeats inside
/// a shelf and between shelves, and whether a language shelf holds only its language. A second part sets each source against the others for each kind of thing Listen Now asks for. Off unless STREAMSETU_LIVE_HOME=1
/// (and STREAMSETU_LIVE_TMDB_TOKEN for the film posters). Prints counts and shelf names, never a song or an artist.
private enum LN {
    static let on = ProcessInfo.processInfo.environment["STREAMSETU_LIVE_HOME"] != nil
    static let day: TimeInterval = 86_400

    @MainActor static func hub(enabling ids: Set<String>? = nil) -> (hub: MusicHub, cleanup: () -> Void, enabled: [String]) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("listennow-live-\(UUID().uuidString)", isDirectory: true)
        let suite = "listennow.live.\(UUID().uuidString)"
        let defaults = UserDefaults.test(suiteName: suite)!
        let hub = MusicHub(directory: root, defaults: defaults)
        let all = hub.registry.all.map(\.id)
        let wanted: Set<String> = ids ?? Set(all.filter { id in
            ["itunes", "jiosaavn", "spotify", "audius", "listenbrainz", "youtube-music", "ytmusic"].contains(id) || id.hasPrefix("discover-") || id.contains("youtube")
        })
        var on: [String] = []
        for id in all where wanted.contains(id) { hub.registry.setEnabled(true, id: id); on.append(id) }
        // The source the page browses with is YouTube Music, as in the app (the first source switched on would otherwise be the active one).
        for id in ["ytmusic", "youtube-music"] where on.contains(id) { hub.registry.setActiveMetadata(id); if hub.registry.activeMetadata?.id == id { break } }
        return (hub, { try? FileManager.default.removeItem(at: root); UserDefaults.test(suiteName: suite)?.removePersistentDomain(forName: suite) }, on.sorted())
    }

    struct Entry { var kind: String; var title: String; var artist: String; var cover: String?; var provider: String; var date: String?; var durationMs: Int64; var album: String?; var id: String }

    static func entry(_ i: HomeItem) -> Entry {
        if let t = i.track { return Entry(kind: "song", title: t.title, artist: t.artistLine, cover: t.thumbnails.first?.url ?? t.album?.thumbnails.first?.url, provider: t.providerID, date: t.album?.releaseDate, durationMs: t.durationMs, album: t.album?.title, id: i.id) }
        if let a = i.album { return Entry(kind: "album", title: a.title, artist: a.artists.first?.name ?? "", cover: a.thumbnails.first?.url, provider: a.providerID, date: a.releaseDate, durationMs: 0, album: a.title, id: i.id) }
        if let a = i.artist { return Entry(kind: "artist", title: a.name, artist: a.name, cover: a.thumbnails.first?.url, provider: a.providerID, date: nil, durationMs: 0, album: nil, id: i.id) }
        if let p = i.playlist { return Entry(kind: "playlist", title: p.name, artist: p.owner ?? "", cover: p.thumbnails.first?.url, provider: p.providerID, date: nil, durationMs: 0, album: nil, id: i.id) }
        return Entry(kind: i.kind.rawValue, title: i.title, artist: i.subtitle, cover: i.thumbnails.first?.url, provider: "local", date: nil, durationMs: 0, album: nil, id: i.id)
    }

    static func loadsOK(_ urls: [String]) async -> (ok: Int, total: Int) {
        var ok = 0
        for u in urls {
            guard let url = URL(string: u) else { continue }
            var r = URLRequest(url: url); r.timeoutInterval = 12; r.setValue("bytes=0-1023", forHTTPHeaderField: "Range"); r.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            if let (data, resp) = try? await URLSession.shared.data(for: r), let h = resp as? HTTPURLResponse, [200, 206].contains(h.statusCode),
               (h.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased().hasPrefix("image/") || data.starts(with: [0xFF, 0xD8]) || data.starts(with: [0x89, 0x50]) { ok += 1 }
        }
        return (ok, urls.count)
    }

    static func key(_ s: String) -> String { MusicText.normalize(MusicLanguageHub.coreTitle(MusicCandidateRules.cleanTitle(JioSaavnProvider.clean(s)))) }

    /// What the shelf holds and how good it is.
    struct Audit { var line: String; var n: Int; var withArt: Int; var loads: (ok: Int, total: Int); var repeats: [String]; var incomplete: Int }

    static func audit(_ s: HomeSection) async -> Audit {
        let es = s.items.map(entry)
        let art = es.filter { ($0.cover ?? "").hasPrefix("http") }.count
        let loads = await loadsOK(Array(es.compactMap(\.cover).filter { $0.hasPrefix("http") }.prefix(3)))
        let repeats = Dictionary(grouping: es, by: { MusicText.normalize($0.title) + "|" + MusicText.normalize($0.artist) }).filter { !$0.key.hasPrefix("|") && $0.value.count > 1 }.map(\.key).sorted()
        let kinds = Dictionary(grouping: es, by: \.kind).mapValues(\.count).sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
        let providers = Dictionary(grouping: es, by: \.provider).mapValues(\.count).sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
        // complete metadata: a song has a title, an artist and a length; an album a title and an artist; an artist and a playlist a name
        let incomplete = es.filter { e in
            if e.title.trimmingCharacters(in: .whitespaces).isEmpty { return true }
            switch e.kind {
            case "song": return e.artist.isEmpty || e.durationMs <= 0
            case "album": return e.artist.isEmpty
            default: return false
            }
        }.count
        let dated = es.filter { MusicReleaseDate.parse($0.date)?.precision == .day }.count
        let line = "   \(s.id.padding(toLength: 34, withPad: " ", startingAt: 0)) \(s.kind.rawValue.padding(toLength: 16, withPad: " ", startingAt: 0)) n=\(es.count) [\(kinds)] art=\(art)/\(es.count) loads=\(loads.ok)/\(loads.total) incomplete=\(incomplete) day-dated=\(dated) repeats=\(repeats.count) from {\(providers)}"
        return Audit(line: line, n: es.count, withArt: art, loads: loads, repeats: repeats, incomplete: incomplete)
    }

    /// The real history, read-only.
    static let history: [PlayRecord] = {
        struct Envelope: Decodable { var value: [PlayRecord] }
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/REDDY/Music/history.json")
        guard let data = try? Data(contentsOf: url) else { return [] }
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        return ((try? d.decode(Envelope.self, from: data))?.value ?? []).sorted { $0.at > $1.at }
    }()
}

@MainActor
@Suite("Listen Now on live data, every shelf and every source", .serialized, .enabled(if: LN.on))
struct HomeListenNowSourcesLiveTests {

    // MARK: every shelf the page produces

    @Test(.timeLimit(.minutes(5)))
    func everyShelfOfThePageOnTheRealHistoryAgainstEverySource() async throws {
        guard LN.history.count >= 10 else { print("LIVE listennow SKIPPED: no history"); return }
        let rig = LN.hub(); defer { rig.cleanup() }
        print("LIVE listennow sources switched on: \(rig.enabled)  | active metadata: \(rig.hub.registry.activeMetadata?.id ?? "none"); discovery: \(rig.hub.registry.discovery.map(\.id).sorted())")
        let hub = rig.hub, now = Date()
        let h = LN.history
        let plain = HomeTaste.build(history: h, liked: [], followed: [], now: now)
        // the language of each song as the page knows it without the graph: the script of its title
        var languageOf: [String: String] = [:]
        for t in plain.tracks.prefix(300).map(\.track) { if let l = MusicLanguageDetector.language(of: t), l != .latin { languageOf[t.uid] = l.rawValue } }
        let taste = HomeTaste.build(history: h, liked: [], followed: [], now: now, languageOf: languageOf)
        let seeds = MusicHomeSignalLoader.seedArtists(taste: taste, followed: [], limit: 16)
        let started = Date()
        async let releases = MusicHomeSignalLoader.releases(hub: hub, seeds: Array(seeds.prefix(8)))
        async let adjacent = MusicHomeSignalLoader.adjacent(hub: hub, taste: taste, seeds: seeds, visit: 7)
        async let genres = MusicHomeSignalLoader.genreShelves(hub: hub, taste: taste, wording: MusicFillWording.localized)
        async let playlists = MusicHomeSignalLoader.playlistsForYou(hub: hub, taste: taste)
        async let langSongs = MusicHomeSignalLoader.languageSongs(hub: hub, taste: taste)
        async let langFresh = MusicHomeSignalLoader.languageFresh(hub: hub, taste: taste)
        var s = HomeSignals()
        s.history = h; s.allHistory = h; s.trackLanguages = languageOf
        s.releases = await releases; s.adjacent = await adjacent; s.genreShelves = await genres; s.playlistsForYou = await playlists; s.languageSongs = await langSongs; s.languageFresh = await langFresh
        let loadSeconds = Date().timeIntervalSince(started)
        print("LIVE listennow signals in \(Int(loadSeconds)) s: releases \(s.releases.count), adjacent \(s.adjacent.count), genre shelves \(s.genreShelves.count), playlists \(s.playlistsForYou.count), language songs \(s.languageSongs.mapValues(\.count)), language fresh \(s.languageFresh.mapValues(\.count))")
        var ctx = HomePersona.ctx(seed: 7); ctx.now = now
        let feed = HomeEngine.compose(s, ctx: ctx)
        print("LIVE listennow page: mode \(feed.mode.rawValue), hero \(feed.hero.map { "\($0.kind.rawValue) (\($0.item.thumbnails.isEmpty ? "NO ART" : "art"))" } ?? "none"), continue row \(feed.continueItems.count), top tracks \(feed.topTracks.count)")
        var bad: [String] = []
        // the hero, the continue row and the top list first: they are not shelves but they are on the page
        let heroArt = feed.hero.map { !$0.item.thumbnails.isEmpty } ?? true
        if !heroArt { bad.append("hero has no artwork") }
        let cont = feed.continueItems.map(LN.entry)
        print("   continue row                       n=\(cont.count) art=\(cont.filter { ($0.cover ?? "").hasPrefix("http") }.count)/\(cont.count) incomplete=\(cont.filter { $0.artist.isEmpty || $0.durationMs <= 0 }.count)")
        print("   top tracks (list)                  n=\(feed.topTracks.count) incomplete=\(feed.topTracks.filter { $0.artistLine.isEmpty || $0.durationMs <= 0 }.count)")
        var seen: [String: String] = [:]
        for sec in feed.sections where sec.kind != .graph {
            let a = await LN.audit(sec)
            print(a.line)
            if a.n == 0 { bad.append("\(sec.id): empty") }
            if !a.repeats.isEmpty { bad.append("\(sec.id): repeats \(a.repeats.prefix(3))") }
            if a.n > 0, Double(a.withArt) / Double(a.n) < 0.6, ![.yourPlaylists, .localMusic].contains(sec.kind) {
                // An artist card with no picture in its data asks the picture chain (the same subject the card uses); only what the chain cannot fill is a problem.
                let missing = sec.items.filter { $0.kind == .artist && $0.thumbnails.isEmpty }
                if sec.kind == .artistsYouLove, !missing.isEmpty {
                    let subjects = missing.compactMap { MusicHomeActions.artworkSubject(of: $0) }
                    let r = await artworkTable("artists of \(sec.id) with no picture in their data", subjects, kind: .person)
                    let filled = Set(r.answered.values.reduce(into: Set<String>()) { $0.formUnion($1) }).count
                    print("   \(sec.id): \(a.withArt) of \(a.n) have a picture in the data; the chain finds \(filled) of the other \(missing.count)")
                    if Double(a.withArt + filled) / Double(a.n) < 0.6 { bad.append("\(sec.id): artwork on \(a.withArt)/\(a.n), the chain adds \(filled)/\(missing.count)") }
                } else { bad.append("\(sec.id): artwork on \(a.withArt)/\(a.n)") }
            }
            if a.loads.total > 0, a.loads.ok < a.loads.total - 1 { bad.append("\(sec.id): \(a.loads.total - a.loads.ok) of \(a.loads.total) cover addresses do not load") }
            if Double(a.incomplete) > Double(max(a.n, 1)) * 0.25 { bad.append("\(sec.id): \(a.incomplete)/\(a.n) items with incomplete metadata") }
            if sec.kind != .because { for i in sec.items { if let other = seen[i.id], other != sec.id { bad.append("\(i.id) on both \(other) and \(sec.id)") }; seen[i.id] = sec.id } }
            // a language shelf holds only its language
            if sec.id.hasPrefix("languageMix-") || sec.id.hasPrefix("languageFresh-") {
                let raw = String(sec.id.split(separator: "-", maxSplits: 1).last ?? ""), lang = MusicLanguage(rawValue: raw)
                for i in sec.items { let e = LN.entry(i)
                    if let lang, let seenLang = MusicLanguageDetector.language(of: e.title + " " + e.artist), seenLang != .latin, seenLang != lang.script, seenLang != lang { bad.append("\(sec.id): '\(e.kind)' written in \(seenLang.rawValue)") } }
            }
            // a "new" shelf holds only dated, recent releases
            if sec.id.hasPrefix("languageFresh-") || sec.id == "newForYou" {
                for i in sec.items { if let a = i.album, let d = MusicReleaseDate.parse(a.releaseDate), now.timeIntervalSince(d.start) > 400 * LN.day { bad.append("\(sec.id): an album dated \(a.releaseDate ?? "-")") } }
            }
        }
        if feed.sections.contains(where: { $0.kind == .graph }) { print("   graph block (films, people, because-you-played)   built by the page from the graph: tested in the film part below") }
        print("LIVE listennow problems: \(bad.isEmpty ? "none" : bad.joined(separator: " | "))")
        #expect(bad.isEmpty, "\(bad)")
        #expect(feed.sections.contains { $0.kind != .graph }, "no shelf at all")
    }

    // MARK: every source, for each kind of thing Listen Now asks for

    @Test(.timeLimit(.minutes(6)))
    func eachSourceForEachSignalSideBySide() async throws {
        guard LN.history.count >= 10 else { print("LIVE listennow SKIPPED: no history"); return }
        let now = Date()
        let taste = HomeTaste.build(history: LN.history, liked: [], followed: [], now: now)
        let artists = Array(taste.artists.filter { !$0.ref.id.isEmpty }.prefix(3)).map(\.name)
        var langs: [MusicLanguage] = []
        for t in taste.tracks.prefix(300).map(\.track) { if let l = MusicLanguageDetector.language(of: t), l != .latin, !langs.contains(l) { langs.append(l) } }
        let sources: [(String, any MusicMetadataProvider)] = [("ytm", YouTubeMusicFullProvider()), ("itunes", ITunesProvider(country: { "IN" })), ("jiosaavn", JioSaavnProvider()), ("audius", AudiusProvider()), ("spotify", SpotifyProvider())]
        print("LIVE listennow signal comparison for \(artists.count) of the person's top artists and \(langs.prefix(2).map(\.rawValue)) (names are not printed)")
        func row(_ name: String, _ items: [LN.Entry]) async -> String {
            let covers = items.compactMap(\.cover).filter { $0.hasPrefix("http") }
            let loads = await LN.loadsOK(Array(covers.prefix(4)))
            let dated = items.filter { MusicReleaseDate.parse($0.date)?.precision == .day }.count
            let incomplete = items.filter { $0.title.isEmpty || ($0.kind == "song" && ($0.artist.isEmpty || $0.durationMs <= 0)) }.count
            let repeats = Dictionary(grouping: items, by: { MusicText.normalize($0.title) + "|" + MusicText.normalize($0.artist) }).filter { $0.value.count > 1 }.count
            return "      \(name.padding(toLength: 9, withPad: " ", startingAt: 0)) n=\(items.count) art=\(covers.count)/\(items.count) loads=\(loads.ok)/\(loads.total) day-dated=\(dated) incomplete=\(incomplete) repeats=\(repeats)"
        }
        func albums(_ a: [MusicAlbum], _ p: String) -> [LN.Entry] { a.map { LN.Entry(kind: "album", title: $0.title, artist: $0.artists.first?.name ?? "", cover: $0.thumbnails.first?.url, provider: p, date: $0.releaseDate, durationMs: 0, album: $0.title, id: $0.uid) } }
        func songs(_ t: [MusicTrack], _ p: String) -> [LN.Entry] { t.map { LN.Entry(kind: "song", title: $0.title, artist: $0.artistLine, cover: $0.thumbnails.first?.url ?? $0.album?.thumbnails.first?.url, provider: p, date: $0.album?.releaseDate, durationMs: $0.durationMs, album: $0.album?.title, id: $0.uid) } }
        func artistsE(_ a: [MusicArtist], _ p: String) -> [LN.Entry] { a.map { LN.Entry(kind: "artist", title: $0.name, artist: $0.name, cover: $0.thumbnails.first?.url, provider: p, date: nil, durationMs: 0, album: nil, id: $0.uid) } }
        func playlistsE(_ a: [MusicPlaylist], _ p: String) -> [LN.Entry] { a.map { LN.Entry(kind: "playlist", title: $0.name, artist: $0.owner ?? "", cover: $0.thumbnails.first?.url, provider: p, date: nil, durationMs: 0, album: nil, id: $0.uid) } }

        for name in artists {
            print("   [artist's albums / related artists / top songs / playlists for artist #\(artists.firstIndex(of: name)! + 1)]")
            for (label, p) in sources {
                let hit = (try? await p.searchArtists(name, page: nil))?.items.first { MusicTransliterationKey.similarity($0.name, name) >= 0.95 }
                guard let hit else { print("      \(label.padding(toLength: 9, withPad: " ", startingAt: 0)) artist not found"); continue }
                print(await row(label + " albums", albums((try? await p.artistAlbums(id: hit.id, page: nil))?.items ?? [], label)))
                print(await row(label + " related", artistsE((try? await p.relatedArtists(id: hit.id)) ?? [], label)))
                print(await row(label + " top", songs((try? await p.artistTopTracks(id: hit.id)) ?? [], label)))
                print(await row(label + " lists", playlistsE((try? await p.searchPlaylists(name, page: nil))?.items ?? [], label)))
            }
        }
        for l in langs.prefix(2) {
            print("   [language #\(langs.firstIndex(of: l)! + 1): songs, new songs, playlists]")
            for (label, p) in sources {
                print(await row(label + " songs", songs((try? await p.searchTracks("\(l.englishName) songs", page: nil))?.items ?? [], label)))
                print(await row(label + " new", songs((try? await p.searchTracks("latest \(l.englishName) songs", page: nil))?.items ?? [], label)))
                print(await row(label + " lists", playlistsE((try? await p.searchPlaylists("\(l.englishName) hits", page: nil))?.items ?? [], label)))
            }
        }
        #expect(!artists.isEmpty, "no artist in the history")
    }

    // MARK: the language shelves against every dated source

    @Test(.timeLimit(.minutes(5)))
    func theLanguageShelvesOfThePageAgainstEveryDatedSource() async throws {
        guard LN.history.count >= 10 else { print("LIVE listennow SKIPPED: no history"); return }
        let rig = LN.hub(); defer { rig.cleanup() }
        let taste = HomeTaste.build(history: LN.history, liked: [], followed: [], now: Date())
        var languageOf: [String: String] = [:]
        for t in taste.tracks.prefix(300).map(\.track) { if let l = MusicLanguageDetector.language(of: t), l != .latin { languageOf[t.uid] = l.rawValue } }
        let ltaste = HomeTaste.build(history: LN.history, liked: [], followed: [], now: Date(), languageOf: languageOf)
        let top = MusicHomeSignalLoader.topLanguages(ltaste)
        print("LIVE listennow languages of the page: \(top)")
        let fresh = await MusicHomeSignalLoader.languageFresh(hub: rig.hub, taste: ltaste)
        for raw in top {
            let l = try #require(MusicLanguage(rawValue: raw))
            let items = (fresh[raw] ?? []).map(LN.entry)
            let withArt = items.filter { ($0.cover ?? "").hasPrefix("http") }.count
            let loads = await LN.loadsOK(Array(items.compactMap(\.cover).prefix(4)))
            let dayDated = items.filter { MusicReleaseDate.parse($0.date)?.precision == .day }.count
            print("LIVE listennow 'New in \(l.englishName)': \(items.count) releases, day-dated \(dayDated), art \(withArt)/\(items.count), loads \(loads.ok)/\(loads.total), from \(Dictionary(grouping: items, by: \.provider).mapValues(\.count))")
            #expect(items.count >= 3 || items.isEmpty, "\(raw)")
            #expect(withArt == items.count || items.isEmpty, "\(raw): \(items.count - withArt) without art")
            for i in items { #expect(MusicReleaseDate.parse(i.date) != nil, "\(raw): an undated release") }
        }
    }

    // MARK: "More <language>", every source, nine languages

    /// How widely a language is spoken, from data and not from names: the number of regions the system has a locale for it in (English, Spanish, Arabic and French have dozens), and the languages the app gives their own
    /// JioSaavn list (the big Indian languages have few locales but very many speakers) count as widely spoken too.
    static func reach() -> (wide: [String], rare: [String]) {
        var regions: [String: Set<String>] = [:]
        for id in Locale.availableIdentifiers {
            let l = Locale(identifier: id)
            if let code = l.language.languageCode?.identifier, let region = l.region?.identifier { regions[code, default: []].insert(region) }
        }
        let known = MusicLanguage.allCases.filter { $0 != .latin }
        let ranked = known.map { (raw: $0.rawValue, n: $0.code.flatMap { regions[$0]?.count } ?? 0, jio: $0.jioSaavnCode != nil) }
        let wide = ranked.filter { $0.jio || $0.n >= 8 }.map(\.raw).sorted()
        let rare = ranked.filter { !$0.jio && $0.n < 8 }.map(\.raw).sorted()
        return (wide, rare)
    }

    /// Languages drawn at random from the app's own catalogue, none named here. STREAMSETU_LIVE_GROUP = "wide" (20 of the widely spoken), "rare" (20 of the rest) or unset (seven with their own writing and three in Latin
    /// letters). The draw is seeded (STREAMSETU_LIVE_SEED, else the clock) and the seed is printed, so a failure can be run again on the same languages.
    static func catalogueSample(seed: UInt64? = nil) -> [String] {
        let s = seed ?? UInt64(ProcessInfo.processInfo.environment["STREAMSETU_LIVE_SEED"] ?? "") ?? UInt64(Date().timeIntervalSince1970)
        var rng = SplitMix(state: s)
        let group = ProcessInfo.processInfo.environment["STREAMSETU_LIVE_GROUP"]
        let pick: [String]
        if group == "wide" || group == "rare" {
            let r = reach()
            pick = Array((group == "wide" ? r.wide : r.rare).shuffled(using: &rng).prefix(20))
            print("LIVE listennow \(group) group: \(group == "wide" ? r.wide.count : r.rare.count) languages in the pool")
        } else {
            let own = MusicLanguage.allCases.filter { $0.script != .latin }.map(\.rawValue).sorted()
            let latin = MusicLanguage.allCases.filter { $0.script == .latin }.map(\.rawValue).sorted()
            pick = Array(own.shuffled(using: &rng).prefix(7)) + Array(latin.shuffled(using: &rng).prefix(3))
        }
        print("LIVE listennow random languages (seed \(s)): \(pick)")
        return pick
    }
    struct SplitMix: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }

    /// A listener who plays only one language (made up, not the owner's): the page's own loaders run, and the songs are audited by the source that supplied each.
    @Test(.timeLimit(.minutes(25)))
    func moreAndNewSongsForEachLanguageFromEverySource() async throws {
        let rig = LN.hub(); defer { rig.cleanup() }
        print("LIVE listennow language songs: sources on = \(rig.enabled), active = \(rig.hub.registry.activeMetadata?.id ?? "none")")
        let wanted = ProcessInfo.processInfo.environment["STREAMSETU_LIVE_LANGS"].map { $0.split(separator: ",").map(String.init) } ?? Self.catalogueSample()
        for raw in wanted {
            guard let lang = MusicLanguage(rawValue: raw) else { print("LIVE listennow \(raw): not a known language"); continue }
            MusicHomeSignalLoader.forget()
            try? await Task.sleep(nanoseconds: 3_000_000_000)          // the stores allow about twenty searches a minute
            var languageOf: [String: String] = [:]
            var plays: [PlayRecord] = []
            for i in 0..<30 {
                let t = HomePersona.track("syn\(raw)\(i)", "synthetic \(i)", artist: "Synthetic Singer \(i % 5)", album: "Synthetic Album \(i % 5)")
                languageOf[t.uid] = raw
                plays.append(HomePersona.play(t, daysAgo: Double(i) * 0.4))
            }
            let taste = HomeTaste.build(history: plays, liked: [], followed: [], now: HomePersona.now, languageOf: languageOf)
            let started = Date()
            let pool = await MusicHomeSignalLoader.languageSongPool(hub: rig.hub, taste: taste)
            let tookPool = Date().timeIntervalSince(started)
            let more = await MusicHomeSignalLoader.languageSongs(hub: rig.hub, taste: taste)[raw] ?? []
            let songs = pool[raw] ?? []
            let bySource = Dictionary(grouping: songs, by: \.providerID).mapValues(\.count)
            let withArt = songs.filter { !($0.thumbnails.first?.url ?? $0.album?.thumbnails.first?.url ?? "").isEmpty }.count
            let loads = await LN.loadsOK(Array(songs.compactMap { $0.thumbnails.first?.url ?? $0.album?.thumbnails.first?.url }.prefix(4)))
            let wrong = songs.filter { !MusicLanguageFilter.fits($0.title, album: $0.album?.title, stated: $0.hints?.language, language: lang) }.count
            let proven = songs.filter { MusicLanguageFilter.hasEvidence($0.title, album: $0.album?.title, stated: $0.hints?.language, language: lang) }.count
            let repeats = songs.count - Set(songs.map { HomeKeys.recording($0) }).count
            let incomplete = songs.filter { $0.title.isEmpty || $0.artists.isEmpty || $0.durationMs <= 0 }.count
            print("LIVE listennow \(raw): pool \(songs.count) in \(String(format: "%.1f", tookPool)) s, from \(bySource), art \(withArt)/\(songs.count) loads \(loads.ok)/\(loads.total), proven-by-text \(proven), wrong-language \(wrong), repeats \(repeats), incomplete \(incomplete); 'More' row \(more.count)")
            #expect(wrong == 0, "\(raw): \(wrong) songs in another language")
            #expect(repeats == 0, "\(raw): a song twice")
            #expect(withArt == songs.count, "\(raw): songs without art")
            #expect(!songs.isEmpty, "\(raw): no songs from any source")
            #expect(tookPool < 25, "\(raw): took \(tookPool) s")
        }
    }

    /// "New in <language>" for random languages: the loader the page uses, for a made-up listener of each language.
    @Test(.timeLimit(.minutes(25)))
    func newInLanguageForRandomLanguagesFromEverySource() async throws {
        let rig = LN.hub(); defer { rig.cleanup() }
        let wanted = ProcessInfo.processInfo.environment["STREAMSETU_LIVE_LANGS"].map { $0.split(separator: ",").map(String.init) } ?? Self.catalogueSample()
        var gaps: [String] = []
        for raw in wanted {
            guard let lang = MusicLanguage(rawValue: raw) else { continue }
            MusicHomeSignalLoader.forget()
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            var languageOf: [String: String] = [:], plays: [PlayRecord] = []
            for i in 0..<24 { let t = HomePersona.track("fr\(raw)\(i)", "synthetic \(i)", artist: "Synthetic \(i % 4)", album: "Synthetic Album"); languageOf[t.uid] = raw; plays.append(HomePersona.play(t, daysAgo: Double(i) * 0.4)) }
            let taste = HomeTaste.build(history: plays, liked: [], followed: [], now: HomePersona.now, languageOf: languageOf)
            let started = Date()
            let items = (await MusicHomeSignalLoader.languageFresh(hub: rig.hub, taste: taste))[raw] ?? []
            let took = Date().timeIntervalSince(started)
            let es = items.map(LN.entry)
            let day = es.filter { MusicReleaseDate.parse($0.date)?.precision == .day }.count
            let withArt = es.filter { ($0.cover ?? "").hasPrefix("http") }.count
            let loads = await LN.loadsOK(Array(es.compactMap(\.cover).prefix(3)))
            let future = es.filter { MusicReleaseDate.parse($0.date).map { $0.start > Date().addingTimeInterval(86_400 * 2) } ?? false }.count
            let repeats = es.count - Set(es.map { MusicText.normalize($0.title) + "|" + MusicText.normalize($0.artist) }).count
            print("LIVE listennow new in \(raw) (\(lang.script)): \(es.count) in \(String(format: "%.1f", took)) s, day-dated \(day), art \(withArt)/\(es.count) loads \(loads.ok)/\(loads.total), future-dated \(future), repeats \(repeats)")
            if es.isEmpty { gaps.append(raw) }
            #expect(withArt == es.count, "\(raw): releases without art")
            #expect(day == es.count, "\(raw): a release not dated to the day")
            #expect(future == 0, "\(raw): a release dated in the future")
            #expect(repeats == 0, "\(raw): a release twice")
            #expect(took < 40, "\(raw): \(took) s")
        }
        print("LIVE listennow new in: languages with no dated releases from any source: \(gaps)")
    }

    /// Worst case: none of the named sources is on; the music source the page browses with is the only one left and must still fill the row, within the page's budget.
    @Test(.timeLimit(.minutes(3)))
    func theMoreRowStillFillsWhenOnlyTheBrowsingSourceIsOn() async throws {
        let rig = LN.hub(enabling: ["ytmusic"]); defer { rig.cleanup() }
        MusicHomeSignalLoader.forget()
        var languageOf: [String: String] = [:]
        var plays: [PlayRecord] = []
        let raw = ProcessInfo.processInfo.environment["STREAMSETU_LIVE_LANGS"]?.split(separator: ",").first.map(String.init) ?? Self.catalogueSample().first ?? "hindi"
        for i in 0..<20 { let t = HomePersona.track("only\(i)", "synthetic \(i)", artist: "Synthetic \(i % 4)"); languageOf[t.uid] = raw; plays.append(HomePersona.play(t, daysAgo: Double(i) * 0.4)) }
        let taste = HomeTaste.build(history: plays, liked: [], followed: [], now: HomePersona.now, languageOf: languageOf)
        let started = Date()
        let pool = await MusicHomeSignalLoader.languageSongPool(hub: rig.hub, taste: taste)
        let took = Date().timeIntervalSince(started)
        print("LIVE listennow only the browsing source on (\(rig.enabled)): \(raw) \(pool[raw]?.count ?? 0) songs in \(String(format: "%.1f", took)) s")
        #expect(took < 25)
        #expect(!(pool[raw] ?? []).isEmpty, "the fallback gave nothing")
    }

    // MARK: "Playlists for you", every source, listeners of any region

    @Test(.timeLimit(.minutes(8)))
    func playlistsForYouFromEverySourceForListenersOfAnyRegion() async throws {
        let rig = LN.hub(); defer { rig.cleanup() }
        // Made-up listeners (never the owner's library): artists of different regions and writing systems, a one-artist listener, and an artist no source knows.
        let listeners: [(String, [String])] = [
            ("hindi pop", ["Arijit Singh", "Shreya Ghoshal", "Atif Aslam"]), ("tamil", ["Anirudh Ravichander", "Yuvan Shankar Raja", "Sid Sriram"]),
            ("punjabi", ["Diljit Dosanjh", "Sidhu Moose Wala", "AP Dhillon"]), ("k-pop", ["BTS", "BLACKPINK", "NewJeans"]),
            ("spanish", ["Rosalía", "Bad Bunny", "Shakira"]), ("western", ["Taylor Swift", "Coldplay", "Ed Sheeran"]),
            ("one artist", ["Ilaiyaraaja"]), ("unknown artist", ["Qzxv Nobody Wxyz"])]
        for (label, artists) in listeners {
            MusicHomeSignalLoader.forget()
            var plays: [PlayRecord] = []
            for (a, name) in artists.enumerated() { for i in 0..<8 { plays.append(HomePersona.play(HomePersona.track("pl\(a)-\(i)", "Song \(a)-\(i)", artist: name, album: "Album \(a)"), daysAgo: Double(a * 8 + i) * 0.3)) } }
            let taste = HomeTaste.build(history: plays, liked: [], followed: [], now: HomePersona.now)
            let started = Date()
            let items = await MusicHomeSignalLoader.playlistsForYou(hub: rig.hub, taste: taste)
            let took = Date().timeIntervalSince(started)
            let es = items.map(LN.entry)
            let withArt = es.filter { ($0.cover ?? "").hasPrefix("http") }.count
            let loads = await LN.loadsOK(Array(es.compactMap(\.cover).prefix(4)))
            let about = items.filter { i in artists.contains { a in i.playlist.map { HomePlaylists.isAbout($0, artist: a) } ?? false } }.count
            let perArtist = Dictionary(grouping: items, by: \.artistKey).mapValues(\.count).values.sorted()
            print("LIVE listennow playlists for \(label): \(items.count) in \(String(format: "%.1f", took)) s from \(Dictionary(grouping: es, by: \.provider).mapValues(\.count)), per artist \(perArtist), art \(withArt)/\(es.count) loads \(loads.ok)/\(loads.total), about-the-artist \(about)/\(items.count)")
            #expect(about == items.count, "\(label): a playlist not about the artist")
            #expect(withArt == es.count, "\(label): a playlist without a picture")
            #expect(Set(es.map { MusicText.normalize($0.title) }).count == es.count, "\(label): a playlist twice")
            #expect(took < 25, "\(label): \(took) s")
            if label != "unknown artist" { #expect(!items.isEmpty, "\(label): no playlists from any source") }
        }
    }

    // MARK: "Artists like", "Songs like those of", "Albums like those of": the loader, artists of any region

    @Test(.timeLimit(.minutes(8)))
    func artistsSongsAndAlbumsLikeTheArtistsYouPlayForAnyRegion() async throws {
        let rig = LN.hub(); defer { rig.cleanup() }
        let active = try #require(rig.hub.registry.activeMetadata)
        let leads = ["Arijit Singh", "Anirudh Ravichander", "Diljit Dosanjh", "BTS", "Rosalía", "Taylor Swift", "Ilaiyaraaja", "Qzxv Nobody Wxyz"]
        for name in leads {
            MusicHomeSignalLoader.forget()
            let hit = (try? await active.searchArtists(name, page: nil))?.items.first { MusicTransliterationKey.similarity($0.name, name) >= 0.9 }
            guard let seed = hit else { print("LIVE listennow like-\(name.prefix(1))…: the active source does not know the artist, so there is no shelf (expected for an unknown name)"); continue }
            var plays: [PlayRecord] = []
            for i in 0..<10 { plays.append(HomePersona.play(HomePersona.track("lk\(i)", "Song \(i)", artist: name, album: "Album"), daysAgo: Double(i) * 0.3)) }
            let taste = HomeTaste.build(history: plays, liked: [], followed: [], now: HomePersona.now)
            let started = Date()
            let items = await MusicHomeSignalLoader.adjacent(hub: rig.hub, taste: taste, seeds: [seed], visit: 1)
            let took = Date().timeIntervalSince(started)
            let es = items.map(LN.entry)
            let kinds = Dictionary(grouping: es, by: \.kind).mapValues(\.count)
            let withArt = es.filter { ($0.cover ?? "").hasPrefix("http") }.count
            let loads = await LN.loadsOK(Array(es.compactMap(\.cover).prefix(4)))
            let same = es.filter { MusicTransliterationKey.similarity($0.artist, name) >= 0.9 }.count
            let dupes = es.count - Set(es.map { $0.kind + "|" + MusicText.normalize($0.title) + "|" + MusicText.normalize($0.artist) }).count
            print("LIVE listennow like \(String(name.prefix(1)))… via \(seed.providerID): \(items.count) in \(String(format: "%.1f", took)) s, kinds \(kinds), from \(Dictionary(grouping: es, by: \.provider).mapValues(\.count)), art \(withArt)/\(es.count) loads \(loads.ok)/\(loads.total), the artist's own \(same), repeats \(dupes)")
            #expect(withArt == es.count, "\(name.prefix(1))…: items without art")
            #expect(same == 0, "\(name.prefix(1))…: the artist's own items on the 'like' shelves")
            #expect(dupes == 0, "\(name.prefix(1))…: repeats")
            #expect(took < 30)
        }
    }

    // MARK: the films behind the songs (the graph block's film shelves)

    @Test(.timeLimit(.minutes(4)))
    func theFilmsBehindTheSongsFromEverySource() async throws {
        guard LN.history.count >= 10 else { print("LIVE listennow SKIPPED: no history"); return }
        var films: [String: (year: Int?, language: String?)] = [:]
        for r in LN.history.prefix(400) {
            if let f = MusicFilmResolver.fromFilm(inSongTitle: r.track.title) ?? MusicFreshReleases.filmName(inTitle: r.track.title) {
                let year = r.track.album?.releaseDate.flatMap { MusicFilmResolver.year(of: $0) }
                films[f] = (year, MusicLanguageDetector.stated(r.track)?.code)
            }
            if films.count >= 6 { break }
        }
        print("LIVE listennow films named in the history's song titles: \(films.count)")
        guard let token = ProcessInfo.processInfo.environment["STREAMSETU_LIVE_TMDB_TOKEN"], !token.isEmpty else { print("LIVE listennow films: TMDB skipped (no token)"); return }
        let fetch: MusicFilmTMDBGate.Fetch = { path, query in
            var c = URLComponents(string: "https://api.themoviedb.org" + path)!; c.queryItems = query
            var r = URLRequest(url: c.url!); r.timeoutInterval = 20; r.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData; r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            let (d, resp) = try await URLSession.shared.data(for: r)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw MusicError.network("film service") }
            return d
        }
        var withPoster = 0, found = 0
        for (title, meta) in films {
            let svc = MusicFilmService(sources: nil, tmdb: fetch, cache: MusicFilmCache(directory: FileManager.default.temporaryDirectory.appendingPathComponent("ln-film-\(UUID().uuidString)")))
            let info = await svc.info(for: MusicFilmIdentity(title: title, year: meta.year, language: meta.language, evidence: .titlePattern))
            let loads = await LN.loadsOK([info?.poster].compactMap { $0 })
            if info != nil { found += 1 }; if loads.ok == 1 { withPoster += 1 }
            print("LIVE listennow film: found=\(info != nil) poster=\(info?.poster != nil) loads=\(loads.ok)/\(loads.total) imdb=\(info?.imdbID != nil) cast=\(info?.cast.count ?? 0) directors=\(info?.directors.count ?? 0) composers=\(info?.composers.count ?? 0)")
        }
        #expect(films.isEmpty || found >= max(1, films.count / 2), "found \(found) of \(films.count)")
        #expect(withPoster >= found - 1, "\(found - withPoster) found films with no poster that loads")
    }

    // MARK: worst cases

    private struct Hanging: MusicMetadataProvider {
        var info = MusicProviderInfo(id: "hanging-source", name: "Hanging", summary: "")
        var capabilities: MusicCapabilities = [.search, .browse, .albums, .tracks, .artists, .playlists]
        func searchTracks(_ query: String, page: MusicPagination?) async throws -> MusicPage<MusicTrack> { try await Task.sleep(nanoseconds: 120_000_000_000); return MusicPage(items: []) }
        func searchAlbums(_ query: String, page: MusicPagination?) async throws -> MusicPage<MusicAlbum> { try await Task.sleep(nanoseconds: 120_000_000_000); return MusicPage(items: []) }
        func searchArtists(_ query: String, page: MusicPagination?) async throws -> MusicPage<MusicArtist> { try await Task.sleep(nanoseconds: 120_000_000_000); return MusicPage(items: []) }
        func searchPlaylists(_ query: String, page: MusicPagination?) async throws -> MusicPage<MusicPlaylist> { try await Task.sleep(nanoseconds: 120_000_000_000); return MusicPage(items: []) }
        func artistAlbums(id: String, page: MusicPagination?) async throws -> MusicPage<MusicAlbum> { try await Task.sleep(nanoseconds: 120_000_000_000); return MusicPage(items: []) }
    }

    @Test(.timeLimit(.minutes(3)))
    func everySourceHangingStillGivesThePageWithinItsBudget() async throws {
        guard LN.history.count >= 10 else { print("LIVE listennow SKIPPED: no history"); return }
        let rig = LN.hub(enabling: []); defer { rig.cleanup() }
        let hub = rig.hub
        hub.registry.register(Hanging())
        hub.registry.setEnabled(true, id: "hanging-source")
        let taste = HomeTaste.build(history: LN.history, liked: [], followed: [], now: Date())
        let seeds = MusicHomeSignalLoader.seedArtists(taste: taste, followed: [], limit: 16)
        let t = Date()
        let budget = MusicHomeFeedModel.composeBudget
        async let r = MusicHomeFeedModel.within(budget, [MusicAlbum]()) { await MusicHomeSignalLoader.releases(hub: hub, seeds: Array(seeds.prefix(8))) }
        async let a = MusicHomeFeedModel.within(budget, [HomeItem]()) { await MusicHomeSignalLoader.adjacent(hub: hub, taste: taste, seeds: seeds, visit: 1) }
        async let g = MusicHomeFeedModel.within(budget, [HomeSection]()) { await MusicHomeSignalLoader.genreShelves(hub: hub, taste: taste, wording: MusicFillWording.localized) }
        async let l = MusicHomeFeedModel.within(budget, [String: [HomeItem]]()) { await MusicHomeSignalLoader.languageFresh(hub: hub, taste: taste) }
        _ = await (r, a, g, l)
        let took = Date().timeIntervalSince(t)
        var s = HomeSignals(); s.history = LN.history; s.allHistory = LN.history
        let feed = HomeEngine.compose(s, ctx: HomePersona.ctx(seed: 3))
        print("LIVE listennow every source hanging: signals returned in \(String(format: "%.1f", took)) s (budget \(budget) s); page still has \(feed.sections.count) sections, hero \(feed.hero != nil)")
        #expect(took < budget + 4, "took \(took) s")
        #expect(feed.hero != nil || LN.history.allSatisfy { !HomeTaste.counts($0) })
    }

    @Test(.timeLimit(.minutes(3)))
    func noSourceAtAllStillGivesAPageFromTheHistory() async throws {
        guard LN.history.count >= 10 else { print("LIVE listennow SKIPPED: no history"); return }
        let rig = LN.hub(enabling: []); defer { rig.cleanup() }
        let taste = HomeTaste.build(history: LN.history, liked: [], followed: [], now: Date())
        let seeds = MusicHomeSignalLoader.seedArtists(taste: taste, followed: [], limit: 16)
        let t = Date()
        let releases = await MusicHomeSignalLoader.releases(hub: rig.hub, seeds: seeds)
        let adjacent = await MusicHomeSignalLoader.adjacent(hub: rig.hub, taste: taste, seeds: seeds, visit: 1)
        let genres = await MusicHomeSignalLoader.genreShelves(hub: rig.hub, taste: taste, wording: MusicFillWording.localized)
        let fresh = await MusicHomeSignalLoader.languageFresh(hub: rig.hub, taste: taste)
        print("LIVE listennow no source: releases \(releases.count), adjacent \(adjacent.count), genres \(genres.count), fresh \(fresh.count) in \(Int(Date().timeIntervalSince(t) * 1000)) ms")
        #expect(releases.isEmpty && adjacent.isEmpty && genres.isEmpty && fresh.isEmpty && Date().timeIntervalSince(t) < 3)
    }

    // MARK: artwork and posters, from every artwork source

    private struct LiveTransport: MusicMetadataTransport {
        func get(_ url: URL, query: [String: String], headers: [String: String]) async throws -> Data {
            var c = URLComponents(url: url, resolvingAgainstBaseURL: false)!
            if !query.isEmpty { c.queryItems = (c.queryItems ?? []) + query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
            var r = URLRequest(url: c.url!); r.timeoutInterval = 20; r.setValue("StreamSetuTests/1.0", forHTTPHeaderField: "User-Agent")
            for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
            let (d, resp) = try await URLSession.shared.data(for: r)
            guard let h = resp as? HTTPURLResponse, (200..<300).contains(h.statusCode) else { throw MusicError.network("HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0) \(url.host ?? "")") }
            return d
        }
    }

    private func tmdbFetch() -> (@Sendable (String, [URLQueryItem]) async throws -> Data)? {
        guard let token = ProcessInfo.processInfo.environment["STREAMSETU_LIVE_TMDB_TOKEN"], !token.isEmpty else { return nil }
        return { path, query in
            var c = URLComponents(string: "https://api.themoviedb.org" + path)!; c.queryItems = query
            var r = URLRequest(url: c.url!); r.timeoutInterval = 20; r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            let (d, resp) = try await URLSession.shared.data(for: r)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw MusicError.network("film service") }
            return d
        }
    }

    /// Each artwork source asked for each subject: how many it answers (above the confidence the app requires), whether the picture it gives loads, and how many only it answers.
    private func artworkTable(_ title: String, _ subjects: [MusicArtworkSubject], kind: MusicEntityKind) async -> (answered: [String: Set<String>], total: Int) {
        // The app's own governed transport (host lanes: MusicBrainz one at a time 1.1 s apart, Wikidata two at a time 0.3 s apart), so the numbers are what the app gets, not what an unpaced test gets.
        let context = MusicArtworkContext(transport: MusicGovernedTransport(governor: MusicRequestGovernor()), tmdb: tmdbFetch())
        var answered: [String: Set<String>] = [:], loaded: [String: Int] = [:], asked: [String: Int] = [:], errors: [String: Int] = [:], millis: [String: Int] = [:], why: [String: [String: Int]] = [:]
        let minimum = MusicArtworkMatch.minimumConfidence(for: kind)
        for src in MusicEntityArtwork.defaultSources() where src.applies(to: kind) {
            let name = String(describing: src.id)
            for s in subjects {
                asked[name, default: 0] += 1
                let t = Date()
                do {
                    let c = try await src.candidates(for: s, context: context).filter { $0.confidence >= minimum }
                    millis[name, default: 0] += Int(Date().timeIntervalSince(t) * 1000)
                    if let best = c.first {
                        let ok = await LN.loadsOK([best.address]).ok == 1
                        if ok { answered[name, default: []].insert(s.name); loaded[name, default: 0] += 1 }
                    }
                } catch { errors[name, default: 0] += 1; why[name, default: [:]][String(String(describing: error).prefix(70)), default: 0] += 1 }
            }
        }
        var lines = ["LIVE listennow artwork \(title): \(subjects.count) subjects, the app requires confidence \(minimum)"]
        for name in asked.keys.sorted() {
            let others = answered.filter { $0.key != name }.reduce(into: Set<String>()) { $0.formUnion($1.value) }
            lines.append("   \(name.padding(toLength: 14, withPad: " ", startingAt: 0)) answers=\(answered[name]?.count ?? 0)/\(asked[name] ?? 0) picture loads=\(loaded[name] ?? 0) only-this-source=\((answered[name] ?? []).subtracting(others).count) errors=\(errors[name] ?? 0) avg \((millis[name] ?? 0) / max(1, asked[name] ?? 1)) ms")
        }
        for (name, reasons) in why.sorted(by: { $0.key < $1.key }) { lines.append("   errors of \(name): \(reasons.sorted { $0.value > $1.value }.map { "\($0.value)x \($0.key)" }.joined(separator: "; "))") }
        let union = answered.values.reduce(into: Set<String>()) { $0.formUnion($1) }
        lines.append("   together: \(union.count)/\(subjects.count) subjects have a picture that loads")
        print(lines.joined(separator: "\n"))
        return (answered, subjects.count)
    }

    @Test(.timeLimit(.minutes(8)))
    func artworkForTheArtistsWithNoPictureInTheirDataAndTheHardCases() async throws {
        guard LN.history.count >= 10 else { print("LIVE listennow SKIPPED: no history"); return }
        let taste = HomeTaste.build(history: LN.history, liked: [], followed: [], now: Date())
        // The artists the Home page shows with no picture in their data, asked as the card asks: by the artist (its source and id), the way `MusicCard` derives its subject.
        let stats = Array(taste.artists.filter { $0.ref.thumbnails.isEmpty && !$0.name.isEmpty && !$0.ref.id.isEmpty }.prefix(12))
        let mine = stats.map(\.name)
        // the hard cases: a famous name, a namesake-prone name, initials, a non-Latin script, a group, and a name that does not exist
        let hard = ["Prince", "A. R. Rahman", "BTS", "అనిరుధ్ రవిచందర్", "Taylor Swift", "Zzqxv Bnmwerty Plokij"]
        let subjects = stats.compactMap { MusicHomeActions.artworkSubject(of: HomeEngine.artistItem($0, taste: taste)) } + hard.map { MusicArtworkSubject.personNamed($0) }
        print("LIVE listennow artists with no picture in their data: \(mine.count) of the person's artists, plus \(hard.count) hard cases")
        let r = await artworkTable("artists", subjects, kind: .person)
        let all = r.answered.values.reduce(into: Set<String>()) { $0.formUnion($1) }
        #expect(!all.contains("Zzqxv Bnmwerty Plokij"), "a name that does not exist was given a picture: that is a wrong picture")
        #expect(Double(mine.filter { all.contains($0) }.count) >= Double(mine.count) * 0.5 || mine.isEmpty, "only \(mine.filter { all.contains($0) }.count) of \(mine.count) of the person's artists got a picture that loads")
        #expect(all.contains("Taylor Swift") && all.contains("A. R. Rahman"), "a famous artist got no picture from any source")
    }

    @Test(.timeLimit(.minutes(8)))
    func artworkForAlbumsAndTheFilmPostersFromEverySource() async throws {
        guard LN.history.count >= 10 else { print("LIVE listennow SKIPPED: no history"); return }
        var albums: [(String, String)] = []
        for r in LN.history.prefix(300) { if let a = r.track.album, !a.title.isEmpty, a.thumbnails.isEmpty, !albums.contains(where: { $0.0 == a.title }) { albums.append((a.title, a.artists.first?.name ?? r.track.artists.first?.name ?? "")) } ; if albums.count >= 10 { break } }
        let hardAlbums = [("Un Verano Sin Ti", "Bad Bunny"), ("1989 (Taylor's Version)", "Taylor Swift"), ("Zzqxv Bnmwerty", "Plokij Mnbv")]
        let aSubjects = (albums + hardAlbums).map { MusicArtworkSubject(kind: .album, name: $0.0, creator: $0.1.isEmpty ? nil : $0.1) }
        let a = await artworkTable("albums", aSubjects, kind: .album)
        let invented = a.answered.values.reduce(into: Set<String>()) { $0.formUnion($1) }
        #expect(!invented.contains("Zzqxv Bnmwerty"), "an album that does not exist was given a cover")
        var films: [(String, Int?)] = []
        for r in LN.history.prefix(400) { if let f = MusicFilmResolver.fromFilm(inSongTitle: r.track.title) ?? MusicFreshReleases.filmName(inTitle: r.track.title), !films.contains(where: { $0.0 == f }) { films.append((f, r.track.album?.releaseDate.flatMap { MusicFilmResolver.year(of: $0) })) }; if films.count >= 6 { break } }
        let hardFilms: [(String, Int?)] = [("Jailer", 2023), ("Leo", 2023), ("KGF: Chapter 2", 2022), ("Zzqxv Bnmwerty", 2020)]
        let fSubjects = (films + hardFilms).map { MusicArtworkSubject(kind: .film, name: $0.0, year: $0.1) }
        let f = await artworkTable("film posters", fSubjects, kind: .film)
        let all = f.answered.values.reduce(into: Set<String>()) { $0.formUnion($1) }
        #expect(!all.contains("Zzqxv Bnmwerty"), "a film that does not exist was given a poster")
        #expect(all.contains("Jailer") && all.contains("Leo"), "a well-known film got no poster from any source")
    }
}
