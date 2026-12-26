package app.streamsetu.tv.ui.components

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.Crossfade
import androidx.compose.animation.SizeTransform
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.BiasAlignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.streamsetu.core.ui.motion.LocalReducedMotion
import app.streamsetu.core.ui.motion.Motion
import app.streamsetu.tv.ui.theme.Tokens
import coil.compose.AsyncImage
import coil.request.ImageRequest
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.delay

/** Text for a runtime and a rating as the provider gives them ("01:55:36", "6.796"): a person reads "1 h 55 min" and "6.8". */
object Facts {
    fun runtime(raw: String?): String? {
        val t = raw?.trim()?.takeIf { it.isNotBlank() } ?: return null
        val parts = t.split(':').mapNotNull { it.toIntOrNull() }
        val minutes = when {
            t.contains(':') && parts.size == 3 -> parts[0] * 60 + parts[1] + if (parts[2] >= 30) 1 else 0
            t.contains(':') && parts.size == 2 -> parts[0] * 60 + parts[1]
            else -> t.toIntOrNull() ?: return t
        }
        if (minutes <= 0) return null
        return if (minutes >= 60) "${minutes / 60} h" + (if (minutes % 60 != 0) " ${minutes % 60} min" else "") else "$minutes min"
    }
    fun rating(raw: String?): String? = app.streamsetu.core.data.repo.DisplayRating.starText(raw)
}

/** One slide of a featured banner. Everything shown comes from the catalog or the provider; nothing is made up. */
data class BannerItem(
    val id: String,
    val title: String,
    /** Genre, year, runtime or season count: only the parts that exist. */
    val facts: List<String>,
    val synopsis: String?,
    val imageUrl: String?,
    val primaryLabel: String,
    val progress: Float = 0f,
    /** False when the only picture is a portrait poster: it is then shown as a poster, at its own shape, not stretched across the whole banner. */
    val imageIsBackdrop: Boolean = true,
)

/**
 * The featured slideshow of Home, Movies and Series.
 * Slides change about every 9 seconds with a long crossfade, and the next picture is loaded ahead of time. The slideshow stands still while the remote is on
 * a button, and for a while after; it never starts video; with reduced motion on it does not rotate. Only the picture and the text change: the buttons are
 * never replaced, so the remote's focus cannot be lost when a slide changes.
 */
