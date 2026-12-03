import Foundation

// Verified recording language. MusicBrainz links a recording to the musical work it performs, and a work carries the language of its lyrics. That is the evidence used here: the language of the
// WORK a recording performs. It is not the language of a release (the track list's language) and it is never inferred from a title's writing, a country or a chart.
//
// The answer for one recording is one of: its language(s); instrumental (MusicBrainz's "no linguistic content"); multilingual with no language named; undetermined; no work linked yet; or no
// recording found. Unknown is never turned into English or into the country's main language. Works that disagree are kept side by side and the recording is not classified.

enum ExploreRecordingLanguageKind: String, Codable, Sendable {
    case languages, instrumental, multilingual, undetermined, noWork, noRecording
}

struct ExploreRecordingEvidence: Codable, Equatable, Sendable {
    /// "isrc:<code>" or "mbid:<recording id>".
    var key: String
    var kind: ExploreRecordingLanguageKind
    /// ISO 639-3 codes as MusicBrainz gave them, in its order, once each. Filled only for `.languages`.
    var languages: [String]
    /// The language sets of the works when they disagree (kept, never merged). Empty when there is no disagreement.
    var conflicts: [[String]]
    var source: String
    var sourceVersion: Int
    var verifiedAt: Date
    var expiresAt: Date

    static let sourceName = "musicbrainz-work"
    /// Raised when the way evidence is read or judged changes: every older record is then ignored.
    static let currentVersion = 1

    /// A classification that names a language is believed for long; "no work yet" and "undetermined" are believed briefly, because MusicBrainz is edited by people every day.
    static func lifetime(_ kind: ExploreRecordingLanguageKind) -> TimeInterval {
        switch kind {
        case .languages, .instrumental, .multilingual: return 180 * 86_400
        case .noWork, .noRecording: return 14 * 86_400
        case .undetermined: return 3 * 86_400
        }
    }

    /// True when the record may be used now.
    func isCurrent(now: Date) -> Bool { sourceVersion == Self.currentVersion && expiresAt > now }
    /// True when the language of the recording is established.
    var isVerified: Bool { kind == .languages && !languages.isEmpty }
}

enum ExploreRecordingKey: Hashable, Sendable {
    case isrc(String)
    case mbid(String)

    var cacheKey: String {
        switch self { case .isrc(let c): "isrc:" + c; case .mbid(let m): "mbid:" + m }
    }
    var path: String {
        switch self { case .isrc(let c): "isrc/" + c; case .mbid(let m): "recording/" + m }
    }

    /// The key a track already carries: its ISRC, or a recording id when its source is MusicBrainz-based. Nil when it has neither (its identity must be found first).
    static func known(for t: MusicTrack) -> ExploreRecordingKey? {
        if let isrc = t.isrc?.trimmingCharacters(in: .whitespaces).uppercased(), isrc.count == 12, isrc.allSatisfy({ $0.isLetter || $0.isNumber }) { return .isrc(isrc) }
        if t.providerID == ListenBrainzDiscoveryProvider.id, UUID(uuidString: t.id) != nil { return .mbid(t.id.lowercased()) }
        return nil
    }
}

enum ExploreMusicBrainzLanguage {
    /// The three special codes MusicBrainz uses for a work's language.
    static let instrumentalCode = "zxx", multipleCode = "mul", undeterminedCode = "und"

