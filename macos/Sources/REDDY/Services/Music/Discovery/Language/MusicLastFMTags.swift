import Foundation

/// Last.fm's tag lists: the artists, albums and songs people tag with a language's name ("telugu", "k-pop"). Read-only, so only the application key is needed. What comes back is NAMES: the page then finds
/// each one on the music source, which is what makes it playable and gives it a picture.
struct MusicLastFMTags: Sendable {
    var http: MusicHTTP = MusicHTTP()
    /// The key to ask with: the person's own, else the one built in. Nil asks nothing.
    var apiKey: @Sendable () -> String? = { BuiltInLastFM.apiKey() }
    static let endpoint = URL(string: "https://ws.audioscrobbler.com/2.0/")!

    struct Named: Sendable, Equatable, Hashable {
        var name: String
        /// The artist, for an album or a song.
        var artist: String?
        var rank: Int
    }

    func artists(tag: String, limit: Int = 40) async throws -> [Named] { Self.parseArtists(try await get("tag.gettopartists", tag: tag, limit: limit)) }
    func albums(tag: String, limit: Int = 40) async throws -> [Named] { Self.parseAlbums(try await get("tag.gettopalbums", tag: tag, limit: limit)) }
    func tracks(tag: String, limit: Int = 40) async throws -> [Named] { Self.parseTracks(try await get("tag.gettoptracks", tag: tag, limit: limit)) }

    private func get(_ method: String, tag: String, limit: Int) async throws -> Data {
        guard let key = apiKey(), !key.isEmpty else { throw MusicError.unsupported("no Last.fm key") }
        let t = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count <= 60 else { throw MusicError.unsupported("bad tag") }
        return try await http.get(Self.endpoint, query: ["method": method, "tag": t, "api_key": key, "format": "json", "limit": String(max(1, min(limit, 100)))])
    }

    // MARK: parsing (pure)

    private static func list(_ data: Data, _ outer: String, _ inner: String) -> [[String: Any]] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], root["error"] == nil, let o = root[outer] as? [String: Any] else { return [] }
        if let many = o[inner] as? [[String: Any]] { return many }
        if let one = o[inner] as? [String: Any] { return [one] }          // a list of one comes as a bare object
        return []
    }

    private static func clean(_ s: Any?) -> String? {
        guard let t = (s as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty, t.count <= 200 else { return nil }
        return t
    }

    private static func artistName(_ v: Any?) -> String? { clean((v as? [String: Any])?["name"] ?? v) }

    private static func dedupe(_ items: [Named]) -> [Named] {
        var seen = Set<String>()
        return items.filter { seen.insert(MusicText.normalize($0.name) + "|" + MusicText.normalize($0.artist ?? "")).inserted }
            .enumerated().map { Named(name: $1.name, artist: $1.artist, rank: $0) }
    }

    static func parseArtists(_ data: Data) -> [Named] {
        dedupe(list(data, "topartists", "artist").compactMap { clean($0["name"]).map { Named(name: $0, artist: nil, rank: 0) } })
    }
    static func parseAlbums(_ data: Data) -> [Named] {
        dedupe(list(data, "albums", "album").compactMap { a in clean(a["name"]).map { Named(name: $0, artist: artistName(a["artist"]), rank: 0) } })
    }
    static func parseTracks(_ data: Data) -> [Named] {
        dedupe(list(data, "tracks", "track").compactMap { a in clean(a["name"]).map { Named(name: $0, artist: artistName(a["artist"]), rank: 0) } })
    }
}
