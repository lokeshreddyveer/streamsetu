import XCTest
import Libmpv

/// What the MPVKit build inside the iPhone app can do: its versions, the `deinterlace` setting values and whether the FFmpeg filters the HDR and deinterlace work relies on exist.
/// The media-based checks run only when IOS_MPV_CLIP_DIR points at a folder with the prepared clips; the report goes to IOS_MPV_REPORT.
final class MPVKitCapabilityTests: XCTestCase {
    private func make() -> OpaquePointer {
        let h = mpv_create()!
        for (k, v) in [("vo", "null"), ("ao", "null"), ("audio", "no"), ("terminal", "no"), ("keep-open", "yes"), ("pause", "yes"), ("screenshot-format", "png"), ("screenshot-high-bit-depth", "no"), ("screenshot-sw", "yes")] { mpv_set_option_string(h, k, v) }
        return h
    }
    private func string(_ h: OpaquePointer, _ name: String) -> String? {
        guard let p = mpv_get_property_string(h, name) else { return nil }
        defer { mpv_free(p) }
        return String(cString: p)
    }
    private func command(_ h: OpaquePointer, _ args: [String]) {
        var ptrs: [UnsafeMutablePointer<CChar>?] = args.map { strdup($0) } + [nil]
        defer { ptrs.forEach { free($0) } }
        ptrs.withUnsafeMutableBufferPointer { b in
            b.baseAddress!.withMemoryRebound(to: UnsafePointer<CChar>?.self, capacity: b.count) { _ = mpv_command(h, $0) }
        }
    }
    /// Loads a clip and waits until it shows a picture (true) or the load ends with an error (false).
    private func load(_ h: OpaquePointer, _ path: String, timeout: Double = 20) -> Bool {
        command(h, ["loadfile", path])
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            guard let e = mpv_wait_event(h, 0.2) else { continue }
            if e.pointee.event_id == MPV_EVENT_PLAYBACK_RESTART { return true }
            if e.pointee.event_id == MPV_EVENT_END_FILE { return false }
        }
        return false
    }
    private func shot(_ h: OpaquePointer, to path: String, at seconds: Double) {
        command(h, ["seek", String(seconds), "absolute+exact"])
        let until = Date().addingTimeInterval(1.5); while Date() < until { _ = mpv_wait_event(h, 0.1) }
        command(h, ["screenshot-to-file", path, "video"])
    }

    func testVersionsAndDeinterlaceValues() throws {
        let h = make(); defer { mpv_terminate_destroy(h) }
        XCTAssertGreaterThanOrEqual(mpv_initialize(h), 0)
        var lines = ["mpv-version=\(string(h, "mpv-version") ?? "?")", "ffmpeg-version=\(string(h, "ffmpeg-version") ?? "?")"]
        for v in ["no", "yes", "auto"] { lines.append("deinterlace=\(v) rc=\(mpv_set_property_string(h, "deinterlace", v))") }
        XCTAssertGreaterThanOrEqual(mpv_set_property_string(h, "deinterlace", "auto"), 0, "the bundled mpv must accept deinterlace=auto")
        report(lines)
    }

    func testFiltersAndFrames() throws {
        guard let dir = ProcessInfo.processInfo.environment["IOS_MPV_CLIP_DIR"] else { throw XCTSkip("IOS_MPV_CLIP_DIR not set") }
        var lines: [String] = []
        // 1) the HDR chain the Mac investigation used: does each filter exist in this build?
        for (name, vf) in [("zscale", "lavfi=[zscale=t=linear:npl=203]"), ("tonemap", "lavfi=[format=gbrpf32le,tonemap=tonemap=mobius]"), ("yadif", "lavfi=[yadif=deint=interlaced]"), ("bwdif", "lavfi=[bwdif]")] {
            let h = make(); XCTAssertGreaterThanOrEqual(mpv_initialize(h), 0)
            mpv_set_option_string(h, "vf", vf)
            let ok = load(h, "\(dir)/pq1080p60.mkv", timeout: 15)
            lines.append("filter \(name): \(ok ? "usable" : "NOT usable") (vf=\(vf))"); report([lines.last!])
            mpv_terminate_destroy(h)
        }
        // 2) frames for the comb measurement: interlaced clip with no / yes / auto
        for mode in ["no", "yes", "auto"] {
            let h = make(); mpv_set_option_string(h, "deinterlace", mode); XCTAssertGreaterThanOrEqual(mpv_initialize(h), 0)
            let ok = load(h, "\(dir)/i1080_tff.mp4")
            let png = NSTemporaryDirectory() + "ios-i1080-\(mode).png"
            if ok { shot(h, to: png, at: 2.0) }
            report(["deinterlace \(mode): load \(ok ? "ok" : "FAILED") hwdec-current=\(string(h, "hwdec-current") ?? "?") fps=\(string(h, "estimated-vf-fps") ?? "?") frame=\(png) exists=\(FileManager.default.fileExists(atPath: png))"])
            mpv_terminate_destroy(h)
        }
    }

    private func report(_ lines: [String]) {
        let text = lines.joined(separator: "\n") + "\n"
        print(text)
        if let out = ProcessInfo.processInfo.environment["IOS_MPV_REPORT"] {
            let url = URL(fileURLWithPath: out)
            let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            try? (old + text).write(to: url, atomically: true, encoding: .utf8)
        }
    }
}
