package app.streamsetu.tv.ui.screens.settings

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import app.streamsetu.core.data.db.ChannelEntity
import app.streamsetu.core.data.repo.ViewingStatistics
import app.streamsetu.core.net.ChannelHealthCheck
import app.streamsetu.core.net.Health
import app.streamsetu.tv.AppContainer
import app.streamsetu.tv.Reminders
import app.streamsetu.tv.ui.components.*
import app.streamsetu.tv.ui.theme.Tokens
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import java.text.DateFormat
import java.util.Date

/** "3 h 20 min", "45 min", "under a minute". */
fun duration(ms: Long): String {
    val min = ms / 60_000
    return when { min >= 60 -> "${min / 60} h ${min % 60} min"; min >= 1 -> "$min min"; ms > 0 -> "under a minute"; else -> "none" }
}

/** What the Statistics page shows, prepared before it is drawn: the period, the numbers (worked out in the background) and the text of every line. */
class StatsUi(val period: Int, val setPeriod: (Int) -> Unit, val stats: ViewingStatistics?, val msg: String?, val clear: () -> Unit)

@Composable
fun rememberStatsUi(c: AppContainer): StatsUi {
    var period by rememberSaveable { mutableIntStateOf(30) }
    var stats by remember { mutableStateOf<ViewingStatistics?>(null) }
    var msg by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    // The page keeps showing the numbers it has while new ones are worked out.
    LaunchedEffect(period) { stats = c.stats.compute(period) }
    return StatsUi(period, { period = it }, stats, msg) { scope.launch { c.stats.clear(); stats = c.stats.compute(period); msg = "Statistics cleared." } }
}

/** The Statistics page as a lazy list: each group is one item, so only the groups near the screen are built, and each has a stable key and a type. */
fun androidx.compose.foundation.lazy.LazyListScope.statisticsItems(ui: StatsUi) {
    item(key = "period", contentType = "group") {
        SettingGroup("What you have watched", "Time is counted while something is playing, and stays on this device. A stream left on overnight is not counted for more than the time it really played.") {
            ChoiceRow("Period", options = listOf(7 to "Last 7 days", 30 to "Last 30 days", 365 to "Last year", 0 to "Everything"), value = ui.period) { ui.setPeriod(it) }
        }
    }
    val s = ui.stats
    if (s == null) { item(key = "loading", contentType = "loading") { Loading(Modifier.height(80.dp)) }; return }
    if (s.isEmpty) { item(key = "empty", contentType = "group") { SettingGroup("Nothing yet") { InfoRow("No watch time in this period", "", "Play something and come back.") } }; return }
    item(key = "totals", contentType = "group") {
        SettingGroup("Totals") {
            InfoRow("Total", duration(s.totalMs))
            InfoRow("Live TV", duration(s.liveMs)); InfoRow("Movies", duration(s.movieMs)); InfoRow("Series", duration(s.seriesMs))
            s.busiestHour?.let { h -> InfoRow("Busiest hour", java.text.SimpleDateFormat("h a", java.util.Locale.getDefault()).format(java.util.Calendar.getInstance().apply { set(java.util.Calendar.HOUR_OF_DAY, h) }.time)) }
        }
    }
    item(key = "days", contentType = "chart") {
        SettingGroup("Last 14 days") {
            val max = (s.days.maxOfOrNull { it.second } ?: 0L).coerceAtLeast(1L)
            Row(Modifier.fillMaxWidth().height(84.dp).padding(horizontal = 12.dp, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.Bottom) {
                s.days.forEach { (_, ms) -> Box(Modifier.weight(1f).fillMaxHeight(), Alignment.BottomCenter) { Box(Modifier.fillMaxWidth().fillMaxHeight((ms.toFloat() / max).coerceIn(0.03f, 1f)).background(if (ms > 0) Tokens.accent else Tokens.elevated, RoundedCornerShape(3.dp))) } }
            }
            Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp).padding(bottom = 8.dp)) {
                val f = java.text.SimpleDateFormat("d MMM", java.util.Locale.getDefault())
                Label(f.format(java.util.Date.from(s.days.first().first.atStartOfDay(java.time.ZoneId.systemDefault()).toInstant())), Tokens.caption, Tokens.textTertiary, modifier = Modifier.weight(1f))
                Label("Today", Tokens.caption, Tokens.textTertiary)
            }
        }
    }
    listOf("Most watched channels" to s.topChannels, "Most watched movies" to s.topMovies, "Most watched series" to s.topSeries).forEach { (title, top) ->
        if (top.isNotEmpty()) item(key = "top-$title", contentType = "group") { SettingGroup(title) { top.forEach { InfoRow(it.title, duration(it.ms)) } } }
    }
    item(key = "reset", contentType = "group") {
        SettingGroup("Reset") { ActionRow("Clear statistics", "Removes the watch time kept on this device. Favorites, history and positions are not touched.", "Clear", danger = true) { ui.clear() } }
        ResultLine(ui.msg)
    }
}

