package app.streamsetu.tv.ui.components

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.relocation.BringIntoViewResponder
import androidx.compose.foundation.relocation.bringIntoViewResponder
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.layout
import kotlinx.coroutines.flow.stateIn
import androidx.lifecycle.repeatOnLifecycle
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.compose.animation.core.tween
import androidx.compose.material.icons.filled.DownloadDone
import androidx.compose.material.icons.filled.ErrorOutline
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.ArrowDownward
import androidx.compose.material.icons.filled.Schedule
import androidx.compose.material.icons.filled.Star
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.Icons
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.foundation.focusGroup
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.type
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.painter.ColorPainter
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.streamsetu.tv.ui.theme.Tokens
import app.streamsetu.tv.ui.theme.ui
import coil.compose.AsyncImage
import coil.request.ImageRequest
import kotlinx.coroutines.delay

@Composable
fun Label(text: String, size: TextUnit = Tokens.body, color: Color = Tokens.text, weight: FontWeight = FontWeight.Normal,
          maxLines: Int = 1, modifier: Modifier = Modifier, letterSpacing: TextUnit = TextUnit.Unspecified, textAlign: androidx.compose.ui.text.style.TextAlign = androidx.compose.ui.text.style.TextAlign.Unspecified) {
    BasicText(app.streamsetu.tv.ui.i18n.I18n.tr(text), modifier, style = TextStyle(color = color, fontSize = size, fontWeight = weight, letterSpacing = letterSpacing, textAlign = textAlign), maxLines = maxLines, overflow = TextOverflow.Ellipsis)
}

/** Small spaced capitals, as in the Mac sidebar and banners ("DISCOVER · FROM YOUR LIBRARY"). */
@Composable
fun Eyebrow(text: String, modifier: Modifier = Modifier, color: Color = Tokens.textTertiary) =
    Label(app.streamsetu.tv.ui.i18n.I18n.tr(text).uppercase(), Tokens.eyebrow, color, FontWeight.Bold, modifier = modifier, letterSpacing = 1.4.sp)

/** False while a full-screen page covers the screen, so the page underneath cannot take the remote's focus. */
val LocalFocusEnabled = androidx.compose.runtime.compositionLocalOf { true }

/** Where DOWN from the top bar lands on the current page (the hero's Play button, the open category pill, the first settings page...). */
val LocalContentEntry = androidx.compose.runtime.compositionLocalOf<FocusRequester?> { null }

/** Asks for the navigation rail (it auto-hides, so it is not there to be focused until it is shown). Null outside an open library. */
val LocalRailReveal = androidx.compose.runtime.compositionLocalOf<(() -> Unit)?> { null }

/**
 * Makes this container a focus group in which Left, once nothing further left remains inside it, goes to [target]. Without this Compose picks the nearest item to the left and
 * below (a poster in the first column, a category beside the row you are on), which is where "the focus jumps" comes from. A null target leaves the default search alone.
 */
@Composable
fun Modifier.leftGoesTo(target: FocusRequester?): Modifier =
    if (target == null) this
    else this.focusProperties { exit = { d -> if (d == androidx.compose.ui.focus.FocusDirection.Left) target else FocusRequester.Default } }.focusGroup()

/**
 * Left at the left edge of this container shows the rail and puts the remote on it. Two parts: the group stops Compose carrying the remote to some card to the left and below
 * (its exit rule), and the key handler shows the rail whenever the move to the left finds nowhere to go (the rail is hidden, so there is nothing there to find).
 */
@Composable
fun Modifier.railOnLeft(): Modifier {
    val reveal = LocalRailReveal.current ?: return this
    val focus = androidx.compose.ui.platform.LocalFocusManager.current
    return this
        .focusProperties { exit = { d -> if (d == androidx.compose.ui.focus.FocusDirection.Left) FocusRequester.Cancel else FocusRequester.Default } }
        .focusGroup()
        .onKeyEvent { e ->
            if (e.type == androidx.compose.ui.input.key.KeyEventType.KeyDown && e.key == androidx.compose.ui.input.key.Key.DirectionLeft) {
                if (!runCatching { focus.moveFocus(androidx.compose.ui.focus.FocusDirection.Left) }.getOrDefault(false)) reveal()          // a focus target still being attached must never crash the app
                true
            } else false
        }
}

/** The thing the remote is on that reacts to holding OK, if any. Set by [Focusable]; read by the activity. */
object LongPress {
    class Handler(val owner: Any, val run: () -> Unit)
    @Volatile var handler: Handler? = null
}

/** The colour of the focus frame. Home and the opening screen set it to gold; elsewhere it is the app accent. */
val LocalFocusRing = androidx.compose.runtime.compositionLocalOf<Color> { Color.Unspecified }

/** A thicker white focus frame for people who find the thin accent line hard to see. */
val LocalHighContrast = androidx.compose.runtime.compositionLocalOf { false }

/** The last thing on the base page that held focus, so closing a page (a movie, an episode list, the player) returns you to it. */
object FocusMemory {
    var last: FocusRequester? = null
    /** The one that holds the remote right now (null while nothing in a page does). */
    var focused: FocusRequester? = null
    /** The last thing in the page itself (never a sidebar entry) that held focus: where the remote goes back to when the sidebar closes. */
    var content: FocusRequester? = null
}

/** True inside the global sidebar: its entries are not remembered as the page's focus. */
val LocalInSidebar = androidx.compose.runtime.compositionLocalOf { false }

/** True inside a full-screen page (movie, series, add playlist, player): its buttons are not part of the remembered base page. */
val LocalInOverlay = androidx.compose.runtime.compositionLocalOf { false }

/**
 * Anything the remote can land on. Flat like the Mac app: no outline at rest; when focused it lifts slightly and shows a thin accent ring
 * (a TV has no pointer, so the ring is the cursor).
 */
/** Draws the edge of a shape (the focus ring). Half of the stroke falls outside the shape and is clipped, so the width is doubled by the caller. */
private fun androidx.compose.ui.graphics.drawscope.DrawScope.strokeOutline(o: androidx.compose.ui.graphics.Outline, color: Color, width: Float) {
    val st = androidx.compose.ui.graphics.drawscope.Stroke(width)
    when (o) {
        is androidx.compose.ui.graphics.Outline.Rounded -> drawRoundRect(color, androidx.compose.ui.geometry.Offset(o.roundRect.left, o.roundRect.top), androidx.compose.ui.geometry.Size(o.roundRect.width, o.roundRect.height), o.roundRect.topLeftCornerRadius, style = st)
        is androidx.compose.ui.graphics.Outline.Rectangle -> drawRect(color, androidx.compose.ui.geometry.Offset(o.rect.left, o.rect.top), androidx.compose.ui.geometry.Size(o.rect.width, o.rect.height), style = st)
        is androidx.compose.ui.graphics.Outline.Generic -> drawPath(o.path, color, style = st)
    }
}

/**
 * How focus is drawn. DENSE is for long lists of rows (Live TV channels, folders, Settings, search results, the Guide): focus shows at once as one fill and one static ring,
 * with no scale, clip, shadow, band or animation, because a Fire TV Stick has 16.7 ms a frame and two animated cards (the one losing focus and the one gaining it) cost several.
 * CARD is for posters, shortcut cards and large hero actions: the ring is drawn at once and the small scale follows it; moving the remote never waits for the scale.
 */
enum class TvFocusStyle { DENSE, CARD }