    /// What the works of one or more recordings say. `recordings` are the objects of an ISRC lookup, or the one object of a recording lookup, both fetched with the work relations.
    static func judge(recordings: [[String: Any]], key: String, now: Date) -> ExploreRecordingEvidence {
        func make(_ kind: ExploreRecordingLanguageKind, _ languages: [String] = [], _ conflicts: [[String]] = []) -> ExploreRecordingEvidence {
            ExploreRecordingEvidence(key: key, kind: kind, languages: languages, conflicts: conflicts, source: ExploreRecordingEvidence.sourceName, sourceVersion: ExploreRecordingEvidence.currentVersion,
                                     verifiedAt: now, expiresAt: now.addingTimeInterval(ExploreRecordingEvidence.lifetime(kind)))
        }
        guard !recordings.isEmpty else { return make(.noRecording) }
        var sets: [[String]] = []
        var anyWork = false
        for rec in recordings {
            for rel in (rec["relations"] as? [[String: Any]]) ?? [] {
                guard let work = rel["work"] as? [String: Any] else { continue }
                anyWork = true
                var langs = (work["languages"] as? [String]) ?? []
                if langs.isEmpty, let one = work["language"] as? String { langs = [one] }
                sets.append(unique(langs.map { $0.lowercased() }))
            }
        }
        guard anyWork else { return make(.noWork) }
        let named = sets.filter { !$0.isEmpty }
        guard !named.isEmpty else { return make(.undetermined) }
        // Special codes: a work with no linguistic content is instrumental; "multiple" names no language; "undetermined" says nothing.
        let real = named.map { $0.filter { ![instrumentalCode, multipleCode, undeterminedCode].contains($0) } }
        let flagged = Set(named.flatMap { $0 })
        let realSets = real.filter { !$0.isEmpty }
        if realSets.isEmpty {
            if flagged.contains(instrumentalCode) && !flagged.contains(multipleCode) { return make(.instrumental) }
            if flagged.contains(multipleCode) { return make(.multilingual) }
            return make(.undetermined)
        }
        // Named languages. Works that name different sets disagree: kept, not merged, and the recording is not classified.
        let first = Set(realSets[0])
        if realSets.allSatisfy({ Set($0) == first }) { return make(.languages, realSets[0]) }
        return make(.undetermined, [], realSets.map { $0 }.reduce(into: [[String]]()) { acc, s in if !acc.contains(s) { acc.append(s) } })
    }

    private static func unique(_ a: [String]) -> [String] { var seen = Set<String>(); return a.filter { seen.insert($0).inserted } }

    /// The app's language for an ISO 639-3 code from MusicBrainz: through the catalogue by code, or by the two-letter form the system knows.
    static func musicLanguage(iso3 code: String) -> MusicLanguage? {
        if let l = MusicLanguage(stated: code) { return l }
        if let alpha2 = Locale.LanguageCode(code).identifier(.alpha2) as String?, alpha2.count == 2, let l = MusicLanguage(stated: alpha2) { return l }
        return nil
    }

    /// The recordings array out of an ISRC lookup (`{"recordings": [...]}`) or a recording lookup (one object).
    static func recordings(in data: Data) -> [[String: Any]]? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        if let rows = obj["recordings"] as? [[String: Any]] { return rows }
        if obj["id"] is String, obj["relations"] != nil || obj["title"] != nil { return [obj] }
        return []
    }
}

/// Finds the ISRC of a song a source listed without one, by an exact match of title and first artist through Deezer's public search. A near match is not accepted: no ISRC is better than the wrong one.
struct ExploreDeezerIdentity: Sendable {
    var transport: any MusicMetadataTransport

    static func normalizeTitle(_ s: String) -> String {
        var t = s
        for (open, close) in [("(", ")"), ("[", "]")] {
            while let a = t.range(of: open), let b = t.range(of: close, range: a.upperBound..<t.endIndex) { t.removeSubrange(a.lowerBound..<b.upperBound) }
        }
        if let dash = t.range(of: " - ") { t = String(t[..<dash.lowerBound]) }
        return ExploreRegionNames.normalize(t)
    }

