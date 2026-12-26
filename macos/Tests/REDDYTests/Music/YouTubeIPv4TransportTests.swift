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

    @Test func aPostIsWrittenAsHTTP11WithItsBodyAndHeaders() throws {
        var r = URLRequest(url: url); r.httpMethod = "POST"; r.httpBody = Data("{\"a\":1}".utf8)
        r.setValue("application/json", forHTTPHeaderField: "Content-Type"); r.setValue("agent/1", forHTTPHeaderField: "User-Agent"); r.setValue("gzip", forHTTPHeaderField: "Accept-Encoding")
        let text = String(decoding: try FamilyHTTPS.requestBytes(r, url: url, host: "music.youtube.com"), as: UTF8.self)
        #expect(text.hasPrefix("POST /youtubei/v1/player?prettyPrint=false&key=a%20b HTTP/1.1\r\nHost: music.youtube.com\r\n"))
        #expect(text.contains("Connection: close\r\n") && text.contains("Accept-Encoding: identity\r\n") && !text.contains("gzip"))
        #expect(text.contains("Content-Type: application/json\r\n") && text.contains("User-Agent: agent/1\r\n") && text.contains("Content-Length: 7\r\n"))
        #expect(text.hasSuffix("\r\n\r\n{\"a\":1}"))
    }

    @Test func aGetHasNoBodyLength() throws {
        let text = String(decoding: try FamilyHTTPS.requestBytes(URLRequest(url: URL(string: "https://music.youtube.com/sw.js_data")!), url: URL(string: "https://music.youtube.com/sw.js_data")!, host: "music.youtube.com"), as: UTF8.self)
        #expect(text.hasPrefix("GET /sw.js_data HTTP/1.1\r\n") && !text.contains("Content-Length"))
    }

    @Test func aPlainAnswerIsParsedWithItsLength() throws {
        let raw = Data("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 5\r\n\r\n{\"a\"}EXTRA".utf8)
        let (body, resp) = try FamilyHTTPS.parse(raw, url: url)
        #expect(resp.statusCode == 200 && String(decoding: body, as: UTF8.self) == "{\"a\"}")
        #expect(resp.value(forHTTPHeaderField: "content-type") == "application/json")
    }

    @Test func aChunkedAnswerIsJoined() throws {
        let raw = Data("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n6;ext=1\r\n world\r\n0\r\n\r\n".utf8)
        let (body, _) = try FamilyHTTPS.parse(raw, url: url)
        #expect(String(decoding: body, as: UTF8.self) == "hello world")
    }

    @Test func errorsAreAnswersToo() throws {
        let (body, resp) = try FamilyHTTPS.parse(Data("HTTP/1.1 403 Forbidden\r\nContent-Length: 2\r\n\r\nno".utf8), url: url)
        #expect(resp.statusCode == 403 && String(decoding: body, as: UTF8.self) == "no")
    }

    @Test func aLineBreakCannotAddHeaders() {
        // Foundation already drops a header whose value or name holds a line break; whichever happens (dropped there, or refused here), no injected line may reach the wire.
        for bad in ["x\r\nX-Injected: 1", "x\nX-Injected: 1", "x\rX-Injected: 1"] {
            var r = URLRequest(url: url); r.setValue(bad, forHTTPHeaderField: "X-Token")
            let bytes = (try? FamilyHTTPS.requestBytes(r, url: url, host: "music.youtube.com")).map { String(decoding: $0, as: UTF8.self) } ?? ""
            #expect(!bytes.contains("X-Injected"), "value \(bad.debugDescription)")
        }
        var named = URLRequest(url: url); named.setValue("v", forHTTPHeaderField: "X-A\r\nX-B")
        #expect(!((try? FamilyHTTPS.requestBytes(named, url: url, host: "music.youtube.com")).map { String(decoding: $0, as: UTF8.self) } ?? "").contains("\r\nX-B"))
    }

    /// The parts this code writes itself (the host and the path) are checked by the code: "\r\n" is one character to Swift, so this is the case a plain contains("\r") would miss.
    @Test func aLineBreakInTheHostOrPathIsRefused() {
        for host in ["music.youtube.com\r\nX: 1", "music.youtube.com\nX: 1", "music.youtube.com\rX: 1", "a\r\n"] {
            #expect(throws: (any Error).self) { _ = try FamilyHTTPS.requestBytes(URLRequest(url: url), url: url, host: host) }
        }
        // A path can only hold a line break as its percent-encoded text, which is harmless on the wire: it must stay encoded and never become a real line break.
        let enc = URL(string: "https://music.youtube.com/x%0D%0AX:%201")!
        let line = String(decoding: try! FamilyHTTPS.requestBytes(URLRequest(url: enc), url: enc, host: "music.youtube.com"), as: UTF8.self).components(separatedBy: "\r\n").first ?? ""
        #expect(line == "GET /x%0D%0AX:%201 HTTP/1.1")
    }

    @Test func hugeAndEmptyBodiesAndOddHeadersAreHandled() throws {
        var r = URLRequest(url: url); r.httpMethod = "POST"; r.httpBody = Data(repeating: 0x41, count: 500_000)
        let big = try FamilyHTTPS.requestBytes(r, url: url, host: "music.youtube.com")
        #expect(String(decoding: big.prefix(400), as: UTF8.self).contains("Content-Length: 500000\r\n") && big.count > 500_000)
        var empty = URLRequest(url: url); empty.httpMethod = "POST"
        #expect(String(decoding: try FamilyHTTPS.requestBytes(empty, url: url, host: "music.youtube.com"), as: UTF8.self).contains("Content-Length: 0\r\n"))
        // Unicode and long header values are carried as they are.
        var u = URLRequest(url: url); u.setValue("ఈ-" + String(repeating: "x", count: 8_000), forHTTPHeaderField: "X-Long")
        #expect(String(decoding: try FamilyHTTPS.requestBytes(u, url: url, host: "music.youtube.com"), as: UTF8.self).contains("X-Long: ఈ-xxx"))
    }

    @Test func truncatedAndAbusiveAnswersAreRefusedNotTrusted() {
        #expect(throws: (any Error).self) { _ = try FamilyHTTPS.parse(Data("HTTP/1.1 200 OK\r\nContent-Length: 10".utf8), url: url) }
        #expect(throws: (any Error).self) { _ = try FamilyHTTPS.parse(Data("HTTP/1.1 abc OK\r\n\r\n".utf8), url: url) }
        #expect(throws: (any Error).self) { _ = try FamilyHTTPS.decodeChunked(Data("zz\r\nhello\r\n0\r\n\r\n".utf8)) }
        #expect(throws: (any Error).self) { _ = try FamilyHTTPS.decodeChunked(Data("ffffffffff\r\nx".utf8)) }
        #expect(throws: (any Error).self) { _ = try FamilyHTTPS.decodeChunked(Data()) }
    }

    @Test func redirectsAndOddAnswersLeaveItToTheNormalTransport() {
        #expect(throws: (any Error).self) { _ = try FamilyHTTPS.parse(Data("HTTP/1.1 302 Found\r\nLocation: https://x/\r\n\r\n".utf8), url: url) }
        #expect(throws: (any Error).self) { _ = try FamilyHTTPS.parse(Data("HTTP/1.1 200 OK\r\nContent-Encoding: gzip\r\nContent-Length: 1\r\n\r\nx".utf8), url: url) }
        #expect(throws: (any Error).self) { _ = try FamilyHTTPS.parse(Data("garbage".utf8), url: url) }
        #expect(throws: (any Error).self) { _ = try FamilyHTTPS.decodeChunked(Data("5\r\nhel".utf8)) }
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

@Suite("YouTube IPv4 transport: kept connections")
struct FamilyHTTPSFramingTests {
    private func d(_ s: String) -> Data { Data(s.utf8) }

    @Test func anAnswerWithALengthIsWholeOnlyWhenAllItsBytesArrived() {
        let full = d("HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhello")
        #expect(FamilyHTTPS.framing(full)?.length == full.count && FamilyHTTPS.framing(full)?.keepAlive == true)
        #expect(FamilyHTTPS.framing(d("HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhel")) == nil)
        #expect(FamilyHTTPS.framing(d("HTTP/1.1 200 OK\r\nContent-Len")) == nil)
    }

    @Test func bytesAfterTheAnswerAreNotPartOfIt() {
        let one = "HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok"
        #expect(FamilyHTTPS.framing(d(one + "HTTP/1.1 200"))?.length == one.utf8.count)
    }

    @Test func aChunkedAnswerIsWholeAtItsLastChunk() {
        let head = "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n"
        let whole = head + "5\r\nhello\r\n3\r\nabc\r\n0\r\n\r\n"
        #expect(FamilyHTTPS.framing(d(whole))?.length == whole.utf8.count)
        #expect(FamilyHTTPS.framing(d(head + "5\r\nhello\r\n3\r\nab")) == nil)
        #expect(FamilyHTTPS.framing(d(head + "5\r\nhello\r\n0\r\n")) == nil)
        // a chunk whose text looks like the end is not the end
        let tricky = head + "7\r\n0\r\n\r\nab\r\n0\r\n\r\n"
        #expect(FamilyHTTPS.framing(d(tricky))?.length == tricky.utf8.count)
        let (body, _) = (try? FamilyHTTPS.parse(d(tricky), url: URL(string: "https://music.youtube.com/")!)) ?? (Data(), HTTPURLResponse())
        #expect(String(decoding: body, as: UTF8.self) == "0\r\n\r\nab")
    }

    @Test func closeOrNoLengthMeansTheConnectionIsNotKept() {
        let closing = d("HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Length: 1\r\n\r\nx")
        #expect(FamilyHTTPS.framing(closing)?.keepAlive == false)
        #expect(FamilyHTTPS.framing(d("HTTP/1.1 200 OK\r\n\r\nbody until close")) == nil)
        #expect(FamilyHTTPS.framing(d("HTTP/1.0 200 OK\r\nContent-Length: 1\r\n\r\nx"))?.keepAlive == false)
    }

    @Test func aRequestAsksToKeepTheConnectionOnlyWhenTold() throws {
        let url = URL(string: "https://music.youtube.com/youtubei/v1/player")!
        let kept = String(decoding: try FamilyHTTPS.requestBytes(URLRequest(url: url), url: url, host: "music.youtube.com", keepAlive: true), as: UTF8.self)
        #expect(kept.contains("Connection: keep-alive\r\n") && !kept.contains("Connection: close"))
    }
}
