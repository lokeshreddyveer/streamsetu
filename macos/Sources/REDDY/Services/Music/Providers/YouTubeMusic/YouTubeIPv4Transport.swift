import Foundation
import Network

/// YouTube's "Sign in to confirm you're not a bot" answer is given to a connection per address family: from the same Mac, over IPv6 the guest clients (VISIONOS and the rest) are refused for every song,
/// and over IPv4 they are answered with the audio. macOS prefers IPv6 whenever the network offers it, and URLSession has no switch for that, so the calls to YouTube's own API (the player, the
/// visitor id, the signature script) go out through a connection that is IPv4 only. Everything else, including the audio itself, keeps the normal transport. When there is a proxy, no IPv4
/// route, or anything unexpected, the normal transport takes over, so this can only add a way through, never remove one.
struct YouTubeIPv4Transport: MusicHTTPTransport {
    let fallback: MusicHTTPTransport
    var proxyActive: @Sendable () -> Bool = { HTTPClient.app.activeProxyDictionary != nil }
    var path: YouTubeNetworkPath = .shared

    /// YouTube's own hosts: the API and the pages, not the media servers.
    static func handles(host: String) -> Bool {
        let h = host.lowercased()
        return h == "youtube.com" || h.hasSuffix(".youtube.com") || h == "youtubei.googleapis.com"
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url, url.scheme == "https", let host = url.host, Self.handles(host: host), !proxyActive() else { return try await fallback.data(for: request) }
        let forced = YouTubeNetworkPath.forced
        let family = forced ?? path.preferred
        do { return try await FamilyHTTPS.exchange(request, url: url, host: host, family: family) }
        catch is CancellationError { throw MusicError.cancelled }
        catch {
            // A family asked for by name that does not work is a failure for the caller to act on (it asks the other family); the normal transport would only pick a family again by itself.
            if forced != nil { throw MusicError.network("no \(family.rawValue) connection to YouTube") }
            return try await fallback.data(for: request)          // no route, a redirect, an odd reply: the normal way
        }
    }
}

/// One HTTPS request over an IPv4-only connection (HTTP/1.1). The connection is kept for the next call to the same host for a few seconds (a YouTube Music screen makes many calls in a row, and a new
/// connection costs a TCP and a TLS handshake each); an answer whose end cannot be told from its headers, or one that says "Connection: close", closes it. A kept connection that the server
/// already closed is replaced by a new one once, without the caller noticing. Small answers only: the player and the page scripts.
enum FamilyHTTPS {
    struct Unusable: Error { var why: String }
    static let maxBytes = 12_000_000