@Composable
fun StatisticsSettings(c: AppContainer) {
    var period by rememberSaveable { mutableIntStateOf(30) }
    var stats by remember { mutableStateOf<ViewingStatistics?>(null) }
    var msg by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    LaunchedEffect(period) { stats = c.stats.compute(period) }
    SettingGroup("What you have watched", "Time is counted while something is playing, and stays on this device. A stream left on overnight is not counted for more than the time it really played.") {
        ChoiceRow("Period", options = listOf(7 to "Last 7 days", 30 to "Last 30 days", 365 to "Last year", 0 to "Everything"), value = period) { period = it }
    }
    val s = stats
    if (s == null) { Loading(Modifier.height(80.dp)); return }
    if (s.isEmpty) { SettingGroup("Nothing yet") { InfoRow("No watch time in this period", "", "Play something and come back.") }; return }
    // The page is built in three steps, one frame apart, so no single frame has to compose all of it (the whole page at once took about 300 to 500 ms on a Fire TV Stick).
    var stage by remember(s) { mutableIntStateOf(1) }
    LaunchedEffect(s) { androidx.compose.runtime.withFrameNanos { }; stage = 2; androidx.compose.runtime.withFrameNanos { }; stage = 3 }
    SettingGroup("Totals") {
        InfoRow("Total", duration(s.totalMs))
        InfoRow("Live TV", duration(s.liveMs)); InfoRow("Movies", duration(s.movieMs)); InfoRow("Series", duration(s.seriesMs))
        s.busiestHour?.let { h -> InfoRow("Busiest hour", java.text.SimpleDateFormat("h a", java.util.Locale.getDefault()).format(java.util.Calendar.getInstance().apply { set(java.util.Calendar.HOUR_OF_DAY, h) }.time)) }
    }
    if (stage >= 2) SettingGroup("Last 14 days") {
        val max = (s.days.maxOfOrNull { it.second } ?: 0L).coerceAtLeast(1L)
        Row(Modifier.fillMaxWidth().height(84.dp).padding(horizontal = 12.dp, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.Bottom) {
            s.days.forEach { (_, ms) -> Box(Modifier.weight(1f).fillMaxHeight(), Alignment.BottomCenter) { Box(Modifier.fillMaxWidth().fillMaxHeight((ms.toFloat() / max).coerceIn(0.03f, 1f)).background(if (ms > 0) Tokens.accent else Tokens.elevated, RoundedCornerShape(3.dp))) } }
        }
        Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp).padding(bottom = 8.dp)) {
            val f = java.text.SimpleDateFormat("d MMM", java.util.Locale.getDefault())
            Label(f.format(java.util.Date.from(s.days.first().first.atStartOfDay(java.time.ZoneId.systemDefault()).toInstant())), Tokens.caption, Tokens.textTertiary, modifier = Modifier.weight(1f))
            Label("Today", Tokens.caption, Tokens.textTertiary)
        }
    }
    if (stage >= 3) listOf("Most watched channels" to s.topChannels, "Most watched movies" to s.topMovies, "Most watched series" to s.topSeries).forEach { (title, top) ->
        if (top.isNotEmpty()) SettingGroup(title) { top.forEach { InfoRow(it.title, duration(it.ms)) } }
    }
    SettingGroup("Reset") { ActionRow("Clear statistics", "Removes the watch time kept on this device. Favorites, history and positions are not touched.", "Clear", danger = true) { scope.launch { c.stats.clear(); stats = c.stats.compute(period); msg = "Statistics cleared." } } }
    ResultLine(msg)
}