@Composable
fun FeaturedBanner(
    candidates: List<BannerItem>,
    height: Dp,
    onPrimary: (BannerItem) -> Unit,
    onDetails: (BannerItem) -> Unit,
    isListed: (BannerItem) -> Boolean,
    onToggleListed: (BannerItem) -> Unit,
    listedLabel: String = "Watch Later",
    modifier: Modifier = Modifier,
    primaryEntry: FocusRequester? = null,
    startPadding: Dp = Tokens.screenPadding,
    intervalSeconds: Int = 9,
    paused: Boolean = false,
    /** Asked each time the slideshow is about to advance (not observed), so a screen can hold it while it scrolls or while the banner is off screen without redrawing the banner. */
    pausedWhen: () -> Boolean = { false },
    isFavorite: (BannerItem) -> Boolean = { false },
    onToggleFavorite: ((BannerItem) -> Unit)? = null,
    eyebrow: String = "FEATURED",
    /** Drawn over the top of the banner (the page header), above a soft shade that keeps it readable on any picture. */
    topOverlay: (@Composable BoxScope.() -> Unit)? = null,
    /** While the remote is elsewhere on a heavy screen (the folder list): the same space, only the current picture, with none of the shading, text, buttons or dots (about 25 ms of GPU less per frame on a Fire TV Stick). */
    still: Boolean = false,
) {
    // A slide with no picture at all is left out of the rotation (an empty tint is not a hero); if none has one, they are all kept.
    // A slide whose picture cannot be loaded (a dead link, an empty answer) is left out too: it would show a bare dark hero.
    var failed by remember(candidates) { mutableStateOf(emptySet<String>()) }
    val items = remember(candidates, failed) {
        val withPicture = candidates.filter { !it.imageUrl.isNullOrBlank() }
        withPicture.filter { it.id !in failed }.ifEmpty { withPicture.ifEmpty { candidates } }
    }
    // Hero candidates that have no picture are matched first (the express lane), so a banner is not left without one.
    val tileSink = LocalTileVisibility.current
    DisposableEffect(candidates, tileSink) {
        val blank = candidates.filter { it.imageUrl.isNullOrBlank() }.take(12).map { it.id }
        if (tileSink != null) blank.forEach { tileSink(it, true) }
        onDispose { if (tileSink != null) blank.forEach { tileSink(it, false) } }
    }
    if (items.isEmpty()) return
    val probeContext = LocalContext.current
    LaunchedEffect(candidates) {
        for (c in candidates) {
            val url = c.imageUrl?.takeIf { it.isNotBlank() } ?: continue
            val r = coil.Coil.imageLoader(probeContext).execute(ImageRequest.Builder(probeContext).data(url).size(coil.size.Size(64, 64)).memoryCachePolicy(coil.request.CachePolicy.DISABLED).build())
            if (r is coil.request.ErrorResult) failed = failed + c.id
        }
    }
    val reduced = LocalReducedMotion.current
    var index by remember(items.firstOrNull()?.id, items.size) { mutableIntStateOf(0) }
    // The slideshow keeps going while the remote simply rests on a button; it waits only while the person is pressing keys on the banner.
    var lastKey by remember { mutableLongStateOf(0L) }
    val n = items.size
    val i = index.coerceIn(0, n - 1)
    val item = items[i]
    val context = LocalContext.current
    // One request size for the hero: the whole screen's width and the banner's height, taken once. When the page narrows (the folder list opens) the same decoded picture is cropped to the new width and
    // nothing is decoded or uploaded again.
    val heroDensity = androidx.compose.ui.platform.LocalDensity.current
    val heroW = with(heroDensity) { androidx.compose.ui.platform.LocalConfiguration.current.screenWidthDp.dp.roundToPx() }
    val heroH = with(heroDensity) { height.roundToPx() }

    // Rotate every few seconds, unless a key was pressed on the banner in the last 8 seconds. Reduced motion keeps the rotation but drops the fade (the picture just changes).
    val pausedNow by rememberUpdatedState(paused)
    val lifecycle = androidx.lifecycle.compose.LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(items, intervalSeconds) {
        if (n < 2) return@LaunchedEffect
        // The loop runs only while the app is on screen: it stops in the background and starts again on return.
        lifecycle.repeatOnLifecycle(androidx.lifecycle.Lifecycle.State.STARTED) {
            while (true) { delay(intervalSeconds * 1000L); if (!pausedNow && !pausedWhen() && System.currentTimeMillis() - lastKey > 8000) index = (index + 1) % n }
        }
    }
    // The next slide's picture is requested now, so the crossfade never waits on the network.
    LaunchedEffect(i, items) {
        if (pausedWhen()) return@LaunchedEffect          // no artwork is fetched for the next slide while the page scrolls or the banner is off screen
        items.getOrNull((i + 1) % n)?.imageUrl?.takeIf { it.isNotBlank() }?.let { url ->
            coil.Coil.imageLoader(context).enqueue(ImageRequest.Builder(context).data(url).size(coil.size.Size(64, 64)).memoryCachePolicy(coil.request.CachePolicy.DISABLED).build())          // fills the disk cache only: no full-size decode
        }
    }

    if (still) {
        // The hero's space and the page's own header, over one plain block: no picture, no shading, no layer. (With the hero drawn, every frame of the folder list opening cost about 20 ms of GPU; without it, about 5.)
        Box(Modifier.fillMaxWidth().height(height).background(Tokens.card)) { topOverlay?.invoke(this) }
        return
    }
    Box(modifier.fillMaxWidth().height(height)) {
        // One big picture at a time: the next slide replaces the last at once (the text over it still fades). Blending two full-size pictures every frame doubles the work and the texture memory.
        i.let { idx ->
            val it = items[idx.coerceIn(0, n - 1)]
            val slideId = it.id
            Box(Modifier.fillMaxSize()) {
                Box(Modifier.fillMaxSize().background(Tokens.card))
                if (!it.imageUrl.isNullOrBlank()) {
                    if (it.imageIsBackdrop) {
                        // The subject of a wide picture is usually in the upper middle: crop from there, so faces are not cut off.
                        AsyncImage(remember(it.imageUrl, heroW, heroH) { artworkRequest(context, it.imageUrl, heroW, heroH) }, null, Modifier.fillMaxSize().kenBurns(slideId), contentScale = ContentScale.Crop, alignment = BiasAlignment(0f, -0.45f), onError = { _ -> failed = failed + slideId })
                    } else {
                        // Only a portrait poster exists: it is shown at its own shape on the right, over a calm tint of the title's colour, never blown up to fill the banner.
                        WashBehindPoster(it.imageUrl)          // a dimmed wash of the poster behind the sharp one: no blur, no motion, a 64 x 36 decode
                        AsyncImage(it.imageUrl, null, Modifier.align(Alignment.CenterEnd).padding(top = 72.dp, bottom = 30.dp, end = 150.dp).fillMaxHeight().aspectRatio(2f / 3f, matchHeightConstraintsFirst = true).clip(RoundedCornerShape(Tokens.radius)), contentScale = ContentScale.Crop, onError = { _ -> failed = failed + slideId })
                    }
                }
            }
        }
        // One shade for the text on the left, one for the page header on top, and the bottom edge melts into the page.
        Box(Modifier.fillMaxSize().background(Brush.horizontalGradient(0f to Tokens.heroTextScrimStrong, Tokens.heroScrimMiddleStop to Tokens.heroTextScrimMiddle, Tokens.heroScrimClearStop to Tokens.heroTextScrimClear)))
        if (topOverlay != null) Box(Modifier.fillMaxWidth().height(120.dp).background(Brush.verticalGradient(0f to Tokens.heroTopScrim, 1f to Color.Transparent)))
        Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0.3f to Color.Transparent, 0.6f to Tokens.heroBottomScrim.copy(alpha = 0.55f), 1f to Tokens.heroBottomScrim)))

        // Title, facts, story and the buttons sit at the bottom left; the column is sized so it never reaches the page header.
        Column(Modifier.align(Alignment.BottomStart).padding(start = startPadding, bottom = 30.dp).widthIn(max = 600.dp).heightIn(max = height - 64.dp), verticalArrangement = Arrangement.spacedBy(8.dp, Alignment.Bottom)) {
            // The buttons are measured first and the text takes what is left: a long title (two lines) with facts and a synopsis used to use up the whole height and leave the buttons a thin strip with nothing in it.
            AnimatedContent(i, modifier = Modifier.weight(1f, fill = false), contentAlignment = Alignment.BottomStart, transitionSpec = { fadeIn(tween(if (reduced) 0 else Motion.BANNER)) togetherWith fadeOut(tween(if (reduced) 0 else Motion.BANNER)) using SizeTransform(clip = false) { _, _ -> snap() } }, label = "bannerText") { idx ->
                val it = items[idx.coerceIn(0, n - 1)]
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Label(it.title, 34.sp, Tokens.text, FontWeight.Bold, maxLines = 2)
                    if (it.facts.isNotEmpty()) Label(it.facts.joinToString("   ·   "), Tokens.small, Tokens.textSecondary, FontWeight.Medium, maxLines = 1)
                    if (!it.synopsis.isNullOrBlank()) Label(it.synopsis, Tokens.small, Tokens.textSecondary, maxLines = 2)
                }
            }
            Row(Modifier.railOnLeft().padding(top = 4.dp).onPreviewKeyEvent { lastKey = System.currentTimeMillis(); false }, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                HeroButton(item.primaryLabel, { onPrimary(item) }, if (primaryEntry != null) Modifier.focusRequester(primaryEntry) else Modifier, Icons.Filled.PlayArrow)
                HeroButton("More Info", { onDetails(item) }, Modifier, Icons.Filled.Info)
                val listed = isListed(item)
                HeroButton(if (listed) "In $listedLabel" else listedLabel, { onToggleListed(item) }, Modifier, if (listed) Icons.Filled.Check else Icons.Filled.Add)
            }
        }
        topOverlay?.invoke(this)
        if (n > 1) Row(Modifier.align(Alignment.BottomEnd).padding(end = Tokens.safeHorizontal, bottom = 18.dp), horizontalArrangement = Arrangement.spacedBy(5.dp)) {
            repeat(n) { d -> Box(Modifier.size(width = if (d == i) 18.dp else 6.dp, height = 3.dp).background(if (d == i) Color.White else Tokens.text.copy(alpha = 0.3f), RoundedCornerShape(2.dp))) }
        }
    }
}


/** A button on the hero slideshow: a soft translucent pill that turns solid white (dark text) when the remote is on it, so it is always clear which one is chosen and nothing is drawn around it. */
@Composable
private fun HeroButton(text: String, onClick: () -> Unit, modifier: Modifier, icon: androidx.compose.ui.graphics.vector.ImageVector) {
    Focusable(onClick, modifier, shape = RoundedCornerShape(50), container = Color.White.copy(alpha = 0.16f), focusedContainer = Color.White, scaleOnFocus = 1.0f, style = app.streamsetu.tv.ui.components.TvFocusStyle.DENSE, ringBand = false, showRing = false) { f ->
        val ink = if (f) Color(0xFF101319) else Color.White
        Row(Modifier.padding(horizontal = 13.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            androidx.compose.foundation.Image(icon, null, Modifier.size(13.dp), colorFilter = androidx.compose.ui.graphics.ColorFilter.tint(ink))
            Label(text, Tokens.caption, ink, FontWeight.SemiBold)
        }
    }
}
