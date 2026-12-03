#if DEBUG
import AppKit
import Foundation

/// Debug builds started with STREAMSETU_TESTING only: commands for checking the native player window from a script, and a state file it can wait on.
/// Commands (same command file as the Explore driver): `pmovie <title>` plays a local clip as a library movie, `pepisode <n>`, `pcollapse`, `pexpand`, `pfs on|off`, `ppause`, `pplay`, `pnext`, `pstop`.
extension ExploreTestDriver {
    static weak var container: AppContainer?
    static var note = ""
    static let playerStateFile = "/tmp/streamsetu-player-state.json"
    private static var lastPlayerJSON = Data()

    static func executePlayer(_ line: String) -> Bool {
        var w = line.split(separator: " ", maxSplits: 1).map(String.init)
        // An optional trailing "@file.mov" picks another clip served by the local test server (a different shape, or a different picture for a replacement).
        var clip: String?
        if let at = w.last?.split(separator: " ").last, at.hasPrefix("@"), w.count > 1 || at.count > 1 {
            clip = String(at.dropFirst())
            if w.count > 1 { w[1] = w[1].split(separator: " ").dropLast().joined(separator: " ") }
        }
        func clipURL() -> String { clip.map { "http://127.0.0.1:8765/\($0)" } ?? ProcessInfo.processInfo.environment["REDDY_TEST_MEDIA_URL"] ?? "http://127.0.0.1:8765/clip.mov" }
        guard let cmd = w.first, cmd.hasPrefix("p") else { return false }
        guard let c = container else { note = "no container for \(cmd)"; return false }
        let p = c.playback
        switch cmd {
        case "pmovie":
            let mediaURL = clipURL()
            guard let src = (try? c.catalog.sources())?.first else { note = "no source"; return true }
            let title = w.count > 1 && !w[1].isEmpty ? w[1] : "Fixture clip"
            let id = ItemID.make(source: src.id, kind: .movie, provider: "fx-" + title)
            let m = Movie(id: id, sourceID: src.id, providerID: "fx-" + title, title: title, normalizedTitle: title.lowercased(), overview: nil, posterURL: nil, backdropURL: nil, releaseYear: 2024,
                          durationSeconds: nil, genre: nil, rating: nil, categoryID: nil, categoryName: "Fixture", streamRef: mediaURL, addedAt: nil, detailFetchedAt: nil)
            p.play(movie: m, bestCopy: false)
        case "pepisode":
            let mediaURL = clipURL()
            guard let src = (try? c.catalog.sources())?.first else { note = "no source"; return true }
            let n = Int(w.count > 1 ? w[1] : "1") ?? 1
            let s = Series(id: ItemID.make(source: src.id, kind: .series, provider: "fx-show"), sourceID: src.id, providerID: "fx-show", title: "Fixture show", normalizedTitle: "fixture show", overview: nil, posterURL: nil, backdropURL: nil, genre: nil, releaseYear: nil, rating: nil, categoryID: nil, categoryName: "Fixture", addedAt: nil, lastMetadataRefresh: nil)
            let e = Episode(id: "\(s.id)-e\(n)", seriesID: s.id, seasonID: "s1", seasonNumber: 1, providerEpisodeID: "e\(n)", episodeNumber: n, title: "Episode \(n)", overview: nil, imageURL: nil, durationSeconds: 60, streamRef: mediaURL)
            p.play(episode: e, series: s)
        case "pwindow": p.presentsVideoInWindow = (w.count > 1 ? w[1] : "on") == "on"
        case "pcollapse": c.playerWindow.collapse()
        case "pexpand": p.isExpanded = true
        case "pfs": p.isFullscreen = (w.count > 1 ? w[1] : "on") == "on"
        case "ppause": p.pause()
        case "pplay": p.resume()
        case "pnext": p.playNextEpisode()
        case "pstop": p.stop()
        default: return false
        }
        return true
    }

    /// What a script waits on: the window as the system sees it (every window of this app), and the one session's identity (`loads` and `engine` change only if something restarted).
    static func writePlayerState() {
        guard let c = container else {
            if let d = try? JSONSerialization.data(withJSONObject: ["note": note, "container": false], options: [.sortedKeys]), d != lastPlayerJSON { lastPlayerJSON = d; try? d.write(to: URL(fileURLWithPath: playerStateFile), options: .atomic) }
            return
        }
        let p = c.playback
        let wins: [[String: Any]] = NSApp.windows.filter { $0.isVisible || $0.isMiniaturized }.map { ["title": $0.title, "x": Int($0.frame.minX), "y": Int($0.frame.minY), "w": Int($0.frame.width), "h": Int($0.frame.height), "mini": $0.isMiniaturized, "full": $0.styleMask.contains(.fullScreen), "key": $0.isKeyWindow] }
        let json: [String: Any] = ["state": String(describing: p.state), "position": p.position, "loads": p.loadCount, "title": p.title, "expanded": p.isExpanded, "fullscreen": p.isFullscreen, "phase": String(describing: p.fullscreenPhase),
                                   "surface": String(describing: p.surfaceOwner), "wantsWindow": p.wantsPlayerWindow, "shown": c.playerWindow.isShown, "windowsCreated": c.playerWindow.windowsCreated, "hasSession": p.current != nil,
                                   "note": note, "rate": p.rate, "muted": p.isMuted, "volume": p.volume, "windows": wins]
        if let d = try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]), d != lastPlayerJSON { lastPlayerJSON = d; try? d.write(to: URL(fileURLWithPath: playerStateFile), options: .atomic) }
    }
}
#endif
