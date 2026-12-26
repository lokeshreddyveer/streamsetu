import Foundation

/// What a `streamsetu://` link or a dropped item asks for. Links can come from a web page, a shortcut or another app, so they are
/// parsed strictly, can only do the things listed here, and never add a playlist by themselves: "add" only fills in the form.
enum DeepLink: Equatable {
    case addPlaylist(address: String, name: String?)
    case playChannel(name: String)
    case playMovie(title: String)
    case findSeries(title: String)
    case openTab(AppTab)
    /// An outside service (only where the platform's capabilities have it; elsewhere the link does not parse).
    case openService(ExternalService)
    case search(String)
    case sleep(minutes: Int)
    case remote(RemoteCommand)
    /// Opens the screen or setting the Atlas knows by this id (Spotlight results and the Open Setting shortcut use it). Only the id's shape is checked here; the Atlas decides whether it exists.
    case atlas(id: String)
    #if os(macOS)
    case music(MusicLinkTarget)          // Music is a Mac feature; the iPhone and iPad app has no Music links
    #endif

    enum RemoteCommand: String, Equatable { case pause, resume, stop, next, previous, last }

    /// A command for what is playing (pause, stop, next, sleep timer) rather than a request to open something.
    var isCommand: Bool { switch self { case .remote, .sleep: true; default: false } }

    static let scheme = "streamsetu"

    /// streamsetu://add?url=…&name=…   play?channel=…   watch?movie=…   watch?series=…   open?tab=live   atlas?id=…   search?q=…   sleep?minutes=45   pause | resume | stop | next | previous | last
    static func parse(_ url: URL) -> DeepLink? { parse(url, capabilities: .current) }

    static func parse(_ url: URL, capabilities: ServiceCapabilities) -> DeepLink? {
        guard url.scheme?.lowercased() == scheme else { return nil }
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        // streamsetu://play?x=1 puts "play" in the host; streamsetu:///play does in the path
        let action = (comps?.host?.isEmpty == false ? comps?.host : comps?.path.split(separator: "/").first.map(String.init))?.lowercased() ?? ""
        func value(_ name: String) -> String? { comps?.queryItems?.first { $0.name.lowercased() == name }?.value?.trimmingCharacters(in: .whitespacesAndNewlines) }
        switch action {
        #if os(macOS)
        case "music": return MusicDeepLinks.parse(url).map { .music($0) }
        #endif
        case "add":
            guard let address = value("url"), let addr = validAddress(address) else { return nil }
            return .addPlaylist(address: addr, name: value("name").flatMap { $0.isEmpty ? nil : String($0.prefix(80)) })
        case "play":
            guard let name = value("channel"), !name.isEmpty, name.count <= 120 else { return nil }
            return .playChannel(name: name)
        case "watch":
            if let m = value("movie"), !m.isEmpty, m.count <= 120 { return .playMovie(title: m) }
            if let t = value("series"), !t.isEmpty, t.count <= 120 { return .findSeries(title: t) }
            return nil
        case "open":
            let tabs: [String: AppTab] = ["home": .home, "live": .liveTV, "livetv": .liveTV, "movies": .movies, "series": .series, "guide": .guide, "tvguide": .guide]
            guard let t = value("tab")?.lowercased().replacingOccurrences(of: " ", with: "") else { return nil }
            if let service = ExternalService(rawValue: t) { return capabilities.allows(service) ? .openService(service) : nil }
            guard let tab = tabs[t] else { return nil }
            return .openTab(tab)
        case "search":
            guard let q = value("q"), !q.isEmpty, q.count <= 200 else { return nil }
            return .search(q)
        case "atlas":
            guard let id = value("id"), validAtlasID(id) else { return nil }
            return .atlas(id: id)
        case "sleep":
            guard let m = value("minutes").flatMap(Int.init), (1...600).contains(m) else { return nil }
            return .sleep(minutes: m)
        default:
            return RemoteCommand(rawValue: action).map { .remote($0) }
        }
    }

    /// The link that opens a channel, a film or a series by name on another device that has StreamSetu and the same title in its playlist.
    static func link(channel name: String) -> URL? { build("play", "channel", name) }
    static func link(movie title: String) -> URL? { build("watch", "movie", title) }
    static func link(series title: String) -> URL? { build("watch", "series", title) }

    /// The link that opens an Atlas entry (a screen or a setting).
    static func link(atlas id: String) -> URL? { validAtlasID(id) ? build("atlas", "id", id) : nil }

    /// Atlas ids are dotted words ("setting.playback.hardwareDecoding"): letters, digits and . _ - only, so a link cannot smuggle anything else in.
    static func validAtlasID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 100 && id.unicodeScalars.allSatisfy { ($0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains(Character($0)))) || $0 == "." || $0 == "_" || $0 == "-" }
    }

    private static func build(_ action: String, _ key: String, _ value: String) -> URL? {
        var parts = URLComponents()
        parts.scheme = scheme; parts.host = action; parts.queryItems = [URLQueryItem(name: key, value: String(value.prefix(120)))]
        return parts.url
    }

    /// An address worth putting in the Add Playlist form: http(s), with a host, and not absurdly long.
    static func validAddress(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count <= 2000, let u = URL(string: t), let scheme = u.scheme?.lowercased(), scheme == "http" || scheme == "https", u.host?.isEmpty == false else { return nil }
        return t
    }
}

/// What a dropped file or link means for the Add Playlist form.
enum PendingAdd: Equatable {
    case address(String, name: String?)
    case file(URL)

    static let playlistExtensions: Set<String> = ["m3u", "m3u8", "txt"]

    static func fromFile(_ url: URL) -> PendingAdd? { url.isFileURL && playlistExtensions.contains(url.pathExtension.lowercased()) ? .file(url) : nil }

    /// A link or pasted text that looks like a playlist address.
    static func fromText(_ text: String) -> PendingAdd? { DeepLink.validAddress(text).map { .address($0, name: nil) } }
}
