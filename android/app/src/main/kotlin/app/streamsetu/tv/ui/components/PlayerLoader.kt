package app.streamsetu.tv.ui.components

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import app.streamsetu.core.playback.PlaybackState
import app.streamsetu.core.playback.SeekSmoothing
import kotlinx.coroutines.delay

/**
 * Whether a player should show its loader now. Starting a title and retrying show it at once; a skip or a brief refill shows it only once it has lasted past
 * [SeekSmoothing.LOADER_DELAY_MS], so it does not flash on every 10-second skip (the rules are in [SeekSmoothing.loader]).
 */
@Composable
fun rememberLoaderShown(state: PlaybackState): Boolean {
    var shown by remember { mutableStateOf(false) }
    val previous = remember { arrayOfNulls<PlaybackState>(1) }
    LaunchedEffect(state) {
        val before = previous[0]; previous[0] = state
        when (SeekSmoothing.loader(before, state, shown)) {
            SeekSmoothing.Loader.SHOW -> shown = true
            SeekSmoothing.Loader.HIDE -> shown = false
            SeekSmoothing.Loader.AFTER_DELAY -> { shown = false; delay(SeekSmoothing.LOADER_DELAY_MS); shown = true }
        }
    }
    return shown
}
