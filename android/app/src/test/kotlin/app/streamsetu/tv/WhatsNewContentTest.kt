package app.streamsetu.tv

import app.streamsetu.tv.opening.presentation.WhatsNewContent
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** What's New comes from the shared WhatsNew.json ("android" entries), and an update shows everything since the version last opened. */
class WhatsNewContentTest {
    private val json = generateSequence(File("").absoluteFile) { it.parentFile }.first { File(it, "settings.gradle.kts").exists() }
        .resolve("../macos/Resources/WhatsNew.json").readText()

    @Test fun theSharedFileHasAndroidNotes() {
        val list = WhatsNewContent.parse(json)
        assertTrue(list.isNotEmpty() && list.all { it.rows.isNotEmpty() })
        assertEquals(list.map { it.version }, list.map { it.version }.sortedWith { a, b -> WhatsNewContent.compare(b, a) })
    }

    @Test fun anUpdateShowsEverythingSinceTheVersionLastOpened() {
        val icon = WhatsNewContent.icon("sparkles")
        fun r(v: String, t: String) = WhatsNewContent.Release(v, listOf(WhatsNewContent.Row(icon, t, t)))
        val list = listOf(r("0.30.0", "c"), r("0.29.0", "b"), r("0.28.0", "a"))
        assertEquals(listOf("c", "b"), WhatsNewContent.rows(list, "0.28.0", "0.30.0").map { it.title })
        assertEquals(listOf("b"), WhatsNewContent.rows(list, null, "0.29.0").map { it.title })
        assertEquals(listOf("c"), WhatsNewContent.rows(list, "0.30.0", "0.30.0").map { it.title })
        assertTrue(WhatsNewContent.compare("0.30.0", "0.9.0") > 0)
    }
}
