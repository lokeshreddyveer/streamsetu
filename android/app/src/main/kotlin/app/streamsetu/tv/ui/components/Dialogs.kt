package app.streamsetu.tv.ui.components

import kotlinx.coroutines.launch
import app.streamsetu.tv.ui.theme.ui
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import app.streamsetu.core.model.*
import app.streamsetu.core.ui.motion.Motion
import app.streamsetu.core.ui.motion.slideFade
import app.streamsetu.tv.ui.theme.Tokens
import kotlinx.coroutines.delay

/** The dim behind a dialog or sheet fades in instead of appearing at once. */
@Composable
fun Modifier.dialogScrim(): Modifier {
    val reduced = app.streamsetu.core.ui.motion.LocalReducedMotion.current
    var shown by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { shown = true }
    val a = androidx.compose.animation.core.animateFloatAsState(if (shown) 1f else 0f, if (reduced) androidx.compose.animation.core.snap() else androidx.compose.animation.core.tween(Motion.SHORT), label = "scrim")
    return this.drawBehind { drawRect(Tokens.scrimStrong.copy(alpha = Tokens.scrimStrong.alpha * a.value)) }
}

/** A dialog's card rises a little and fades in. */
@Composable
fun Modifier.popIn(): Modifier {
    var shown by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { shown = true }
    return this.slideFade(shown, fromY = 14.dp, durationMs = Motion.SHORT)
}

/**
 * Every dialog and sheet of the television app. It is its own window, so it must not inherit the page's rail shortcut (Left would show the rail behind it), and what it holds is not
 * the page's remembered focus (so closing a menu gives the remote back to the card that opened it).
 */
@Composable
fun TvDialog(onDismissRequest: () -> Unit, properties: DialogProperties = DialogProperties(), content: @Composable () -> Unit) {
    Dialog(onDismissRequest = onDismissRequest, properties = properties) {
        androidx.compose.runtime.CompositionLocalProvider(LocalRailReveal provides null, LocalInOverlay provides true, content = content)
    }
}

/** One entry of a [ContextMenu]. A [danger] entry (remove, delete, erase) is shown last, apart from the rest and in red; the cursor never starts on it. */
data class MenuAction(val label: String, val icon: ImageVector, val enabled: Boolean = true, val danger: Boolean = false, val run: () -> Unit)

/**
 * The menu opened by holding OK on a folder, poster or channel. It is part of the screen, not a card floating over it: a sheet on the right edge over a soft fade (the page stays
 * visible on the left), plain rows, and a white pill on the row the remote is on, the same as the player's controls. The remote starts on the first row that is not destructive;
 * destructive rows (remove, delete, erase) come last, apart and in red.
 */