    /// The code of the exact match, nil when Deezer has no exact match; throws when Deezer could not be asked (a failure or a cancelled task says nothing about the song).
    func isrc(for track: MusicTrack) async throws -> String? {
        guard let artist = track.artists.first?.name, !artist.isEmpty, !track.title.isEmpty, let search = URL(string: "https://api.deezer.com/search/track") else { return nil }
        let q = "artist:\"\(artist.replacingOccurrences(of: "\"", with: ""))\" track:\"\(track.title.replacingOccurrences(of: "\"", with: ""))\""
        let data = try await transport.get(search, query: ["q": q, "limit": "5"], headers: [:])
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let rows = obj["data"] as? [[String: Any]] else { return nil }
        let wantTitle = Self.normalizeTitle(track.title), wantArtist = ExploreRegionNames.normalize(artist)
        for r in rows {
            guard let title = r["title"] as? String, let a = (r["artist"] as? [String: Any])?["name"] as? String, let id = r["id"] as? Int,
                  Self.normalizeTitle(title) == wantTitle, ExploreRegionNames.normalize(a) == wantArtist, let url = URL(string: "https://api.deezer.com/track/\(id)") else { continue }
            let d = try await transport.get(url, query: [:], headers: [:])
            if let t = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], let isrc = t["isrc"] as? String, isrc.count == 12 { return isrc.uppercased() }
        }
        return nil
    }
}

