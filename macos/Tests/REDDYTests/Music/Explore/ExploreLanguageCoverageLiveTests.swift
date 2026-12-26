import Testing
import Foundation
@testable import REDDY

/// What a language's page holds on live data, for languages drawn from the app's whole registry (STREAMSETU_LIVE_SEED fixes the draw): counts only, never a title or a name.
/// Off unless STREAMSETU_LIVE_EXPLORE is set.
@MainActor @Suite("Explore: language page coverage on live data", .enabled(if: ProcessInfo.processInfo.environment["STREAMSETU_LIVE_EXPLORE"] != nil), .serialized)
struct ExploreLanguageCoverageLiveTests {
    private func script(_ s: String) -> String {
        for u in s.unicodeScalars where u.properties.isAlphabetic {
            switch u.value {
            case 0x0041...0x024F: return "Latin"
            case 0x0370...0x03FF: return "Greek"
            case 0x0400...0x04FF: return "Cyrillic"
            case 0x0590...0x05FF: return "Hebrew"
            case 0x0600...0x06FF, 0x0750...0x077F: return "Arabic"
            case 0x0900...0x097F: return "Devanagari"
            case 0x0980...0x09FF: return "Bengali"
            case 0x0B80...0x0BFF, 0x0C00...0x0C7F, 0x0C80...0x0CFF, 0x0D00...0x0D7F: return "South Indian"
            case 0x0E00...0x0E7F: return "Thai"
            case 0x3040...0x30FF, 0x4E00...0x9FFF: return "CJK"
            case 0xAC00...0xD7AF: return "Hangul"
            default: return "Other"
            }
        }
        return "Latin"
    }

    @Test func coverageByLanguage() async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("covlive-\(UUID().uuidString)", isDirectory: true)
        let suite = "covlive.\(UUID().uuidString)"; let defaults = UserDefaults.test(suiteName: suite)!
        defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
        let hub = MusicHub(directory: root, defaults: defaults)
        for id in [ITunesChartsDiscoveryProvider.id, JioSaavnDiscoveryProvider.id, DeezerDiscoveryProvider.id, ListenBrainzDiscoveryProvider.id, ExploreCapabilityRegistry.spotifyRegistryID] { hub.registry.setEnabled(true, id: id) }
        hub.registry.setEnabled(true, id: "youtube-music")
        hub.registry.setActiveMetadata("youtube-music")
        print("COVER enabled_metadata=\(hub.registry.metadata.map(\.info.id)) active=\(hub.registry.activeMetadata?.info.id ?? "none") searchable=\(hub.registry.searchableMetadata?.info.id ?? "none")")
        // a draw across writing systems: up to two languages per script, then the rest at random
        var rng = SystemRandomNumberGenerator()
        let all = MusicLanguage.pickable.shuffled(using: &rng)
        var perScript: [String: Int] = [:], picked: [MusicLanguage] = []
        for l in all { let sc = script(l.nativeName ?? l.englishName); if perScript[sc, default: 0] < 2 { perScript[sc, default: 0] += 1; picked.append(l) } }
        picked = Array(picked.prefix(3))
        var rows: [String] = []
        for l in picked {
            let m = MusicLanguageModel(language: l)
            let t0 = Date()
            var firstPart: Double?
            let watch = Task { while !Task.isCancelled { if firstPart == nil, !m.data.isEmpty { firstPart = Date().timeIntervalSince(t0) }; try? await Task.sleep(nanoseconds: 100_000_000) } }
            await m.load(hub: hub)
            watch.cancel()
            let d = m.data, total = Date().timeIntervalSince(t0)
            let shelves = MusicLanguageLayout.sections(d).count
            let providers = Dictionary(grouping: (d.songs.map(\.providerID) + d.albums.map(\.providerID) + d.singers.map(\.providerID) + d.playlists.map(\.providerID)), by: { $0 }).mapValues(\.count)
            let songUIDs = d.songs.map(\.uid) + d.newSongs.map(\.uid)
            let dupSongs = songUIDs.count - Set(songUIDs).count
            let albumUIDs = d.albums.map(\.uid) + d.fresh.map(\.uid)
            let dupAlbums = albumUIDs.count - Set(albumUIDs).count
            let cols = ExploreCapabilityRegistry.builtIn(spotifyCountries: []).collections(for: l.rawValue).count
            rows.append("COVER \(script(l.nativeName ?? l.englishName)) shelves=\(shelves) songs=\(d.songs.count) newSongs=\(d.newSongs.count) albums=\(d.albums.count) singers=\(d.singers.count) playlists=\(d.playlists.count) fresh=\(d.fresh.count) films=\(d.films.count) people=\(d.people.count) nativeCollections=\(cols) dupSongs=\(dupSongs) dupAlbums=\(dupAlbums) providers=\(providers) missing=\(d.missing) first=\(firstPart.map { String(format: "%.1f", $0) } ?? "-")s total=\(String(format: "%.1f", total))s")
        }
        rows.forEach { print($0) }
    }
}
