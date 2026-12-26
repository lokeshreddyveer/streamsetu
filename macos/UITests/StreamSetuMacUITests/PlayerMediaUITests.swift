import XCTest

/// Player checks with long local clips: the subtitle menus and file dialog, and long playback runs. Needs the media folder from the runner script.
final class PlayerMediaUITests: MacUITestCase {
    var subsDir: String { Self.env["STREAMSETU_UITEST_SUBS"] ?? "" }

    func dump(_ name: String) { attachText(app.debugDescription, "tree-\(name).txt"); attachShot(name) }
    func shot(_ name: String) {
        let w = app.windows.firstMatch
        if w.exists { let a = XCTAttachment(screenshot: w.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a) }
    }

    func play(_ channel: String) {
        openTab("Live TV")
        need(app.buttons[channel].firstMatch, "channel \(channel)").doubleClick()
        need(app.menuButtons["Subtitles"].firstMatch, "player controls")
        // the native engine is the default for these clips; the subtitle and deinterlace work is the MPV engine's, so switch to it
        app.windows.firstMatch.hover()
        let engine = app.menuButtons.matching(identifier: "cpu").firstMatch
        need(engine, "engine menu").click()
        need(app.menuItems["MPV"].firstMatch, "MPV engine item").click()
        var ready = false
        for _ in 0..<15 {
            sleep(2); subtitleMenu()
            if app.menuItems["Load Subtitle File…"].firstMatch.waitForExistence(timeout: 2) { ready = true; app.typeKey(.escape, modifierFlags: []); break }
            app.typeKey(.escape, modifierFlags: [])
        }
        XCTAssertTrue(ready, "MPV engine never became ready for \(channel)")
        sleep(2)
    }

    func subtitleMenu() { app.windows.firstMatch.hover(); need(app.menuButtons["Subtitles"].firstMatch, "subtitle chip").click() }

    /// Opens the file dialog from the Subtitles menu and picks `path`.
    func loadSubtitle(_ path: String) {
        subtitleMenu()
        need(app.menuItems["Load Subtitle File…"].firstMatch, "Load Subtitle File item").click()
        let panel = app.dialogs.firstMatch.exists ? app.dialogs.firstMatch : app.sheets.firstMatch
        need(panel, "file dialog", timeout: 10)
        app.typeKey("g", modifierFlags: [.command, .shift]); sleep(1)
        app.typeText(path); sleep(1)
        app.typeKey(.return, modifierFlags: []); sleep(1)
        // the first Return takes the typed path; a second one opens the file, but only while the dialog is still there (otherwise it would reach the player)
        if app.dialogs.firstMatch.exists || app.sheets.firstMatch.exists { app.typeKey(.return, modifierFlags: []) }
        sleep(2)
    }

    func menuTitles() -> [String] {
        subtitleMenu(); sleep(1)
        let t = app.menuButtons["Subtitles"].descendants(matching: .menuItem).allElementsBoundByIndex.map { $0.title }.filter { !$0.isEmpty }
        app.typeKey(.escape, modifierFlags: [])
        return t
    }

    // U1 encodings: each prepared file, as picked from the real dialog
    func testU1_EncodingFiles() {
        play("Alpha News")
        shot("u1-0-before")
        for name in ["cp1251", "cp1253", "cp1250", "cp1252", "cp1256", "big5", "gbk", "shiftjis", "euckr", "utf8bom", "utf16bom", "utf16nobom"] {
            loadSubtitle("\(subsDir)/\(name).srt")
            shot("u1-\(name)")
            attachText(menuTitles().joined(separator: "\n"), "u1-\(name)-menu.txt")
        }
    }

    // U1b switching the encoding by hand on a Windows-1251 file, then back to Automatic
    func testU1b_EncodingSwitch() {
        play("Alpha News")
        loadSubtitle("\(subsDir)/cp1251.srt"); shot("u1b-1-auto")
        subtitleMenu()
        let enc = app.menuItems.matching(NSPredicate(format: "title BEGINSWITH 'Text Encoding'")).firstMatch
        need(enc, "Text Encoding item").click()
        sleep(1); attachText(app.menuItems.allElementsBoundByIndex.map { $0.title }.joined(separator: "\n"), "u1b-encoding-submenu.txt")
        let w1252 = app.menuItems["Western (Windows 1252)"].firstMatch
        if w1252.waitForExistence(timeout: 3) { w1252.click() } else { app.typeKey(.escape, modifierFlags: []); XCTFail("no Windows 1252 entry (see u1b-encoding-submenu.txt)") }
        sleep(2); shot("u1b-2-as-1252")
        subtitleMenu()
        need(app.menuItems.matching(NSPredicate(format: "title BEGINSWITH 'Text Encoding'")).firstMatch, "Text Encoding item again").click()
        sleep(1)
        need(app.menuItems["Automatic"].firstMatch, "Automatic").click()
        sleep(2); shot("u1b-3-back-to-auto")
    }

    // U2 a file over the limit is refused with a message and playback goes on; a 10 MB UTF-16 file still loads
    func testU2_OversizedAndBig() {
        play("Alpha News")
        loadSubtitle("\(subsDir)/oversize33.srt"); sleep(3)
        shot("u2-1-after-oversize")
        let alert = app.dialogs.firstMatch.exists ? app.dialogs.firstMatch : app.sheets.firstMatch
        attachText(app.debugDescription, "u2-tree.txt")
        if alert.waitForExistence(timeout: 5) { shot("u2-2-alert"); attachText(alert.debugDescription, "u2-alert.txt"); alert.buttons.firstMatch.click() }
        else { XCTFail("no alert for the oversized file") }
        sleep(1); assertAlive("oversized subtitle")
        loadSubtitle("\(subsDir)/big10-utf16.srt"); sleep(4)
        shot("u2-3-big10"); assertAlive("10 MB subtitle")
    }

    // U5 long playback runs for pacing; the shell reads the drop counter and CPU while this runs
    func testU5_Pacing() {
        for ch in ["Interlaced 1080i", "Progressive 1080p60"] {
            play(ch)
            for i in 0..<6 { sleep(10); shot("u5-\(ch)-\(i)") }
            attachText("\(ch) done", "u5-\(ch).txt")
        }
    }
}