@Composable
fun Focusable(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    shape: androidx.compose.ui.graphics.Shape = RoundedCornerShape(Tokens.radius),
    container: Color = Tokens.card,
    focusedContainer: Color = Tokens.focusedSurface,
    scaleOnFocus: Float = app.streamsetu.core.ui.motion.Motion.CARD_FOCUS_SCALE,
    hairline: Boolean = false,
    ring: Color = Color.Unspecified,
    ringWidth: androidx.compose.ui.unit.Dp = 2.dp,
    /** The dark band beside the ring that keeps it visible on bright artwork; a button on the plain page does not need it. */
    ringBand: Boolean = false,
    /** False when focus is shown by the fill alone (the hero buttons turn white): no ring is drawn. */
    showRing: Boolean = true,
    onFocus: (Boolean) -> Unit = {},
    onLongClick: (() -> Unit)? = null,
    /** False when the content already has the shape's corners baked in (a poster whose picture was rounded when it was decoded): no live clip is made, which a small GPU pays for on every frame. */
    clipContent: Boolean = true,
    /** The tone when the remote moves onto this, and when it is chosen. null = silent (a caller that plays its own sound). */
    focusSound: app.streamsetu.tv.UISoundEvent? = app.streamsetu.tv.UISoundEvent.FOCUS_MOVE,
    selectSound: app.streamsetu.tv.UISoundEvent? = app.streamsetu.tv.UISoundEvent.SELECT,
    style: TvFocusStyle = TvFocusStyle.CARD,
    /** A card of a wall or a rail (a poster, a category): focus is one immediate fill and ring, with no zoom or animation, whatever its style (see Perf.fastFocus). Dialogs and hero controls leave this off. */
    browse: Boolean = false,
    content: @Composable BoxScope.(focused: Boolean) -> Unit,
) {
    val dense = style == TvFocusStyle.DENSE || browse
    var focused by remember { mutableStateOf(false) }
    val longClick by androidx.compose.runtime.rememberUpdatedState(onLongClick)
    val highContrast = LocalHighContrast.current
    // Projector Mode: a flat white frame 4 dp wide, drawn inside the component's own edge (so no grid, rail or clip can cut it off), with no glow, blur or extra layer. It is also drawn on rows
    // whose focus is otherwise only a fill, unless that fill is already white.
    val projector = Tokens.projector
    val projectorFrame = projector && focusedContainer != Color.White
    val ringColor = if (ring != Color.Unspecified) ring else LocalFocusRing.current.takeIf { it != Color.Unspecified } ?: Tokens.focusRing
    val enabled = LocalFocusEnabled.current
    val own = remember { FocusRequester() }
    val traceBounds = remember { arrayOfNulls<androidx.compose.ui.geometry.Rect>(1) }
    // A card that is switched off (the page behind the folders, the page behind a sidebar) never shows focus: the ring and the focused look are drawn only while it is enabled (no effect per card, which was slow on long lists).
    val inOverlay = LocalInOverlay.current
    val inSidebar = LocalInSidebar.current
    // One number (0 = at rest, 1 = focused) drives the scale, the fill and the ring, so a card costs one animation instead of three. It is read only while drawing, so a focus change
    // redraws this one card and recomposes nothing; a new target while it is moving continues from where it is (nothing queues up).
    val reduced = app.streamsetu.core.ui.motion.LocalReducedMotion.current
    // A dense row has no animation at all: focus is on or off in the frame it moves. A card runs one animation (0 = at rest, 1 = focused) that drives the scale, the fill and the ring.
    val progress = if (dense) null else androidx.compose.animation.core.animateFloatAsState(
        if (focused && enabled) 1f else 0f,
        if (reduced) androidx.compose.animation.core.snap() else androidx.compose.animation.core.tween(app.streamsetu.core.ui.motion.Motion.FOCUS, easing = app.streamsetu.core.ui.motion.Motion.Standard), label = "focus",
    )
    val look: Modifier = if (dense) {
        val on = focused && enabled
        val ringOn = if (highContrast) Color.White else ringColor
        Modifier
            .then(if (container.alpha == 0f && focusedContainer.alpha == 0f) Modifier else Modifier.background(if (on) focusedContainer else container, shape))
            .drawWithCache {
                val outline = shape.createOutline(size, layoutDirection, this)          // cached until the size or the shape changes
                // The ring is drawn just inside the edge: its outline is made once here for the smaller size, not on every focused frame.
                val ringW = (if (projector) 4.dp else 3.dp).toPx(); val inner = ringW / 2
                val ringOutline = shape.createOutline(androidx.compose.ui.geometry.Size((size.width - ringW).coerceAtLeast(1f), (size.height - ringW).coerceAtLeast(1f)), layoutDirection, this)
                onDrawWithContent {
                    drawContent()
                    if (hairline) strokeOutline(outline, Tokens.line, 1.dp.toPx() * 2)
                    // One 3 dp ring drawn inside the edge, so no parent can clip it. Read here, so a focus change redraws this one card and keeps the cached outline.
                    if (focused && enabled && (showRing || projectorFrame)) translate(inner, inner) { strokeOutline(ringOutline, ringOn, ringW) }
                }
            }
    } else {
        Modifier
            .graphicsLayer { val sc = if (app.streamsetu.tv.trace.Diag.scale) 1f else 1f + ((if (scaleOnFocus in 1.001f..1.2f) 1f + (scaleOnFocus - 1f) * 1.5f else scaleOnFocus) - 1f) * progress!!.value; scaleX = sc; scaleY = sc }
            .then(if (clipContent) Modifier.clip(shape) else Modifier)
            // A card whose fill is transparent in both states (a poster: the picture is its fill) draws no fill at all, so it is not painted over twice.
            .then(if (container.alpha == 0f && focusedContainer.alpha == 0f) Modifier else Modifier.drawBehind { drawRect(androidx.compose.ui.graphics.lerp(container, focusedContainer, progress!!.value)) })
            // The ring is drawn, not added as a layer, so taking and losing focus does not rebuild the modifier chain.
            .drawWithContent {
                drawContent()
                if (hairline) strokeOutline(shape.createOutline(size, layoutDirection, this), Tokens.line, 1.dp.toPx() * 2)
                val a = if (focused && enabled) 1f else 0f          // the ring is there in the frame focus lands; only the small scale and the fill follow it
                if (a > 0.01f && (showRing || projectorFrame) && !app.streamsetu.tv.trace.Diag.ring) {
                    // Focus is never only a change of size: a ring of at least 3 dp, with a dark band beside it so it stands out on bright artwork and on a poor screen.
                    val c = if (highContrast) Color.White else ringColor
                    if (projector) {
                        // Inside the edge: the outline is made for the smaller size and moved in by half the width, so the whole 4 dp frame lies within this component.
                        val w = 4.dp.toPx()
                        val inside = shape.createOutline(androidx.compose.ui.geometry.Size((size.width - w).coerceAtLeast(1f), (size.height - w).coerceAtLeast(1f)), layoutDirection, this)
                        translate(w / 2, w / 2) { strokeOutline(inside, Color.White, w) }
                        return@drawWithContent
                    }
                    val outline = shape.createOutline(size, layoutDirection, this)
                    val ring = maxOf(ringWidth, 3.dp)
                    val k = if (clipContent) 2 else 1
                    if (ringBand) strokeOutline(outline, Tokens.ringBand.copy(alpha = 0.55f * a), (ring + 3.dp).toPx() * k)
                    strokeOutline(outline, c.copy(alpha = c.alpha * a), ring.toPx() * k)
                }
            }
    }
    Box(
        modifier
            .then(look)
            .then(if (app.streamsetu.tv.trace.SSTrace.on) Modifier.onGloballyPositioned { traceBounds[0] = it.boundsInWindow() } else Modifier)
            .focusRequester(own)
            // A switched-off card can no longer take focus, but a card that HOLDS focus is left able to keep it until the remote has moved on: it is then told that focus left in the normal way (disabling it while it
            // held focus left it marked as focused for good, beside the real owner). Only the one card that holds focus is affected.
            .focusProperties { canFocus = enabled || focused }
            .onFocusChanged {
                if (!it.isFocused && focused) app.streamsetu.tv.trace.SSTrace.v { traceBounds[0]?.let { b -> "blur l=${b.left.toInt()} t=${b.top.toInt()} r=${b.right.toInt()} b=${b.bottom.toInt()} now=${android.os.SystemClock.uptimeMillis()}" } ?: "blur unknown now=${android.os.SystemClock.uptimeMillis()}" }
                if (it.isFocused) app.streamsetu.tv.trace.SSTrace.v { traceBounds[0]?.let { b -> "focus l=${b.left.toInt()} t=${b.top.toInt()} r=${b.right.toInt()} b=${b.bottom.toInt()} now=${android.os.SystemClock.uptimeMillis()}" } ?: "focus unknown now=${android.os.SystemClock.uptimeMillis()}" }
                if (it.isFocused) app.streamsetu.tv.trace.KeyLatency.focus()
                if (it.isFocused && !focused && focusSound != null) app.streamsetu.tv.UISound.focusMoved(focusSound)
                focused = it.isFocused
                if (it.isFocused) FocusMemory.focused = own else if (FocusMemory.focused === own) FocusMemory.focused = null
                onFocus(it.isFocused)
                // Holding OK is detected by the activity (it sees every key before anything else) and handed to whatever the remote is on.
                if (it.isFocused) { if (longClick != null) LongPress.handler = LongPress.Handler(own) { longClick?.invoke() } else LongPress.handler = null }
                else if (LongPress.handler?.owner === own) LongPress.handler = null
                if (it.isFocused && enabled && !inOverlay && !inSidebar) FocusMemory.content = own
                if (it.isFocused && enabled && !inOverlay) FocusMemory.last = own
            }
            .clickable(interactionSource = remember { MutableInteractionSource() }, indication = null, onClick = { if (selectSound != null) app.streamsetu.tv.UISound.play(selectSound); onClick() }),
    ) { content(focused && enabled) }
}

