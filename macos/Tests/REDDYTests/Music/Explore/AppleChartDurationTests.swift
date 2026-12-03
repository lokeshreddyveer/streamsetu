import Foundation
import Testing
@testable import REDDY

private final class LookupStub: MusicHTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [URLRequest] = []
    let body: String, code: Int
    init(body: String, code: Int = 200) { self.body = body; self.code = code }
    var requests: [URLRequest] { lock.withLock { seen } }
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { seen.append(request) }
        guard let url = request.url, let r = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil) else { throw MusicError.network("stub") }
        return (Data(body.utf8), r)
    }
}

struct AppleChartDurationTests {
    private func rows(_ ids: [String]) -> [MusicBrowseItem] {
        ids.map { .track(MusicTrack(id: $0, providerID: "itunes", title: "T\($0)", durationMs: 0, artists: [])) }
    }
    private func durations(_ items: [MusicBrowseItem]) -> [Int64] { items.compactMap { if case .track(let t) = $0 { t.durationMs } else { nil } } }

    @Test func oneLookupGivesEverySongItsStatedLength() async {
        let stub = LookupStub(body: #"{"results":[{"trackId":1,"trackTimeMillis":200000},{"trackId":2,"trackTimeMillis":185000},{"trackId":3,"trackTimeMillis":0}]}"#)
        let out = await ExploreLiveFetcher.withAppleDurations(rows(["1", "2", "3", "4"]), region: "in", http: MusicHTTP(transport: stub))
        #expect(durations(out) == [200_000, 185_000, 0, 0])      // a missing or zero length stays unknown, never guessed
        #expect(stub.requests.count == 1)
        #expect(stub.requests.first?.url?.absoluteString.contains("id=1,2,3,4") == true || stub.requests.first?.url?.absoluteString.contains("id=1%2C2%2C3%2C4") == true)
    }
    @Test func aFailedLookupLeavesTheRowsAsTheyWere() async {
        let out = await ExploreLiveFetcher.withAppleDurations(rows(["1", "2"]), region: "in", http: MusicHTTP(transport: LookupStub(body: "{}", code: 500)))
        #expect(durations(out) == [0, 0])
    }
    @Test func aKnownLengthIsNotAskedForAgain() async {
        let known = MusicBrowseItem.track(MusicTrack(id: "9", providerID: "itunes", title: "K", durationMs: 123_000, artists: []))
        let stub = LookupStub(body: #"{"results":[]}"#)
        let out = await ExploreLiveFetcher.withAppleDurations([known], region: "in", http: MusicHTTP(transport: stub))
        #expect(durations(out) == [123_000])
        #expect(stub.requests.isEmpty)
    }
}
