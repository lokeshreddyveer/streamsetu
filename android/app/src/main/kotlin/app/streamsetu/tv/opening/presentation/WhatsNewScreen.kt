package app.streamsetu.tv.opening.presentation

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Bolt
import androidx.compose.material.icons.filled.Forward10
import androidx.compose.material.icons.filled.GridView
import androidx.compose.material.icons.filled.PlayCircle
import androidx.compose.material.icons.filled.Public
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.streamsetu.tv.opening.startup.AppRelease
import app.streamsetu.tv.opening.startup.StartupCoordinator
import app.streamsetu.tv.ui.components.Label
import app.streamsetu.tv.ui.screens.library.PrimaryAction
import app.streamsetu.tv.ui.screens.library.StartBackground
import app.streamsetu.tv.ui.screens.library.TileIcon
import app.streamsetu.tv.ui.screens.library.riseIn
import app.streamsetu.tv.ui.theme.Tokens

/**
 * What's New, read from WhatsNew.json (its "android" entries), the file the Mac and iPhone apps use too: one entry per released version, newest first. The build copies it
 * into the app, and android/release.sh refuses a version that has no entry, so the screen is never left describing an older release. After an update it shows every entry
 * newer than the version last opened, at most [MAX_ROWS] rows. Keep only what is true on Android.
 */
object WhatsNewContent {
    data class Row(val icon: ImageVector, val title: String, val text: String)
    data class Release(val version: String, val rows: List<Row>)
    const val MAX_ROWS = 8

    /** The file's symbol names (SF Symbols, shared with Apple) drawn with the nearest Material icon. */
    fun icon(symbol: String): ImageVector = when {
        symbol == "bolt" -> Icons.Filled.Bolt
        symbol.startsWith("goforward") || symbol.startsWith("gobackward") -> Icons.Filled.Forward10
        symbol.contains("play") -> Icons.Filled.PlayCircle
        symbol.contains("globe") -> Icons.Filled.Public
        symbol.contains("square.grid") || symbol.contains("rectangle") -> Icons.Filled.GridView
        else -> Icons.Filled.AutoAwesome
    }

    fun parse(json: String): List<Release> = runCatching {
        val list = org.json.JSONObject(json).getJSONArray("android")
        (0 until list.length()).map { i ->
            val r = list.getJSONObject(i); val rows = r.getJSONArray("rows")
            Release(r.getString("version"), (0 until rows.length()).map { j -> rows.getJSONObject(j).let { Row(icon(it.getString("symbol")), it.getString("title"), it.getString("text")) } })
        }
    }.getOrDefault(emptyList())

    fun load(context: android.content.Context): List<Release> = runCatching { context.assets.open("WhatsNew.json").bufferedReader().use { parse(it.readText()) } }.getOrDefault(emptyList())

    /** Version order by number: 0.30.0 after 0.9.0. */
    fun compare(a: String, b: String): Int {
        val x = a.split('.').map { it.toIntOrNull() ?: 0 }; val y = b.split('.').map { it.toIntOrNull() ?: 0 }
        for (i in 0 until maxOf(x.size, y.size)) { val c = (x.getOrElse(i) { 0 }).compareTo(y.getOrElse(i) { 0 }); if (c != 0) return c }
        return 0
    }

    /** Every release after [seen] up to [current], newest first, at most [MAX_ROWS] rows; with nothing newer known, the newest release up to [current]. */
    fun rows(list: List<Release>, seen: String?, current: String): List<Row> {
        val upToCurrent = list.filter { compare(it.version, current) <= 0 }
        var chosen = if (seen == null) emptyList() else upToCurrent.filter { compare(it.version, seen) > 0 }
        if (chosen.isEmpty()) chosen = upToCurrent.take(1)
        return chosen.flatMap { it.rows }.take(MAX_ROWS)
    }
}

/** Shown once after an update, when the opening has played: the release's changes, then Continue. It covers the app, which is already there underneath. */
@Composable
fun WhatsNewLayer() {
    if (!StartupCoordinator.showWhatsNew) return
    val context = androidx.compose.ui.platform.LocalContext.current
    val rows = remember { WhatsNewContent.rows(WhatsNewContent.load(context), StartupCoordinator.whatsNewSince, AppRelease.name) }
    if (rows.isEmpty()) { LaunchedEffect(Unit) { StartupCoordinator.whatsNewDone() }; return }          // no notes in this build: no empty page
    val done = { StartupCoordinator.whatsNewDone() }
    val first = remember { FocusRequester() }
    LaunchedEffect(Unit) { app.streamsetu.tv.ui.components.requestFocusSoon(first, 8) }
    BackHandler { done() }
    // The remote stays on this page while it is up, and touches do not reach the app underneath.
    Box(Modifier.fillMaxSize().pointerInput(Unit) { detectTapGestures { } }.focusProperties { exit = { FocusRequester.Cancel } }) {
        StartBackground(Offset(0.15f, 0.25f))
        Column(
            Modifier.fillMaxSize().verticalScroll(rememberScrollState())
                .padding(horizontal = Tokens.safeHorizontal + 40.dp, vertical = Tokens.safeVertical + 12.dp)
                .widthIn(max = 760.dp).align(Alignment.Center),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            Label("WHAT'S NEW", 13.sp, Tokens.textSecondary, FontWeight.Bold, letterSpacing = 3.sp, modifier = Modifier.riseIn(0))
            Label("StreamSetu ${AppRelease.name}", 44.sp, Tokens.text, FontWeight.Bold, maxLines = 2, letterSpacing = (-0.8).sp, modifier = Modifier.riseIn(1))
            rows.forEachIndexed { i, r ->
                Row(Modifier.riseIn(2 + i), verticalAlignment = Alignment.Top, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    TileIcon(null, 52.dp, fallback = r.icon)
                    Column(Modifier.weight(1f).padding(top = 2.dp)) {
                        Label(r.title, 20.sp, Tokens.text, FontWeight.Bold, maxLines = 2)
                        Label(r.text, 17.sp, Tokens.textSecondary, maxLines = 4, modifier = Modifier.padding(top = 2.dp))
                    }
                }
            }
            Spacer(Modifier.height(8.dp))
            PrimaryAction("Continue", done, Modifier.focusRequester(first).riseIn(2 + rows.size))
        }
    }
}