@Composable
fun ContextMenu(title: String, subtitle: String? = null, actions: List<MenuAction>, onClose: () -> Unit) {
    val first = remember { FocusRequester() }
    // The first frame after it is laid out, not a fixed wait.
    LaunchedEffect(Unit) {
        app.streamsetu.tv.UISound.play(app.streamsetu.tv.UISoundEvent.MENU_OPEN)
        repeat(8) { androidx.compose.runtime.withFrameNanos { }; if (runCatching { first.requestFocus() }.isSuccess) return@LaunchedEffect }
    }
    DisposableEffect(Unit) { onDispose { app.streamsetu.tv.UISound.play(app.streamsetu.tv.UISoundEvent.MENU_CLOSE) } }
    // This menu usually opens while OK is still held; see [SelectKeyGuard].
    val guard = remember { SelectKeyGuard() }
    LaunchedEffect(Unit) { while (!guard.armed) { delay(60); guard.tick() } }
    val reduced = app.streamsetu.core.ui.motion.LocalReducedMotion.current
    var shown by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { shown = true }
    val enter by androidx.compose.animation.core.animateFloatAsState(if (shown) 1f else 0f, if (reduced) androidx.compose.animation.core.snap() else androidx.compose.animation.core.tween(110), label = "menuIn")
    TvDialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Box(
            Modifier.fillMaxSize()
                .drawBehind { drawRect(androidx.compose.ui.graphics.Brush.horizontalGradient(0.30f to Color.Transparent, 0.62f to Tokens.sheetScrimMid, 1f to Tokens.background.copy(alpha = 0.95f)), alpha = enter) }
                .onPreviewKeyEvent { e -> SelectKeyGuard.isSelect(e) && guard.swallow(SelectKeyGuard.isDown(e), e.nativeKeyEvent.downTime) },
            Alignment.CenterEnd,
        ) {
            // 460 dp, and wider with larger text (up to 540), so labels are not squeezed.
            val menuWidth = (460f + (maxOf(1f, androidx.compose.ui.platform.LocalDensity.current.fontScale) - 1f) * 120f).coerceAtMost(540f).ui
            Column(
                Modifier.fillMaxHeight().width(menuWidth).padding(end = Tokens.safeHorizontal, top = Tokens.safeVertical, bottom = Tokens.safeVertical)
                    .graphicsLayer { alpha = enter; translationX = (1f - enter) * 28.dp.toPx() },
                verticalArrangement = Arrangement.Center,
            ) {
                Label(title, Tokens.title, Tokens.text, FontWeight.Bold, maxLines = 2)
                if (subtitle != null) Label(subtitle, Tokens.small, Tokens.textSecondary, maxLines = 2, modifier = Modifier.padding(top = 2.dp))
                Spacer(Modifier.height(18.dp))
                val ordered = actions.filter { !it.danger } + actions.filter { it.danger }
                val firstEnabled = ordered.indexOfFirst { it.enabled && !it.danger }.takeIf { it >= 0 } ?: ordered.indexOfFirst { it.enabled }
                Column(Modifier.heightIn(max = 520.ui).verticalScroll(androidx.compose.foundation.rememberScrollState()), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    ordered.forEachIndexed { idx, a ->
                        if (a.danger && (idx == 0 || !ordered[idx - 1].danger)) Spacer(Modifier.height(14.dp))
                        Focusable(
                            { if (a.enabled) { onClose(); a.run() } else app.streamsetu.tv.UISound.play(app.streamsetu.tv.UISoundEvent.ERROR) },
                            (if (idx == firstEnabled) Modifier.focusRequester(first) else Modifier).fillMaxWidth(),
                            shape = RoundedCornerShape(14.dp), container = Color.Transparent, focusedContainer = Color(0x2EFFFFFF), scaleOnFocus = 1.0f, ringBand = false, showRing = false, selectSound = null,
                        ) { f ->
                            Row(Modifier.heightIn(min = 54.ui).padding(horizontal = 16.dp, vertical = 9.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                                val tint = when { !a.enabled -> Tokens.textTertiary; a.danger -> Tokens.danger; f -> Tokens.accent; else -> Tokens.textSecondary }
                                Image(a.icon, null, Modifier.size(22.ui), colorFilter = ColorFilter.tint(tint))
                                Label(a.label, Tokens.row, if (!a.enabled) Tokens.textTertiary else if (a.danger) Tokens.danger else Color.White, maxLines = 2)
                            }
                        }
                    }
                }
            }
        }
    }
}

/** A number pad the remote can use. [create] asks twice (new PIN); otherwise it checks the PIN. Wrong PINs shake nothing and simply ask again. */
@Composable
fun PinDialog(create: Boolean, check: (String) -> Boolean, onDone: (String) -> Unit, onClose: () -> Unit) {
    var entered by remember { mutableStateOf("") }
    var firstEntry by remember { mutableStateOf<String?>(null) }
    var message by remember { mutableStateOf<String?>(null) }
    val first = remember { FocusRequester() }
    var checking by remember { mutableStateOf(false) }
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    LaunchedEffect(Unit) { app.streamsetu.tv.ui.components.requestFocusSoon(first, 8) }
    fun press(d: String) {
        if (entered.length >= 4 || checking) return
        entered += d
        if (entered.length == 4) {
            val pin = entered; entered = ""
            when {
                // The check hashes the PIN (a deliberately slow step, a quarter of a second or more): it runs off the main thread, and presses wait for it.
                !create -> { checking = true; scope.launch { val ok = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Default) { check(pin) }; checking = false
                    if (ok) onDone(pin) else { message = "That PIN is not right."; app.streamsetu.tv.UISound.play(app.streamsetu.tv.UISoundEvent.ERROR) } } }
                firstEntry == null -> { firstEntry = pin; message = "Enter it once more to confirm." }
                firstEntry == pin -> onDone(pin)
                else -> { firstEntry = null; message = "The two PINs did not match. Start again." }
            }
        }
    }
    TvDialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Box(Modifier.fillMaxSize().dialogScrim(), Alignment.Center) {
            Column(Modifier.popIn().width(360.ui).background(Tokens.card, RoundedCornerShape(Tokens.radiusLarge)).border(1.dp, Tokens.lineStrong, RoundedCornerShape(Tokens.radiusLarge)).padding(16.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Label(if (create) (if (firstEntry == null) "Create a PIN" else "Confirm your PIN") else "Enter PIN", Tokens.title, Tokens.text, FontWeight.Bold)
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) { repeat(4) { Box(Modifier.size(12.dp).background(if (it < entered.length) Tokens.accent else Tokens.elevated, RoundedCornerShape(50))) } }
                Label(message ?: if (create) "Four digits. Locked folders ask for it." else " ", Tokens.small, if (message != null) Tokens.warning else Tokens.textSecondary, maxLines = 2)
                listOf(listOf("1", "2", "3"), listOf("4", "5", "6"), listOf("7", "8", "9"), listOf("⌫", "0", "")).forEach { row ->
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        row.forEach { k ->
                            if (k.isEmpty()) Spacer(Modifier.size(width = 62.dp, height = 40.dp))
                            else Focusable({ if (k == "⌫") entered = entered.dropLast(1) else press(k) }, (if (k == "5") Modifier.focusRequester(first) else Modifier).size(width = 62.dp, height = 40.dp), scaleOnFocus = 1.04f) { _ ->
                                Box(Modifier.fillMaxSize(), Alignment.Center) { Label(k, Tokens.title, Tokens.text, FontWeight.SemiBold) }
                            }
                        }
                    }
                }
            }
        }
    }
}