/// Reads and keeps the evidence. One request to MusicBrainz per recording, through the app's shared request governor (MusicBrainz's lane: one at a time, 1.1 s apart), one run per recording however
/// many askers, visible rows first, stoppable at any point, nothing asked while the app may not enrich.
actor ExploreLanguageVerifier {
    private var cache: [String: ExploreRecordingEvidence]
    private var identities: [String: ExploreRecordingKey] = [:]
    private var running: [String: Task<ExploreRecordingEvidence?, Never>] = [:]
    private var failedUntil: [String: Date] = [:]
    private var unsaved = 0
    private let file: URL?
    private let transport: any MusicMetadataTransport
    private let identity: ExploreDeezerIdentity?
    private let allowed: @Sendable () -> Bool
    private let now: @Sendable () -> Date
    /// Asks MusicBrainz are spaced by the governor; this is how long a failed recording is left alone before it is tried again.
    static let failureWait: TimeInterval = 60

    init(transport: any MusicMetadataTransport, identity: ExploreDeezerIdentity? = nil, file: URL? = ExploreLanguageVerifier.defaultFile,
         allowed: @escaping @Sendable () -> Bool = { true }, now: @escaping @Sendable () -> Date = { Date() }) {
        self.transport = transport; self.identity = identity; self.file = file; self.allowed = allowed; self.now = now
        if let file, let data = try? Data(contentsOf: file), let stored = try? JSONDecoder().decode([String: ExploreRecordingEvidence].self, from: data) {
            cache = stored.filter { $0.value.sourceVersion == ExploreRecordingEvidence.currentVersion }
        } else { cache = [:] }
    }

    static var defaultFile: URL? {
        guard !TestIsolation.isIsolated else { return nil }
        return MusicStorage.subfolder("Explore").appendingPathComponent("language-evidence.json")
    }

    // MARK: reading

    func evidence(for key: String) -> ExploreRecordingEvidence? {
        guard let e = cache[key], e.isCurrent(now: now()) else { return nil }
        return e
    }

    /// The evidence for each track that has a known identity (its key is the track's ISRC or recording id, or the one found for it earlier).
    func evidence(for tracks: [MusicTrack]) -> [String: ExploreRecordingEvidence] {
        var out: [String: ExploreRecordingEvidence] = [:]
        for t in tracks {
            guard let key = key(of: t), let e = evidence(for: key.cacheKey) else { continue }
            out[t.uid] = e
        }
        return out
    }

    /// Tracks whose language is still to be checked: no current evidence and not recently failed.
    func unchecked(_ tracks: [MusicTrack]) -> [MusicTrack] {
        let t = now()
        return tracks.filter { track in
            if let key = key(of: track) {
                if evidence(for: key.cacheKey) != nil { return false }
                if let until = failedUntil[key.cacheKey], until > t { return false }
                return true
            }
            // No identity yet: it can be found only when the identity step exists; one that was looked for and not found is not asked again.
            return identity != nil && identities[track.uid] == nil && failedUntil["uid:" + track.uid].map { $0 <= t } ?? (identity != nil)
        }
    }

    private func key(of track: MusicTrack) -> ExploreRecordingKey? { ExploreRecordingKey.known(for: track) ?? identities[track.uid] }

    // MARK: checking

    /// Checks the tracks in the order given (the first are the ones on screen). `progress` is called with how many have been handled. Stops at once when the task is cancelled.
    func verify(_ tracks: [MusicTrack], progress: (@Sendable (Int, Int) -> Void)? = nil) async {
        guard allowed() else { return }
        var done = 0
        for track in tracks {
            if Task.isCancelled { break }
            _ = await check(track)
            done += 1
            progress?(done, tracks.count)
        }
        flush()
    }

    private func check(_ track: MusicTrack) async -> ExploreRecordingEvidence? {
        var key = key(of: track)
        if key == nil, let identity {
            do {
                if let isrc = try await identity.isrc(for: track) { identities[track.uid] = .isrc(isrc); key = .isrc(isrc) }
                else { failedUntil["uid:" + track.uid] = now().addingTimeInterval(7 * 86_400); return nil }   // asked, and Deezer has no exact match: not asked again for a week
            } catch is CancellationError { return nil }
            catch { failedUntil["uid:" + track.uid] = now().addingTimeInterval(Self.failureWait); return nil }   // could not be asked: a minute, then again
        }
        guard let key else { return nil }
        if let e = evidence(for: key.cacheKey) { return e }
        if let until = failedUntil[key.cacheKey], until > now() { return nil }
        // One run per recording however many ask.
        if let existing = running[key.cacheKey] { return await existing.value }
        let transport = self.transport, at = now()
        let task = Task<ExploreRecordingEvidence?, Never> {
            await Self.fetch(key, transport: transport, now: at)
        }
        running[key.cacheKey] = task
        let result = await task.value
        running[key.cacheKey] = nil
        if let result {
            cache[key.cacheKey] = result; unsaved += 1
            if unsaved >= 20 { flush() }
        } else if !Task.isCancelled {
            failedUntil[key.cacheKey] = now().addingTimeInterval(Self.failureWait)
        }
        return result
    }

    /// One governed request, retried once after a short wait for a server that answered 5xx. A recording MusicBrainz does not know is a result (`noRecording`); an unreachable server is not.
    static func fetch(_ key: ExploreRecordingKey, transport: any MusicMetadataTransport, now: Date) async -> ExploreRecordingEvidence? {
        guard let url = URL(string: "https://musicbrainz.org/ws/2/" + key.path) else { return nil }
        for attempt in 0..<2 {
            if Task.isCancelled { return nil }
            do {
                let data = try await transport.get(url, query: ["inc": "work-rels", "fmt": "json"], headers: MusicSourceKit.headers)
                guard let rows = ExploreMusicBrainzLanguage.recordings(in: data) else { return nil }
                return ExploreMusicBrainzLanguage.judge(recordings: rows, key: key.cacheKey, now: now)
            } catch let e as MusicError where e == .notFound {
                return ExploreMusicBrainzLanguage.judge(recordings: [], key: key.cacheKey, now: now)
            } catch is CancellationError { return nil }
            catch {
                if attempt == 0 { try? await Task.sleep(nanoseconds: 1_500_000_000) }
            }
        }
        return nil
    }

    // MARK: corrections and invalidation

    /// Forgets the evidence for a recording (a correction was made, or a person asked).
    func invalidate(_ key: ExploreRecordingKey) { cache[key.cacheKey] = nil; failedUntil[key.cacheKey] = nil; unsaved += 1; flush() }
    func invalidate(track: MusicTrack) { if let k = key(of: track) { invalidate(k) } }

    var count: Int { cache.count }

    func flush() {
        guard unsaved > 0, let file else { unsaved = 0; return }
        unsaved = 0
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(cache) { try? data.write(to: file, options: .atomic) }
    }
}
