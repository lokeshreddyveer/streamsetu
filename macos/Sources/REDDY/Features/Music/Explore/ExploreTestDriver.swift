#if DEBUG
import Foundation

/// Debug builds started with STREAMSETU_TESTING only: reads one command at a time from a file and runs it on the Explore model, so a script can open any page and take a picture without clicking.
/// Commands: `tab discover|charts|browse|worldwide`, `back`, `refresh`, `category genre|mood|activity|decade <name>`, `directory genre|mood|activity|decade`, `language <raw>`, `shelf <newReleases|independent|community|playlists|more|featured|popularArtists|emergingArtists|trending> [facet]`, `collection <id>`.
@MainActor enum ExploreTestDriver {
    static let file = "/tmp/streamsetu-explore-cmd.txt"

    /// Where the driver says what it has done, so a script waits for this instead of sleeping: `seq` goes up by one after every command batch is applied, and the rest says where the screen is.
    static let stateFile = "/tmp/streamsetu-explore-state.json"
    private static var seq = 0
    private static var lastInflight = 0
    private static var lastPlayer = ""

    /// The Explore model, while an Explore screen is showing; Library and Search commands need only the hub, so the loop runs from the Music root.
    static weak var active: ExploreModel?
    private static var looping = false

    static func writeState(model: ExploreModel?, hub: MusicHub) {
        guard let model else {
            let json: [String: Any] = ["seq": seq, "inflight": UIActivity.snapshot.inflight, "idleSince": Int(UIActivity.snapshot.idleSince * 1000), "section": hub.nav.section.rawValue, "tab": "", "routes": "", "routeCount": 0, "searchQuery": hub.searchModel.query, "searchKind": hub.searchModel.kind.rawValue, "searchScope": hub.searchModel.scope.rawValue, "searchCommitted": hub.searchModel.committed, "background": UIActivity.snapshot.background, "pending": UIActivity.pendingPages]
            if let d = try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]) { try? d.write(to: URL(fileURLWithPath: stateFile), options: .atomic) }
            return
        }
        let routes = model.routes.map { String(describing: $0) }.joined(separator: " > ")
        let activity = UIActivity.snapshot
        let json: [String: Any] = ["seq": seq, "inflight": activity.inflight, "background": activity.background, "player": ["title": model.hub.player.current?.title ?? "", "playing": model.hub.player.isPlaying, "buffering": model.hub.player.isBuffering, "audible": model.hub.player.audioAdvancing, "position": Int(model.hub.player.position), "queue": model.hub.player.queue.count, "index": model.hub.player.index ?? -1, "error": model.hub.player.error ?? ""], "pending": UIActivity.pendingPages, "idleSince": Int(activity.idleSince * 1000), "tab": model.selection.tab.rawValue, "routes": routes, "routeCount": model.routes.count, "region": model.selection.region, "languages": model.selection.languages,
                                   "chartMode": String(describing: model.chartMode), "browse": model.browseSection.rawValue, "worldwide": model.worldwideSection.rawValue, "global": model.globalSection.rawValue, "section": hub.nav.section.rawValue, "searchQuery": hub.searchModel.query, "searchKind": hub.searchModel.kind.rawValue, "searchScope": hub.searchModel.scope.rawValue, "searchCommitted": hub.searchModel.committed]
        if let d = try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]) { try? d.write(to: URL(fileURLWithPath: stateFile), options: .atomic) }
    }

    static func run(hub: MusicHub) async {
        guard ProcessInfo.processInfo.environment["STREAMSETU_TESTING"] != nil, !looping else { return }
        looping = true; defer { looping = false }
        writeState(model: active, hub: hub)   // the driver is up: a script may start
        while !Task.isCancelled {
            if let text = try? String(contentsOfFile: file, encoding: .utf8) {
                try? FileManager.default.removeItem(atPath: file)
                for line in text.split(separator: "\n") {
                    let l = String(line)
                    if executeLibrary(l, hub: hub) { continue }
                    if executePlayer(l) { continue }
                    if let m = active { execute(l, model: m) }
                }
                seq += 1; writeState(model: active, hub: hub)   // applied: the answer a script waits for
            }
            let a = UIActivity.snapshot
            let pl = hub.player, sig = "\(pl.current?.title ?? "")|\(pl.isPlaying)|\(pl.isBuffering)|\(pl.audioAdvancing)|\(pl.queue.count)|\(pl.index ?? -1)|\(pl.error ?? "")|\(hub.nav.section.rawValue)|\(hub.searchModel.committed)"
            if a.inflight != lastInflight || sig != lastPlayer { lastInflight = a.inflight; lastPlayer = sig; writeState(model: active, hub: hub) }
            writePlayerState()
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    static func execute(_ line: String, model: ExploreModel) {
        let w = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true).map(String.init)
        guard let cmd = w.first else { return }
                switch cmd {
        case "tab": if let t = ExploreTab(rawValue: w.count > 1 ? w[1] : "") { model.routesClear(); model.choose(tab: t) }
        case "back": model.pop()
        case "refresh": model.refresh()
        case "category": if w.count > 2, let k = ExploreCategoryKind(rawValue: w[1]) { model.push(.category(k.rawValue, k == .decade || k == .year ? String(w[2].prefix(4)) : ExploreCategoryTag(kind: k, name: w[2]).key)) }
        case "directory": if w.count > 1, let k = ExploreCategoryKind(rawValue: w[1]) { model.push(.categoryDirectory(k.rawValue)) }
        case "language": if w.count > 1 { model.push(.language(w[1])) }
        case "shelf":
            if w.count > 1, let s = ExploreCollectionShelf(rawValue: w[1]) { model.push(.collectionDirectory(s, w.count > 2 ? w[2] : "overview")) }
        case "langcat": if w.count > 2 { let r = w[2].split(separator: " ").map(String.init); if r.count == 2, let k = ExploreCategoryKind(rawValue: r[0]) { model.push(.languageCategory(w[1], k.rawValue, k == .decade || k == .year ? String(r[1].prefix(4)) : ExploreCategoryTag(kind: k, name: r[1]).key)) } }
        case "countries": if w.count > 1, let sec = ExploreCountriesSection(rawValue: w[1]) { model.routesClear(); model.choose(tab: .charts); model.choose(chartMode: .country); model.countriesSection = sec }
        case "countrysec": if w.count > 2, let sec = ExploreCountrySection(rawValue: w[2]) { model.setCountrySection(sec, region: w[1]) }
        case "chartlayout": UserDefaults.app.set(w.count > 1 ? w[1] : "grid", forKey: ExploreChartLayout.key)
        case "availstats":
            // measurements of the shared availability pipeline: lookups started, lookups shared between screens, time spent, verdicts kept
            Task {
                let st = await MusicAvailabilityFlight.shared.stats
                let art = MusicArtworkService.shared.store.memory.stats
                let line = "started=\(st.started) shared=\(st.shared) millis=\(st.millis) pool=\(MusicChartCache.shared.poolCount) artworkMemory hits=\(art.hits) misses=\(art.misses) inserts=\(art.inserts) clears=\(art.clears)\n"
                try? line.write(toFile: "/tmp/streamsetu-avail-stats.txt", atomically: true, encoding: .utf8)
            }
        case "album":
            // album <providerID> <id> <title> <artist>: opens the album page as a chart card does
            let a = line.split(separator: " ", maxSplits: 4).map(String.init)
            if a.count >= 5 { model.hub.open(.album(MusicAlbum(id: a[2], providerID: a[1], title: a[3].replacingOccurrences(of: "_", with: " "), artists: [MusicArtistRef(id: "", name: a[4].replacingOccurrences(of: "_", with: " "))], thumbnails: [MusicThumbnail(url: MusicArtworkMatch.coverArtArchive(release: a[2])[0], width: 500, height: 500)]))) }
        case "browse": model.routesClear(); model.choose(tab: .browse); if w.count > 1, let sec = ExploreBrowseSection(rawValue: w[1]) { model.browseSection = sec }
        case "worldwide": model.routesClear(); model.choose(tab: .worldwide); if w.count > 1, let sec = ExploreWorldwideSection(rawValue: w[1]) { model.worldwideSection = sec }
        case "availreset": Task { await MusicAvailabilityFlight.shared.resetStats() }
        case "languages": model.routesClear(); model.choose(tab: .charts); model.choose(chartMode: .language)
        case "genres": model.routesClear(); model.choose(tab: .charts); model.choose(chartMode: .genre)
        case "langchart": if w.count > 1 { model.push(.languageCharts(w[1])) }
        case "genrechart": if w.count > 1 { model.openGenre(w[1]) }
        case "pagekind": if w.count > 2, let t = ExploreChartType(rawValue: w[2]) { model.setPageKind(t, for: w[1]) }
        case "country": if w.count > 1 { model.push(.country(w[1])) }
        case "specialty": if w.count > 1 { model.push(.specialty(w[1], w.count > 2 ? w[2] : "")) }
        case "composer": if w.count > 2 { model.push(.composer(w[1], w[2])) }
        case "work": if w.count > 2 { model.push(.work(w[1], w[2])) }
        case "cfilter": model.debugCatalogueFilter = w.count > 1 ? w.dropFirst().joined(separator: ":") : nil
        case "explicit": model.set(hideExplicit: (w.count > 1 ? w[1] : "on") == "on")
        case "chart": if w.count > 1, let t = ExploreChartType(rawValue: w[1]) { model.push(.chart(ExploreSelection(tab: .charts, region: w.count > 2 ? w[2] : "", window: .week, type: t))) }
        case "global":
            // the Charts tab's Global view on one of its pages: global overview|songs|albums|artists|playlists
            if w.count > 1, let sec = ExploreGlobalSection(rawValue: w[1]) { model.routesClear(); model.choose(tab: .charts); model.choose(chartMode: .global); model.globalSection = sec }
        case "chartx":
            // a chart in the shared detail: chartx <type> <provider|-> <window|-> <genre|->   (worldwide)
            let a = line.split(separator: " ").map(String.init)
            if a.count > 1, let t = ExploreChartType(rawValue: a[1]) {
                let provider = a.count > 2 && a[2] != "-" ? a[2] : nil
                let window = a.count > 3 ? ExploreTimeWindow(rawValue: a[3]) ?? .week : .week
                let genre = a.count > 4 && a[4] != "-" ? a[4] : nil
                model.push(.chart(ExploreSelection(tab: .charts, region: "", window: window, type: t, genre: genre, provider: provider)))
            }
        case "fixturechart":
            // deterministic readings (last week and this week) of the worldwide albums chart, put into the in-memory cache of a Debug run with STREAMSETU_TESTING, then the chart opened: shows rank movement without touching real content
            Task { @MainActor in
                func song(_ n: String) -> MusicBrowseItem { .album(MusicAlbum(id: "fixture-" + n, providerID: "fixture", title: "Fixture album " + n, artists: [MusicArtistRef(id: "", name: "Fixture artist")], thumbnails: [])) }
                let selection = ExploreSelection(tab: .charts, region: "", window: .week, type: .albums)
                let plan = ExploreResolver.plan(for: selection, registry: model.capabilities)
                let now = Date()
                // 40 entries (a partial read of a real chart is refused by the cache); this week differs from last week by a few known moves
                let lastWeek = (1...40).map { String($0) }
                var thisWeek = lastWeek
                thisWeek.swapAt(0, 1)                                  // 2 up one place, 1 down one place
                let rising = thisWeek.remove(at: 9); thisWeek.insert(rising, at: 3)   // 10 up six places
                thisWeek.removeLast(2); thisWeek.append(contentsOf: ["41", "42"])      // 39 and 40 dropped; 41 and 42 are new
                await model.chartOrchestrator.debugSeed(plan, readings: [lastWeek.map(song), thisWeek.map(song)], now: now)
                model.push(.chart(selection))
            }
        case "catalogue": model.debugCatalogueTab = w.count > 1 ? w[1] : nil
        case "collection": if w.count > 1 { model.navigate(.collection(w[1])) }
        // Debug only: opens a provider artist the way a credit link does ("artist <provider> <id> <name…>"), so playback on the Artist page can be tried without clicking through a chart.
        case "artist": if w.count > 3 { model.hub.openArtist(MusicArtist(id: w[2] == "-" ? "" : w[2], providerID: w[1] == "-" ? "" : w[1], name: w.dropFirst(3).joined(separator: " ")), role: .singer) }
        default: break
        }
    }
}
#endif