@Composable
fun ChannelManagerSettings(c: AppContainer) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val scope = rememberCoroutineScope()
    val sources by c.sources.sources.collectAsState(initial = emptyList())
    val withChannels = sources.filter { !it.draft && it.channelCount > 0 }
    var sourceId by rememberSaveable { mutableStateOf<String?>(null) }
    LaunchedEffect(withChannels.map { it.id }) { if (sourceId == null || withChannels.none { it.id == sourceId }) sourceId = withChannels.firstOrNull()?.id }
    var query by remember { mutableStateOf("") }
    val prefs by c.channelPrefs.all.collectAsState(initial = emptyList())
    val prefMap = remember(prefs) { prefs.associateBy { it.channelId } }
    var rows by remember { mutableStateOf<List<ChannelEntity>>(emptyList()) }
    LaunchedEffect(sourceId, query, prefs) { delay(200); rows = sourceId?.let { c.db.catalog().managerChannels(it, query.trim(), 60) }.orEmpty() }
    var health by remember { mutableStateOf<Map<String, Health>>(emptyMap()) }
    var checking by remember { mutableStateOf(false) }
    var menuFor by remember { mutableStateOf<ChannelEntity?>(null) }
    var matchFor by remember { mutableStateOf<ChannelEntity?>(null) }
    var prompt by remember { mutableStateOf<Triple<ChannelEntity, Boolean, String>?>(null) }   // channel, true = guide id (false = name), start text
    var guideFor by remember { mutableStateOf<app.streamsetu.core.model.Source?>(null) }
    var guideText by remember { mutableStateOf("") }
    var msg by remember { mutableStateOf<String?>(null) }

    if (withChannels.isEmpty()) { SettingGroup("Channels") { InfoRow("No live channels yet", "", "Add a connection with live TV, then manage its channels here.") }; return }
    SettingGroup("Channel Manager", "Hide channels you never watch, give one a better name, or tie it to the right guide channel. This only changes how things look on this device; a refresh of the playlist keeps your changes.") {
        if (withChannels.size > 1) ChoiceRow("Connection", options = withChannels.map { it.id to it.name }, value = sourceId ?: "") { sourceId = it; health = emptyMap() }
        val current = withChannels.firstOrNull { it.id == sourceId }
        if (current != null) ActionRow("Guide (EPG) address", if (current.epgUrl.isNullOrBlank()) "The provider's own guide is used. Paste an XMLTV link here to use another one." else current.epgUrl!!, "Change") { guideText = current.epgUrl.orEmpty(); guideFor = current }
        TvTextField(query, { query = it }, "Find a channel by name", Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 6.dp), leadingIcon = Icons.Filled.Search)
        ActionRow("Check the channels listed below", "Asks each one for its first few kilobytes, three at a time. Takes a minute or two. A channel that does not answer in time is not counted as dead.", if (checking) "Checking…" else "Check", confirm = false, enabled = !checking && rows.isNotEmpty()) {
            checking = true; health = emptyMap()
            scope.launch {
                val gate = Semaphore(3); val list = rows
                list.map { ch -> async(Dispatchers.IO) { gate.withPermit {
                    val url = c.resolver.resolve(ch.sourceId, ch.streamRef)
                    val h = if (url == null) Health.Dead("No address") else ChannelHealthCheck.check(url, c.resolver.headers(ch.sourceId), c.resolver.userAgent(ch.sourceId))
                    withContext(Dispatchers.Main) { health = health + (ch.id to h) }
                } } }.awaitAll()
                checking = false
                msg = "${health.values.count { it is Health.Dead }} dead, ${health.values.count { it is Health.Slow }} slow, ${health.values.count { it is Health.Silent }} did not answer in time."
            }
        }
        val dead = rows.filter { health[it.id] is Health.Dead && prefMap[it.id]?.hidden != true }
        if (dead.isNotEmpty()) ActionRow("Hide the ${dead.size} dead channels", "Only the ones that answered with an error. They can be shown again here.", "Hide", confirm = true) { scope.launch { c.channelPrefs.setHiddenMany(dead.map { it.id }, true); msg = "${dead.size} channels hidden." } }
    }
    ResultLine(msg)
    SettingGroup("Channels", if (rows.size >= 60) "The first 60 matches. Type in the box to narrow the list." else null) {
        if (rows.isEmpty()) InfoRow("No channel matches", "")
        rows.forEach { ch ->
            val p = prefMap[ch.id]
            val state = listOfNotNull(if (p?.hidden == true) "Hidden" else null, p?.name?.let { "Renamed" }, p?.epgId?.let { "Guide set" }, health[ch.id]?.label).joinToString(" · ")
            SettingRow(ch.name, if (ch.epgId.isNullOrBlank()) "No guide channel" else "Guide: ${ch.epgId}", state.ifBlank { "Shown" }) { menuFor = ch }
        }
    }
    matchFor?.let { ch -> GuideMatchDialog(c, ch, onClose = { matchFor = null }, onDone = { msg = it }) }
    menuFor?.let { ch ->
        val p = prefMap[ch.id]
        ContextMenu(ch.name, null, buildList {
            add(MenuAction(if (p?.hidden == true) "Show this channel" else "Hide this channel", if (p?.hidden == true) Icons.Filled.Visibility else Icons.Filled.VisibilityOff) { scope.launch { c.channelPrefs.setHidden(ch.id, p?.hidden != true) } })
            add(MenuAction("Rename…", Icons.Filled.Edit) { prompt = Triple(ch, false, ch.name) })
            add(MenuAction("Set the guide channel…", Icons.Filled.Schedule) { prompt = Triple(ch, true, ch.epgId.orEmpty()) })
            add(MenuAction("Match an added guide…", Icons.Filled.Link) { matchFor = ch })
            if (p != null) add(MenuAction("Undo my changes", Icons.Filled.Restore) { scope.launch { c.db.catalog().channel(ch.id)?.let { _ -> }; c.channelPrefs.reset(ch); msg = "Changes undone. The provider's name and guide id return after the next refresh." } })
        }, onClose = { menuFor = null })
    }
    guideFor?.let { src ->
        GuideAddressDialog(src, guideText, onClose = { guideFor = null }, onSave = { text -> guideFor = null; msg = "Reading the guide…"; scope.launch { msg = saveGuideAddress(c, src, text) } })
    }
    prompt?.let { (ch, forGuide, start) ->
        var text by remember { mutableStateOf(start) }
        TvDialog(onDismissRequest = { prompt = null }, properties = DialogProperties(usePlatformDefaultWidth = false)) {
            Box(Modifier.fillMaxSize(), Alignment.Center) {
                Column(Modifier.widthIn(max = 420.dp).fillMaxWidth().padding(20.dp).background(Tokens.surface, RoundedCornerShape(Tokens.radiusLarge)).padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Label(if (forGuide) "Guide channel for ${ch.name}" else "Rename ${ch.name}", Tokens.title, Tokens.text, FontWeight.Bold)
                    Label(if (forGuide) "The id the guide uses for this channel (the XMLTV channel id). Empty goes back to the provider's." else "Empty goes back to the provider's name.", Tokens.small, Tokens.textSecondary, maxLines = 3)
                    TvTextField(text, { text = it }, if (forGuide) "Guide channel id" else "Name", Modifier.fillMaxWidth())
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        TvButton("Save", { scope.launch { if (forGuide) c.channelPrefs.mapGuide(ch, text) else c.channelPrefs.rename(ch, text) }; prompt = null }, primary = true)
                        TvButton("Cancel", { prompt = null })
                    }
                }
            }
        }
    }
}

