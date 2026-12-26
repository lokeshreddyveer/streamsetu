import Testing
import Foundation
@testable import REDDY

/// Skips that land smoothly: preloading for films, jumps served from memory, the shown position during a seek, and when the loader appears.
@Suite("Player: smooth seeking")
struct SeekSmoothnessTests {
    @Test func aFilmPreloadsAheadAndKeepsWhatWasJustPlayed() {
        var c = MPVConfiguration()
        c.isLive = false; c.cacheSeconds = BufferingMode.automatic.mpvCacheSeconds
        let o = Dictionary(c.options.map { ($0.0, $0.1) }, uniquingKeysWith: { _, b in b })   // the last value is the one mpv keeps
        #expect(o["demuxer-seekable-cache"] == "yes", "without it mpv drops what was played and a skip back goes to the network")
        #expect(o["demuxer-max-back-bytes"] == MPVConfiguration.onDemandBehindBytes && o["demuxer-max-bytes"] == MPVConfiguration.onDemandAheadBytes)
        #expect(Int(o["cache-secs"] ?? "") ?? 0 >= 120 && Int(o["demuxer-readahead-secs"] ?? "") ?? 0 >= 120)
        c.cacheSeconds = 300
        let big = Dictionary(c.options.map { ($0.0, $0.1) }, uniquingKeysWith: { _, b in b })
        #expect(big["cache-secs"] == "300", "a larger chosen buffer is kept")
    }

    @Test func aLiveStreamKeepsItsOwnBuffer() {
        var c = MPVConfiguration()
        c.isLive = true; c.liveRewind = false
        let o = Dictionary(c.options.map { ($0.0, $0.1) }, uniquingKeysWith: { _, b in b })
        #expect(o["demuxer-seekable-cache"] == nil && o["demuxer-max-back-bytes"] == nil)
    }

    @Test func theHeldRangesAreReadFromMpvsCacheState() {
        let json = #"{"seekable-ranges":[{"start":0.0,"end":95.5},{"start":300,"end":420}],"cache-end":420}"#
        #expect(MPVCacheRanges.ranges(json: json) == [0.0...95.5, 300.0...420.0])
        #expect(MPVCacheRanges.contains(50, rangesJSON: json) && MPVCacheRanges.contains(310, rangesJSON: json))
        #expect(!MPVCacheRanges.contains(150, rangesJSON: json), "between the held ranges is a real wait")
        #expect(!MPVCacheRanges.contains(95.4, rangesJSON: json), "the very end of a range is not enough to play from")
        #expect(MPVCacheRanges.ranges(json: nil).isEmpty && MPVCacheRanges.ranges(json: "nonsense").isEmpty && !MPVCacheRanges.contains(1, rangesJSON: nil))
    }

    @Test func repeatedSkipsCountFromTheSeekStillLanding() {
        #expect(SeekSmoothing.base(position: 100, pendingTarget: 110) == 110, "a second +10 goes to 120, not to 110 again")
        #expect(SeekSmoothing.base(position: 100, pendingTarget: nil) == 100)
    }

    @Test func theEnginesPositionTakesOverOnceItHasArrived() {
        #expect(!SeekSmoothing.arrived(reported: 100, target: 110), "the old place is not shown over the target")
        #expect(SeekSmoothing.arrived(reported: 109.6, target: 110) && SeekSmoothing.arrived(reported: 111, target: 110))
        #expect(!SeekSmoothing.arrived(reported: 130, target: 110))
    }

    @Test func aShortWaitShowsNoLoaderUntilItLasts() {
        #expect(PlayerLoaderTiming.next(from: .playing, to: .seeking, shown: false) == .after)
        #expect(PlayerLoaderTiming.next(from: .seeking, to: .buffering, shown: false) == .after)
        #expect(PlayerLoaderTiming.next(from: .seeking, to: .buffering, shown: true) == .show, "a long seek that is still waiting keeps its loader")
        #expect(PlayerLoaderTiming.next(from: .preparing, to: .buffering, shown: false) == .show, "starting a title never blinks the loader off")
        #expect(PlayerLoaderTiming.next(from: .buffering, to: .playing, shown: true) == .hide)
        #expect(PlayerLoaderTiming.delayNanoseconds >= 300_000_000 && PlayerLoaderTiming.delayNanoseconds <= 1_500_000_000)
    }
}
