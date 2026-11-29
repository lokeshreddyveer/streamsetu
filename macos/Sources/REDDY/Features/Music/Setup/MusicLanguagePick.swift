import Foundation

/// Which languages a picker lists: the ones already picked first, then the common ones, or every match for what was typed, or every language the app knows when asked for. Pure.
enum MusicLanguagePick {
    static let commonCount = 36

    static func list(all: [MusicLanguage], selected: Set<String>, query: String, expanded: Bool) -> [MusicLanguage] {
        let q = MusicText.normalize(query)
        let pool = all.filter { $0 != .latin }
        var out: [MusicLanguage] = pool.filter { selected.contains($0.rawValue) }
        var seen = Set(out)
        let rest: [MusicLanguage]
        if !q.isEmpty {
            let named = MusicLanguage(stated: query.trimmingCharacters(in: .whitespaces))          // another name for it ("tagalog", "bangla", "farsi")
            rest = pool.filter { l in l == named || [l.englishName, l.displayName, l.nativeName ?? "", l.rawValue].contains { MusicText.normalize($0).contains(q) } }
        } else if expanded {
            rest = pool
        } else {
            rest = Array(pool.prefix(commonCount))
        }
        for l in rest where seen.insert(l).inserted { out.append(l) }
        // A typed word shows only its matches, picked ones among them: the picked ones that do not match are not in the way.
        if !q.isEmpty { out = out.filter { rest.contains($0) } }
        return out
    }
}
