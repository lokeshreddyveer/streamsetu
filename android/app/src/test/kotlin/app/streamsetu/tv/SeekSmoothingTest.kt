package app.streamsetu.tv

import app.streamsetu.core.playback.PlaybackError
import app.streamsetu.core.playback.ErrorKind
import app.streamsetu.core.playback.PlaybackState
import app.streamsetu.core.playback.SeekSmoothing
import app.streamsetu.core.playback.SeekSmoothing.Loader
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** Skips that land smoothly: repeated skips add up, the old position is not shown over a landing seek, and the loader does not flash on a skip. */
class SeekSmoothingTest {
    @Test fun repeatedSkipsCountFromTheSeekStillLanding() {
        assertEquals(110_000L, SeekSmoothing.base(100_000, 110_000))
        assertEquals(100_000L, SeekSmoothing.base(100_000, null))
    }

    @Test fun theEnginesPositionTakesOverOnceItHasArrived() {
        assertFalse(SeekSmoothing.arrived(100_000, 110_000))
        assertTrue(SeekSmoothing.arrived(109_600, 110_000))
        assertTrue(SeekSmoothing.arrived(111_000, 110_000))
        assertFalse(SeekSmoothing.arrived(130_000, 110_000))
    }

    @Test fun aSkipShowsNoLoaderUntilItLasts() {
        assertEquals(Loader.AFTER_DELAY, SeekSmoothing.loader(PlaybackState.Playing, PlaybackState.Buffering, false))
        assertEquals(Loader.AFTER_DELAY, SeekSmoothing.loader(PlaybackState.Paused, PlaybackState.Buffering, false))
        assertEquals(Loader.SHOW, SeekSmoothing.loader(PlaybackState.Resolving, PlaybackState.Buffering, true))
        assertEquals(Loader.SHOW, SeekSmoothing.loader(PlaybackState.Playing, PlaybackState.Resolving, false))
        assertEquals(Loader.SHOW, SeekSmoothing.loader(PlaybackState.Buffering, PlaybackState.Retrying(1, 2), false))
        assertEquals(Loader.HIDE, SeekSmoothing.loader(PlaybackState.Buffering, PlaybackState.Playing, true))
        assertEquals(Loader.HIDE, SeekSmoothing.loader(PlaybackState.Buffering, PlaybackState.Failed(PlaybackError(ErrorKind.UNKNOWN, "x")), true))
        assertTrue(SeekSmoothing.LOADER_DELAY_MS in 300..1_500)
    }

    @Test fun mpvPreloadsFilmsAndKeepsWhatWasJustPlayed() {
        val root = generateSequence(File("").absoluteFile) { it.parentFile }.first { File(it, "settings.gradle.kts").exists() }
        val mpv = root.walkTopDown().first { it.name == "MpvEngine.kt" && "/src/main/" in it.path }.readText()
        assertTrue("the seekable cache keeps the played part for a skip back", "\"demuxer-seekable-cache\", if (request.live) \"auto\" else \"yes\"" in mpv)
        assertTrue("demuxer-max-back-bytes" in mpv)
    }

    @Test fun thePlayerScreenUsesTheDelayedLoader() {
        val root = generateSequence(File("").absoluteFile) { it.parentFile }.first { File(it, "settings.gradle.kts").exists() }
        for (name in listOf("PlayerScreen.kt")) {
            val f = root.walkTopDown().first { it.name == name && "/src/main/" in it.path && "/ui/" in it.path }.readText()
            assertTrue(name, "rememberLoaderShown(state)" in f)
        }
    }
}