/** The sort side sheet: it slides in from the right edge, shows only the choices this catalog can honestly offer, and applies on request. */
@Composable
fun SortSheet(kind: ContentKind, current: SortSpec, availability: SortAvailability, onApply: (SortSpec) -> Unit, onClose: () -> Unit) {
    var draft by remember { mutableStateOf(current) }
    val first = remember { FocusRequester() }
    LaunchedEffect(Unit) { app.streamsetu.tv.ui.components.requestFocusSoon(first, 8) }
    var shown by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { shown = true }
    val fields = availability.offers(kind)
    fun natural(f: SortField) = when (f) {
        SortField.NAME -> "A to Z" to "Z to A"
        SortField.ADDED, SortField.YEAR, SortField.RECENTLY_WATCHED -> "Newest first" to "Oldest first"
        SortField.RATING -> "Highest first" to "Lowest first"
        else -> "As the provider lists" to "Reversed"
    }
    TvDialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Box(Modifier.fillMaxSize().dialogScrim(), Alignment.CenterEnd) {
            Column(
                Modifier.slideFade(shown, fromX = 40.dp, durationMs = Motion.SCREEN).padding(end = 16.dp).width(400.ui).fillMaxHeight(0.92f).background(Tokens.card, RoundedCornerShape(Tokens.radiusLarge)).border(1.dp, Tokens.lineStrong, RoundedCornerShape(Tokens.radiusLarge)).padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                Label("Sort", Tokens.title, Tokens.text, FontWeight.Bold)
                LazyColumn(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    item { Eyebrow("Order by", Modifier.padding(vertical = 4.dp)) }
                    items(fields, key = { it.name }) { f ->
                        val on = draft.field == f
                        Focusable({ draft = draft.copy(field = f) }, (if (on) Modifier.focusRequester(first) else Modifier).fillMaxWidth(), scaleOnFocus = 1.0f) { _ ->
                            Row(Modifier.padding(horizontal = 12.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                                Label(f.label, Tokens.row, if (on) Tokens.accent else Tokens.text, modifier = Modifier.weight(1f))
                                if (on) Image(Icons.Filled.Check, null, Modifier.size(15.dp), colorFilter = ColorFilter.tint(Tokens.accent))
                            }
                        }
                    }
                    item { Eyebrow("Direction", Modifier.padding(top = 10.dp, bottom = 4.dp)) }
                    item {
                        val (a, b) = natural(draft.field)
                        Focusable({ draft = draft.copy(ascending = !draft.ascending) }, Modifier.fillMaxWidth(), scaleOnFocus = 1.0f) { _ ->
                            Row(Modifier.padding(horizontal = 12.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                Image(if (draft.ascending) Icons.Filled.ArrowDownward else Icons.Filled.ArrowUpward, null, Modifier.size(15.dp), colorFilter = ColorFilter.tint(Tokens.accent))
                                Label(if (draft.ascending) a else b, Tokens.row, Tokens.text)
                            }
                        }
                    }
                    item { Eyebrow("Also", Modifier.padding(top = 10.dp, bottom = 4.dp)) }
                    item { ToggleRow("Favorites first", draft.favoritesFirst) { draft = draft.copy(favoritesFirst = it) } }
                    if (kind != ContentKind.CHANNEL) item { ToggleRow("Unwatched first", draft.unwatchedFirst) { draft = draft.copy(unwatchedFirst = it) } }
                }
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    TvButton("Apply", { onApply(draft); onClose() }, primary = true)
                    TvButton("Reset", { draft = SortSpec.defaultFor(kind) })
                }
            }
        }
    }
}