@Composable
fun TvButton(text: String, onClick: () -> Unit, modifier: Modifier = Modifier, icon: ImageVector? = null, primary: Boolean = false, onFocus: (Boolean) -> Unit = {}) {
    // A pill. At rest: a light glass fill (the main action is filled with the accent). Focused: solid white with dark text and a small lift, so focus is the fill, the text and the size together, not a ring drawn around a button that is already bright.
    Focusable(onClick, modifier, onFocus = onFocus, shape = RoundedCornerShape(50),
        container = if (primary) Tokens.accent else Color(0x26FFFFFF), focusedContainer = Color.White,
        scaleOnFocus = 1.0f, style = app.streamsetu.tv.ui.components.TvFocusStyle.DENSE, hairline = false, showRing = false, ringBand = false) { f ->
        val ink = if (primary || f) Tokens.onBright else Tokens.text
        Row(Modifier.padding(horizontal = 13.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            if (icon != null) Image(icon, null, Modifier.size(13.dp), colorFilter = ColorFilter.tint(ink))
            Label(text, Tokens.caption, ink, FontWeight.SemiBold)
        }
    }
}

/**
 * A category, folder or collection as a card: a coloured icon tile (a different tint for each name, so a row of categories is easy to tell apart at a glance), the name, and a line under it
 * (what it holds). Focused it turns solid white with dark text and lifts slightly, like the buttons.
 */
@Composable
fun CategoryCard(title: String, subtitle: String, icon: ImageVector, onClick: () -> Unit, onLong: (() -> Unit)? = null, locked: Boolean = false, modifier: Modifier = Modifier) {
    val hue = remember(title) { ((title.hashCode().toLong() and 0x7fffffff) % 360).toFloat() }
    Focusable(onClick, modifier.width(236.ui).height(88.ui), shape = RoundedCornerShape(Tokens.radiusLarge), container = Color(0x14FFFFFF), focusedContainer = Color.White,
        scaleOnFocus = 1.05f, hairline = true, showRing = false, ringBand = false, browse = true, onLongClick = onLong) { f ->
        Row(Modifier.fillMaxSize().padding(horizontal = 12.ui), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.ui)) {
            Box(Modifier.size(48.ui).clip(RoundedCornerShape(12.ui)).background(Color.hsv(hue, 0.5f, 0.6f).copy(alpha = if (f) 0.30f else 0.55f)), Alignment.Center) {
                Image(if (locked) Icons.Filled.Lock else icon, null, Modifier.size(24.ui), colorFilter = ColorFilter.tint(if (f) Tokens.onBright else Color.White))
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp, Alignment.CenterVertically)) {
                Label(title, Tokens.row, if (f) Tokens.onBright else Tokens.text, FontWeight.SemiBold, maxLines = 2)
                if (subtitle.isNotBlank()) Label(subtitle, Tokens.caption, if (f) Color(0xFF3A414B) else Tokens.textSecondary, maxLines = 1)
            }
        }
    }
}

/** A round icon-only button for the secondary actions of a page (Favorite, Watch Later, Queue, Edit). Light glass at rest, solid white with a dark icon while the remote is on it; [on] tints the icon when the action is active. */
@Composable
/** The round icon buttons have no fill until the remote is on them (then a white circle with a dark icon). [plain] only makes the circle a little bigger, for a row over a picture. */
fun TvIconButton(icon: ImageVector, description: String, onClick: () -> Unit, modifier: Modifier = Modifier, on: Boolean = false, onFocus: (Boolean) -> Unit = {}, plain: Boolean = false) {
    Focusable(onClick, modifier.size(if (plain) 28.dp else 26.dp), onFocus = onFocus, shape = androidx.compose.foundation.shape.CircleShape, container = Color.Transparent, focusedContainer = Color.White,
        scaleOnFocus = 1.0f, style = app.streamsetu.tv.ui.components.TvFocusStyle.DENSE, hairline = false, showRing = false, ringBand = false) { f ->
        Box(Modifier.fillMaxSize(), Alignment.Center) { Image(icon, description, Modifier.size(if (plain) 15.dp else 14.dp), colorFilter = ColorFilter.tint(if (f) Tokens.onBright else if (on) Tokens.accent else Tokens.text)) }
    }
}

/**
 * The surface of every sidebar (the main menu, the folder panel, Settings): one colour family, a little lighter at the top than at the bottom, so it reads as a layer in front of the page
 * and not as a flat slab, with a thin line along its right edge. Only the draw phase runs.
 */
fun Modifier.sidebarSurface(edge: Boolean = true): Modifier = this.drawBehind {
    val top = if (Tokens.background == Color.Black) Tokens.card else androidx.compose.ui.graphics.lerp(Tokens.card, Color(0xFF2A3446), 0.10f)          // on pure black nothing is lifted above the card
    drawRect(Brush.verticalGradient(listOf(top, Tokens.panel)))
    if (edge) drawLine(Tokens.line, androidx.compose.ui.geometry.Offset(size.width - 0.5f, 0f), androidx.compose.ui.geometry.Offset(size.width - 0.5f, size.height), 1.dp.toPx())
}

/**
 * The fill behind a sidebar entry: flat and plain. The entry the remote is on is a light grey lift; the open one is a fainter one. No gradient, no colour, no border, so it sits quietly with the rest of the page.
 */
fun Modifier.sidebarRowFill(focused: Boolean, selected: Boolean): Modifier = this.drawBehind {
    val fill = if (focused) Color(0x26FFFFFF) else if (selected) Color(0x12FFFFFF) else return@drawBehind
    drawRoundRect(fill, cornerRadius = androidx.compose.ui.geometry.CornerRadius(10.dp.toPx()))
}

/**
 * A thin position marker down the right edge of a long list (a few hundred folders): where you are, and how much is left. It shows only when the list is longer than its window, is drawn
 * over the list, and costs nothing while the list is still (only the draw phase reads the scroll position).
 */
