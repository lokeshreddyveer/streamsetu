import Foundation

// New releases. Not a chart: nothing here ranks by popularity. Two sources, each said on the page for what it is:
//   - ListenBrainz's fresh releases: worldwide, the last days, with the listens they have had.
//   - MusicBrainz releases, searched by RELEASE date and, when chosen, by release COUNTRY and by RELEASE LANGUAGE.
// A release's language is the language of its title and track titles as MusicBrainz records it. It is not the language of what is sung, and the page words it that way ("tagged <language>").

struct ExploreReleaseList: Equatable, Sendable {
    enum Scope: Equatable, Sendable {
        /// Worldwide, newest first, from ListenBrainz.
        case worldwide
        /// Released in a country (and/or tagged with a release language), from MusicBrainz.
        case search(region: String, languages: [String])
    }
    var scope: Scope
    var providerID: String
    var albums: [MusicAlbum]
    var asOf: Date
}

enum ExploreReleases {
    /// ISO 639-3 code of an app language for the MusicBrainz search; nil when the system knows no code for it.
    static func iso3(for language: MusicLanguage) -> String? {
        guard let code = language.code, !code.isEmpty else { return nil }
        if code.count == 3 { return code }
        let three = Locale.LanguageCode(code).identifier(.alpha3)
        return (three?.isEmpty ?? true) || three == code ? nil : three
    }

    /// The MusicBrainz search for official releases in a date window, optionally of a country and of a release language. Pure.
    static func query(languagesISO3: [String], region: String, from: Date, to: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC")
        var parts = ["date:[\(f.string(from: from)) TO \(f.string(from: to))]", "status:official"]
        if !languagesISO3.isEmpty { parts.insert(languagesISO3.count == 1 ? "lang:" + languagesISO3[0] : "(" + languagesISO3.map { "lang:" + $0 }.joined(separator: " OR ") + ")", at: 0) }
        if !region.isEmpty, region.count == 2, region.allSatisfy({ $0.isLetter && $0.isASCII }) { parts.insert("country:" + region.uppercased(), at: 0) }
        return parts.joined(separator: " AND ")
    }

    /// Releases of a MusicBrainz search, newest first, as albums that open through the ListenBrainz provider (it reads a release by its MusicBrainz id). Pure.
    static func parse(_ data: Data) -> [MusicAlbum] {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let rows = obj["releases"] as? [[String: Any]] else { return [] }
        var seenGroups = Set<String>()
        let albums: [(String, MusicAlbum)] = rows.compactMap { d in
            guard let id = d["id"] as? String, let title = d["title"] as? String, !title.isEmpty else { return nil }
            // One release per release group: the same album is not listed once for each of its editions.
            if let group = (d["release-group"] as? [String: Any])?["id"] as? String, !seenGroups.insert(group).inserted { return nil }
            let credits = (d["artist-credit"] as? [[String: Any]]) ?? []
            let artists = credits.compactMap { c -> MusicArtistRef? in
                guard let name = (c["name"] as? String) ?? ((c["artist"] as? [String: Any])?["name"] as? String) else { return nil }
                return MusicArtistRef(id: ((c["artist"] as? [String: Any])?["id"] as? String) ?? "", name: name)
            }
            let date = d["date"] as? String
            let type = (d["release-group"] as? [String: Any])?["primary-type"] as? String
            let album = MusicAlbum(id: id, providerID: ListenBrainzDiscoveryProvider.id, title: title, artists: artists, thumbnails: [], releaseDate: date, albumType: type)
            return (date ?? "", album)
        }
        return albums.sorted { $0.0 > $1.0 }.map(\.1)
    }

    static func coverURL(_ releaseID: String) -> String { "https://coverartarchive.org/release/\(releaseID)/front-500" }

    /// Releases from ListenBrainz: the last days, with cover art, most listened first (the provider's own mapping).
    static func worldwide(http: MusicHTTP, days: Int = 14) async throws -> [MusicAlbum] {
        let obj = try await http.getObject(ListenBrainzDiscoveryProvider.fresh, query: ["days": String(days)])
        let albums = ListenBrainzDiscoveryProvider.albums(obj)
        if albums.isEmpty { throw MusicError.notFound }
        return albums
    }

    /// Releases of a country and/or release language from MusicBrainz, those with cover art first checked (a release with no art is left out, never shown as a blank square). The art check asks the
    /// Cover Art Archive's small index through its own lane, two at a time.
    static func search(languages: [MusicLanguage], region: String, days: Int = 45, transport: any MusicMetadataTransport, limit: Int = 14, now: Date = Date()) async throws -> [MusicAlbum] {
        // a language the system has no code for cannot be searched; the others still are
        let codes = languages.compactMap { iso3(for: $0) }
        if !languages.isEmpty && codes.isEmpty { throw MusicError.notFound }
        guard !codes.isEmpty || !region.isEmpty, let url = URL(string: "https://musicbrainz.org/ws/2/release") else { throw MusicError.notFound }
        let q = query(languagesISO3: codes, region: region, from: now.addingTimeInterval(-Double(days) * 86_400), to: now)
        let data = try await transport.get(url, query: ["query": q, "limit": "100", "fmt": "json"], headers: MusicSourceKit.headers)
        let candidates = Array(parse(data).prefix(limit * 2))
        if candidates.isEmpty { throw MusicError.notFound }
        var withArt: [Int: MusicAlbum] = [:]
        await withTaskGroup(of: (Int, MusicAlbum?).self) { group in
            var next = 0
            func start() {
                guard next < candidates.count else { return }
                let i = next; next += 1
                let album = candidates[i]
                group.addTask {
                    guard !Task.isCancelled, let index = URL(string: "https://coverartarchive.org/release/\(album.id)") else { return (i, nil) }
                    // The index is small; a 404 means the release has no art.
                    guard let d = try? await transport.get(index, query: [:], headers: [:]), let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
                          let images = obj["images"] as? [[String: Any]], images.contains(where: { ($0["front"] as? Bool) == true }) else { return (i, nil) }
                    var a = album; a.thumbnails = [MusicThumbnail(url: coverURL(album.id), width: 500, height: 500)]
                    return (i, a)
                }
            }
            for _ in 0..<min(2, candidates.count) { start() }
            while let (i, a) = await group.next() {
                if let a { withArt[i] = a }
                if withArt.count < limit { start() }
            }
        }
        let kept = withArt.keys.sorted().compactMap { withArt[$0] }
        if kept.isEmpty { throw MusicError.notFound }
        return Array(kept.prefix(limit))
    }
}
