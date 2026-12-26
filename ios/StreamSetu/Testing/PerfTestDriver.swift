#if STREAMSETU_PERFTEST
import Foundation
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// The performance-test copy only (its own bundle id, built with STREAMSETU_PERFTEST, never shipped): a device test drives the app with
/// `streamsetu://perftest?cmd=<words>` links sent from the Mac and reads `Documents/perftest-result.json` back from the app's own folder.
/// The commands mirror the Mac debug driver (PlayerTestDriver), so the same scenarios run on both.
@MainActor enum PerfTestDriver {
    /// How many posters of each title are on screen now (counted by `PosterCard` appearing and disappearing).
    static var shown: [String: Int] = [:]

    static func handle(_ url: URL, container c: AppContainer?, state: AppState?, router: IOSRouter) -> Bool {
        guard url.scheme == "streamsetu", url.host == "perftest" else { return false }
        let cmd = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "cmd" })?.value ?? ""
        let w = cmd.split(separator: " ", maxSplits: 1).map(String.init)
        var out: [String: Any] = ["cmd": cmd]
        guard let c, let verb = w.first else { write(out.merging(["error": "no container"]) { $1 }); return true }
        let arg = w.count > 1 ? w[1] : ""
        Perf.event("cmd", cmd)
        func movie() -> Movie? {
            var q = VODQuery(); q.search = arg
            return (try? c.catalog.movies(q.with(limit: 5)))?.first(where: { $0.title.localizedCaseInsensitiveContains(arg) })
        }
        let p = c.playback
        switch verb {
        case "play": if let m = movie() { p.play(movie: m, bestCopy: false); p.isExpanded = false; out["id"] = m.id } else { out["error"] = "no movie" }
        case "seek": if let s = Double(arg) { p.seek(to: s) }
        case "pause": p.pause()
        case "resume": p.resume()
        case "stop": p.stop()
        case "collapse": p.isExpanded = false
        case "channel", "chanfav":
            var q = ChannelQuery(); q.search = arg; q.limit = 5
            guard let ch = (try? c.catalog.channels(q))?.first(where: { $0.name.localizedCaseInsensitiveContains(arg) }) else { out["error"] = "no channel"; break }
            if verb == "channel" { Play.channel(ch, queue: [ch], c); p.isExpanded = false } else { _ = state?.toggleFavorite(ch.id, kind: .channel) }
            out["id"] = ch.id; out["name"] = ch.name
        case "livemode": FolderViewMode.save(arg == "grid" ? .grid : .folders, .channel, profile: c.profiles.activeID)          // read when the tab appears
        case "livetiles": for d in [UserDefaults.standard, UserDefaults.app] { d.set(arg == "on", forKey: "liveTV.tiles") }
        case "sync": state?.syncAll()
        case "seedmarks":          // favourites, Watch Later and collections of the fixture's titles and channels, each enough for several screens; safe to repeat
            guard let state else { out["error"] = "no state"; break }
            let movies = ((try? c.catalog.movies(VODQuery(search: "Perf Movie", sort: .recentlyAdded, limit: 90))) ?? []).map(\.id)
            let series = ((try? c.catalog.series(VODQuery(search: "Perf Series", sort: .recentlyAdded, limit: 30))) ?? []).map(\.id)
            var q = ChannelQuery(); q.search = "Perf Live"; q.limit = 40
            let channels = ((try? c.catalog.channels(q)) ?? []).map(\.id)
            for (ids, kind) in [(movies, ContentKind.movie), (series, .series), (channels, .channel)] {
                for id in ids where !state.isFavorite(id) { _ = state.toggleFavorite(id, kind: kind) }
            }
            for (ids, kind) in [(movies, ContentKind.movie), (series, .series)] {
                for id in ids where !state.isWatchLater(id) { _ = state.toggleWatchLater(id, kind: kind) }
            }
            let have = Set(((try? c.favoritesRepo.collections()) ?? []).map(\.name))
            for n in 1...30 {
                let name = String(format: "Perf Collection %02d", n)
                guard !have.contains(name), let col = try? c.favoritesRepo.createCollection(name: name) else { continue }
                for id in (n == 1 ? movies : Array(movies.prefix(3))) { try? c.favoritesRepo.add(itemID: id, kind: .movie, toCollection: col.id) }
            }
            state.catalogVersion += 1
            out.merge(["movies": movies.count, "series": series.count, "channels": channels.count, "collections": ((try? c.favoritesRepo.collections()) ?? []).count]) { $1 }
        case "epg":
            var q = ChannelQuery(); q.search = arg; q.limit = 5
            guard let ch = (try? c.catalog.channels(q))?.first(where: { $0.name.localizedCaseInsensitiveContains(arg) }) else { out["error"] = "no channel"; break }
            out["now"] = (try? c.epgRepo.lookup(channelIDs: [ch.id]))?[ch.id]?.now?.title ?? ""
        case "fav", "watched", "unwatched":
            guard let m = movie() else { out["error"] = "no movie"; break }
            switch verb {
            case "fav": _ = state?.toggleFavorite(m.id, kind: .movie)
            case "watched": try? c.historyRepo.markWatched(itemID: m.id, kind: .movie, seriesID: nil, duration: 300)
            default: try? c.historyRepo.clearProgress(itemID: m.id)
            }
            out["id"] = m.id
        case "marks":
            guard let st = state, let m = movie() else { out["error"] = "no movie"; break }
            let v = TitleMarksStore.shared.marks(for: m.id, state: st, queue: c.watchQueue).values
            out.merge(["id": m.id, "progress": st.partialProgress(m.id) ?? 0, "watched": v.isWatched, "favorite": v.isFavorite]) { $1 }
        case "holdload": homeLoadHold = Double(arg) ?? 3          // deterministic race control: the next Home load waits this long before it publishes
        case "reselect": if let t = PhoneTab.allCases.first(where: { "\($0)" == arg }) { router.reselect(t) } else { out["error"] = "unknown tab" }          // positive control: a tap on the tab already on show
        case "nav": if let t = PhoneTab.allCases.first(where: { "\($0)" == arg }) { router.go(t) } else { out["error"] = "unknown tab" }
        case "perf":
            switch arg {
            case "on": Perf.resetCounters(); Perf.collecting = true
            case "off": Perf.collecting = false
            default: out["counts"] = Perf.counts()
            }
        case "events":
            out["events"] = Perf.events().map { String(format: "%.3f ", $0.t) + $0.name + ($0.detail.isEmpty ? "" : " " + $0.detail) }
        case "shown":
            out["titles"] = shown.filter { $0.value > 0 }.keys.sorted()
        case "scroll":          // "scroll bottom|top|<points>": moves the page (see `page()`), animated, as a finger would (comparison with run 8)
            guard let sv = page() else { out["error"] = "no vertical scroll view"; break }          // the same page `positions` reads
            let top = -sv.adjustedContentInset.top, bottom = sv.contentSize.height - sv.bounds.height + sv.adjustedContentInset.bottom
            let y: CGFloat = arg == "top" ? top : arg == "bottom" ? bottom : min(bottom, max(top, CGFloat(Double(arg) ?? 0)))
            sv.setContentOffset(CGPoint(x: sv.contentOffset.x, y: y), animated: true)
            out.merge(["y": Double(y), "contentHeight": Double(sv.contentSize.height)]) { $1 }
        case "hscroll":          // "hscroll <points>|start": moves the topmost horizontal row on screen sideways, animated (a shelf or a folder row)
            guard let sv = rows().first else { out["error"] = "no horizontal row"; break }
            let x: CGFloat = arg == "start" ? -sv.adjustedContentInset.left : min(sv.contentSize.width - sv.bounds.width + sv.adjustedContentInset.right, max(-sv.adjustedContentInset.left, sv.contentOffset.x + CGFloat(Double(arg) ?? 0)))
            sv.setContentOffset(CGPoint(x: x, y: sv.contentOffset.y), animated: true)
            out.merge(["x": Double(x), "contentWidth": Double(sv.contentSize.width)]) { $1 }
        case "positions":          // the page's vertical offset and the topmost row's horizontal offset (restoration checks)
            out.merge(["y": Double(page()?.contentOffset.y ?? -1), "x": Double(rows().first?.contentOffset.x ?? -1), "rows": rows().count,
                       "pageWidth": Double(page()?.bounds.width ?? -1), "pageHeight": Double(page()?.contentSize.height ?? -1),
                       "windowWidth": Double(page()?.window?.bounds.width ?? -1), "windowHeight": Double(page()?.window?.bounds.height ?? -1)]) { $1 }
        case "scrollviews":          // every scroll view on screen: where it is, how big its content is, and where it is scrolled to (to see what `page()` picks)
            out["scrollviews"] = allViews().compactMap { $0 as? UIScrollView }.filter { $0.window != nil && !$0.isHidden }.map { sv -> String in
                let f = sv.convert(sv.bounds, to: sv.window)
                return "\(type(of: sv)) frame \(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height)) content \(Int(sv.contentSize.width))x\(Int(sv.contentSize.height)) offset \(Int(sv.contentOffset.x)),\(Int(sv.contentOffset.y))\(sv === page() ? " PAGE" : "")"
            }
        case "seedxtream":          // "seedxtream <server> <user> <pass>": the test copy's playlists are replaced by that (fixture) server, opened and synced
            let parts = arg.split(separator: " ").map(String.init)
            guard parts.count == 3, let state else { out["error"] = "usage"; break }
            for s in state.sources { state.removePlaylist(s.id) }
            Task {
                do {
                    let src = try await c.sources.addXtream(name: "Perf test library", server: parts[0], username: parts[1], password: parts[2])
                    state.reload(); state.switchPlaylist(src.id); state.sync(src.id)
                    Perf.event("seed", "added \(src.id.uuidString)")
                } catch { Perf.event("seed", "failed \(error.localizedDescription)") }
            }
        case "libopen", "libback", "libshelf", "libfolder":          // "libopen movie|series": opens the title at the top of the grid as a tap does; "libback movie": back; "libshelf movie unwatched|all|…"
            let parts = arg.split(separator: " ").map(String.init)
            let kind: ContentKind = parts.first == "series" ? .series : .movie
            guard let m = LibraryModel.live[kind]?() else { out["error"] = "no list"; break }
            switch verb {
            case "libopen":
                guard let item = m.savedTop.flatMap({ t in m.items.first { $0.id == t.id } }) ?? m.items.first else { out["error"] = "empty list"; break }
                m.path.append(item); out["id"] = item.id
            case "libback": if !m.path.isEmpty { m.path.removeLast() }
            case "libfolder":          // "libfolder movie <folder name>|all"
                let name = parts.dropFirst().joined(separator: " ")
                if name == "all" { m.categoryID = nil } else if let cat = m.categories.first(where: { $0.name == name }) { m.categoryID = cat.id } else { out["error"] = "no such folder" }
            default:
                guard parts.count == 2, let shelf = LibraryModel.Shelf(rawValue: parts[1]) else { out["error"] = "usage"; break }
                m.shelf = shelf
            }
            out["depth"] = m.path.count; out["items"] = m.items.count; out["total"] = m.total; out["top"] = m.savedTop?.id ?? "none"
        case "viewmode":          // "viewmode movie|series grid|folders"
            let parts = arg.split(separator: " ").map(String.init)
            guard parts.count == 2 else { out["error"] = "usage"; break }
            FolderViewMode.save(parts[1] == "grid" ? .grid : .folders, parts[0] == "series" ? .series : .movie, profile: c.profiles.activeID)
        case "rotate":          // "rotate landscape|portrait": asks the window scene for that orientation (as turning the device would)
            guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { out["error"] = "no scene"; break }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: arg == "landscape" ? .landscapeRight : .portrait)) { e in Perf.event("rotate", "error \(e.localizedDescription)") }
            out["asked"] = arg
        case "profile":          // "profile add NAME" (adult, no PIN), "profile switch NAME|main", "profile remove NAME", "profile" (the active one)
            let parts = arg.split(separator: " ", maxSplits: 1).map(String.init)
            let name = parts.count > 1 ? parts[1] : ""
            let found = c.profiles.profiles.first { $0.name == name }
            switch parts.first ?? "" {
            case "add": out["id"] = (found ?? c.profiles.add(name: name, kind: .adult, pin: nil))?.id ?? ""
            case "switch":
                let id = name == "main" ? ProfileService.mainID : found?.id
                if let id { out["result"] = "\(c.profiles.switchTo(id))" } else { out["error"] = "no such profile" }
            case "remove":
                if let found { if c.profiles.activeID == found.id { _ = c.profiles.switchTo(ProfileService.mainID) }; out["removed"] = c.profiles.remove(found.id) }
            default: break
            }
            out["active"] = c.profiles.active.name
        case "state":
            out.merge(["position": p.position, "expanded": p.isExpanded, "playing": p.current != nil, "catalogVersion": state?.catalogVersion ?? -1, "shuffleTick": state?.shuffleTick ?? -1, "watchLater": state?.watchLaterIDs.count ?? -1]) { $1 }
        default: out["error"] = "unknown command"
        }
        write(out)
        return true
    }

    private static func allViews() -> [UIView] {
        func all(_ v: UIView) -> [UIView] { [v] + v.subviews.flatMap(all) }
        return UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).flatMap { all($0) }
    }
    /// The page: the vertical scroll view that takes the most of the screen. (On iPad the sidebar and the folder column are vertical scroll views too, and a
    /// long folder list is taller than the screen beside it, so "the tallest" picked the folder list; they are not the page.)
    private static func page() -> UIScrollView? {
        allViews().compactMap { $0 as? UIScrollView }.filter { sv in
            guard let w = sv.window, !sv.isHidden else { return false }
            return sv.convert(sv.bounds, to: w).intersects(w.bounds) && sv.contentSize.height > sv.bounds.height + 1 && sv.contentSize.width <= sv.bounds.width + 1
        }
            .max { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }
    }
    /// Horizontal rows on screen, topmost first.
    private static func rows() -> [UIScrollView] {
        allViews().compactMap { $0 as? UIScrollView }.filter { sv in
            guard let w = sv.window, !sv.isHidden, !sv.isPagingEnabled, sv.contentSize.width > sv.bounds.width + 1, sv.contentSize.height <= sv.bounds.height + 1 else { return false }
            let f = sv.convert(sv.bounds, to: w); return f.maxY > 80 && f.minY < w.bounds.height - 80
        }.sorted { $0.convert($0.bounds, to: nil).minY < $1.convert($1.bounds, to: nil).minY }
    }

    /// A second way in, for the Simulator, where every `streamsetu://` link waits behind an "Open in StreamSetu?" prompt: the Mac writes `Documents/perftest-cmd.txt`
    /// (into a temporary name, then renamed) and the folder's change event hands it to the same link handler. Event-driven, no polling; device tests keep using links.
    private static var commandWatch: DispatchSourceFileSystemObject?
    private static var memoryWatch: NSObjectProtocol?
    private static var touchWatch: NSObjectProtocol?
    private static var homeLoadHold: Double?
    /// The hold asked for with `holdload`, once.
    static func takeHomeLoadHold() -> Double? { defer { homeLoadHold = nil }; return homeLoadHold }
    private static func attachTouchRecorders() {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        for window in windows where !(window.gestureRecognizers ?? []).contains(where: { $0 is TouchRecorder }) { window.addGestureRecognizer(TouchRecorder()) }
        Perf.event("touchRecorder", "windows=\(windows.count)")
    }
    static func watchCommandFile(_ open: @escaping @MainActor (URL) -> Void) {
        if memoryWatch == nil { memoryWatch = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in Perf.event("memoryWarning") } }
        if touchWatch == nil {          // every window gets the passive touch recorder, once: those already open now (the app window is key before this runs) and any opened later
            attachTouchRecorders()
            touchWatch = NotificationCenter.default.addObserver(forName: UIWindow.didBecomeKeyNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { attachTouchRecorders() }
            }
        }
        guard commandWatch == nil, let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let fd = Darwin.open(dir.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let file = dir.appendingPathComponent("perftest-cmd.txt")
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        source.setEventHandler {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { return }          // our own result file and the removal below also fire: nothing to run
            try? FileManager.default.removeItem(at: file)
            var link = URLComponents(); link.scheme = "streamsetu"; link.host = "perftest"
            link.queryItems = [URLQueryItem(name: "cmd", value: text.trimmingCharacters(in: .whitespacesAndNewlines))]
            if let url = link.url { MainActor.assumeIsolated { open(url) } }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        commandWatch = source
    }

    private static func write(_ json: [String: Any]) {
        guard let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
              let data = try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]) else { return }
        try? data.write(to: dir.appendingPathComponent("perftest-result.json"), options: .atomic)
    }
}

/// Puts every finger that lands on the screen in the timeline ("touch" began/ended with the point), so a redraw a person caused by scrolling or
/// tapping is told apart from one the app caused. It never recognises and never cancels or delays a touch, so the app behaves exactly as without it.
final class TouchRecorder: UIGestureRecognizer {
    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false; delaysTouchesBegan = false; delaysTouchesEnded = false
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for t in touches { let p = t.location(in: view); Perf.event("touch", "began \(Int(p.x)),\(Int(p.y))") }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        for t in touches { let p = t.location(in: view); Perf.event("touch", "ended \(Int(p.x)),\(Int(p.y))") }
        state = .failed
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }
    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}
#endif