fun Modifier.scrollThumb(state: androidx.compose.foundation.lazy.LazyListState): Modifier = this.drawWithContent {
    drawContent()
    val info = state.layoutInfo
    val total = info.totalItemsCount; val shown = info.visibleItemsInfo.size
    if (total > shown && shown > 0) {
        val view = size.height; val thumb = (view * shown / total).coerceIn(28.dp.toPx(), view)
        val first = info.visibleItemsInfo.first(); val progress = ((first.index + (-first.offset).toFloat() / first.size.coerceAtLeast(1)) / (total - shown).coerceAtLeast(1)).coerceIn(0f, 1f)
        val w = 3.dp.toPx()
        drawRoundRect(Color(0x55FFFFFF), androidx.compose.ui.geometry.Offset(size.width - w - 1.dp.toPx(), progress * (view - thumb)), androidx.compose.ui.geometry.Size(w, thumb), androidx.compose.ui.geometry.CornerRadius(w / 2))
    }
}

/** The page behind everything: the theme's background, a little lighter and cooler at the top, so the screen is not one flat black. */
fun Modifier.pageBackground(): Modifier = this.drawBehind {
    // Amoled black stays pure black (a lifted pixel is a lit pixel); every other theme is a little lighter and cooler at the top.
    if (Tokens.background == Color.Black) drawRect(Color.Black) else drawRect(Brush.verticalGradient(listOf(androidx.compose.ui.graphics.lerp(Tokens.background, Color(0xFF2A3446), 0.16f), Tokens.background)))
}.then(if (Tokens.background == Color.Black || Tokens.projector) Modifier else Modifier.cinematicSurface())          // a vignette behind the page (none on pure black, none in Projector mode, which is about legibility)

/** The quiet tinted card shown while a poster loads or when there is none (same idea as the Mac app: a colour from the title). */
@Composable
/** [showTitle] false: a plain tinted tile (the TV posters carry their title under the picture, so the tile never adds or removes anything while a list scrolls). */
fun PosterPlaceholder(title: String, modifier: Modifier = Modifier, showTitle: Boolean = true, year: String? = null) {
    // A card of the app's own look for a title that has no picture (yet, or at all): the theme's card colour with a quiet wash of the accent, a little different for each title, the title in the app's
    // font and under it the year and the quality the name carries. Worked out once per title.
    val accent = Tokens.accent; val card = Tokens.card; val background = Tokens.background
    val brush = remember(title, accent, card, background) {
        var h = 1469598103934665603UL
        for (b in title.lowercase().toByteArray()) { h = (h xor b.toULong()) * 1099511628211UL }
        val strength = 0.10f + (h % 9UL).toFloat() / 100f          // 0.10 .. 0.18 of the accent in the top corner
        Brush.linearGradient(listOf(androidx.compose.ui.graphics.lerp(card, accent, strength), card, background))
    }
    val quality = remember(title) { app.streamsetu.core.data.repo.QualityBadges.from(listOf(title), 1).firstOrNull() }
    val line = remember(year, quality) { listOfNotNull(year?.takeIf { it.isNotBlank() }, quality).joinToString(" · ") }
    // While a list is moving fast the tile is drawn without its text (laying out up to four lines of text for every tile that scrolls in is what a text-only grid cannot afford); it appears when the list rests.
    val moving = LocalFastScroll.current?.value == true
    Box(modifier.background(brush), Alignment.BottomStart) {
        if (showTitle && !moving) Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Label(title, Tokens.row, Tokens.text.copy(alpha = 0.94f), FontWeight.SemiBold, maxLines = 4)
            if (line.isNotEmpty()) Label(line, Tokens.caption, Tokens.textSecondary, maxLines = 1)
        }
    }
}

/**
 * The picture of a title with the designed tile behind it. While the picture is on its way, or if it can never be had, the tile shows the title; when the picture arrives it fades in over the tile
 * (no fade on a low-end box), and the tile is dropped a moment later so a wall of finished posters carries nothing underneath. [model] is the picture's request or address.
 */
@Composable
fun PosterArt(title: String, model: Any?, modifier: Modifier = Modifier, year: String? = null, onError: () -> Unit = {}) {
    var state by remember(model) { mutableStateOf(0) }          // 0 on its way, 1 arrived, 2 failed for good
    var underlay by remember(model) { mutableStateOf(true) }
    LaunchedEffect(state) { if (state == 1) { kotlinx.coroutines.delay(260); underlay = false } else underlay = true }
    Box(modifier) {
        if (underlay || model == null) PosterPlaceholder(title, Modifier.fillMaxSize(), showTitle = state != 1, year = year)
        if (model != null) AsyncImage(model, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop, onSuccess = { state = 1 }, onError = { state = 2; onError() })
    }
}

/**
 * The wide picture of a hero when a title has only a portrait poster: a dimmed wash of the poster behind (decoded at a tiny size and stretched, so it is soft without any blur filter and costs
 * almost nothing, and it never moves) with the poster itself sharp in front, at its own shape. The television's hero puts the same wash behind its own poster.
 */
@Composable
fun PosterOnWash(url: String, title: String, modifier: Modifier = Modifier) {
    val context = androidx.compose.ui.platform.LocalContext.current
    Box(modifier.background(Tokens.card)) {
        WashBehindPoster(url)
        PosterArt(title, remember(url) { artworkRequest(context, url, 360, 540) }, Modifier.align(Alignment.TopCenter).padding(top = 64.dp, bottom = 120.dp).fillMaxHeight().aspectRatio(2f / 3f, matchHeightConstraintsFirst = true).clip(RoundedCornerShape(Tokens.radius)))
    }
}

/** The dimmed, soft layer behind a poster (see [PosterOnWash]): a 64 x 36 decode of the poster, filling the space, under a tint of the page colour. */
@Composable
fun WashBehindPoster(url: String) {
    val context = androidx.compose.ui.platform.LocalContext.current
    Box(Modifier.fillMaxSize()) {
        AsyncImage(remember(url) { artworkRequest(context, url, 64, 36) }, null, Modifier.fillMaxSize().graphicsLayer { alpha = 0.34f }, contentScale = ContentScale.Crop)
        Box(Modifier.fillMaxSize().background(Tokens.heroPosterTint))
    }
}

/**
 * Each title's resume fraction and watched tick, as one small state per title. Posters read only their own title's state, so a resume point saved during playback
 * (every 10 s) or a title marked watched redraws that title's bar or tick and nothing else. The app-wide map and set provided to every poster made each change
 * recompose every poster on screen. One store for the whole app, filled from the database flows outside composition (MainActivity); main thread only.
 * Bounded: past [CAPACITY] titles the states are let go, and posters composed again take fresh ones with the current values.
 */
@androidx.compose.runtime.Stable
class TitleMarksStore {
    init { latest = this }
    private val progress = HashMap<String, androidx.compose.runtime.MutableState<Float>>()
    private val watched = HashMap<String, androidx.compose.runtime.MutableState<Boolean>>()
    private var lastProgress: Map<String, Float> = emptyMap()
    private var lastWatched: Set<String> = emptySet()

    fun progress(id: String): Float = progress.getOrPut(id) { trim(); androidx.compose.runtime.mutableStateOf(lastProgress[id] ?: 0f) }.value
    fun watched(id: String): Boolean = watched.getOrPut(id) { trim(); androidx.compose.runtime.mutableStateOf(id in lastWatched) }.value

    /** A new progress map: only the states whose value changed are written. */
    fun applyProgress(map: Map<String, Float>) {
        lastProgress = map
        for ((id, s) in progress) { val v = map[id] ?: 0f; if (s.value != v) s.value = v }
    }

    /** A new watched set: only the states whose value changed are written. */
    fun applyWatched(set: Set<String>) {
        lastWatched = set
        for ((id, s) in watched) { val v = id in set; if (s.value != v) s.value = v }
    }

