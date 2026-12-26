import Testing
import Foundation
@testable import REDDY

@Suite("Explore: pinned countries and languages")
struct ExplorePinsTests {
    private func defaults() -> UserDefaults { UserDefaults.test(suiteName: "explore.pins.\(UUID().uuidString)")! }

    @Test func pinningKeepsTheOrderAndUnpinningRemoves() {
        var p = ExplorePins()
        let first = p.toggle(region: "in"), second = p.toggle(region: "US"), third = p.toggle(region: "gb")
        #expect(first && second && third)
        #expect(p.regions == ["in", "us", "gb"])
        #expect(p.isPinned(region: "US") && p.isPinned(region: "us"))
        let removed = p.toggle(region: "us")
        #expect(removed)
        #expect(p.regions == ["in", "gb"] && !p.isPinned(region: "us"))
    }

    @Test func aValueThatIsNotACountryOrALanguageIsNotPinned() {
        var p = ExplorePins()
        for bad in ["usa", "", "1x", "i"] { let pinned = p.toggle(region: bad); #expect(!pinned, "\(bad)") }
        let ghost = p.toggle(language: "not-a-language")
        #expect(!ghost)
        #expect(p.regions.isEmpty && p.languages.isEmpty)
    }

    @Test func thereIsALimitAndAPinnedOneCanStillBeRemovedWhenFull() {
        var p = ExplorePins()
        let countries = MusicDiscoveryRegion.supported.map(\.code).prefix(ExplorePins.limit + 3)
        for c in countries { _ = p.toggle(region: c) }
        #expect(p.regions.count == ExplorePins.limit)
        let extra = p.toggle(region: countries.last!)
        #expect(!extra, "a full list takes no more")
        let freed = p.toggle(region: p.regions[0])
        #expect(freed && p.regions.count == ExplorePins.limit - 1)
        let langs = MusicLanguage.pickable.map(\.rawValue).prefix(ExplorePins.limit + 2)
        for l in langs { _ = p.toggle(language: l) }
        #expect(p.languages.count == ExplorePins.limit)
    }

    @Test func pinsAreKeptInTheSettingsAndComeBack() {
        let d = defaults()
        let store = ExplorePinStore(defaults: d)
        #expect(store.load() == ExplorePins(), "nothing saved: nothing pinned")
        var p = ExplorePins(); _ = p.toggle(region: "in"); _ = p.toggle(language: "telugu")
        store.save(p)
        #expect(ExplorePinStore(defaults: d).load() == p)
    }

    @Test func damagedOrStaleSavedPinsAreCleanedNotTrusted() {
        let d = defaults()
        d.set(Data("not json".utf8), forKey: ExplorePinStore.key)
        #expect(ExplorePinStore(defaults: d).load() == ExplorePins())
        let stale = Data(#"{"regions":["IN","in","zzzz","gb"],"languages":["telugu","ghost","telugu"]}"#.utf8)
        d.set(stale, forKey: ExplorePinStore.key)
        let loaded = ExplorePinStore(defaults: d).load()
        #expect(loaded.regions == ["in", "gb"] && loaded.languages == ["telugu"])
    }
}
