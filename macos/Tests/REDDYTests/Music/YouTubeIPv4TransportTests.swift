import Testing
import Foundation
@testable import REDDY

/// YouTube refuses the guest clients over IPv6 and answers them over IPv4, so its own hosts are reached over IPv4. The text handling is pure and tested here; the live check is opt-in.
struct YouTubeIPv4TransportTests {
    private let url = URL(string: "https://music.youtube.com/youtubei/v1/player?prettyPrint=false&key=a%20b")!

    @Test func onlyYouTubesOwnHostsAreRouted() {
        for h in ["music.youtube.com", "www.youtube.com", "youtube.com", "youtubei.googleapis.com", "MUSIC.YOUTUBE.COM"] { #expect(YouTubeIPv4Transport.handles(host: h), "\(h)") }
        for h in ["rr1---sn-abc.googlevideo.com", "i.ytimg.com", "api.deezer.com", "notyoutube.com", "youtube.com.evil.example"] { #expect(!YouTubeIPv4Transport.handles(host: h), "\(h)") }
    }

    @Test func aPostIsWrittenAsHTTP11WithItsBodyAndHeaders() {
        var r = URLRequest(url: url); r.httpMethod = "POST"; r.httpBody = Data("{\"a\":1}".utf8)
        r.setValue("application/json", forHTTPHeaderField: "Content-Type"); r.setValue("agent/1", forHTTPHeaderField: "User-Agent"); r.setValue("gzip", forHTTPHeaderField: "Accept-Encoding")
        let text = String(decoding: IPv4HTTPS.requestBytes(r, url: url, host: "music.youtube.com"), as: UTF8.self)
        #expect(text.hasPrefix("POST /youtubei/v1/player?prettyPrint=false&key=a%20b HTTP/1.1\r\nHost: music.youtube.com\r\n"))
        #expect(text.contains("Connection: close\r\n") && text.contains("Accept-Encoding: identity\r\n") && !text.contains("gzip"))
        #expect(text.contains("Content-Type: application/json\r\n") && text.contains("User-Agent: agent/1\r\n") && text.contains("Content-Length: 7\r\n"))
        #expect(text.hasSuffix("\r\n\r\n{\"a\":1}"))
    }

    @Test func aGetHasNoBodyLength() {
        let text = String(decoding: IPv4HTTPS.requestBytes(URLRequest(url: URL(string: "https://music.youtube.com/sw.js_data")!), url: URL(string: "https://music.youtube.com/sw.js_data")!, host: "music.youtube.com"), as: UTF8.self)
        #expect(text.hasPrefix("GET /sw.js_data HTTP/1.1\r\n") && !text.contains("Content-Length"))
    }

    @Test func aPlainAnswerIsParsedWithItsLength() throws {
        let raw = Data("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 5\r\n\r\n{\"a\"}EXTRA".utf8)
        let (body, resp) = try IPv4HTTPS.parse(raw, url: url)
        #expect(resp.statusCode == 200 && String(decoding: body, as: UTF8.self) == "{\"a\"}")
        #expect(resp.value(forHTTPHeaderField: "content-type") == "application/json")
    }

    @Test func aChunkedAnswerIsJoined() throws {
        let raw = Data("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n6;ext=1\r\n world\r\n0\r\n\r\n".utf8)
        let (body, _) = try IPv4HTTPS.parse(raw, url: url)
        #expect(String(decoding: body, as: UTF8.self) == "hello world")
    }

    @Test func errorsAreAnswersToo() throws {
        let (body, resp) = try IPv4HTTPS.parse(Data("HTTP/1.1 403 Forbidden\r\nContent-Length: 2\r\n\r\nno".utf8), url: url)
        #expect(resp.statusCode == 403 && String(decoding: body, as: UTF8.self) == "no")
    }

    @Test func redirectsAndOddAnswersLeaveItToTheNormalTransport() {
        #expect(throws: (any Error).self) { _ = try IPv4HTTPS.parse(Data("HTTP/1.1 302 Found\r\nLocation: https://x/\r\n\r\n".utf8), url: url) }
        #expect(throws: (any Error).self) { _ = try IPv4HTTPS.parse(Data("HTTP/1.1 200 OK\r\nContent-Encoding: gzip\r\nContent-Length: 1\r\n\r\nx".utf8), url: url) }
        #expect(throws: (any Error).self) { _ = try IPv4HTTPS.parse(Data("garbage".utf8), url: url) }
        #expect(throws: (any Error).self) { _ = try IPv4HTTPS.decodeChunked(Data("5\r\nhel".utf8)) }
    }

    @Test func aProxyOrOtherHostGoesToTheNormalTransport() async throws {
        final class Spy: MusicHTTPTransport, @unchecked Sendable {
            let lock = NSLock(); var hits = 0
            func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
                lock.withLock { hits += 1 }
                return (Data("ok".utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
        }
        let spy = Spy()
        let direct = YouTubeIPv4Transport(fallback: spy, proxyActive: { false })
        _ = try await direct.data(for: URLRequest(url: URL(string: "https://i.ytimg.com/vi/x/hq.jpg")!))
        _ = try await direct.data(for: URLRequest(url: URL(string: "http://music.youtube.com/x")!))
        let proxied = YouTubeIPv4Transport(fallback: spy, proxyActive: { true })
        _ = try await proxied.data(for: URLRequest(url: url))
        #expect(spy.lock.withLock { spy.hits } == 3)
    }

    /// Opt in with STREAMSETU_LIVE_YT=1: asks YouTube's real player for a song as the guest VISIONOS client, over the IPv4 transport.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["STREAMSETU_LIVE_YT"] != nil))
    func liveGuestPlayerAnswersOverIPv4() async throws {
        let http = YouTubeMusicFullProvider.defaultHTTP
        let c = YouTubeMusicClient(http: http, session: GuestYouTubeMusicSession(), sleep: { _ in })
        let resp = try await c.player(videoID: "Xk77Sytjn3Q", client: .visionOS, signatureTimestamp: nil, poToken: nil)
        let status = resp.dict.dict("playabilityStatus")?.str("status") ?? "?"
        print("LIVE visionOS player status:", status)
        #expect(status == "OK")
    }
}
