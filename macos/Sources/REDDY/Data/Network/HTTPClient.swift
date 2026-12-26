import Foundation

struct DownloadResult: Sendable {
    let fileURL: URL?
    let status: Int
    let etag: String?
    let lastModified: String?
    let bytes: Int64
    var notModified: Bool { status == 304 }
}

/// Downloads to a temporary file (never into memory), enforces size limits, supports cancellation.
final class HTTPClient: @unchecked Sendable {
    let config: NetworkConfiguration
    let builder: RequestBuilder
    private let lock = NSLock()
    private var _session: URLSession
    private var session: URLSession { lock.withLock { _session } }

    init(config: NetworkConfiguration = .default) {
        self.config = config
        self.builder = RequestBuilder(config: config)
        _session = Self.makeSession(config, proxy: nil)
    }

    private static func makeSession(_ config: NetworkConfiguration, proxy: ProxyConfig?) -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = config.requestTimeout
        c.waitsForConnectivity = false
        c.httpMaximumConnectionsPerHost = 4
        if let dict = proxy?.connectionDictionary { c.connectionProxyDictionary = dict }
        return URLSession(configuration: c)
    }

    /// The proxy the live session sends requests through, for checking that a Settings change really reached the network layer.
    var activeProxyDictionary: [AnyHashable: Any]? { session.configuration.connectionProxyDictionary }

    /// Routes later requests through a proxy (or stops doing so). Requests already running finish as they were.
    func setProxy(_ proxy: ProxyConfig?) {
        let fresh = Self.makeSession(config, proxy: proxy)
        lock.withLock { _session.finishTasksAndInvalidate(); _session = fresh }
    }

    /// The client the whole app uses, set once by the container at start-up, so a service without its own reference to it (subtitles, podcasts, a WebDAV folder) still goes through the proxy
    /// and network settings the person chose. A plain client is only what runs before the container exists, such as in a unit test.
    private static let shared = Locked<HTTPClient>(HTTPClient())
    /// Read and written under a lock: the container replaces it at start-up while background work may already be asking for it.
    static var app: HTTPClient {
        get { shared.value }
        set { shared.value = newValue }
    }

    /// A small request/response through this client's session: the body and the status come back as they are, whatever the status.
    func exchange(_ request: URLRequest, maxBytes: Int = 8_000_000) async throws -> (data: Data, status: Int) {
        let r = try await exchangeWithResponse(request, maxBytes: maxBytes)
        return (r.data, r.response?.statusCode ?? 0)
    }

    /// The same exchange, with the whole response so a caller can read headers (a retry hint, for one).
    func exchangeWithResponse(_ request: URLRequest, maxBytes: Int = 8_000_000) async throws -> (data: Data, response: HTTPURLResponse?) {
        // Read as a stream and stop at the limit, so a hostile server cannot make the app hold more than that; a redirect to another host drops the logins we sent.
        let (bytes, response) = try await session.bytes(for: request, delegate: RedirectCredentialGuard())
        if response.expectedContentLength > Int64(maxBytes) { throw NetworkError.tooLarge(limit: Int64(maxBytes)) }
        var data = Data()
        // Gathered in 16 KB pieces and added to the answer a piece at a time (a byte-by-byte append to `Data` costs a call, a bounds check and a possible regrowth per byte).
        var piece = [UInt8](); piece.reserveCapacity(16_384)
        for try await byte in bytes {
            piece.append(byte)
            if piece.count == 16_384 {
                data.append(contentsOf: piece); piece.removeAll(keepingCapacity: true)
                if data.count > maxBytes { throw NetworkError.tooLarge(limit: Int64(maxBytes)) }
            }
        }
        data.append(contentsOf: piece)
        if data.count > maxBytes { throw NetworkError.tooLarge(limit: Int64(maxBytes)) }
        return (data, response as? HTTPURLResponse)
    }

    /// A streamed response through this client's session: the proxy, secure DNS and the login-dropping redirect guard apply. `allowRedirect` can refuse a
    /// redirect target (a caller's own address policy); a refused redirect is not followed, so the 3xx answer comes back as it is.
    func bytes(_ request: URLRequest, allowRedirect: (@Sendable (URL) -> Bool)? = nil) async throws -> (URLSession.AsyncBytes, URLResponse) {
        try await session.bytes(for: request, delegate: CheckedRedirectGuard(allow: allowRedirect))
    }

    /// A whole response held in memory, for bounded range reads. The size is checked after the read, so callers keep their windows small.
    func fetch(_ request: URLRequest, maxBytes: Int = 8_000_000, allowRedirect: (@Sendable (URL) -> Bool)? = nil) async throws -> (data: Data, response: URLResponse) {
        let (data, response) = try await session.data(for: request, delegate: CheckedRedirectGuard(allow: allowRedirect))
        if data.count > maxBytes { throw NetworkError.tooLarge(limit: Int64(maxBytes)) }
        return (data, response)
    }

    /// A session for a caller that needs delegate callbacks (pause and resume data, progress) but must still follow the person's proxy and DNS settings.
    func makeTransferSession(configuration: URLSessionConfiguration, delegate: URLSessionDelegate?) -> URLSession {
        if let dict = activeProxyDictionary { configuration.connectionProxyDictionary = dict }
        return URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }

    static let tempDirectory: URL = {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("REDDY-downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    func download(_ request: URLRequest, maxBytes: Int64,
                  progress: (@Sendable (Int64, Int64?) -> Void)? = nil) async throws -> DownloadResult {
        let delegate = DownloadDelegate(maxBytes: maxBytes, progress: progress)
        let task = session.downloadTask(with: request)
        task.delegate = delegate
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<DownloadResult, Error>) in
                delegate.continuation = cont
                task.resume()
            }
        } onCancel: { task.cancel() }
    }

    /// Small responses (JSON). Still downloaded to disk first, then mapped.
    func data(_ request: URLRequest, maxBytes: Int64, retry: RetryPolicy = .standard) async throws -> Data {
        let r = try await retry.run { [self] in try await download(request, maxBytes: maxBytes) }
        guard let url = r.fileURL else { throw NetworkError.unreadable }
        defer { try? FileManager.default.removeItem(at: url) }
        return try Data(contentsOf: url, options: .mappedIfSafe)
    }

    func downloadWithRetry(_ request: URLRequest, maxBytes: Int64,
                           progress: (@Sendable (Int64, Int64?) -> Void)? = nil) async throws -> DownloadResult {
        try await RetryPolicy.standard.run { [self] in try await download(request, maxBytes: maxBytes, progress: progress) }
    }
}