/** The reminders that are set, with a way to cancel each. */
/** Settings, Live TV: words to watch for in the guide. */
@Composable
fun GuideAlertsSettings(c: AppContainer) {
    val scope = rememberCoroutineScope()
    val words by c.guideAlerts.words.collectAsState()
    val found by c.guideAlerts.lastFound.collectAsState()
    var word by remember { mutableStateOf("") }
    var msg by remember { mutableStateOf<String?>(null) }
    SettingGroup("Guide alerts", "Add a word, such as a sport, a team or a show. When a programme with that word is coming up in the next day and a half, you get a reminder a minute before it starts, once.") {
        words.forEach { w -> ActionRow(w, label = "Remove", confirm = false) { c.guideAlerts.remove(w) } }
        androidx.compose.foundation.layout.Box(Modifier.padding(horizontal = 10.dp, vertical = 6.dp)) { TvTextField(word, { word = it }, "Add a word to watch for", Modifier.fillMaxWidth()) }
        ActionRow("Add", label = "Add", confirm = false, enabled = word.trim().length >= 2) { msg = if (c.guideAlerts.add(word)) null else "That word is already there, or you have 20 already."; if (msg == null) word = "" }
        ActionRow("Look now", label = "Look", confirm = false) { scope.launch { val n = c.guideAlerts.scan(c); msg = if (n == 0) "Nothing new coming up." else app.streamsetu.core.model.Plurals.format("reminderSet", n) } }
        found.take(5).forEach { InfoRow("Last set up", it) }
        ResultLine(msg)
    }
}

