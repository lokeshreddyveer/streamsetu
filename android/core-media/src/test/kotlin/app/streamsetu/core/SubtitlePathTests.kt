package app.streamsetu.core

import app.streamsetu.core.playback.MpvEngine
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Test

class SubtitlePathTests {
    @Test fun oneSlashFileUriBecomesAPlainPath() =
        assertEquals("/data/user/0/app/cache/my subs/a.srt", MpvEngine.subtitlePathFor(File("/data/user/0/app/cache/my subs/a.srt").toURI().toString()))

    @Test fun threeSlashFileUriBecomesAPlainPath() =
        assertEquals("/sdcard/Movies/a.srt", MpvEngine.subtitlePathFor("file:///sdcard/Movies/a.srt"))

    @Test fun plainPathsAndNetworkAddressesAreLeftAlone() {
        assertEquals("/sdcard/a.srt", MpvEngine.subtitlePathFor("/sdcard/a.srt"))
        assertEquals("https://example.com/a.srt", MpvEngine.subtitlePathFor("https://example.com/a.srt"))
    }

    @Test fun percentEscapesAreDecoded() =
        assertEquals("/sdcard/Movies/Café 1.srt", MpvEngine.subtitlePathFor("file:///sdcard/Movies/Caf%C3%A9%201.srt"))
}