    /**
     * Past [CAPACITY] every state is let go. A poster still on screen keeps reading the state it was given, which is never written again, so each let-go state is
     * written once (after this frame, never during composition): its readers recompose, ask again and get a current state. Only those posters redraw, once.
     */
    private fun trim() {
        if (progress.size + watched.size <= CAPACITY) return
        val oldProgress = progress.values.toList(); val oldWatched = watched.values.toList()
        progress.clear(); watched.clear()
        retire(Runnable { oldProgress.forEach { it.value = RETIRED }; oldWatched.forEach { it.value = !it.value } })
    }

    /** Runs the write after the current composition (a test runs it at once). */
    internal var retire: (Runnable) -> Unit = { r -> android.os.Handler(android.os.Looper.getMainLooper()).post(r) }

    companion object {
        const val CAPACITY = 8_000; private const val RETIRED = -1f
        /** The store the screens use (one per app run), for the test command receiver to read what posters show. */
        @Volatile var latest: TitleMarksStore? = null
    }
}

/** The one [TitleMarksStore] of the app (static: it never changes, so providing it invalidates nothing). */
val LocalTitleMarks = androidx.compose.runtime.staticCompositionLocalOf { TitleMarksStore() }

/** A poster's resume bar: a fixed fraction when the list knows it, else the title's own saved point. Its own composable, so only the bar recomposes when it moves. */
@Composable
fun BoxScope.PosterProgressBar(itemId: String?, fixed: Float, height: androidx.compose.ui.unit.Dp, track: Color) {
    val marks = LocalTitleMarks.current
    val shown = if (fixed > 0f) fixed else itemId?.let { marks.progress(it) } ?: 0f
    if (shown > 0f) Box(Modifier.align(Alignment.BottomStart).fillMaxWidth().height(height).background(track)) { Box(Modifier.fillMaxWidth(shown.coerceIn(0f, 1f)).fillMaxHeight().background(Tokens.accent)) }
}

/** A poster's watched tick, from the title's own state. */
@Composable
fun BoxScope.PosterWatchedTick(itemId: String?) { if (itemId != null && LocalTitleMarks.current.watched(itemId)) WatchedTick() }

/** For each movie or series id: how far its download is (a series shows its most active episode). */
val LocalDownloadStatus = androidx.compose.runtime.compositionLocalOf<Map<String, Pair<app.streamsetu.core.data.repo.SaveState, Float>>> { emptyMap() }

/**
 * Builds [LocalDownloadStatus] from the saved list: the most active state per title, and the fraction in steps of 5 percent, so that
 * a download's every byte does not make a new map. The local compares values, so an equal map invalidates no poster.
 */
fun downloadStatusOf(saved: List<app.streamsetu.core.data.repo.SavedTitle>): Map<String, Pair<app.streamsetu.core.data.repo.SaveState, Float>> {
    val order = listOf(app.streamsetu.core.data.repo.SaveState.DOWNLOADING, app.streamsetu.core.data.repo.SaveState.QUEUED, app.streamsetu.core.data.repo.SaveState.PAUSED, app.streamsetu.core.data.repo.SaveState.FAILED, app.streamsetu.core.data.repo.SaveState.DONE)
    return saved.groupBy { it.seriesId ?: it.itemId }.mapValues { (_, list) -> list.minBy { order.indexOf(it.state) }.let { it.state to (Math.round(it.fraction * 20f) / 20f) } }
}

/** A small round badge at the bottom left of a poster for a title that is saved or being saved; the ring fills as it downloads. */
@Composable
fun BoxScope.DownloadBadge(state: app.streamsetu.core.data.repo.SaveState, fraction: Float, size: Dp = 22.dp) {
    Box(Modifier.align(Alignment.BottomStart).padding(start = 6.dp, bottom = 10.dp).size(size).background(Tokens.chipScrimSoft, CircleShape), Alignment.Center) {
        if (state == app.streamsetu.core.data.repo.SaveState.DOWNLOADING) androidx.compose.foundation.Canvas(Modifier.fillMaxSize().padding(1.dp)) {
            val stroke = androidx.compose.ui.graphics.drawscope.Stroke(width = 2.dp.toPx(), cap = androidx.compose.ui.graphics.StrokeCap.Round)
            drawArc(Color(0x40FFFFFF), 0f, 360f, false, style = stroke)
            drawArc(Color.White, -90f, 360f * fraction.coerceIn(0.04f, 1f), false, style = stroke)
        }
        val icon = when (state) {
            app.streamsetu.core.data.repo.SaveState.QUEUED -> Icons.Filled.Schedule
            app.streamsetu.core.data.repo.SaveState.DOWNLOADING -> Icons.Filled.ArrowDownward
            app.streamsetu.core.data.repo.SaveState.PAUSED -> Icons.Filled.Pause
            app.streamsetu.core.data.repo.SaveState.FAILED -> Icons.Filled.ErrorOutline
            app.streamsetu.core.data.repo.SaveState.DONE -> Icons.Filled.DownloadDone
        }
        Image(icon, null, Modifier.size(size * 0.55f), colorFilter = ColorFilter.tint(if (state == app.streamsetu.core.data.repo.SaveState.DONE) Color(0xFF66D98C) else Color.White))
    }
}

/** A green tick in the corner of a poster for something watched to the end. */
@Composable
fun BoxScope.WatchedTick(size: Dp = 20.dp) {
    Box(Modifier.align(Alignment.BottomEnd).padding(6.dp).size(size).background(Color(0xFF33B866), CircleShape), Alignment.Center) {
        Image(Icons.Filled.Check, "Watched", Modifier.size(size * 0.7f), colorFilter = ColorFilter.tint(Color.White))
    }
}

/** One clock for everything that shows the time or "what is on now": it ticks once a minute, on the minute, and only while something on screen is reading it and the app is started. */
object AppClock {
    private val scope = kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.SupervisorJob() + kotlinx.coroutines.Dispatchers.Default)
    val minute: kotlinx.coroutines.flow.StateFlow<Long> = kotlinx.coroutines.flow.flow {
        while (true) { val t = System.currentTimeMillis(); emit(t); kotlinx.coroutines.delay(60_000 - t % 60_000) }
    }.stateIn(scope, kotlinx.coroutines.flow.SharingStarted.WhileSubscribed(0), System.currentTimeMillis())
}

@Composable
fun rememberMinute(): androidx.compose.runtime.State<Long> = AppClock.minute.collectAsStateWithLifecycle()

/** Runs [block] now and then every [everyMs] while this part of the screen is shown and the app is started; it stops when either ends. */
@Composable
fun PollWhileShown(everyMs: Long, key: Any? = Unit, block: suspend () -> Unit) {
    val owner = androidx.lifecycle.compose.LocalLifecycleOwner.current
    val latest by androidx.compose.runtime.rememberUpdatedState(block)
    LaunchedEffect(key, everyMs) {
        owner.lifecycle.repeatOnLifecycle(androidx.lifecycle.Lifecycle.State.STARTED) { while (true) { latest(); kotlinx.coroutines.delay(everyMs) } }
    }
}

/**
 * The one request every list card and every prefetch uses, so identical pictures at identical sizes share one cache key (memory and disk).
 * The size is the card's exact size in pixels, so nothing larger than the card is ever decoded; the corners are baked into the decoded bitmap (done once per picture) so no clip is needed while it scrolls.
 * Nothing in it depends on focus. No crossfade (a second bitmap alive) and no animated decoder: a list shows still artwork only.
 * Hardware bitmaps are allowed, but Coil keeps a picture in software memory while a transformation (the baked corners) is applied.
 */
