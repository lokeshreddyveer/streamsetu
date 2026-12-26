import Testing
import Foundation
@testable import REDDY

@Suite struct DiagnosticsUploaderTests {
    @Test func serverNamesBecomeNumberedLabels() {
        let out = LogMasker.mask([
            "start movie live=false http://provider.example:8080 .mp4 container=mp4",
            "mpv: tcp: Connection to tcp://1455251.2957084701.user-one.com:80 failed: Can't assign requested address",
            "relay on for http://provider.example:8080 .ts -> http://127.0.0.1:55783/raw.ts",
            "classify raw error ... failingHost=user-two.com",
            "mpv: Failed to open http://provider.example:8080/movie/***/***/818590.mkv.",
        ])
        #expect(out[0] == "start movie live=false http://server-1:8080 .mp4 container=mp4")
        #expect(out[1].contains("tcp://server-2:80 failed"))
        #expect(out[2] == "relay on for http://server-1:8080 .ts -> http://127.0.0.1:55783/raw.ts")
        #expect(out[3].hasSuffix("failingHost=server-3"))
        #expect(out[4].contains("http://server-1:8080/movie/***/***/818590.mkv"))
        #expect(!out.joined().contains("provider") && !out.joined().contains("user-one") && !out.joined().contains("user-two"))
    }

    @Test func aLoginInFrontOfTheServerNameDoesNotHideTheServerName() {
        let out = LogMasker.mask(["relay from http://user:pw@secret.example/path failed", "open http://***@secret.example:8080/x", "plain https://other.example/y"])
        #expect(out[0] == "relay from http://server-1/path failed")
        #expect(out[1] == "open http://server-1:8080/x", "the same server keeps the same label")
        #expect(out[2] == "plain https://server-2/y")
        #expect(!out.joined().contains("secret") && !out.joined().contains("pw@"))
    }

    @Test func lineWithoutAServerIsLeftAlone() {
        let line = "10-12 13:49:06.117  AVPlayer ready presentationSize=1920x1080 video=avc1 audio=aac"
        #expect(LogMasker.mask([line]) == [line])
        #expect(LogMasker.mask(["failingHost=-"]) == ["failingHost=-"])
    }

    @Test func sharingIsOffUntilTheyTurnItOn() {
        let d = UserDefaults.test(suiteName: "diag-test-\(UUID().uuidString)")!
        let u = DiagnosticsUploader(defaults: d)
        #expect(!u.isEnabled, "nobody has been asked yet, so nothing is shared")
        u.isEnabled = true
        #expect(u.isEnabled)
        #expect(DiagnosticsUploader(defaults: d).isEnabled)          // the choice is remembered
        u.isEnabled = false
        #expect(!u.isEnabled)
    }

    @Test func aFailedStreamSendsNothingUntilTheyHaveSaidYes() {
        let d = UserDefaults.test(suiteName: "diag-test-\(UUID().uuidString)")!
        DiagnosticsUploader(defaults: d).playbackFailed()
        #expect(d.object(forKey: "diagnostics.lastAuto") == nil, "never asked: nothing is sent and nothing is recorded as sent")
    }

    @Test func theInstallNumberIsRandomAndStaysTheSame() {
        let d = UserDefaults.test(suiteName: "diag-test-\(UUID().uuidString)")!
        let a = DiagnosticsUploader(defaults: d), b = DiagnosticsUploader(defaults: d)
        #expect(a.installID == b.installID && a.installID.count >= 8)
    }

    @Test func aPayloadNeverCarriesPlaylistNamesOrLogins() {
        let d = UserDefaults.test(suiteName: "diag-test-\(UUID().uuidString)")!
        let p = DiagnosticsUploader(defaults: d).payload(trigger: "manual", note: "it fails")
        #expect(Set(p.keys) == ["install_id", "trigger", "platform", "app_version", "build", "os_version", "device", "note", "log"])
        #expect(p["note"] as? String == "it fails")
    }

    @Test func automaticReportsAreSpacedOut() {
        let now = Date()
        #expect(DiagnosticsUploader.mayAutoSend(last: nil, now: now))
        #expect(!DiagnosticsUploader.mayAutoSend(last: now.addingTimeInterval(-3600), now: now))
        #expect(DiagnosticsUploader.mayAutoSend(last: now.addingTimeInterval(-4 * 3600), now: now))
    }

    @Test func theFirstLaunchNoticeIsShownOnce() {
        let d = UserDefaults.test(suiteName: "diag-test-\(UUID().uuidString)")!
        let u = DiagnosticsUploader(defaults: d)
        #expect(!u.noticeShown)
        u.noticeShown = true
        #expect(DiagnosticsUploader(defaults: d).noticeShown)
    }

