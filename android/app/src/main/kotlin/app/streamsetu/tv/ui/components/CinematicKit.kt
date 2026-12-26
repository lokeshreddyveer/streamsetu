package app.streamsetu.tv.ui.components

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.streamsetu.core.model.Playable
import app.streamsetu.core.playback.PlaybackState
import app.streamsetu.tv.ui.screens.library.reducedMotion
import kotlinx.coroutines.delay

/**
 * The cinematic layer of the app (the Mac and iPhone app's `Cinematic`): a vignette behind the pages, titles that rise into place, and a player that fades up from
 * black with a short title card. The vignette is a gradient made once per size (cached); every motion is skipped with reduced motion. No film grain and no blend
 * modes: a full-screen blended pattern behind the pages was removed on 2026-12-04, after scrolling was reported slow.
 */
object Cinematic {
    const val PAGE_VIGNETTE = 0.28f
    const val FADE_UP_MS = 900
    const val TITLE_CARD_MS = 3_200L

    /** The title introduced last, for every player surface: moving the same title between the full player and the mini player never replays it. */
    @Volatile var introducedId: String? = null
}

/**
 * A lens vignette over what is drawn behind (use it on a page's background, so text and pictures stay clean). Not on a low-end box: the page background is already one
 * full-screen gradient, and the vignette is a second full-screen pass on every frame the screen redraws, which a small TV GPU cannot spare.
 */
fun Modifier.cinematicSurface(vignette: Float = Cinematic.PAGE_VIGNETTE, enabled: Boolean = true): Modifier =
    if (!enabled || app.streamsetu.tv.Perf.lowEndKnown()) this else this.drawWithCache {
        val r = maxOf(size.width, size.height) * 0.75f
        val edge = Brush.radialGradient(0f to Color.Transparent, 0.45f to Color.Transparent, 1f to Color.Black.copy(alpha = vignette), center = Offset(size.width / 2, size.height / 2), radius = r)
        onDrawBehind { drawRect(edge) }
    }

/** Rises into place once when first shown (a title on its page). Still with reduced motion. */
@Composable
fun Modifier.cinematicRise(delayMs: Long = 120): Modifier {
    val reduced = reducedMotion()
    val a = remember { Animatable(if (reduced) 1f else 0f) }
    LaunchedEffect(Unit) { if (!reduced) { delay(delayMs); a.animateTo(1f, tween(900, easing = androidx.compose.animation.core.CubicBezierEasing(0.16f, 1f, 0.3f, 1f))) } }
    return this.graphicsLayer { alpha = a.value; translationY = (1f - a.value) * 18.dp.toPx() }
}

/**
 * The start of a film or an episode: the picture fades up from black when it first plays, and a title card holds at the lower left for a moment, then fades.
 * Once per title; a pause, a seek or a refill never brings either back. Live channels get the fade only.
 */
@Composable
fun PlayerCinematicIntro(item: Playable?, state: PlaybackState, modifier: Modifier = Modifier, tv: Boolean = false) {
    val reduced = reducedMotion()
    val black = remember { Animatable(0f) }
    var card by remember { mutableStateOf(false) }
    LaunchedEffect(item?.id) {
        val id = item?.id ?: return@LaunchedEffect
        if (!reduced && id != Cinematic.introducedId) { black.snapTo(1f); card = false }
    }
    LaunchedEffect(state, item?.id) {
        val id = item?.id
        if (state is PlaybackState.Failed || state == PlaybackState.Idle) { black.snapTo(0f); card = false; if (state == PlaybackState.Idle) Cinematic.introducedId = null; return@LaunchedEffect }
        if (id == null || id == Cinematic.introducedId || (state != PlaybackState.Playing && state != PlaybackState.Paused)) return@LaunchedEffect
        Cinematic.introducedId = id
        if (reduced) { black.snapTo(0f); return@LaunchedEffect }
        if (!item.isLive) card = true
        black.animateTo(0f, tween(Cinematic.FADE_UP_MS))
        delay(Cinematic.TITLE_CARD_MS)
        if (Cinematic.introducedId == id) card = false
    }
    Box(modifier.fillMaxSize()) {
        if (black.value > 0f) Box(Modifier.fillMaxSize().graphicsLayer { alpha = black.value }.background(Color.Black))
        AnimatedVisibility(card && item != null, Modifier.align(Alignment.BottomStart).padding(start = 64.dp, bottom = 140.dp),
            enter = fadeIn(tween(700, 350)) + slideInVertically(tween(700, 350)) { it / 6 }, exit = fadeOut(tween(600))) {
            // a soft dark pool behind the name keeps it readable on any picture
            Column(Modifier.widthIn(max = 640.dp).background(Brush.radialGradient(listOf(Color.Black.copy(alpha = 0.45f), Color.Transparent))).padding(12.dp)) {
                Label(item?.title.orEmpty(), 34.sp, Color.White, FontWeight.ExtraBold, maxLines = 2)
            }
        }
    }
}