fun artworkRequest(context: android.content.Context, url: String, widthPx: Int, heightPx: Int, cornerPx: Float = 0f, memoryOnly: Boolean = false): ImageRequest =
    ImageRequest.Builder(context).data(url)
        .size(widthPx, heightPx).precision(coil.size.Precision.INEXACT)
        .allowHardware(true).crossfade(if (app.streamsetu.tv.Perf.lowEnd(context)) 0 else 180)          // fades in over the designed tile
        .memoryCachePolicy(coil.request.CachePolicy.ENABLED)
        // While a list is scrolling fast a picture that is not in memory is not read or decoded (that work competes with drawing); it is asked for again when the list rests.
        .diskCachePolicy(if (memoryOnly) coil.request.CachePolicy.DISABLED else coil.request.CachePolicy.ENABLED)
        .networkCachePolicy(if (memoryOnly) coil.request.CachePolicy.DISABLED else coil.request.CachePolicy.ENABLED)
        .apply { if (cornerPx > 0f) transformations(coil.transform.RoundedCornersTransformation(cornerPx)) }
        .apply { if (app.streamsetu.tv.trace.TestHooks.on) listener(onError = { r, e -> android.util.Log.w("Artwork", (r.data.toString().substringAfter("://").substringBefore('/')) + " " + e.throwable.javaClass.simpleName + ": " + e.throwable.message?.take(100)) }) }
        .build()

/** Asks for the picture of a title that has none (or whose picture failed): provided once at the top of the app. The second argument says the title had a picture that did not load. */
val LocalArtworkFiller = androidx.compose.runtime.compositionLocalOf<((String, Boolean) -> Unit)?> { null }
/** A tile without a picture is on screen (true) or gone (false): the express lane matches what is on screen first. */
val LocalTileVisibility = androidx.compose.runtime.compositionLocalOf<((String, Boolean) -> Unit)?> { null }

/** The ratings of the titles on screen (see [app.streamsetu.core.data.repo.RatingBadges]). */
val LocalRatings = androidx.compose.runtime.compositionLocalOf<app.streamsetu.core.data.repo.RatingBadges?> { null }
/** The rating values collected once for the whole app: a tile reads its own id from this State, so no poster runs a collector of its own. Null: the tile collects for itself (as before). */
val LocalRatingValues = androidx.compose.runtime.compositionLocalOf<State<Map<String, Double>>?> { null }

/**
 * The star rating of a tile: the one look on every title tile of every screen (theme tokens, small, in the corner of the poster, never focusable on its own, read out as "Rated 7.5 out of 10").
 * Shown only for a number the shared rule ([app.streamsetu.core.data.repo.DisplayRating]) accepts.
 */
@Composable
fun RatingBadge(value: Double, modifier: Modifier = Modifier, small: Boolean = false) {
    val text = String.format(java.util.Locale.US, "%.1f", value)
    Row(modifier.background(Tokens.chipScrim, RoundedCornerShape(5.dp)).padding(horizontal = 5.dp, vertical = 1.dp).semantics(mergeDescendants = true) { contentDescription = "Rated $text out of 10" },
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(2.dp)) {
        androidx.compose.foundation.Image(Icons.Filled.Star, null, Modifier.size(if (small) 9.dp else 11.dp), colorFilter = ColorFilter.tint(Tokens.gold))
        Label(text, if (small) 11.sp else Tokens.caption, Tokens.text, FontWeight.SemiBold, maxLines = 1)
    }
}

/** The rating badge of the title [itemId], read from the batch the screen's tiles ask for together (nothing per tile). Draws nothing when there is no credible rating. */
@Composable
fun TileRating(itemId: String?, modifier: Modifier = Modifier, small: Boolean = false) {
    val src = LocalRatings.current ?: return
    if (itemId == null) return
    remember(src, itemId) { src.want(itemId); itemId }          // a set insert and a poke, the same id again is ignored: no coroutine per tile
    val all = LocalRatingValues.current ?: src.values.collectAsState()
    val v by remember(itemId) { derivedStateOf { all.value[itemId] } }
    v?.let { RatingBadge(it, modifier, small) }
}

/** Reports a poster-less tile to the express lane for as long as it is composed. */
@Composable
fun ReportTileVisible(itemId: String?, hasPicture: Boolean) {
    val sink = LocalTileVisibility.current
    if (itemId != null && !hasPicture && sink != null) DisposableEffect(itemId) { sink(itemId, true); onDispose { sink(itemId, false) } }
}

/** True while a list has been scrolling for a moment (a held key), not for a single step. */
val LocalFastScroll = androidx.compose.runtime.compositionLocalOf<State<Boolean>?> { null }

/** The request for a card of the given size, built once for that picture and size. */
@Composable
internal fun rememberArtwork(url: String?, width: Dp, heightPerWidth: Pair<Int, Int>, corner: Dp): Any? {
    if (url.isNullOrBlank()) return null
    val context = androidx.compose.ui.platform.LocalContext.current
    val density = androidx.compose.ui.platform.LocalDensity.current
    val w = with(density) { width.roundToPx() }; val h = w * heightPerWidth.first / heightPerWidth.second          // the same integer arithmetic a prefetch uses, so both make the same cache key
    val px = with(density) { corner.toPx() }
    // One request per picture and size, whatever the list is doing: it is never rebuilt because scrolling started or stopped.
    return remember(url, w, h, px) { artworkRequest(context, url, w, h, px) }
}

/** A poster, 150 x 218 on the Mac scaled up: artwork, title and a quiet subtitle under it. A thin bar shows how far you are. */
@Composable
fun PosterCard(title: String, imageUrl: String?, onClick: () -> Unit, modifier: Modifier = Modifier, progress: Float = 0f, width: Dp = Tokens.posterWidth, subtitle: String? = null, badge: String? = null, itemId: String? = null, focusRequester: FocusRequester? = null, onFocusChange: (Boolean) -> Unit = {}, onLongClick: (() -> Unit)? = null,
               /** For a dense wall of posters on a small TV box: focus is a ring and a fill only (no scale, no clip). */
               dense: Boolean = false) {
    var cardFocused by remember { mutableStateOf(false) }
    ReportTileVisible(itemId, !imageUrl.isNullOrBlank())
    if (app.streamsetu.tv.trace.TestHooks.on) androidx.compose.runtime.SideEffect { app.streamsetu.tv.trace.TestCounters.bump("TileBody#$title") }          // test builds: each time this poster is composed again
    if (app.streamsetu.tv.trace.TestHooks.on) androidx.compose.runtime.DisposableEffect(Unit) { onDispose { app.streamsetu.tv.trace.TestCounters.bump("TileLeft#$title") } }          // test builds: the poster left the screen (a later draw is its return, not a redraw)
    Column(modifier.width(width).captionInView(), verticalArrangement = Arrangement.spacedBy(5.dp)) {
        Focusable(onClick, (if (focusRequester != null) Modifier.focusRequester(focusRequester) else Modifier).fillMaxWidth().aspectRatio(2f / 3f), container = if (imageUrl.isNullOrBlank()) Tokens.card else Color.Transparent, focusedContainer = if (imageUrl.isNullOrBlank()) Tokens.focusedSurface else Color.Transparent,
            clipContent = imageUrl.isNullOrBlank(), scaleOnFocus = if (dense) 1.0f else app.streamsetu.core.ui.motion.Motion.POSTER_FOCUS_SCALE, ringWidth = 2.5.dp, style = if (dense) TvFocusStyle.DENSE else TvFocusStyle.CARD, browse = true, onFocus = { cardFocused = it; onFocusChange(it) }, onLongClick = onLongClick, ringBand = true) { _ ->
            // With a picture to come, a flat dark tile is enough underneath (a title gradient only when there is no picture): less to draw and lay out per card.
            val filler = LocalArtworkFiller.current
            // No picture: the provider is asked for this title's own cover, and the tile fills in when it is saved.
            if (imageUrl.isNullOrBlank()) { if (itemId != null) LaunchedEffect(itemId) { filler?.invoke(itemId, false) }; PosterArt(title, null, Modifier.fillMaxSize().clip(RoundedCornerShape(Tokens.radius)), year = subtitle?.take(4)) }
            else PosterArt(title, rememberArtwork(imageUrl, width, 3 to 2, Tokens.radius), Modifier.fillMaxSize(), year = subtitle?.take(4), onError = { if (itemId != null) filler?.invoke(itemId, true) })
            PosterProgressBar(itemId, progress, 4.dp, Tokens.progressTrack)
            // The corner: the tag (new, favourite, series, 4K) first, the rating after it, so they never overlap.
            Row(Modifier.align(Alignment.TopEnd).padding(5.dp), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                if (badge != null) Box(Modifier.background(Tokens.chipScrim, RoundedCornerShape(5.dp)).padding(horizontal = 5.dp, vertical = 1.dp)) { Label(badge, Tokens.caption, Tokens.text, FontWeight.SemiBold) }
                TileRating(itemId)
            }
            if (itemId != null) LocalDownloadStatus.current[itemId]?.let { (st, f) -> DownloadBadge(st, f) }
            PosterWatchedTick(itemId)
            // The title appears over the picture only for the poster the remote is on, so a wall of posters stays clean (the picture already carries its own title).
            // Composed only while the remote is on this poster (a wall of posters carries no transition objects); it fades in over about 160 ms.
        }
        // The title is under the poster all the time, so nothing is drawn, laid out or faded when the remote arrives on it.
        Label(title, Tokens.caption, if (cardFocused) Color.White else Tokens.text, FontWeight.Medium, maxLines = 2, modifier = Modifier.padding(horizontal = 2.dp))
        if (subtitle != null) Label(subtitle, Tokens.caption, Tokens.textTertiary, modifier = Modifier.padding(horizontal = 2.dp))
    }
}

