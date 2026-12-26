package app.streamsetu.tv.ui.components

import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import app.streamsetu.core.data.repo.toModel
import app.streamsetu.core.model.*
import app.streamsetu.tv.AppContainer
import app.streamsetu.tv.nav.Navigator
import app.streamsetu.tv.nav.Overlay
import app.streamsetu.tv.play
import app.streamsetu.tv.ui.screens.home.*
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Opens the one shared menu for a title by its id (search results, the person screen, folder rows, related titles: every poster that has no menu of its own). */
val LocalTileMenu = compositionLocalOf<((String) -> Unit)?> { null }

/** The state behind the shared tile menu: which title is open, how an id becomes a title, and what each menu item does without opening the menu. */
class TileMenuState(val c: AppContainer, val nav: Navigator, val vm: HomeViewModel) {
    var open by mutableStateOf<HomeTarget?>(null)
    private val cache = object : LinkedHashMap<String, HomeTarget?>(64, 0.75f, true) { override fun removeEldestEntry(e: MutableMap.MutableEntry<String, HomeTarget?>?) = size > 200 }

    suspend fun resolve(id: String): HomeTarget? {
        synchronized(cache) { if (cache.containsKey(id)) return cache[id] }
        return withContext(Dispatchers.IO) {
            val t: HomeTarget? = c.db.catalog().moviesByIds(listOf(id)).firstOrNull()?.let { HomeTarget.Film(it.toModel()) } ?: c.db.catalog().seriesByIds(listOf(id)).firstOrNull()?.let { HomeTarget.Show(it.toModel()) }
            synchronized(cache) { cache[id] = t }; t
        }
    }

    fun openMenu(id: String) { c.appScope.launchResolve(this, id) }
}

private fun kotlinx.coroutines.CoroutineScope.launchResolve(s: TileMenuState, id: String) { launch(Dispatchers.Main) { s.open = s.resolve(id) } }

/** Mounted once for the whole app: it provides the menu and the screen-reader actions to every poster, and draws the menu and the Undo bar. */
@Composable
fun rememberTileMenu(c: AppContainer, nav: Navigator): TileMenuState {
    val vm: HomeViewModel = androidx.hilt.navigation.compose.hiltViewModel()
    return remember(c, nav, vm) { TileMenuState(c, nav, vm) }
}

@Composable
fun TileMenuHost(state: TileMenuState, modifier: Modifier = Modifier) {
    state.open?.let { t -> HomeMenuHost(t, RowKind.OTHER, state.vm, state.c, state.nav) { state.open = null } }
    ContinueUndoBar(state.vm, modifier = modifier)
}
