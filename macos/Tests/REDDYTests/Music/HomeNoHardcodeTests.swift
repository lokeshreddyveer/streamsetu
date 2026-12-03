import Testing
import Foundation
@testable import REDDY

/// Listen Now works for any language, region, artist and album: its code must not name one. This test reads the source of Listen Now and everything it loads and fails when a language, a country or a
/// source id appears as a literal anywhere but the few places that are allowed on purpose (each listed, with why). A new literal fails here and has to be argued for.
@Suite("Listen Now: nothing is hardcoded to a language, a region or an artist")
struct HomeNoHardcodeTests {
    private static let root: URL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/REDDY")

    /// The folders of Listen Now and of what it loads for its rows.
    private static let folders = ["Services/Music/Explore", "Features/Music/Explore", "Services/Music/Home", "Features/Music/Home", "Services/Music/Discovery/Language", "Services/Music/Discovery/Artist",
                                  "Services/Music/Refresh", "Services/Music/Graph/Fill", "Features/Music/Graph/Fill"]

    private struct Hit: CustomStringConvertible { var kind: String; var file: String; var line: Int; var text: String; var description: String { "\(kind) \(file):\(line) \(text)" } }

    private static func sources() -> [(path: String, lines: [String])] {
        var out: [(String, [String])] = []
        for f in folders {
            guard let walker = FileManager.default.enumerator(at: root.appendingPathComponent(f), includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in walker where url.pathExtension == "swift" {
                let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
                out.append((url.path.replacingOccurrences(of: root.path + "/", with: ""), text.components(separatedBy: "\n")))
            }
        }
        return out
    }

    /// Code with its trailing // comment and string-free doc lines removed (a comment may name anything).
    private static func code(_ line: String) -> String {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("//") || t.hasPrefix("*") || t.hasPrefix("/*") { return "" }
        if let r = line.range(of: " //") { return String(line[..<r.lowerBound]) }
        return line
    }

    private static func hits(_ regex: String, kind: String) -> [Hit] {
        guard let re = try? NSRegularExpression(pattern: regex) else { return [] }
        var out: [Hit] = []
        for (path, lines) in sources() {
            for (i, raw) in lines.enumerated() {
                let c = code(raw)
                let ns = c as NSString
                for m in re.matches(in: c, range: NSRange(location: 0, length: ns.length)) { out.append(Hit(kind: kind, file: path, line: i + 1, text: ns.substring(with: m.range))) }
            }
        }
        return out
    }

    private static let languageNames = "telugu|tamil|hindi|kannada|malayalam|bengali|punjabi|marathi|gujarati|english|spanish|korean|japanese|arabic|french|german|urdu|portuguese|russian|italian|turkish|swahili"

    @Test func noLanguageIsNamedInAStringExceptTheSpotifyListTable() {
        // The one place: the table of Spotify's own "Latest <language>" list ids. Which list is which language is data (a list id cannot be derived), and the same file reads an override file for any other language.
        let allowed: [(file: String, text: String)] = ["telugu", "tamil", "kannada", "marathi", "hindi", "punjabi", "malayalam"].map { ("Services/Music/Discovery/Language/MusicSpotifyEditorial.swift", "\"" + $0 + "\"") }
        let found = Self.hits("\"(\(Self.languageNames))\"", kind: "language-string").filter { h in !allowed.contains { $0.file == h.file && $0.text == h.text } }
        #expect(found.isEmpty, "a language named in a string: \(found.map(\.description))")
    }

    @Test func noLanguageIsNamedAsAMemberExceptTheScriptMarkerAndTheDefaultWording() {
        // `.latin` is "written in Latin letters" (a script, not a language: nothing can tell those languages apart by writing); `.english` is the default wording table of the engine, not a choice of language.
        let found = Self.hits("\\.(telugu|tamil|hindi|kannada|malayalam|bengali|punjabi|marathi|gujarati|spanish|korean|japanese|arabic)\\b", kind: "language-member")
        #expect(found.isEmpty, "a language named in code: \(found.map(\.description))")
    }

    @Test func noCountryOrRegionIsNamedInACodeLiteral() {
        // The Spotify chart table, the region-alias table and the approved Explore scope table are data (a playlist id per country, replaceable by a file); the one country JioSaavn's service is made for is a named constant.
        let found = Self.hits("\"(IN|US|GB|DE|FR|JP|KR|BR|in|us|gb|de|fr|jp|kr|br|pk|bd|lk|np|bt)\"", kind: "country")
            .filter { $0.file != "Services/Music/Explore/ExploreSpotifyCharts.swift" && $0.file != "Services/Music/Explore/ExploreSpotifyEditorial.swift" && $0.file != "Services/Music/Explore/ExploreSpecialty.swift" && $0.file != "Services/Music/Explore/ExploreRegionAliases.swift" && $0.file != "Services/Music/Explore/ExploreScope.swift" && !($0.file == "Services/Music/Explore/ExploreCapabilities.swift" && $0.text == "\"in\"") }
        #expect(found.isEmpty, "a country in a literal: \(found.map(\.description))")
    }

    @Test func aSourceIsNamedOnlyWhereItsIdIsDefinedOrLabelled() {
        // The ids of the built-in sources as constants (the hub's table of which switch feeds which dated feed), the label a dated release carries for the scoreboard, and the key of a refresh report step.
        let allowed: [(file: String, lines: ClosedRange<Int>)] = [
            ("Services/Music/Discovery/Language/MusicLanguageHub.swift", 70...95),          // jioIDs, listenBrainzIDs, appleIDs, spotifyIDs
            ("Services/Music/Discovery/Language/MusicNewReleases.swift", 1...500),         // Release.source labels
            ("Services/Music/Explore/ExploreCapabilities.swift", 1...400),                   // the ids the Explore capability table is built from
            ("Services/Music/Refresh/MusicRefreshScheduler.swift", 60...120)]               // report step keys
        let found = Self.hits("\"(itunes|jiosaavn|spotify|ytmusic|youtube-music|audius|listenbrainz|soundcloud|deezer|discover-[a-z-]+)\"", kind: "source-id")
            .filter { h in !allowed.contains { $0.file == h.file && $0.lines.contains(h.line) } }
        #expect(found.isEmpty, "a source named in logic (use its id constant): \(found.map(\.description))")
    }

    @Test func noArtistAlbumOrFilmIsNamedInTheEngine() {
        // Names that would only be there to make one listener's page work. The engine, the loaders and the views name no one: every artist, album and film comes from the person's plays or a source.
        let found = Self.hits("\"(Arijit Singh|Anirudh|A\\. ?R\\. ?Rahman|Taylor Swift|Sid Sriram|Ilaiyaraaja|Shreya Ghoshal|BTS|Coldplay)\"", kind: "artist")
        #expect(found.isEmpty, "a name in code: \(found.map(\.description))")
    }

    @Test func theScanReallyReadsTheSource() {
        let s = Self.sources()
        #expect(s.count > 40, "only \(s.count) files read: the path to the source is wrong, so every check above passed on nothing")
        #expect(s.contains { $0.path.hasSuffix("HomeEngine.swift") } && s.contains { $0.path.hasSuffix("MusicHomeSignalLoader.swift") })
    }
}