@Composable
fun ToggleRow(label: String, on: Boolean, onChange: (Boolean) -> Unit) {
    Focusable({ onChange(!on) }, Modifier.fillMaxWidth(), scaleOnFocus = 1.0f, style = app.streamsetu.tv.ui.components.TvFocusStyle.DENSE) { _ ->
        Row(Modifier.padding(horizontal = 12.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            Label(label, Tokens.row, Tokens.text, modifier = Modifier.weight(1f))
            Image(if (on) Icons.Filled.CheckCircle else Icons.Filled.RadioButtonUnchecked, null, Modifier.size(17.dp), colorFilter = ColorFilter.tint(if (on) Tokens.accent else Tokens.textTertiary))
        }
    }
}

/** Local corrections to a title and its picture. The provider's data is not changed, and "Use the provider's" removes the correction. */
@Composable
fun OverrideDialog(title: String, poster: String, onSave: (String, String) -> Unit, onReset: () -> Unit, onClose: () -> Unit) {
    var t by remember { mutableStateOf(title) }
    var p by remember { mutableStateOf(poster) }
    TvDialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Box(Modifier.fillMaxSize().dialogScrim(), Alignment.Center) {
            Column(Modifier.popIn().width(560.ui).background(Tokens.card, RoundedCornerShape(Tokens.radiusLarge)).border(1.dp, Tokens.lineStrong, RoundedCornerShape(Tokens.radiusLarge)).padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Label("Edit details", Tokens.title, Tokens.text, FontWeight.Bold)
                Label("Only changes how it looks on this device. The provider's data is not touched.", Tokens.small, Tokens.textSecondary, maxLines = 2)
                TvTextField(t, { t = it }, "Title", Modifier.fillMaxWidth())
                TvTextField(p, { p = it }, "Picture address (optional)", Modifier.fillMaxWidth())
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    TvButton("Save", { onSave(t, p) }, primary = true)
                    TvButton("Use the provider's", onReset)
                }
            }
        }
    }
}

/** A side sheet with a long, scrolling list of single choices (a category, a source). The current one is ticked and starts under the remote; Back closes it and gives the remote back. */
@Composable
fun OptionSheet(title: String, options: List<Pair<String, String>>, selectedId: String?, onPick: (String) -> Unit, onClose: () -> Unit) {
    val first = remember { FocusRequester() }
    val start = options.indexOfFirst { it.first == selectedId }.coerceAtLeast(0)
    val state = androidx.compose.foundation.lazy.rememberLazyListState(maxOf(0, start - 3))
    LaunchedEffect(Unit) { app.streamsetu.tv.ui.components.requestFocusSoon(first, 8) }
    var shown by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { shown = true }
    TvDialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Box(Modifier.fillMaxSize().dialogScrim(), Alignment.CenterEnd) {
            Column(Modifier.slideFade(shown, fromX = 40.dp, durationMs = Motion.SCREEN).padding(end = 16.dp).width(440.ui).fillMaxHeight(0.92f).background(Tokens.card, RoundedCornerShape(Tokens.radiusPanel)).padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Label(title, Tokens.title, Tokens.text, FontWeight.SemiBold)
                LazyColumn(Modifier.weight(1f), state = state, verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    items(options, key = { it.first }) { (id, label) ->
                        val on = id == selectedId
                        Focusable({ onPick(id); onClose() }, (if (id == (options.getOrNull(start)?.first)) Modifier.focusRequester(first) else Modifier).fillMaxWidth(), shape = RoundedCornerShape(Tokens.radius), container = Color.Transparent, scaleOnFocus = 1.0f) { _ ->
                            Row(Modifier.padding(horizontal = 12.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                                Label(label, Tokens.row, if (on) Color.White else Tokens.textSecondary, if (on) FontWeight.SemiBold else FontWeight.Normal, modifier = Modifier.weight(1f), maxLines = 2)
                                if (on) Image(Icons.Filled.Check, null, Modifier.size(18.dp), colorFilter = ColorFilter.tint(Color.White))
                            }
                        }
                    }
                }
            }
        }
    }
}