    @Test func turningItOffStopsAutomaticReports() {
        let d = UserDefaults.test(suiteName: "diag-test-\(UUID().uuidString)")!
        let u = DiagnosticsUploader(defaults: d)
        u.isEnabled = false
        u.playbackFailed()
        #expect(d.object(forKey: "diagnostics.lastAuto") == nil)      // nothing was sent, so nothing was recorded as sent
    }

    // The App Store build of the iPhone and iPad app sends no reports for now; the Mac app is unchanged.

    @Test func aBuildThatCannotSendAsksForNothingAndSendsNothing() async {
        let d = UserDefaults.test(suiteName: "diag-test-\(UUID().uuidString)")!
        let u = DiagnosticsUploader(defaults: d, available: false)
        u.isEnabled = true
        #expect(!u.isEnabled, "the switch cannot be turned on in a build that cannot send")
        #expect(d.object(forKey: "diagnostics.share") == nil, "and the choice is not even saved")
        u.playbackFailed()
        #expect(d.object(forKey: "diagnostics.lastAuto") == nil, "a failed stream sends nothing and records nothing")
        let attempts = DiagnosticsUploader.blockedInTests.value
        let sent = await u.send(trigger: "manual", note: "x")
        #expect(!sent)
        #expect(DiagnosticsUploader.blockedInTests.value == attempts, "no send was attempted, not even one the test guard had to refuse")
    }

    @Test func theMacBuildCanStillSend() {
        #expect(DiagnosticsUploader.availableInThisBuild, "only the App Store build (STREAMSETU_APPSTORE) turns sending off")
        let d = UserDefaults.test(suiteName: "diag-test-\(UUID().uuidString)")!
        let u = DiagnosticsUploader(defaults: d, available: true)
        u.isEnabled = true
        #expect(u.isEnabled)
    }

    @Test func theFirstLaunchQuestionIsNeverAskedInABuildThatCannotSend() {
        #expect(!LoggingNotice.shouldAsk(available: false, alreadyShown: false), "nothing to ask about when the build sends no reports")
        #expect(!LoggingNotice.shouldAsk(available: true, alreadyShown: false), "the Mac build never asks: sharing is off until it is turned on in Settings")
        #expect(!LoggingNotice.shouldAsk(available: true, alreadyShown: true), "and never again")
    }

    @Test func thePrivacyReportOnlyListsTheLogWhereItCanBeSent() {
        var s = PrivacyReport.State()
        s.logSendingAvailable = true
        #expect(PrivacyReport.make(s).sentOut.contains { $0.id == "diag" }, "the Mac report lists the log service")
        s.logSendingAvailable = false
        #expect(!PrivacyReport.make(s).sentOut.contains { $0.id == "diag" }, "the App Store build's report must not claim a log service it does not have")
        #expect(PrivacyReport.make(s).sentOut.contains { $0.id == "provider" }, "the rest of the report is unchanged")
    }

    @Test func theIPhoneManifestDeclaresTheTitleLookups() throws {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }                         // up to the repository root
        let data = try Data(contentsOf: url.appendingPathComponent("ios/StreamSetu/PrivacyInfo.xcprivacy"))
        let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let collected = try #require(plist["NSPrivacyCollectedDataTypes"] as? [[String: Any]])
        #expect(collected.count == 1, "exactly one declared type: the titles and years looked up at the metadata services (App Store answer: Other User Content)")
        let entry = try #require(collected.first)
        #expect(entry["NSPrivacyCollectedDataType"] as? String == "NSPrivacyCollectedDataTypeOtherUserContent")
        #expect(entry["NSPrivacyCollectedDataTypeLinked"] as? Bool == false)
        #expect(entry["NSPrivacyCollectedDataTypeTracking"] as? Bool == false)
        #expect(entry["NSPrivacyCollectedDataTypePurposes"] as? [String] == ["NSPrivacyCollectedDataTypePurposeAppFunctionality"])
        #expect((plist["NSPrivacyTrackingDomains"] as? [Any])?.isEmpty == true, "no tracking domains")
        #expect(plist["NSPrivacyTracking"] as? Bool == false)
    }

    @Test func aTestRunNeverReachesTheRealServerOrTheRealLog() async {
        let before = DiagnosticsUploader.blockedInTests.value
        let sent = await DiagnosticsUploader().send(trigger: "auto")
        #expect(!sent)
        #expect(DiagnosticsUploader.blockedInTests.value == before + 1)
        #expect(PlaybackLog.shared.url.path.hasPrefix(FileManager.default.temporaryDirectory.path))
    }
}
