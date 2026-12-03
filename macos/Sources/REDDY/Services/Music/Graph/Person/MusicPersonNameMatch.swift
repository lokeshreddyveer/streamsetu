import Foundation

/// Which provider artist, if any, a person known only by name may be played as. Two different artists can share a name, so a name never decides alone: the artist has to be known for songs the graph
/// itself credits to this person, and an ambiguous answer (two artists of the name both confirmed, or none confirmed) is no answer.
enum MusicPersonNameMatch {
    static let maxCandidates = 4
    static let maxKnown = 60

    struct Candidate: Sendable {
        var providerID: String
        var artistID: String
        var tracks: [MusicTrack]
    }

    /// A title folded for comparison: letters and digits only, lower case, without a bracketed version note ("Song (Remastered 2011)").
    static func fold(_ title: String) -> String {
        var t = title
        for (open, close) in [("(", ")"), ("[", "]")] {
            while let a = t.range(of: open), let b = t.range(of: close, range: a.upperBound..<t.endIndex) { t.removeSubrange(a.lowerBound..<b.upperBound) }
        }
        return MusicGraphText.latin(t).unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined().lowercased()
    }

    /// The one candidate whose top tracks include a title the graph credits to the person; nil when none does, or when more than one does.
    static func choose(_ candidates: [Candidate], knownTitles: Set<String>) -> Candidate? {
        guard !knownTitles.isEmpty else { return nil }
        let confirmed = candidates.filter { c in c.tracks.contains { knownTitles.contains(fold($0.title)) } }
        return confirmed.count == 1 ? confirmed[0] : nil
    }
}