/** A card's title hangs under its picture, but the scroll that follows the remote brings only the focused picture into view, so on the bottom row the title ran off the screen. This makes that scroll include the title. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun Modifier.captionInView(): Modifier {
    val px = with(androidx.compose.ui.platform.LocalDensity.current) { 56.dp.toPx() }
    val responder = remember(px) {
        object : BringIntoViewResponder {
            override fun calculateRectForParent(localRect: Rect) = localRect.copy(bottom = localRect.bottom + px)
            override suspend fun bringChildIntoView(localRect: () -> Rect?) {}
        }
    }
    return this.bringIntoViewResponder(responder)
}

/** A wide 16:9 card (Continue Watching). */
@Composable
fun LandscapeCard(title: String, subtitle: String?, imageUrl: String?, onClick: () -> Unit, progress: Float = 0f, width: Dp = Tokens.landscapeWidth, badge: String? = null, onLongClick: (() -> Unit)? = null, itemId: String? = null,
                  /** Added to the card itself (the part that takes the remote), for example a screen-reader action. */ cardModifier: Modifier = Modifier) {
    Column(Modifier.width(width).captionInView(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Focusable(onClick, Modifier.fillMaxWidth().aspectRatio(16f / 9f).then(cardModifier), container = if (imageUrl.isNullOrBlank()) Tokens.card else Color.Transparent, focusedContainer = if (imageUrl.isNullOrBlank()) Tokens.focusedSurface else Color.Transparent, clipContent = imageUrl.isNullOrBlank(), onLongClick = onLongClick, ringBand = true, browse = true) { _ ->
            // The picture is the only layer drawn once it is there (its own placeholder is a flat tile); a card with no picture gets the title tile.
            val filler = LocalArtworkFiller.current
            if (imageUrl.isNullOrBlank()) { if (itemId != null) LaunchedEffect(itemId) { filler?.invoke(itemId, false) }; PosterPlaceholder(title, Modifier.fillMaxSize(), showTitle = false) }
            else AsyncImage(rememberArtwork(imageUrl, width, 9 to 16, Tokens.radius), title, Modifier.fillMaxSize(), contentScale = ContentScale.Crop, placeholder = ColorPainter(Tokens.card), error = ColorPainter(Tokens.card), onError = { if (itemId != null) filler?.invoke(itemId, true) })
            // The progress fills in to where it is when the card first appears.
            if (progress > 0f) Box(Modifier.align(Alignment.BottomStart).fillMaxWidth().height(4.dp).progressFill(progress, Tokens.progressTrack, Tokens.accent))
            if (badge != null) Box(Modifier.align(Alignment.TopStart).padding(6.dp).background(Tokens.accent, RoundedCornerShape(4.dp)).padding(horizontal = 6.dp, vertical = 1.dp)) { Label(badge, Tokens.caption, Color(0xFF04141A), FontWeight.Bold) }
        }
        Label(title, Tokens.row, Tokens.text, FontWeight.Medium, maxLines = 2, modifier = Modifier.padding(horizontal = 2.dp))
        if (subtitle != null) Label(subtitle, Tokens.caption, Tokens.textTertiary, modifier = Modifier.padding(horizontal = 2.dp))
    }
}

/** Up to two capital letters for a channel with no logo: a provider prefix such as "FR|" or "UK:" is skipped, then the first letters of the first two words. */
private val PROVIDER_PREFIX = Regex("^\\s*[A-Za-z0-9]{1,4}\\s*[|:\\-]+\\s*")
private val NOT_A_WORD = Regex("[^\\p{L}\\p{N}]+")

internal fun channelInitials(name: String): String {
    val cleaned = name.replace(PROVIDER_PREFIX, "").ifBlank { name }
    val words = cleaned.split(NOT_A_WORD).filter { it.isNotEmpty() }
    return when {
        words.isEmpty() -> "?"
        words.size == 1 -> words[0].take(2).uppercase()
        else -> (words[0].take(1) + words[1].take(1)).uppercase()
    }
}

/** A calm tint per channel name (one of a few hues at low strength, over the card colour), so the badges differ but never shout. */
internal fun channelBadgeHue(name: String): Float = (name.hashCode().toLong() and 0x7fffffff).rem(6).toInt() * 60f

@Composable
fun ChannelLogo(url0: String?, name: String, size: Dp = 30.dp) {
    // A channel with no logo of its own may have one from the public channel database (an overlay; the playlist's own logo always wins).
    val url = if (url0.isNullOrBlank()) app.streamsetu.core.data.guidehub.GuideOverlay.logoForName(name) else url0
    val badge = androidx.compose.ui.graphics.Color.hsv(channelBadgeHue(name), 0.35f, 0.42f)
    Box(Modifier.size(size).clip(RoundedCornerShape(Tokens.radiusSmall)).background(if (url.isNullOrBlank()) badge.copy(alpha = 0.55f) else Tokens.elevated), Alignment.Center) {
        if (url.isNullOrBlank()) Label(channelInitials(name), (size.value * 0.38f).coerceIn(12f, 22f).sp, Tokens.text, FontWeight.Bold)
        else AsyncImage(rememberArtwork(url, size - 10.dp, 1 to 1, 0.dp), name, Modifier.fillMaxSize().padding(5.dp), contentScale = ContentScale.Fit)
    }
}

@Composable
fun SectionTitle(text: String, modifier: Modifier = Modifier) = Label(text, Tokens.heading, Tokens.text, FontWeight.SemiBold, modifier = modifier.padding(bottom = 6.dp))

@Composable
fun EmptyState(title: String, message: String, modifier: Modifier = Modifier, action: (@Composable () -> Unit)? = null) {
    Column(modifier.fillMaxSize(), Arrangement.Center, Alignment.CenterHorizontally) {
        Label(title, Tokens.title, Tokens.text, FontWeight.SemiBold)
        Spacer(Modifier.height(8.dp))
        Label(message, Tokens.body, Tokens.textSecondary, maxLines = 3, modifier = Modifier.widthIn(max = 640.dp))
        if (action != null) { Spacer(Modifier.height(20.dp)); action() }
    }
}

/**
 * A text box for a remote. It shows the value like a button; pressing OK opens the keyboard (and only then), Done or Back closes it and
 * returns to the list. A field that took the keyboard the moment it was focused would trap the remote on it.
 */
@Composable
fun TvTextField(value: String, onChange: (String) -> Unit, placeholder: String, modifier: Modifier = Modifier, secret: Boolean = false, onDone: () -> Unit = {}, compact: Boolean = false, leadingIcon: ImageVector? = null) {
    var editing by remember { mutableStateOf(false) }
    val keyboard = androidx.compose.ui.platform.LocalSoftwareKeyboardController.current
    val requester = remember { androidx.compose.ui.focus.FocusRequester() }
    val rowRequester = remember { androidx.compose.ui.focus.FocusRequester() }
    var gotFocus by remember { mutableStateOf(false) }
    LaunchedEffect(editing) { gotFocus = false; if (editing) { runCatching { requester.requestFocus() }; keyboard?.show() } }
    // The compact field (the folder search) is a quiet pill: a soft fill, no border, the same look as the sidebar entries; it brightens when the remote is on it and while it is being typed in.
    Focusable({ editing = true }, modifier.focusRequester(rowRequester), shape = if (compact) RoundedCornerShape(50) else RoundedCornerShape(Tokens.radius), container = if (compact) Color(0x14FFFFFF) else Tokens.card, focusedContainer = if (compact) Color(0x33FFFFFF) else Tokens.elevated, scaleOnFocus = if (compact) 1.0f else 1.02f,
        hairline = !compact, showRing = !compact, style = if (compact) TvFocusStyle.DENSE else TvFocusStyle.CARD) { fieldFocused ->
        Row(Modifier.fillMaxWidth().then(if (compact) Modifier.heightIn(min = 40.dp) else Modifier).padding(horizontal = if (compact) 14.dp else 18.dp, vertical = if (compact) 8.dp else 14.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(if (compact) 8.dp else 10.dp)) {
            if (leadingIcon != null) Image(leadingIcon, null, Modifier.size(if (compact) 16.dp else 14.dp), colorFilter = ColorFilter.tint(if (compact && (fieldFocused || editing)) Color.White else Tokens.textTertiary))
            Box(Modifier.weight(1f)) {
            if (editing) {
                BasicTextField(
                    value, onChange, Modifier.fillMaxWidth().focusRequester(requester).onFocusChanged { f -> if (f.isFocused) gotFocus = true else if (gotFocus) { editing = false } },
                    textStyle = TextStyle(color = if (compact) Color.White else Tokens.text, fontSize = if (compact) Tokens.row else Tokens.body), singleLine = true, cursorBrush = SolidColor(Tokens.accent),
                    visualTransformation = if (secret) PasswordVisualTransformation() else VisualTransformation.None,
                    keyboardOptions = KeyboardOptions(imeAction = androidx.compose.ui.text.input.ImeAction.Done),
                    keyboardActions = androidx.compose.foundation.text.KeyboardActions(onDone = { editing = false; keyboard?.hide(); runCatching { rowRequester.requestFocus() }; onDone() }),
                )
            } else {
                val shown = if (secret && value.isNotEmpty()) "•".repeat(value.length.coerceAtMost(24)) else value
                if (value.isEmpty()) Label(placeholder, if (compact) Tokens.row else Tokens.body, if (compact && fieldFocused) Color(0xCCFFFFFF) else Tokens.textTertiary) else Label(shown, if (compact) Tokens.row else Tokens.body, if (compact && fieldFocused) Color.White else Tokens.text)
            }
            }
        }
    }
}

@Composable
fun Spinner(modifier: Modifier = Modifier, size: Dp = 28.dp) {
    // A thin ring with a short bright arc that turns. The turning is a layer property, so nothing is redrawn or recomposed while it spins.
    val t = androidx.compose.animation.core.rememberInfiniteTransition(label = "spin")
    val turn by t.animateFloat(0f, 360f, androidx.compose.animation.core.infiniteRepeatable(androidx.compose.animation.core.tween(900, easing = androidx.compose.animation.core.LinearEasing)), label = "turn")
    Box(modifier.size(size).graphicsLayer { rotationZ = turn }.drawBehind {
        val w = 3.dp.toPx(); val inset = w / 2
        val box = androidx.compose.ui.geometry.Size(this.size.width - w, this.size.height - w)
        drawArc(Color.White.copy(alpha = 0.22f), 0f, 360f, false, androidx.compose.ui.geometry.Offset(inset, inset), box, style = androidx.compose.ui.graphics.drawscope.Stroke(w))
        drawArc(Color.White, 0f, 100f, false, androidx.compose.ui.geometry.Offset(inset, inset), box, style = androidx.compose.ui.graphics.drawscope.Stroke(w, cap = androidx.compose.ui.graphics.StrokeCap.Round))
    })
}

/** Shown for the moment before a page has its data, instead of a misleading "nothing here". */
@Composable
fun Loading(modifier: Modifier = Modifier) {
    // The brand loader (the television's dot breathing, a ribbon of light circling it) instead of a plain spinner.
    Box(modifier.fillMaxSize(), Alignment.Center) { Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) { BrandLoader(size = 34.dp); Label("Loading…", Tokens.row, Tokens.textSecondary) } }
}

/** A short fade-and-rise when a page appears, so moving between sections feels smooth instead of cutting. Alpha and translation only, and it stops at once under reduced motion. */
@Composable
fun FadeIn(key: Any, modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    val reduced = app.streamsetu.core.ui.motion.LocalReducedMotion.current
    val a = remember(key) { androidx.compose.animation.core.Animatable(if (reduced) 1f else 0f) }
    LaunchedEffect(key) { if (!reduced) a.animateTo(1f, androidx.compose.animation.core.tween(app.streamsetu.core.ui.motion.Motion.SCREEN, easing = app.streamsetu.core.ui.motion.Motion.Standard)) }
    Box(modifier.graphicsLayer { alpha = a.value; translationY = (1f - a.value) * 12.dp.toPx() }) { content() }
}

/**
 * Lets a horizontal row start [by] to the left of where it is placed, so a card that grows on focus (and its frame and glow) is not cut off at the row's left edge. The row is wider by [by]
 * and shifted left by it; give its content the same amount of start padding so the first card still sits where it did.
 */
fun Modifier.bleedStart(by: androidx.compose.ui.unit.Dp): Modifier = this.layout { measurable, constraints ->
    val d = by.roundToPx()
    val p = measurable.measure(if (constraints.hasBoundedWidth) constraints.copy(minWidth = constraints.maxWidth + d, maxWidth = constraints.maxWidth + d) else constraints)
    layout((p.width - d).coerceAtLeast(0), p.height) { p.place(-d, 0) }
}

/**
 * Asks for focus on the next frames, with no timers: the first ask comes once the new target has been laid out, and each ask is checked one frame later. It stops the moment [done] says the
 * remote is where it should be (or no longer should be taken there), and it ends at once when the LaunchedEffect it runs in is replaced by a newer request, so a stale request from an earlier
 * mode can never fire.
 */
/** Puts the remote on [target] as soon as it can take it: on the frames after it is laid out, until it holds the remote. Used where a screen or a dialog opens, in place of waiting a fixed time. */
suspend fun requestFocusSoon(target: androidx.compose.ui.focus.FocusRequester, frames: Int = 8) =
    requestFocusOnFrames(frames, { target.requestFocus() }, { FocusMemory.focused === target })

suspend fun requestFocusOnFrames(frames: Int = 4, request: () -> Unit, done: () -> Boolean) {
    // Each wait for a frame makes the whole screen draw one (about 20 to 45 ms of GPU on a Fire TV Stick), so the loop asks once per frame and looks at the answer at once; it waits a second frame only when the first ask has not landed.
    repeat(frames) {
        androidx.compose.runtime.withFrameNanos { }
        runCatching { request() }
        if (done()) return
        androidx.compose.runtime.withFrameNanos { }
        if (done()) return
    }
}
