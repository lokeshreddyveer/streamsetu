import Foundation
@testable import REDDY

/// A metadata transport that answers from a script and counts what it was asked.
final class ScriptedTransport: MusicMetadataTransport, @unchecked Sendable {
    typealias Handler = @Sendable (URL, [String: String]) async throws -> Data
    private let lock = NSLock()
    private var asked: [String] = []
    private let handler: Handler
    init(_ handler: @escaping Handler) { self.handler = handler }

    func get(_ url: URL, query: [String: String], headers: [String: String]) async throws -> Data {
        lock.withLock { asked.append(url.absoluteString) }
        return try await handler(url, query)
    }
    var requests: [String] { lock.withLock { asked } }
    var count: Int { lock.withLock { asked.count } }
    func count(containing text: String) -> Int { lock.withLock { asked.filter { $0.contains(text) }.count } }
}

/// An HTTP transport that answers each URL from a script (status and body); anything else is a 404.
final class ScriptedHTTP: MusicHTTPTransport, @unchecked Sendable {
    private let routes: @Sendable (URL) -> (Int, Data)?
    init(_ routes: @escaping @Sendable (URL) -> (Int, Data)?) { self.routes = routes }
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!
        let (code, body) = routes(url) ?? (404, Data())
        return (body, HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!)
    }
}

/// A source that gives each plan a list of songs numbered in chart order, each carrying a recording code, so a language check can be exercised without a network.
final class StubFetcher: ExploreFetching, @unchecked Sendable {
    let songs: Int
    private let lock = NSLock()
    private var calls = 0
    init(songs: Int = 24) { self.songs = songs }
    static func isrc(_ i: Int) -> String { "XXTEST" + String(format: "%06d", i) }

    func rows(for plan: ExploreSourcePlan) async throws -> [MusicBrowseItem] {
        lock.withLock { calls += 1 }
        return (0..<min(songs, plan.limit)).map { i in
            var t = MusicTrack(id: "\(plan.providerID)-\(plan.region)-\(i)", providerID: plan.providerID, title: "Song \(i)", durationMs: 0,
                               artists: [MusicArtistRef(id: "a\(i)", name: "Artist \(i)")], thumbnails: [MusicThumbnail(url: "https://art.example/\(i).jpg")])
            t.isrc = Self.isrc(i)
            return .track(t)
        }
    }
    func sourceName(_ providerID: String) -> String { providerID }
    var callCount: Int { lock.withLock { calls } }
}

/// What MusicBrainz says about a song of `StubFetcher`: the song's number decides its work's language(s), so a test knows the right answer without asking anything.
enum ScriptedLanguages {
    /// 0: Telugu, 1: Korean, 2: English and Spanish, 3: no work, 4: instrumental, 5: several languages (no names), 6: two works that disagree, 7: no recording known.
    static func answer(forSong i: Int) -> (status: Int, body: String) {
        func work(_ langs: [String]) -> String { "{\"title\":\"w\",\"id\":\"w\(i)\",\"languages\":\(langs.map { "\"\($0)\"" }.joined(separator: ",").wrapped)}" }
        func recording(_ works: [[String]]) -> String {
            let rels = works.map { "{\"type\":\"performance\",\"work\":\(work($0))}" }.joined(separator: ",")
            return "{\"recordings\":[{\"id\":\"r\(i)\",\"title\":\"t\",\"relations\":[\(rels)]}]}"
        }
        switch i % 8 {
        case 0: return (200, recording([["tel"]]))
        case 1: return (200, recording([["kor"]]))
        case 2: return (200, recording([["eng", "spa"]]))
        case 3: return (200, "{\"recordings\":[{\"id\":\"r\(i)\",\"title\":\"t\",\"relations\":[]}]}")
        case 4: return (200, recording([["zxx"]]))
        case 5: return (200, recording([["mul"]]))
        case 6: return (200, recording([["eng"], ["fra"]]))
        default: return (404, "")
        }
    }

    /// A transport that answers MusicBrainz ISRC lookups from the table above (the number is read from the recording code).
    static func transport(delay: UInt64 = 0) -> ScriptedTransport {
        ScriptedTransport { url, _ in
            if delay > 0 { try await Task.sleep(nanoseconds: delay) }
            guard url.absoluteString.contains("/isrc/"), let n = Int(url.lastPathComponent.suffix(6)) else { throw MusicError.notFound }
            let a = answer(forSong: n)
            if a.status == 404 { throw MusicError.notFound }
            return Data(a.body.utf8)
        }
    }
}

private extension String {
    var wrapped: String { "[" + self + "]" }
}