/** Recordings set up in the guide: what is waiting, what is recording and how earlier ones ended. */
@Composable
fun ScheduledRecordingsSettings(c: AppContainer) {
    val context = androidx.compose.ui.platform.LocalContext.current
    LaunchedEffect(Unit) { app.streamsetu.tv.record.ScheduledRecordings.load(context) }
    val list by app.streamsetu.tv.record.ScheduledRecordings.items.collectAsState()
    val time = remember { DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT) }
    SettingGroup("Scheduled recordings", "Open the TV Guide, choose a programme and pick Record. The programme is saved to this device while it is on, with a minute of padding either side. It needs a connection of its own to your provider, and Android may ask to allow alarms.") {
        if (list.isEmpty()) InfoRow("Nothing scheduled", "")
        list.forEach { r ->
            val status = when (r.state) { "scheduled" -> "Waiting"; "recording" -> "Recording now"; "done" -> "Recorded"; else -> r.detail ?: "Did not finish" }
            ActionRow(r.title, "${r.channelName} · ${time.format(Date(r.startMs))} · $status", when (r.state) { "scheduled" -> "Cancel"; "recording" -> "Stop"; else -> "Remove" }, confirm = false) {
                // Cancel removes a recording that has not started (no file exists); Stop ends one that is running and keeps what it recorded; Remove clears a finished entry (the file stays in Recordings).
                if (r.state == "recording") app.streamsetu.tv.record.ScheduledRecordings.stop(context, r.id) else app.streamsetu.tv.record.ScheduledRecordings.cancel(context, r.id)
            }
        }
        if (list.any { it.state != "scheduled" && it.state != "recording" }) ActionRow("Clear finished", label = "Clear", confirm = false) { app.streamsetu.tv.record.ScheduledRecordings.clearFinished(context) }
    }
}

@Composable
fun RemindersSettings(c: AppContainer) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val scope = rememberCoroutineScope()
    val list by remember(c) { c.db.extras().reminders() }.collectAsState(initial = emptyList())
    val time = remember { DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT) }
    SettingGroup("Programme reminders", "Open the TV Guide, choose a programme that has not started, and pick Remind me. A notification arrives a minute before it starts.") {
        var lead by remember { mutableStateOf(Reminders.leadMinutes(context)) }
        var exact by remember { mutableStateOf(Reminders.exactWanted(context)) }
        ChoiceRow("Remind me before", "How long before a programme starts the notification appears. Applies to reminders you set from now on and to the ones set already when the app starts.", listOf(1 to "1 minute", 5 to "5 minutes", 10 to "10 minutes", 15 to "15 minutes"), lead) { lead = it; Reminders.setLeadMinutes(context, it) }
        ToggleRow("Notify on the minute", if (Reminders.canScheduleExact(context)) "Uses exact alarms so the notification is not delayed." else "Needs the exact alarm permission, which Android asks you to allow in its own screen. Without it a reminder can be a few minutes late.", exact) { on ->
            exact = on; Reminders.setExactWanted(context, on)
            if (on && !Reminders.canScheduleExact(context) && android.os.Build.VERSION.SDK_INT >= 31) runCatching { context.startActivity(android.content.Intent(android.provider.Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, android.net.Uri.parse("package:" + context.packageName)).addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)) }
        }
        if (list.isEmpty()) InfoRow("No reminders set", "")
        list.forEach { r -> ActionRow(r.title, "${r.channelName} · ${time.format(Date(r.startMs))}", "Cancel", confirm = false) { scope.launch { Reminders.cancel(c, context, r.id) } } }
    }
}

/** Saves a connection's guide address and reads that guide now; returns the sentence to show. Used by the Channel Manager and by the Guide settings on the Live TV page. */
suspend fun saveGuideAddress(c: AppContainer, src: app.streamsetu.core.model.Source, text: String): String {
    val n = c.setGuideAddress(src.id, text)
    return if (n > 0) "Guide read: $n programmes." else if (n == 0) "Saved, but that guide has no programmes in the next two days." else "Saved, but the guide could not be read from that address."
}

/** The window for a connection's guide address (an XMLTV link). The caller does the saving, so it outlives the window. */
@Composable
fun GuideAddressDialog(src: app.streamsetu.core.model.Source, initial: String, onClose: () -> Unit, onSave: (String) -> Unit) {
    var text by remember(src.id) { mutableStateOf(initial) }
    TvDialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Box(Modifier.fillMaxSize(), Alignment.Center) {
            Column(Modifier.widthIn(max = 560.dp).fillMaxWidth().padding(20.dp).background(Tokens.surface, RoundedCornerShape(Tokens.radiusLarge)).padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Label("Guide for ${src.name}", Tokens.title, Tokens.text, FontWeight.Bold)
                Label("An XMLTV link (.xml or .xml.gz). Empty goes back to the provider's guide. The guide is read right after you save.", Tokens.small, Tokens.textSecondary)
                TvTextField(text, { text = it }, "https://…/guide.xml", Modifier.fillMaxWidth())
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    TvButton("Save", { onSave(text) }, primary = true)
                    TvButton("Cancel", onClose)
                }
            }
        }
    }
}