    static func exchange(_ request: URLRequest, url: URL, host: String, family: IPFamily = .v4) async throws -> (Data, HTTPURLResponse) {
        let timeout = min(max(request.timeoutInterval, 1), 20)
        let session = Session()
        return try await withTaskCancellationHandler {
            try await withThrowingTaskGroup(of: (Data, HTTPURLResponse).self) { group in
                group.addTask { try await session.run(request: request, url: url, host: host, family: family) }
                group.addTask { try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000)); throw Unusable(why: "timed out") }
                guard let first = try await group.next() else { throw Unusable(why: "no answer") }
                group.cancelAll(); session.cancel()
                return first
            }
        } onCancel: { session.cancel() }
    }

    // MARK: request and answer text (pure)

    static func requestBytes(_ request: URLRequest, url: URL, host: String, keepAlive: Bool = false) throws -> Data {
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        var path = comps?.percentEncodedPath ?? "/"
        if path.isEmpty { path = "/" }
        if let q = comps?.percentEncodedQuery, !q.isEmpty { path += "?" + q }
        let method = request.httpMethod ?? "GET"
        // A line break inside a header or the address would let a value add headers of its own: refuse it, and the normal transport (which does not write text by hand) sends the request.
        let all = (request.allHTTPHeaderFields ?? [:]).flatMap { [$0.key, $0.value] } + [path, method, host]
        // Looked at as scalars: Swift reads "\r\n" as ONE character, so a plain contains("\r") does not see it.
        if all.contains(where: { $0.unicodeScalars.contains { $0 == "\r" || $0 == "\n" } }) { throw Unusable(why: "line break in a header") }
        var lines = ["\(method) \(path) HTTP/1.1", "Host: \(host)", keepAlive ? "Connection: keep-alive" : "Connection: close", "Accept-Encoding: identity"]
        let skip: Set<String> = ["host", "connection", "accept-encoding", "content-length", "transfer-encoding"]
        for (k, v) in (request.allHTTPHeaderFields ?? [:]).sorted(by: { $0.key < $1.key }) where !skip.contains(k.lowercased()) { lines.append("\(k): \(v)") }
        let body = request.httpBody ?? Data()
        if !body.isEmpty || method != "GET" { lines.append("Content-Length: \(body.count)") }
        var out = Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        out.append(body)
        return out
    }

    static func parse(_ raw: Data, url: URL) throws -> (Data, HTTPURLResponse) {
        let sep = Data("\r\n\r\n".utf8)
        guard let r = raw.range(of: sep) else { throw Unusable(why: "no header end") }
        let head = String(decoding: raw[..<r.lowerBound], as: UTF8.self)
        var body = Data(raw[r.upperBound...])
        var lines = head.components(separatedBy: "\r\n")
        let status = lines.removeFirst().split(separator: " ")
        guard status.count >= 2, let code = Int(status[1]) else { throw Unusable(why: "bad status line") }
        var headers: [String: String] = [:]
        for l in lines { if let i = l.firstIndex(of: ":") { headers[String(l[..<i]).trimmingCharacters(in: .whitespaces)] = String(l[l.index(after: i)...]).trimmingCharacters(in: .whitespaces) } }
        if (300..<400).contains(code) { throw Unusable(why: "redirect") }          // the normal transport follows redirects
        if headers.contains(where: { $0.key.lowercased() == "transfer-encoding" && $0.value.lowercased().contains("chunked") }) { body = try decodeChunked(body) }
        else if let cl = headers.first(where: { $0.key.lowercased() == "content-length" }).flatMap({ Int($0.value) }), cl < body.count { body = body.prefix(cl) }
        if headers.contains(where: { $0.key.lowercased() == "content-encoding" && $0.value.lowercased() != "identity" }) { throw Unusable(why: "encoded body") }
        guard let resp = HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: headers) else { throw Unusable(why: "bad response") }
        return (body, resp)
    }

    /// When the bytes read so far hold a whole answer: its total length, and whether the connection may be used again. Nil while the answer is incomplete, or when its end can only be
    /// told by the server closing (no length, not chunked).
    static func framing(_ raw: Data) -> (length: Int, keepAlive: Bool)? {
        let sep = Data("\r\n\r\n".utf8)
        guard let r = raw.range(of: sep) else { return nil }
        let head = String(decoding: raw[..<r.lowerBound], as: UTF8.self)
        var lines = head.components(separatedBy: "\r\n")
        let status = lines.removeFirst().split(separator: " ")
        guard status.count >= 2, let code = Int(status[1]) else { return nil }
        var headers: [String: String] = [:]
        for l in lines { if let i = l.firstIndex(of: ":") { headers[String(l[..<i]).trimmingCharacters(in: .whitespaces).lowercased()] = String(l[l.index(after: i)...]).trimmingCharacters(in: .whitespaces).lowercased() } }
        let keep = !(headers["connection"]?.contains("close") ?? false) && head.hasPrefix("HTTP/1.1")
        let bodyStart = r.upperBound
        if (100..<200).contains(code) || code == 204 || code == 304 { return (raw.distance(from: raw.startIndex, to: bodyStart), keep) }
        if headers["transfer-encoding"]?.contains("chunked") == true {
            var i = bodyStart
            let crlf = Data("\r\n".utf8)
            while true {
                guard let e = raw.range(of: crlf, in: i..<raw.endIndex) else { return nil }
                let sizeText = String(decoding: raw[i..<e.lowerBound], as: UTF8.self).split(separator: ";").first.map(String.init) ?? ""
                guard let size = Int(sizeText.trimmingCharacters(in: .whitespaces), radix: 16) else { return nil }
                if size == 0 {
                    // the last chunk is followed by optional trailers and an empty line
                    guard let end = raw.range(of: sep, in: e.lowerBound..<raw.endIndex) else { return nil }
                    return (raw.distance(from: raw.startIndex, to: end.upperBound), keep)
                }
                guard let next = raw.index(e.upperBound, offsetBy: size + 2, limitedBy: raw.endIndex) else { return nil }
                i = next
            }
        }
        if let cl = headers["content-length"].flatMap({ Int($0) }) {
            let total = raw.distance(from: raw.startIndex, to: bodyStart) + cl
            return raw.count >= total ? (total, keep) : nil
        }
        return nil
    }

    static func decodeChunked(_ data: Data) throws -> Data {
        var out = Data(), i = data.startIndex
        let crlf = Data("\r\n".utf8)
        while i < data.endIndex {
            guard let e = data.range(of: crlf, in: i..<data.endIndex) else { throw Unusable(why: "bad chunk") }
            let sizeText = String(decoding: data[i..<e.lowerBound], as: UTF8.self).split(separator: ";").first.map(String.init) ?? ""
            guard let size = Int(sizeText.trimmingCharacters(in: .whitespaces), radix: 16) else { throw Unusable(why: "bad chunk size") }
            if size == 0 { return out }
            let start = e.upperBound
            guard let end = data.index(start, offsetBy: size, limitedBy: data.endIndex) else { throw Unusable(why: "short chunk") }
            out.append(data[start..<end])
            i = data.index(end, offsetBy: 2, limitedBy: data.endIndex) ?? data.endIndex
        }
        throw Unusable(why: "chunks ended early")
    }

    // MARK: the connection

    /// Connections kept for the next call: at most two per host and family, none older than fifteen seconds.
    private final class Pool: @unchecked Sendable {
        static let shared = Pool()
        private struct Idle { let conn: NWConnection; let at: Date }
        private let lock = NSLock()
        private var idle: [String: [Idle]] = [:]
        static let keepFor: TimeInterval = 15

        func take(_ key: String, now: Date = Date()) -> NWConnection? {
            lock.withLock {
                var list = idle[key] ?? []
                defer { idle[key] = list }
                while let last = list.popLast() {
                    if now.timeIntervalSince(last.at) < Self.keepFor, last.conn.state == .ready { return last.conn }
                    last.conn.cancel()
                }
                return nil
            }
        }

        func give(_ key: String, _ c: NWConnection, now: Date = Date()) {
            lock.withLock {
                var list = idle[key] ?? []
                list.append(Idle(conn: c, at: now))
                while list.count > 2 { list.removeFirst().conn.cancel() }
                idle[key] = list
            }
        }
    }

    private final class Session: @unchecked Sendable {
        private let lock = NSLock()
        private var conn: NWConnection?
        private var cancelled = false

        func cancel() { lock.withLock { cancelled = true; conn?.cancel() } }

        func run(request: URLRequest, url: URL, host: String, family: IPFamily, mayReuse: Bool = true) async throws -> (Data, HTTPURLResponse) {
            let key = "\(host)|\(family == .v4 ? "4" : "6")"
            var reused = false
            let c: NWConnection
            if mayReuse, let kept = Pool.shared.take(key) { c = kept; reused = true }
            else {
                let params = NWParameters(tls: NWProtocolTLS.Options(), tcp: NWProtocolTCP.Options())
                if let ip = params.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options { ip.version = family == .v4 ? .v4 : .v6 }
                c = NWConnection(host: NWEndpoint.Host(host), port: 443, using: params)
            }
            let wasCancelled = lock.withLock { () -> Bool in conn = c; return cancelled }
            if wasCancelled { c.cancel(); throw CancellationError() }
            var keep = false
            defer { if !keep { c.cancel() } }
            do {
                if !reused { try await ready(c) }
                try await send(c, try FamilyHTTPS.requestBytes(request, url: url, host: host, keepAlive: true))
                let (raw, reusable) = try await readResponse(c)
                if reused, raw.isEmpty { throw Unusable(why: "the kept connection was closed") }
                let answer = try FamilyHTTPS.parse(raw, url: url)
                if reusable, !lock.withLock({ cancelled }) { Pool.shared.give(key, c); keep = true }
                return answer
            } catch {
                // A kept connection the server had closed fails before any answer: once, on a new connection.
                if reused, !lock.withLock({ cancelled }), !(error is CancellationError) { return try await run(request: request, url: url, host: host, family: family, mayReuse: false) }
                throw error
            }
        }

        private func ready(_ c: NWConnection) async throws {
            try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in
                let once = Once()
                c.stateUpdateHandler = { state in
                    switch state {
                    case .ready: if once.take() { k.resume() }
                    case .failed(let e): if once.take() { k.resume(throwing: e) }
                    case .waiting(let e): if once.take() { k.resume(throwing: e) }          // no IPv4 route: fail now, the normal transport is tried
                    case .cancelled: if once.take() { k.resume(throwing: CancellationError()) }
                    default: break
                    }
                }
                c.start(queue: DispatchQueue(label: "streamsetu.ipv4-https"))
            }
        }

        private func send(_ c: NWConnection, _ data: Data) async throws {
            try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in
                c.send(content: data, completion: .contentProcessed { e in if let e { k.resume(throwing: e) } else { k.resume() } })
            }
        }

        /// Reads one answer: until its headers say it is whole, or (when they cannot say) until the server closes. `reusable` says the connection may carry another call.
        private func readResponse(_ c: NWConnection) async throws -> (Data, reusable: Bool) {
            var all = Data()
            while true {
                let (chunk, done): (Data?, Bool) = try await withCheckedThrowingContinuation { k in
                    c.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, isComplete, error in
                        if let error { k.resume(throwing: error) } else { k.resume(returning: (data, isComplete)) }
                    }
                }
                if let chunk { all.append(chunk) }
                if all.count > FamilyHTTPS.maxBytes { throw Unusable(why: "too large") }
                if let f = FamilyHTTPS.framing(all) { return (Data(all.prefix(f.length)), f.keepAlive && !done) }
                if done { return (all, false) }
            }
        }
    }

    private final class Once: @unchecked Sendable {
        private let lock = NSLock(); private var used = false
        func take() -> Bool { lock.withLock { if used { return false }; used = true; return true } }
    }
}
