import Testing
import Foundation
@testable import REDDY

/// Live (network) coverage report for Section 1.2. Runs only with EXPLORE_COLLECTIONS_LIVE=<output file>; it writes a table and checks the identity and duplication rules on real answers.
@Suite("Explore: collections live coverage", .serialized)
struct ExploreCollectionsLiveTests {
    @Test func coverageOfTheApprovedLanguagesAndDuplicationAcrossShelves() async throws {
        guard let out = ProcessInfo.processInfo.environment["EXPLORE_COLLECTIONS_LIVE"], !out.isEmpty else { return }
        let loader = ExploreLiveCollectionLoader(registry: .builtIn(), fetcher: ExploreLiveFetcher())
        let all = try await loader.directory()
        var lines = ["# Section 1.2 live coverage (\(Date()))", "", "Collections: \(all.count). By shelf: " + ExploreCollectionShelf.allCases.map { s in "\(s.rawValue) \(all.filter { $0.shelf == s }.count)" }.joined(separator: ", "), ""]
        // identity
        let ids = all.map(\.id)
        lines.append("Unique ids: \(Set(ids).count) of \(ids.count)")
        #expect(Set(ids).count == ids.count)
        // languages
        lines += ["", "| Language | Collections | Sources and evidence | Songs | Playlists (unique) |", "|---|---|---|---|---|"]
        var playlistOwners: [String: Set<String>] = [:]
        for l in ExploreScope.languages {
            let cs = all.filter { $0.languageRaw == l.rawValue }
            var songs = 0, lists = Set<String>()
            var sources: [String] = []
            for c in cs {
                sources.append("\(c.providerName) / \(c.evidence.rawValue) / \(c.shelf.rawValue)")
                if let items = try? await loader.items(of: c) {
                    for i in items { switch i { case .track: songs += 1; case .playlist(let p): lists.insert(p.uid); playlistOwners[p.uid, default: []].insert(c.id.raw); default: break } }
                }
            }
            lines.append("| \(l.displayName) (\(l.rawValue)) | \(cs.count) | \(sources.joined(separator: "; ").isEmpty ? "none" : sources.joined(separator: "; ")) | \(songs) | \(lists.count) |")
        }
        // duplication: every playlist of every collection of the playlists shelf, by owner
        var owners: [String: [String]] = [:]
        for c in all where c.shelf == .playlists { for case .playlist(let p)? in (c.inlineItems ?? []).map({ Optional($0) }) { owners[p.uid, default: []].append(c.title + " (" + c.providerName + ")") } }
        let multi = owners.filter { $0.value.count > 1 }
        let sameProvider = multi.filter { Set($0.value.map { $0.split(separator: "(").last ?? "" }).count == 1 }
        lines += ["", "Playlists in the playlists shelf: \(owners.count). In more than one collection: \(multi.count) (of which within one provider: \(sameProvider.count))"]
        for (k, v) in multi.sorted(by: { $0.key < $1.key }).prefix(10) { lines.append("- \(k): \(v.joined(separator: " | "))") }
        #expect(sameProvider.isEmpty, "a provider's playlist is placed once")
        // artist collections (Popular artists, Emerging artists): content depth and ranks
        lines += ["", "| Artist collection | Shelf | Evidence | Ranked | Artists |", "|---|---|---|---|---|"]
        for c in all where c.contentTypes == [.artists] {
            let n = (try? await loader.items(of: c))?.count ?? 0
            lines.append("| \(c.title) (\(c.providerName)) | \(c.shelf.rawValue) | \(c.evidence.rawValue) | \(c.isRanked) | \(n) |")
            if c.category == .topArtists || c.category == .mostListened || c.category == .emerging { #expect(n > 0, "\(c.title) has content") }
        }
        // 1.4: release, independent and community collections: what each holds
        for shelf in [ExploreCollectionShelf.newReleases, .independent, .community] {
            lines += ["", "## \(shelf.rawValue)", "", "| Collection | Category | Evidence | Types | Items | Also in |", "|---|---|---|---|---|---|"]
            for c in all where c.shelf == shelf || c.alsoIn.contains(shelf) {
                var n = c.inlineItems?.count
                if n == nil { n = (try? await loader.items(of: c))?.count }
                lines.append("| \(c.title) | \(c.category.rawValue) | \(c.evidence.rawValue) | \(c.contentTypes.map(\.rawValue).joined(separator: ",")) | \(n ?? 0) | \(c.alsoIn.map(\.rawValue).joined(separator: ",")) |")
            }
        }
        try lines.joined(separator: "\n").write(toFile: out, atomically: true, encoding: .utf8)
    }
}