/// Per-request delegate for `exchange`: a redirect to another host, port or scheme repeats the request without the logins and keys we set (see RedirectPolicy).
final class RedirectCredentialGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(RedirectPolicy.sanitized(request, after: task.originalRequest ?? request))
    }
}

private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    var continuation: CheckedContinuation<DownloadResult, Error>?
    private let maxBytes: Int64
    private let progress: (@Sendable (Int64, Int64?) -> Void)?
    private var moved: URL?
    private var failure: Error?
    private let lock = NSLock()

    /// A redirect to another host, port or scheme repeats the request without the logins we sent (see RedirectPolicy).
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(RedirectPolicy.sanitized(request, after: task.originalRequest ?? request))
    }

    init(maxBytes: Int64, progress: (@Sendable (Int64, Int64?) -> Void)?) {
        self.maxBytes = maxBytes
        self.progress = progress
    }

    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                    totalBytesWritten written: Int64, totalBytesExpectedToWrite expected: Int64) {
        if written > maxBytes {
            lock.lock(); failure = NetworkError.tooLarge(limit: maxBytes); lock.unlock()
            downloadTask.cancel()
            return
        }
        progress?(written, expected > 0 ? expected : nil)
    }

    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let dest = HTTPClient.tempDirectory.appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.moveItem(at: location, to: dest)
            lock.lock(); moved = dest; lock.unlock()
        } catch {
            lock.lock(); failure = error; lock.unlock()
        }
    }

    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let cont = continuation; continuation = nil
        let file = moved, fail = failure
        lock.unlock()
        guard let cont else { return }

        func cleanup() { if let file { try? FileManager.default.removeItem(at: file) } }
        if let fail { cleanup(); return cont.resume(throwing: fail) }
        if let error { cleanup(); return cont.resume(throwing: NetworkError.from(error)) }
        guard let http = task.response as? HTTPURLResponse else { cleanup(); return cont.resume(throwing: NetworkError.unreadable) }
        if http.statusCode == 304 {
            cleanup()
            return cont.resume(returning: DownloadResult(fileURL: nil, status: 304, etag: http.value(forHTTPHeaderField: "ETag"),
                                                         lastModified: http.value(forHTTPHeaderField: "Last-Modified"), bytes: 0))
        }
        guard (200..<300).contains(http.statusCode) else {
            cleanup()
            let retry = http.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)
            return cont.resume(throwing: NetworkError.http(status: http.statusCode, retryAfter: retry))
        }
        let size = (file.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.size] as? Int64 }) ?? 0
        cont.resume(returning: DownloadResult(fileURL: file, status: http.statusCode, etag: http.value(forHTTPHeaderField: "ETag"),
                                              lastModified: http.value(forHTTPHeaderField: "Last-Modified"), bytes: size))
    }
}

/// The redirect guard with an optional address check on top: a redirect the check refuses is not followed.
final class CheckedRedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let allow: (@Sendable (URL) -> Bool)?
    init(allow: (@Sendable (URL) -> Bool)?) { self.allow = allow }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        if let allow, let u = request.url, !allow(u) { completionHandler(nil); return }
        completionHandler(RedirectPolicy.sanitized(request, after: task.originalRequest ?? request))
    }
}
