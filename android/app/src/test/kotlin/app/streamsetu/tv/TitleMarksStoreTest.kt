package app.streamsetu.tv

import androidx.compose.runtime.snapshots.Snapshot
import app.streamsetu.tv.ui.components.TitleMarksStore
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** One state per title for the resume bar and the watched tick: a change reaches that title's posters only, and the values follow the database flows. */
class TitleMarksStoreTest {
    @Test fun aResumePointChangeWritesOnlyThatTitle() {
        val store = TitleMarksStore()
        store.applyProgress(mapOf("a" to 0.1f, "b" to 0.2f))
        assertEquals(0.1f, store.progress("a"))
        assertEquals(0.2f, store.progress("b"))
        val written = mutableSetOf<Any>()
        val handle = Snapshot.registerApplyObserver { changed, _ -> written.addAll(changed) }
        try {
            store.applyProgress(mapOf("a" to 0.3f, "b" to 0.2f))
            Snapshot.sendApplyNotifications()
            assertEquals(0.3f, store.progress("a"))
            assertEquals(1, written.size)          // only a's state was written; b kept its value and was not touched
        } finally { handle.dispose() }
    }

    @Test fun watchedFollowsTheSetAndNewTitlesStartCurrent() {
        val store = TitleMarksStore()
        store.applyWatched(setOf("x"))
        assertTrue(store.watched("x"))
        assertFalse(store.watched("y"))
        store.applyWatched(setOf("y"))
        assertFalse(store.watched("x"))
        assertTrue(store.watched("y"))
        store.applyProgress(mapOf("late" to 0.5f))
        assertEquals(0.5f, store.progress("late"))          // a title first read after the map arrived starts with its value
        assertEquals(0f, store.progress("none"))
    }

    /** Past the capacity every state is let go; a poster still showing one of them must be told (its old state written once), or its bar and tick stop updating. */
    @Test fun lettingGoPastCapacityTellsThePostersStillShowingThem() {
        val store = TitleMarksStore()
        val retired = mutableListOf<Runnable>()
        store.retire = { retired += it }
        store.applyProgress(mapOf("shown" to 0.4f)); store.applyWatched(setOf("shown"))
        // what a poster on screen holds: the state objects it read
        val held = mutableSetOf<Any>()
        val snap = Snapshot.takeSnapshot(readObserver = { held += it })
        try { snap.enter { store.progress("shown"); store.watched("shown") } } finally { snap.dispose() }
        assertEquals(2, held.size)
        for (i in 0..TitleMarksStore.CAPACITY) store.progress("t$i")          // one past the capacity: everything is let go
        assertEquals(1, retired.size)
        val written = mutableSetOf<Any>()
        val handle = Snapshot.registerApplyObserver { changed, _ -> written.addAll(changed) }
        try {
            retired.single().run()
            Snapshot.sendApplyNotifications()
            assertTrue("both states the poster held were written, so it recomposes", written.containsAll(held))
        } finally { handle.dispose() }
        // asked again, the poster gets a current state with the right values
        assertEquals(0.4f, store.progress("shown"))
        assertTrue(store.watched("shown"))
    }

    @Test fun postersNoLongerReadTheAppWideMapOrSet() {
        val root = generateSequence(File("").absoluteFile) { it.parentFile }.first { File(it, "settings.gradle.kts").exists() }
        for (name in listOf("Basics.kt", "MainActivity.kt")) {
            val f = root.walkTopDown().first { it.name == name && "/src/main/" in it.path }.readText()
            assertFalse(name, "LocalPartialProgress" in f || "LocalWatched" in f)
        }
    }
}
