import Foundation

// What Deezer's own themed mixes ("radios") are about. The mix list, each mix's name, cover and songs come from Deezer; this table only says which genre, mood or activity a named mix is, in the app's one naming
// of it (so Deezer's "Chill Out" and Spotify's "Chill Vibes" are both "Chill"). A decade is read from the name itself ("The '80s", "The 2000s"): no decade is written here. A mix whose name is not here (and not a decade)
// is in no category. Data file, exempt from the literal guard by name.

enum ExploreMixTopics {
    static let table: [String: (kind: ExploreCategoryKind, name: String)] = [
        "chill out": (.mood, "Chill"), "take it easy": (.mood, "Chill"), "zen": (.mood, "Calm"), "cosy fireplace": (.mood, "Calm"), "rainy day": (.mood, "Calm"), "mood boost": (.mood, "Feel good"),
        "sunny wake up": (.mood, "Feel good"), "sad songs": (.mood, "Sad"), "focus": (.mood, "Focus"), "candlelight dinner": (.mood, "Romantic"),
        "work out": (.activity, "Workout"), "party": (.activity, "Party"), "road trip": (.activity, "Road trip"), "coffee lounge": (.activity, "Coffee"),
        "country": (.genre, "Country"), "pop": (.genre, "Pop"), "hip-hop": (.genre, "Hip-hop"), "rap us": (.genre, "Hip-hop"), "old school hip hop": (.genre, "Hip-hop"), "french rap": (.genre, "Hip-hop"),
        "grime": (.genre, "Hip-hop"), "jazz": (.genre, "Jazz"), "vocal jazz": (.genre, "Jazz"), "salsa": (.genre, "Latin"), "reggaeton": (.genre, "Latin"), "bossa nova": (.genre, "Latin"), "samba": (.genre, "Latin"),
        "tango": (.genre, "Latin"), "classical": (.genre, "Classical"), "opera": (.genre, "Classical"), "r&b": (.genre, "R&B"), "old school r&b": (.genre, "R&B"), "soul": (.genre, "Soul"), "motown": (.genre, "Soul"),
        "rock classics": (.genre, "Rock"), "rock & roll": (.genre, "Rock"), "pop rock": (.genre, "Rock"), "hard rock": (.genre, "Rock"), "alternative": (.genre, "Alternative"), "indie": (.genre, "Indie"),
        "deep house": (.genre, "House"), "dance": (.genre, "Dance"), "disco": (.genre, "Disco"), "dubstep": (.genre, "Dubstep"), "techno": (.genre, "Techno"), "minimal": (.genre, "Techno"),
        "electronic": (.genre, "Electronic"), "edm": (.genre, "Electronic"), "electro swing": (.genre, "Electronic"), "blues": (.genre, "Blues"), "reggae": (.genre, "Reggae"), "reggae/dub": (.genre, "Reggae"),
        "folk": (.genre, "Folk"), "funk": (.genre, "Funk"), "ska": (.genre, "Ska"), "gospel": (.genre, "Gospel"), "bollywood": (.genre, "Bollywood"), "sertanejo": (.genre, "Sertanejo"),
    ]

    /// The decade a mix is named for: "The '80s" and "The 2000s" are decades; nothing else is. Nil when the name is not a decade.
    static func decade(of title: String) -> Int? {
        let t = title.trimmingCharacters(in: .whitespaces)
        guard let m = t.firstMatch(of: /^The ['’]?(\d{2,4})s$/), let n = Int(m.1) else { return nil }
        let year = m.1.count == 4 ? n : (n >= 30 ? 1900 + n : 2000 + n)
        return year / 10 * 10
    }

    static func tag(for title: String) -> ExploreCategoryTag? {
        if let d = decade(of: title) { return ExploreCategoryTag(decade: d) }
        let k = title.trimmingCharacters(in: .whitespaces).lowercased()
        return table[k].map { ExploreCategoryTag(kind: $0.kind, name: $0.name) }
    }
}
