import Testing
import Foundation
@testable import REDDY

/// Returning to Home must not rebuild the Discover mix: the page starts from the last one, and a new one is stored only when what it depends on changed.
@MainActor
struct DiscoverCacheTests {
    private func content() -> DiscoverContent { DiscoverContent(hero: nil, shelves: []) }

    @Test func aStoredMixIsKeptUnderItsKey() {
        let key = "src-1-0-profile-false-en-0"
        DiscoverCache.store(mixKey: key, content: content())
        #expect(DiscoverCache.mixKey == key)
        #expect(DiscoverCache.content != nil)
    }

    @Test func aNewKeyDropsTheOldSlideshow() {
        DiscoverCache.store(mixKey: "a", content: content())
        DiscoverCache.storeSlides(key: "slides-a", slides: [])
        DiscoverCache.store(mixKey: "b", content: content())
        #expect(DiscoverCache.slideKey == nil)
        #expect(DiscoverCache.slides.isEmpty)
    }

    @Test func theSameKeyKeepsTheSlideshow() {
        DiscoverCache.store(mixKey: "same", content: content())
        DiscoverCache.storeSlides(key: "slides-same", slides: [])
        DiscoverCache.store(mixKey: "same", content: content())
        #expect(DiscoverCache.slideKey == "slides-same")
    }
}
