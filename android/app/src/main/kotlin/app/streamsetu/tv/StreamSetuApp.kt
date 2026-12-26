package app.streamsetu.tv

import kotlinx.coroutines.asCoroutineDispatcher
import androidx.room.withTransaction
import kotlinx.coroutines.sync.withLock
import app.streamsetu.core.sync.programmeCount
import android.app.Application
import javax.inject.Inject
import javax.inject.Singleton
import dagger.hilt.android.HiltAndroidApp
import app.streamsetu.tv.di.kindOf
import app.streamsetu.core.settings.AppSettings
import app.streamsetu.core.data.repo.ParentalControls
import app.streamsetu.core.data.db.AppDatabase
import app.streamsetu.core.data.repo.CatalogRepository
import app.streamsetu.core.data.repo.SourceRepository
import app.streamsetu.core.data.repo.UserRepository
import app.streamsetu.core.model.*
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import app.streamsetu.core.net.StreamResolver
import app.streamsetu.core.playback.PlaybackController
import app.streamsetu.core.security.CredentialStore
import app.streamsetu.core.sync.EpgService
import app.streamsetu.core.sync.SyncService
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** What was just chosen but is not playing yet (its folder, profile and connection are still being checked). The player shows it at once, over the last picture. [generation] tells a newer choice from an older one. */
data class PendingPlayback(val itemId: String, val title: String, val generation: Long)

/** The single place screens ask for what they need. Everything inside is built by Hilt (see di/AppModule); this class only adds the app-wide behaviour that joins them. One instance for the whole process, so the Application, every Activity and every Service share it. */
@Singleton
class AppContainer @Inject constructor(
    @dagger.hilt.android.qualifiers.ApplicationContext val context: android.content.Context,
    val appScope: CoroutineScope,
    val db: AppDatabase,
    val credentials: CredentialStore,
    val sources: SourceRepository,
    val catalog: CatalogRepository,
    val library: app.streamsetu.core.data.repo.LibraryRepository,
    val folders: app.streamsetu.core.data.repo.FolderRepository,
    val browse: app.streamsetu.core.data.repo.BrowseRepository,
    val search: app.streamsetu.core.data.repo.SearchRepository,
    val user: UserRepository,
    val epg: EpgService,
    val parental: ParentalControls,
    val settings: AppSettings,
    val ui: app.streamsetu.core.settings.UiPrefs,
    val collections: app.streamsetu.core.data.repo.CollectionRepository,
    val smartCollections: app.streamsetu.core.data.repo.SmartCollectionStore,
    val maintenance: app.streamsetu.core.data.repo.MaintenanceService,
    val resolver: StreamResolver,
    val sync: SyncService,
    val playback: PlaybackController,
    val updates: app.streamsetu.tv.update.UpdateManager,
    val globalSearch: app.streamsetu.core.data.repo.GlobalSearch,
    val stats: app.streamsetu.core.data.repo.StatisticsRepository,
    val channelPrefs: app.streamsetu.core.data.repo.ChannelPrefs,
    val addons: app.streamsetu.core.data.repo.AddonRegistry,
) {
    /** Finds the picture of a title that shows none, one title at a time (see ArtworkFiller). */
    val artwork: app.streamsetu.core.sync.ArtworkFiller by lazy { app.streamsetu.core.sync.ArtworkFiller(sync, appScope) }

    /** Keeps favourites, Watch Later, collections and resume points in step with the person's other devices on the same Wi-Fi. */
    val lan: app.streamsetu.tv.sync.LanSyncService by lazy { app.streamsetu.tv.sync.LanSyncService(context, appScope, db) }

    /** Guides the person added, channel matching, the public channel database and guide diagnostics. */
    val guideHub: app.streamsetu.core.data.guidehub.GuideHubService by lazy {
        app.streamsetu.core.data.guidehub.GuideHubService(db, credentials, epg, context.filesDir, context.getSharedPreferences("guidehub", android.content.Context.MODE_PRIVATE))
    }

    /** Words to watch for in the guide. */
    val guideAlerts: app.streamsetu.tv.record.GuideAlerts by lazy { app.streamsetu.tv.record.GuideAlerts(context) }

    /** Podcasts the person follows. */
    val podcasts: app.streamsetu.tv.sync.PodcastService by lazy { app.streamsetu.tv.sync.PodcastService(context) }

    /** Sports events built from the open library's guide (see tv/sports/SportsAdapter.kt). One service for the app, so its cache outlives any screen. */
    val sportsInputs: app.streamsetu.tv.sports.SportsGuideInputs by lazy { app.streamsetu.tv.sports.SportsGuideInputs(db, epg, { ui.epgOffsetMinutes.value * 60_000L }, { library.sourceIds.value }) }
    val sportsService: app.streamsetu.core.sports.SportsEventService by lazy { app.streamsetu.core.sports.SportsEventService(sportsInputs) }
    /** Set when a Multiview tile was expanded to the full player: closing that player stops its stream and returns to the Multiview builder. */
    @Volatile var multiviewFullscreenReturn = false

    /** Set by the main screen: asks the system for the notification permission. Called only by the first Sports reminder, never at launch. */
    @Volatile var askNotificationPermission: (() -> Unit)? = null
    /** Recordings asked for from Sports events (identity and matching); the recording itself is the scheduled-recording service's. */
    val sportsRecordings: app.streamsetu.tv.sports.recording.SportsRecordingService by lazy { app.streamsetu.tv.sports.recording.SportsRecordingService(db.sports(), app.streamsetu.tv.sports.recording.RealRecordingDeps(context, this)) }
    /** The check every scheduled recording passes when it is due. */
    val recordingGate: app.streamsetu.tv.record.RecordingGate by lazy { app.streamsetu.tv.sports.recording.RealRecordingGate(this) }
    /** What the active profile follows in Sports. */
    val sportsSearchSource: app.streamsetu.tv.sports.discovery.RealSportsSearchSource by lazy { app.streamsetu.tv.sports.discovery.RealSportsSearchSource(this) }
    val sportsSearch: app.streamsetu.tv.sports.discovery.SportsSearch by lazy { app.streamsetu.tv.sports.discovery.SportsSearch(sportsSearchSource) }
    val sportsFollows: app.streamsetu.tv.sports.personal.SportsFollowService by lazy { app.streamsetu.tv.sports.personal.SportsFollowService(db.sports(), app.streamsetu.tv.sports.RealSportsAuthorization(this), profiles.activeId) }
    /** The reminders the active profile asked for, their alarms and the banner. */
    val sportsReminders: app.streamsetu.tv.sports.personal.SportsReminderService by lazy { app.streamsetu.tv.sports.personal.SportsReminderService(db.sports(), app.streamsetu.tv.sports.personal.RealReminderDeps(context, this), appScope) }

    /** Plays Sports feeds through the same play action as Live TV (see [app.streamsetu.tv.sports.RealSportsPlaybackDeps]). */
    val sportsPlayback: app.streamsetu.tv.sports.SportsPlaybackCoordinator by lazy { app.streamsetu.tv.sports.SportsPlaybackCoordinator(app.streamsetu.tv.sports.RealSportsPlaybackDeps(this), appScope) }
    /** Sports Multi-View: the device's tile limit, the builder's list and the tile session (see [app.streamsetu.tv.sports.multiview.SportsMultiviewController]). */
    val sportsMultiview: app.streamsetu.tv.sports.multiview.SportsMultiviewController by lazy {
        val deps = app.streamsetu.tv.sports.multiview.RealMultiviewDeps(context, this)
        val capability = app.streamsetu.tv.sports.multiview.MultiviewCapability { app.streamsetu.tv.sports.multiview.MultiviewCapability.read(context) }
        val selection = app.streamsetu.tv.sports.multiview.SportsMultiviewSelection(deps, capability) { eventId -> sportsPlayback.rankInput(eventId) }
        val scope = kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.SupervisorJob() + kotlinx.coroutines.Dispatchers.Main.immediate)
        app.streamsetu.tv.sports.multiview.SportsMultiviewController(capability, selection, app.streamsetu.tv.sports.multiview.MultiviewSession(deps, capability, scope, kotlinx.coroutines.Dispatchers.IO))
    }

    /** Who is using the app: each profile has its own favorites, collections, history and resume points. */
    /**
     * Who may see what in Search, as one value that changes the moment any of it does: profile, library and its playlists, the adult filter or kids mode, every folder lock, hidden channels.
     * The Search screen drops what it shows and cancels what it is doing when this changes, then looks again under the new value.
     */
    val searchContext: kotlinx.coroutines.flow.Flow<String> by lazy {
        kotlinx.coroutines.flow.combine(
            profiles.activeId, library.sourceIds, parental.hideAdult,
            kotlinx.coroutines.flow.combine(folders.lockedIds(ContentKind.CHANNEL), folders.lockedIds(ContentKind.MOVIE), folders.lockedIds(ContentKind.SERIES)) { a, b, c -> Triple(a, b, c) },
            db.extras().channelPrefs().map { l -> l.filter { it.hidden }.map { it.channelId }.toSet() },
        ) { p, src, adult, locks, hidden -> app.streamsetu.core.data.repo.SearchContext.key(p, src, adult, locks.first + locks.second + locks.third, hidden) }.let { f -> kotlinx.coroutines.flow.flow { var last: String? = null; f.collect { v -> if (v != last) { last = v; emit(v) } } } }
    }

    /** Search remembers words per profile and library: this is how it learns who is using the app, and when that changes. */
    private fun wireSearchContext() {
        profiles.onRemoved = { search.forgetProfile(it) }
        search.contextOf = { profiles.activeId.value + "|" + (library.activeId.value ?: "") }
        appScope.launch { kotlinx.coroutines.flow.combine(profiles.activeId, library.activeId) { p, l -> "$p|$l" }.collect { search.contextChanged() } }
    }
    /**
     * Smart Mix for the open library: candidate source over the identity tables, persisted shelf state, repeat suppression. Built when Home first asks; never starts a sync and never reads
     * Continue Watching's own data beyond knowing what was watched.
     */
    val smartMix: app.streamsetu.core.data.repo.smartmix.SmartMixHome by lazy {
        app.streamsetu.core.data.repo.smartmix.SmartMixHome(db, folders.visibility, { library.sourceIds.value.toList() }, { app.streamsetu.tv.ui.components.preferredLanguage(this) }, trendingSource, if (Perf.lowEnd(context)) 600 else null, lists = tmdbLists)
    }
    /** "Remove from recommendations" markers and what a shelf showed, written only for titles that may be recommended. */
    val smartMixState: app.streamsetu.core.data.repo.smartmix.SmartMixState by lazy { app.streamsetu.core.data.repo.smartmix.SmartMixState(db, folders.visibility) }
    /** Where everything TMDB gave this device is kept (weekly list, cast): removed when the switch is turned off or the key is removed, and at the latest after 180 days. */
    val tmdbDir: java.io.File by lazy { java.io.File(context.filesDir, "tmdb").also { it.mkdirs() } }
    /** The person's own TMDB key or v4 token (or null). Without one the built-in read token is used when this build has one ([tmdbAuth]). */
    fun tmdbKey(): String? = credentials.load("tmdb.key")?.takeIf { it.isNotBlank() }
    /** Which credential TMDB requests use: the person's own, else the built-in token, else none. A built-in token TMDB refuses is set aside. */
    val tmdbAuth: app.streamsetu.core.data.repo.TmdbAuth by lazy { app.streamsetu.core.data.repo.TmdbAuth({ tmdbKey() }, { BuiltInTmdb.token() }, tmdbDir) }
    /** Every TMDB request, from every part of the app, shares one steady rhythm: about 22 a second with 8 at a time, 6 of them reserved for what the person sees (4 a second, 2 at a time, 2 reserved, on a low-end box); TMDB allows about 50 a second per address. */
    val tmdbPacer by lazy { app.streamsetu.core.data.repo.RequestPacer(if (Perf.lowEnd(context)) 4 else 22, if (Perf.lowEnd(context)) 2 else 6) }
    private val tmdbCall: app.streamsetu.core.data.repo.TmdbCall = { u, b -> tmdbPacer.acquire(); app.streamsetu.core.data.repo.tmdbHttp(u, b) }
    /** TMDB weekly trending for Top This Week: active with the switch on and any TMDB credential; the cache is cleared otherwise. */
    val trendingSource: app.streamsetu.core.data.smartmix.TrendingProvider by lazy {
        app.streamsetu.core.data.smartmix.TrendingProvider(object : app.streamsetu.core.data.smartmix.TmdbSettings {
            override val trendingEnabled get() = ui.tmdbTrending.value
            override val userKey get() = if (tmdbAuth.available) "in-use" else null          // only says that a credential exists; requests use [tmdbAuth]
        }, app.streamsetu.core.data.repo.TmdbTrendingFetcher(tmdbAuth, tmdbCall), app.streamsetu.core.data.repo.FileTrendingCache(java.io.File(tmdbDir, "trending.json")))
    }
    /** TMDB genre ids of the titles whose TMDB details were opened (genre shelves read them before the folder names; removed with the rest of what TMDB gave). */
    val tmdbGenres: app.streamsetu.core.data.repo.TmdbGenreStore by lazy { app.streamsetu.core.data.repo.TmdbGenreStore(db) }
    /** TMDB's ranked lists behind the genre shelves and the all-time view (kept with the other TMDB files; the switch and the credential are the weekly list's). */
    val tmdbLists: app.streamsetu.core.data.repo.TmdbLists by lazy { app.streamsetu.core.data.repo.TmdbLists(tmdbAuth, tmdbDir, { ui.tmdbTrending.value }, tmdbCall) }
    /** Which view (this week or all time) each ranking shelf shows, per profile and shelf. */
    val shelfModes: app.streamsetu.core.data.smartmix.ShelfModeStore by lazy {
        val p = context.getSharedPreferences("smartmix_modes", android.content.Context.MODE_PRIVATE)
        app.streamsetu.core.data.smartmix.ShelfModeStore({ p.getString(it, null) }, { k, v -> p.edit().apply { if (v == null) remove(k) else putString(k, v) }.apply() })
    }
    /** TMDB artwork and summaries: restricted titles are never sent, and what it filled is taken back on a lock or hide and after 180 days. */
    val tmdbService: app.streamsetu.core.data.repo.TmdbService by lazy { app.streamsetu.core.data.repo.TmdbService(db, { tmdbKey() }, folders.visibility, tmdbDir, auth = tmdbAuth, fetch = tmdbCall).also { it.idStore = tmdbIds; it.aliasSource = { runCatching { context.assets.open("aliases/aliases.tsv.gz").use { s -> s.readBytes() } }.getOrNull() } } }
    /** The cast and wide picture of a title from TMDB (detail pages), fetched at once when a title opens. */
    val tmdbCast: app.streamsetu.core.data.repo.TmdbCast by lazy { app.streamsetu.core.data.repo.TmdbCast({ tmdbKey() }, tmdbDir, tmdbCall, auth = tmdbAuth, matcher = tmdbService.matcher) }
    /** A person's complete filmography from TMDB (the same credential and the same files as everything else TMDB: removed with them). */
    val tmdbPeople: app.streamsetu.core.data.repo.TmdbPeople by lazy { app.streamsetu.core.data.repo.TmdbPeople(tmdbAuth, tmdbDir, tmdbCall) }
    /** Which TMDB title each matched library item is (for the person screen's exact match). Removed with the rest of what TMDB gave. */
    val tmdbIds: app.streamsetu.core.data.repo.TmdbIdStore by lazy { app.streamsetu.core.data.repo.TmdbIdStore(db) }
    /** The star rating of every tile (see [app.streamsetu.core.data.repo.RatingBadges]): read for the titles on screen together, TMDB's asked once for a matched title through the express lane. */
    val ratingBadges: app.streamsetu.core.data.repo.RatingBadges by lazy { app.streamsetu.core.data.repo.RatingBadges(db, tmdbAuth, tmdbIds, folders.visibility, tmdbCall, { ui.artworkMatching.value }, appScope) }
    /**
     * The extra sources (fanart.tv, TheTVDB, TVmaze) for a title the person opens: logo and wide picture, and the next episode of a series. One TMDB rhythm: the only TMDB request it makes (the
     * ids of a series) goes through [tmdbCall], the same pacer as everything else. Only for titles that may be sent (not in a locked or hidden folder); each source follows its Settings switch.
     */
    val hubTitles: app.streamsetu.core.data.hub.HubTitles by lazy {
        val store = app.streamsetu.core.data.hub.RoomHubStore(db.hub())
        val access = listOf(app.streamsetu.core.data.hub.HubSource.FANART, app.streamsetu.core.data.hub.HubSource.TVDB, app.streamsetu.core.data.hub.HubSource.TVMAZE).associateWith { app.streamsetu.tv.hub.HubRuntime.access(this, context, it) }
        val tvdb = app.streamsetu.core.data.hub.TVDBSession(access.getValue(app.streamsetu.core.data.hub.HubSource.TVDB), app.streamsetu.tv.hub.HubRuntime.secrets(this), app.streamsetu.core.data.hub.HubHttp)
        val lang = settings.audioLanguage.value.takeIf { it.length == 2 }?.lowercase() ?: "en"
        val sendable = app.streamsetu.core.data.hub.HubSendable(db, folders.visibility)
        val hub = app.streamsetu.core.data.hub.MetadataHub(store, access, app.streamsetu.core.data.hub.HubHttp, tvdb, sendable::invoke, app.streamsetu.core.data.hub.ArtContext(lang))
        app.streamsetu.core.data.hub.HubTitles(db, hub, store, tmdbIds, tmdbAuth, tmdbCall, sendable::invoke)
    }
    /** Everything TMDB gave this device is taken back (the key removed, matching switched off): files (when [files]), matched ids, genre ids, rating checks, and what the hub saved from TMDB. Off the main thread. */
    fun clearTmdbData(files: Boolean = true) {
        appScope.launch(kotlinx.coroutines.Dispatchers.IO) {
            runCatching { if (files) app.streamsetu.core.data.repo.TmdbFiles.clear(tmdbDir) }
            runCatching { tmdbIds.clearAll() }
            runCatching { ratingBadges.clearAll() }
            runCatching { db.hub().purgeSource(app.streamsetu.core.data.hub.HubSource.TMDB.key); db.hub().forgetTmdbIds() }
        }
    }
    val libraryMatcher: app.streamsetu.core.data.repo.LibraryMatcher by lazy { app.streamsetu.core.data.repo.LibraryMatcher(db, folders.visibility, tmdbIds) }
    private val artworkPool by lazy {
        java.util.concurrent.Executors.newFixedThreadPool(if (Perf.lowEnd(context)) 2 else 4) { r -> Thread { android.os.Process.setThreadPriority(android.os.Process.THREAD_PRIORITY_BACKGROUND); r.run() }.apply { name = "artwork-match"; isDaemon = true } }.asCoroutineDispatcher()
    }
    private val expressPool by lazy {
        java.util.concurrent.Executors.newFixedThreadPool(if (Perf.lowEnd(context)) 2 else 3) { r -> Thread { android.os.Process.setThreadPriority(android.os.Process.THREAD_PRIORITY_DEFAULT); r.run() }.apply { name = "artwork-express"; isDaemon = true } }.asCoroutineDispatcher()
    }
    /** What to tell the person when TMDB did not work: "offline" only when there is no connection at all. */
    fun describeTmdbProblem(e: Exception): String = app.streamsetu.core.data.repo.TmdbProblem.message(e, ArtworkPolicy.online(context), tmdbAuth.source == app.streamsetu.core.data.repo.TmdbAuth.Source.BUILT_IN)
    /** What the person sees or opens is matched at once, apart from the bulk run ([app.streamsetu.core.data.repo.ArtworkExpress]). */
    val artworkExpress: app.streamsetu.core.data.repo.ArtworkExpress by lazy {
        app.streamsetu.core.data.repo.ArtworkExpress(db, tmdbService, tmdbCast, artworkEngine, folders.visibility, { ui.artworkMatching.value },
            app.streamsetu.core.data.repo.ArtworkExpress.Config(concurrency = if (Perf.lowEnd(context)) 2 else 3), dispatcher = expressPool, scope = appScope).also { it.onStored = { artwork.filled.value++ }; it.extrasSink = { id, series, raw -> hubTitles.ingestTmdbDetails(id, series, raw) } }
    }
    /** Matches artwork for the whole library by itself, in the background, resuming where it stopped (see [app.streamsetu.core.data.repo.ArtworkMatchEngine]). */
    val artworkEngine: app.streamsetu.core.data.repo.ArtworkMatchEngine by lazy {
        app.streamsetu.core.data.repo.ArtworkMatchEngine(db, tmdbService, folders.visibility, tmdbDir, { profiles.activeId.value }, { ui.artworkMatching.value },
            allowed = { ArtworkPolicy.allowed(context, ui.artworkMatchingCellular.value) && playback.current.value == null },
            config = app.streamsetu.core.data.repo.ArtworkMatchEngine.Config.forDevice(Perf.lowEnd(context)), dispatcher = artworkPool,
            pauseCause = { ArtworkPolicy.cause(context, ui.artworkMatchingCellular.value) })
    }

    val profiles: app.streamsetu.tv.sync.ProfileService by lazy {
        app.streamsetu.tv.sync.ProfileService(db, context.getSharedPreferences("pin_throttle", android.content.Context.MODE_PRIVATE), beforeSwitch = {
            // Before the tables change hands: the Wi-Fi exchange is closed, and folders the last person unlocked with the PIN lock again.
            lan.setEnabled(false); folders.lockAgain()
        }, stopFirst = {
            // What plays is stopped and its resume point is written (to the profile that was watching), without blocking the screen (switchToAsync).
            kotlinx.coroutines.withTimeoutOrNull(2_000) { playback.stop(); playback.drainProgress() }
        }) { p ->
            parental.setKids(p.kids); KidsLock.on = p.kids
            lan.setEnabled(lan.wanted && profiles.isMainActive)
            if (app.streamsetu.tv.sports.SportsFeature.enabled) sportsReminders.securityChanged()          // the old profile's banner goes, its alarms are cancelled and the new profile's are set
        }.also { it.reload(); parental.setKids(it.active.kids); KidsLock.on = it.active.kids }
    }

    /** What the player plays next: the channels of the list it was started from, or the episodes of a series. */
    /** The choice waiting for its check to finish, or null. */
    val pendingPlayback = kotlinx.coroutines.flow.MutableStateFlow<PendingPlayback?>(null)
    @Volatile private var playGeneration = 0L
    var queue: List<Playable> = emptyList()
    var queueIndex: Int = 0
    /** The channels Multi-View opens with (set by the player when it hands over). */
    var multiViewStart: List<app.streamsetu.core.model.Channel> = emptyList()

    /** Seconds left before the next episode starts by itself; 0 when none is waiting. */
    val nextEpisodeIn = kotlinx.coroutines.flow.MutableStateFlow(0)

    /** Where recordings of live channels are kept. */
    val recordingsFolder: java.io.File = java.io.File(context.getExternalFilesDir(null) ?: context.filesDir, "recordings").also { it.mkdirs() }

    /** Movies and episodes saved on this device to watch without a connection. */
    val downloads = Downloads(context, resolver, {
        val s = playback.state.value
        s == app.streamsetu.core.playback.PlaybackState.Playing || s == app.streamsetu.core.playback.PlaybackState.Buffering || s == app.streamsetu.core.playback.PlaybackState.Resolving
    }, appScope).also { d -> app.streamsetu.core.playback.LocalFiles.finder = { id ->
        DeviceMedia.uriOf(id) ?: app.streamsetu.core.data.repo.DirectLinks.urlOf(id) ?: d.localUri(id) ?: app.streamsetu.core.data.repo.RecordingFiles.fileOf(id)?.let { java.io.File(recordingsFolder, it) }?.takeIf { it.exists() }?.let { android.net.Uri.fromFile(it).toString() }
    } }

    /** Movies and series watched to the end, for the tick on posters. */
    val watchedTitles: kotlinx.coroutines.flow.StateFlow<Set<String>> = db.user().watchedTitles().map { it.toSet() }
        .stateIn(appScope, kotlinx.coroutines.flow.SharingStarted.Eagerly, emptySet<String>())

    /**
     * How far along each started movie or series is (0 to 1), for the bar on posters. In steps of 2 percent (a few pixels of the bar): the player saves its position every
     * 10 seconds, and a new fraction each time made a new map, which redrew every poster on screen (they all read this map) while something played.
     */
    val partialTitles: kotlinx.coroutines.flow.StateFlow<Map<String, Float>> = db.user().partialTitles().map { rows -> rows.associate { it.id to (Math.round(it.fraction.toFloat() * 50f) / 50f).coerceIn(0.02f, 0.99f) } }
        .stateIn(appScope, kotlinx.coroutines.flow.SharingStarted.Eagerly, emptyMap<String, Float>())

    /** The titles lined up to play after the one on screen. */
    val watchQueue = app.streamsetu.core.data.repo.WatchQueue(object : app.streamsetu.core.data.repo.QueueStore {
        override fun read() = settings.queueRaw()
        override fun write(value: String) = settings.setQueueRaw(value)
    })

    private var advanceJob: kotlinx.coroutines.Job? = null

    /**
     * What happens when something that is not live ends: the next title in the queue starts at once; otherwise, when "Play the next episode by itself" is on and
     * there is a next episode, a short countdown (shown by the player) and then that episode. Any press of Back or a new start cancels the countdown.
     */
    private fun advanceAfterEnd() {
        advanceJob?.cancel()
        val item = playback.current.value ?: return
        if (item.isLive || item is app.streamsetu.core.model.CatchUpPlayable) return
        advanceJob = appScope.launch {
            watchQueue.popNext()?.let { playQueued(it); return@launch }
            val hasNext = item is EpisodePlayable && queue.indexOfFirst { it.id == item.id }.let { it >= 0 && it < queue.lastIndex }
            if (!hasNext || !settings.playNextAutomatically.value) return@launch
            for (n in 5 downTo 1) {
                nextEpisodeIn.value = n
                kotlinx.coroutines.delay(1000)
                if (playback.state.value != app.streamsetu.core.playback.PlaybackState.Ended || playback.current.value?.id != item.id) { nextEpisodeIn.value = 0; return@launch }
            }
            nextEpisodeIn.value = 0
            step(+1)
        }
    }

    private var subtitleItem: String? = null

    /**
     * A few seconds into a film or episode with no subtitles in the chosen language, the most downloaded one from OpenSubtitles is loaded, when the person turned that on
     * and set up the free account. An episode is asked for by its season and number: a subtitle for the wrong episode is worse than none.
     */
    private fun fetchSubtitleIfWanted() {
        val item = playback.current.value ?: return
        if (PrivateWatch.on) return          // the lookup would tell a third party what is being watched
        if (!settings.autoSubtitles.value || item.isLive || item is app.streamsetu.core.model.CatchUpPlayable || subtitleItem == item.id) return
        val online = app.streamsetu.tv.ui.screens.OnlineSubtitles(context, credentials)
        if (!online.configured || settings.subtitleMode.value == "OFF") return
        subtitleItem = item.id
        val language = settings.subtitleLanguage.value.ifBlank { "en" }
        appScope.launch {
            kotlinx.coroutines.delay(6_000)
            if (playback.current.value?.id != item.id) return@launch
            if (playback.subtitleTracks.value.any { it.language?.startsWith(language, true) == true }) return@launch
            // Ranked by how likely each is to belong to this video. Only a result that is sure enough is loaded by itself: low confidence, a machine translation or a subtitle for another
            // episode is never applied without the person choosing it from the list.
            val want = when (item) {
                is EpisodePlayable -> app.streamsetu.core.subtitles.SubtitleWanted(item.series.title, null, item.episode.season, item.episode.number, language, runtimeMinutes = playback.durationMs.takeIf { it > 0 }?.let { (it / 60_000).toInt() })
                is MoviePlayable -> app.streamsetu.core.subtitles.SubtitleWanted(item.movie.title, item.movie.year, null, null, language, runtimeMinutes = playback.durationMs.takeIf { it > 0 }?.let { (it / 60_000).toInt() })
                else -> return@launch
            }
            val hit = runCatching { online.search(want).firstOrNull { it.safeToApplyAutomatically } }.getOrNull() ?: return@launch
            val file = runCatching { online.download(hit) }.getOrNull() ?: return@launch
            if (playback.current.value?.id == item.id) playback.addSubtitle(file, "$language (automatic)")
        }
    }

    /** Starts a title taken from the queue: a movie plays; a series plays the episode that would be watched next (or the first one). */
    /** Starts a series at the episode the person would watch next (the one in progress, the next after the last finished, or the first). */
    suspend fun playSeries(series: Series, privately: Boolean? = null) {
        var eps = catalog.episodesOnce(series.id)
        if (eps.isEmpty()) { runCatching { sync.loadEpisodes(series) }; eps = catalog.episodesOnce(series.id) }
        if (eps.isEmpty()) return
        val progress = user.allProgress().first().filterValues { it.seriesId == series.id }
        val plan = app.streamsetu.core.data.repo.EpisodePlan.of(eps, progress)
        val ordered = eps.sortedWith(compareBy({ it.season }, { it.number })).map { EpisodePlayable(it, series) }
        val next = (plan.inProgress ?: plan.forward)?.takeIf { !plan.allFinished || plan.inProgress != null } ?: ordered.first().episode
        play(EpisodePlayable(next, series), ordered, privately = privately)
    }

    suspend fun playQueued(t: app.streamsetu.core.data.repo.QueuedTitle) {
        when (t.kind) {
            ContentKind.MOVIE -> catalog.movie(t.id)?.let { play(MoviePlayable(it)) }
            ContentKind.SERIES -> catalog.series(t.id)?.let { playSeries(it) }
            else -> {}
        }
    }

    /** Reads who is in each movie so people can be searched for. Never started by launch, sync, browsing, Search or playback: only from Settings or an idle pass (see [app.streamsetu.core.sync.PeopleIndexer]). */
    val people = app.streamsetu.core.sync.PeopleIndexer(db, sync) { playback.current.value != null }

    /** How much a kids profile may watch (see [app.streamsetu.core.data.repo.ViewingLimits]); what stopped playback is held here until a parent adds time or the time passes. */
    val viewingLimits = app.streamsetu.core.data.repo.ViewingLimits(SharedPrefsLimitStore(context))
    val viewingBlock = kotlinx.coroutines.flow.MutableStateFlow<app.streamsetu.core.data.repo.ViewingBlock?>(null)
    private fun activeKidsProfile() = profiles.profiles.value.firstOrNull { it.id == profiles.activeId.value && it.kids }

    /** What stops playback for the profile in use right now, if anything. Only kids profiles have limits. */
    fun blockNow(): app.streamsetu.core.data.repo.ViewingBlock? {
        val p = activeKidsProfile() ?: return null
        val t = java.time.LocalDateTime.now()
        return viewingLimits.block(p.id, java.time.LocalDate.now().toEpochDay(), t.hour * 60 + t.minute)
    }

    /**
     * The one check before a catalog title or channel is played, whoever asked (a click, a Continue Watching link, a voice shortcut, another app's streamsetu:// link): its connection
     * is there and on, its folder is not locked (or has been unlocked with the PIN), and an adult folder is not hidden by this profile's settings. Done with the live state at the moment
     * of playing, never with what was true when a list was drawn. Things that belong to no catalog (a file, an address) pass.
     */
    /** A link by id reaches only what the same link by name would: nothing in a hidden folder either (a title in a locked or adult-blocked folder is already refused by [mayPlay]). */
    suspend fun linkAllowed(item: app.streamsetu.core.model.Playable): Boolean {
        val snap = folders.visibility.snapshot(app.streamsetu.core.data.repo.Visibility.Surface.SEARCH)
        return when (item) {
            is app.streamsetu.core.model.MoviePlayable -> snap.movieOk(item.movie)
            is app.streamsetu.core.model.EpisodePlayable -> snap.seriesOk(item.series)
            is app.streamsetu.core.model.ChannelPlayable -> snap.channelOk(item.channel)
            else -> true
        }
    }

    suspend fun mayPlay(item: app.streamsetu.core.model.Playable): Boolean {
        val categoryId: String? = when (item) {
            is app.streamsetu.core.model.ChannelPlayable -> item.channel.categoryId
            is app.streamsetu.core.model.CatchUpPlayable -> item.channel.categoryId
            is app.streamsetu.core.model.MoviePlayable -> item.movie.categoryId
            is app.streamsetu.core.model.EpisodePlayable -> item.series.categoryId
            is app.streamsetu.core.model.SeriesFeature -> item.series.categoryId
            else -> return true
        }
        val source = sources.get(item.sourceId)
        if (source == null || !source.enabled || source.draft) return false
        if (categoryId == null) return true
        if (categoryId in folders.lockedIdsNow()) return false
        if (parental.hideAdult.value) { val name = db.catalog().categoryName(categoryId); if (name != null && app.streamsetu.core.data.repo.ParentalControls.isAdultName(name)) return false }
        return true
    }

    /**
     * Erases everything this app keeps. What is running is stopped first (playback, scheduled recordings and their alarms, saved titles being downloaded, Wi-Fi sync), then the stored
     * data is removed (see MaintenanceService.deleteAllLocalData) and checked. Returns what is still there: empty means it is all gone, and the caller restarts the app so nothing
     * held in memory comes back.
     */
    suspend fun eraseEverything(): List<String> {
        kotlinx.coroutines.withContext(Dispatchers.Main) {
            playback.stop(); lan.setEnabled(false)
            downloads.removeAll()
            app.streamsetu.tv.record.ScheduledRecordings.items.value.forEach { app.streamsetu.tv.record.ScheduledRecordings.cancel(context, it.id) }
        }
        maintenance.deleteAllLocalData()
        return maintenance.leftoversAfterErase()
    }

    /** The AI the person chose (see [app.streamsetu.core.data.repo.AIStore]); they bring their own key. */
    val ai by lazy { app.streamsetu.core.data.repo.AIStore(credentials) }

    /** Asks the chosen AI what to watch, then looks for its suggestions in the library on this device. */
    suspend fun askWhatToWatch(request: String): Pair<app.streamsetu.core.data.repo.WatchSuggestion, List<FoundTitle>> {
        if (profiles.profiles.value.firstOrNull { it.id == profiles.activeId.value }?.kids == true) throw app.streamsetu.core.data.repo.AIException("The AI is not available in a kids profile.")
        val answer = app.streamsetu.core.data.repo.AIClient(ai.load()).ask(app.streamsetu.core.data.repo.WatchAdvisor.SYSTEM, app.streamsetu.core.data.repo.WatchAdvisor.prompt(request))
        val s = app.streamsetu.core.data.repo.WatchAdvisor.parse(answer) ?: throw app.streamsetu.core.data.repo.AIException("The AI's answer could not be read. Try asking again.")
        val found = ArrayList<FoundTitle>(); val seen = HashSet<String>()
        for (t in s.titles) {
            val (name, year) = app.streamsetu.core.data.repo.WatchAdvisor.split(t)
            if (name.length < 2) continue
            val listed = app.streamsetu.core.data.repo.TraktListed(name, year, false)
            search.movieVariants(name).firstOrNull { app.streamsetu.core.data.repo.TraktItem.matches(listed, it.title, it.year) }?.let { if (seen.add(it.id)) found += FoundTitle(it.title, it.year, false, movie = it) }
            search.seriesVariants(name).firstOrNull { app.streamsetu.core.data.repo.TraktItem.matches(listed, it.title, it.year) }?.let { if (seen.add(it.id)) found += FoundTitle(it.title, it.year, true, series = it) }
        }
        // The AI's own search sentence ("telugu thriller 2020s") is run on the library too, so a request is answered even when none of the named titles are here.
        if (s.search.isNotBlank() && found.size < 8) runCatching {
            val r = globalSearch.search(s.search, app.streamsetu.core.data.repo.SearchTab.ALL, 12)
            for (x in r.byKind[app.streamsetu.core.data.repo.SearchKind.MOVIE].orEmpty() + r.byKind[app.streamsetu.core.data.repo.SearchKind.SERIES].orEmpty()) {
                val t = x.target
                if (t is app.streamsetu.core.data.repo.SearchTarget.OpenMovie && seen.add(t.movie.id)) found += FoundTitle(t.movie.title, t.movie.year, false, movie = t.movie)
                if (t is app.streamsetu.core.data.repo.SearchTarget.OpenSeries && seen.add(t.series.id)) found += FoundTitle(t.series.title, t.series.year, true, series = t.series)
                if (found.size >= 12) break
            }
        }
        return s to found
    }

    /** Trakt and debrid accounts (see [app.streamsetu.tv.sync.TraktService]); each person brings their own keys. */
    val trakt by lazy { app.streamsetu.tv.sync.TraktService(app.streamsetu.core.data.repo.TraktStore(credentials), appScope) }
    val debrid by lazy { app.streamsetu.core.data.repo.DebridStore(credentials) }

    /** Resolves a pasted link or magnet through the debrid account and plays the result. */
    suspend fun playDebrid(input: String) {
        val a = debrid.load()
        val r = app.streamsetu.core.data.repo.DebridClient(a.service, a.token).resolve(input)
        val id = app.streamsetu.core.data.repo.DirectLinks.register(r.url)
        val movie = Movie(id, "direct", null, r.name.substringBeforeLast('.').ifBlank { "Video" }, null, null, null, null, "", 0)
        kotlinx.coroutines.withContext(Dispatchers.Main) { play(MoviePlayable(movie)) }
    }

    /** Adds the Trakt watchlist titles that are in the library to Watch Later. Returns how many were added, how many were found, and how many Trakt listed. */
    suspend fun importTraktWatchlist(): Triple<Int, Int, Int> {
        val listed = trakt.watchlist()
        var found = 0; var added = 0
        val seen = HashSet<String>()
        for (l in listed) {
            val word = app.streamsetu.core.data.repo.TraktItem.cleanTitle(l.title)
            if (word.length < 2) continue
            val id = if (l.isShow) search.seriesVariants(word).firstOrNull { app.streamsetu.core.data.repo.TraktItem.matches(l, it.title, it.year) }?.id
                     else search.movieVariants(word).firstOrNull { app.streamsetu.core.data.repo.TraktItem.matches(l, it.title, it.year) }?.id
            if (id == null || !seen.add(id)) continue
            found++
            val list = app.streamsetu.core.data.repo.UserRepository.WATCH_LATER
            user.setFavourite(id, if (l.isShow) ContentKind.SERIES else ContentKind.MOVIE, true, list); added++
        }
        return Triple(added, found, listed.size)
    }

    /** What the other paired devices are playing (see [app.streamsetu.tv.sync.NowPlayingBoard]); shown on Home with a button to carry on here. */
    val nowBoard = app.streamsetu.tv.sync.NowPlayingBoard()

    /** Plays on this device what another device is playing, from the resume point the sync carried. */
    fun takeOver(e: app.streamsetu.tv.sync.NowPlayingBoard.Entry, nav: app.streamsetu.tv.nav.Navigator) {
        appScope.launch {
            val id = lan.data.localItemId(e.key) ?: return@launch
            when (e.key[1]) {
                "channel" -> catalog.channel(id)?.let { kotlinx.coroutines.withContext(Dispatchers.Main) { play(ChannelPlayable(it)) } }
                "movie" -> catalog.movie(id)?.let { kotlinx.coroutines.withContext(Dispatchers.Main) { play(MoviePlayable(it)) } }
                "episode" -> catalog.episode(id)?.let { ep -> catalog.series(ep.seriesId)?.let { s -> kotlinx.coroutines.withContext(Dispatchers.Main) { play(EpisodePlayable(ep, s)) } } }
            }
        }
    }

    /** Whether the device has a connection right now, for screens that change when it does not. */
    val online = kotlinx.coroutines.flow.MutableStateFlow(true)

    init {
        wireSearchContext()
        runCatching {
            val cm = context.getSystemService(android.content.Context.CONNECTIVITY_SERVICE) as android.net.ConnectivityManager
            online.value = app.streamsetu.core.playback.NetworkCompat.isOnline(cm)
            app.streamsetu.core.playback.NetworkCompat.register(cm, object : android.net.ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: android.net.Network) { online.value = true }
                override fun onLost(network: android.net.Network) { online.value = app.streamsetu.core.playback.NetworkCompat.isOnline(cm) }
            })
        }
        appScope.launch {
            // Counts the time watched in a kids profile once a second, warns when little is left, and stops playback at the limit.
            val warned = mutableSetOf<Int>()
            while (true) {
                kotlinx.coroutines.delay(1000)
                val p = activeKidsProfile() ?: continue
                if (viewingLimits.limit(p.id).isOff || playback.state.value != app.streamsetu.core.playback.PlaybackState.Playing) continue
                val day = java.time.LocalDate.now().toEpochDay()
                viewingLimits.addUsage(p.id, 1.0, day)
                val b = blockNow()
                if (b != null) { warned.clear(); viewingBlock.value = b; kotlinx.coroutines.withContext(Dispatchers.Main) { playback.stop() }; continue }
                val left = viewingLimits.remaining(p.id, day) ?: continue
                for (m in listOf(5, 1)) if (left <= m * 60 && warned.add(m)) kotlinx.coroutines.withContext(Dispatchers.Main) {
                    android.widget.Toast.makeText(context, if (m == 1) "1 minute left for today" else "5 minutes left for today", android.widget.Toast.LENGTH_LONG).show()
                }
            }
        }
        appScope.launch { playback.state.collect { if (it == app.streamsetu.core.playback.PlaybackState.Ended) advanceAfterEnd() } }
        appScope.launch { playback.state.collect { if (it == app.streamsetu.core.playback.PlaybackState.Playing) fetchSubtitleIfWanted() } }
        appScope.launch { playback.state.collect { if (it is app.streamsetu.core.playback.PlaybackState.Failed) tryNextCopy() } }
        appScope.launch { playback.current.collect { if (it == null) PrivateWatch.on = false } }
        // Trakt: announce a movie or episode when it starts playing and when it stops, unless it is private or a kids profile is in use. Position is noted as it plays, because it is gone when the item changes.
        appScope.launch {
            var announced: app.streamsetu.core.data.repo.TraktItem? = null; var announcedId: String? = null
            var lastPos = 0L; var lastDur = 0L
            fun itemOf(p: Playable?): app.streamsetu.core.data.repo.TraktItem? = when (p) {
                is MoviePlayable -> app.streamsetu.core.data.repo.TraktItem.Movie(app.streamsetu.core.data.repo.TraktItem.cleanTitle(p.movie.title), p.movie.year)
                is EpisodePlayable -> app.streamsetu.core.data.repo.TraktItem.Episode(app.streamsetu.core.data.repo.TraktItem.cleanTitle(p.series.title), p.series.year, p.episode.season, p.episode.number)
                else -> null
            }
            fun stop(ended: Boolean) {
                val a = announced ?: return; announced = null; announcedId = null
                val pct = if (ended) 100.0 else if (lastDur > 0) lastPos * 100.0 / lastDur else 0.0
                trakt.scrobble(app.streamsetu.core.data.repo.TraktClient.Scrobble.STOP, a, pct)
            }
            while (true) {
                delay(2000)
                val cur = playback.current.value
                val playing = playback.state.value == app.streamsetu.core.playback.PlaybackState.Playing
                if (announced != null && (cur == null || cur.id != announcedId)) stop(false)
                if (announced != null && playback.state.value == app.streamsetu.core.playback.PlaybackState.Ended) stop(true)
                if (announced == null && playing && cur != null && !PrivateWatch.on && activeKidsProfile() == null && trakt.isSignedIn) {
                    itemOf(cur)?.let { announced = it; announcedId = cur.id; trakt.scrobble(app.streamsetu.core.data.repo.TraktClient.Scrobble.START, it, 0.0) }
                }
                if (announced != null) { lastPos = playback.positionMs; lastDur = playback.durationMs }
            }
        }
        lan.nowProvider = {
            playback.current.value?.takeIf { !PrivateWatch.on && playback.state.value != app.streamsetu.core.playback.PlaybackState.Ended }
                ?.let { app.streamsetu.core.sync.lan.LanDataAdapter.Now(if (it is EpisodePlayable) it.episode.id else it.id, it.title, playback.positionMs) }
        }
        lan.boardSink = { nowBoard.ingest(it) }
        appScope.launch { playback.current.collect { lan.nudge() } }
        // (the Plex token cleanup is a database migration now: see AppDatabase.MIGRATION_9_10)
        appScope.launch(kotlinx.coroutines.Dispatchers.IO) { runCatching { tmdbService.purge(); app.streamsetu.core.data.repo.TmdbFiles.purge(tmdbDir); db.hub().purgeExpired(System.currentTimeMillis()) } }          // the 180-day limit at every start, whatever the network or the key
        if (android.os.Build.FINGERPRINT != "robolectric") {          // the automatic artwork run: it follows lock and hide changes at once and never starts under the unit-test harness
            appScope.launch { folders.restrictRev.collect { artworkEngine.onRestrictionsChanged() } }
            appScope.launch(kotlinx.coroutines.Dispatchers.Default) { runCatching { artworkEngine.runForever() } }
        }
        LauncherSurfaces.start(this)          // the widget and the Play-next row follow lock, hide, Kids and profile changes
        ImageEviction.watch(appScope, db, folders, onRestricted = { added -> artworkEngine.onRestrictionsChanged(); runCatching { smartMixState.purgeShown(added) }; runCatching { added.chunked(200).forEach { db.hub().purgeFactsInFolders(it); db.hub().purgeIdentityInFolders(it) } }; runCatching { tmdbService.purge(); artworkEngine.resync(); app.streamsetu.core.data.repo.TmdbFiles.purge(tmdbDir); tmdbDir.listFiles { f -> f.name.startsWith("cast-") }?.forEach { it.delete() } } }) { coil.Coil.imageLoader(context) }          // artwork of a folder that becomes locked, hidden or adult-blocked leaves the picture caches
    }

    private var featuredCache: List<Playable>? = null
    /** Drops the banner mix so the next read draws again (after "Shuffle recommendations"). */
    fun resetFeatured() { featuredCache = null }
    /** The banner from the Smart Mix hero shelf: ranked, one card per title, nothing restricted or removed from recommendations. Null when the mix has too little (the older draw is used). */
    private suspend fun smartFeatured(): List<Playable>? = runCatching {
        val built = smartMix.shelf(profiles.activeId.value, app.streamsetu.core.data.smartmix.ShelfSpec.HERO)
        val ids = built.result.ids.takeIf { !built.result.hidden && it.size >= 3 } ?: return@runCatching null
        smartMix.committed(profiles.activeId.value, built)
        val movies = catalog.moviesByIds(ids).associateBy { it.id }; val series = catalog.seriesByIds(ids).associateBy { it.id }
        ids.mapNotNull { id -> movies[id]?.let { MoviePlayable(it) as Playable } ?: series[id]?.let { SeriesFeature(it) as Playable } }
    }.getOrNull()
    private var featuredFor: String? = null
    /** The banner mix: picked once per open library (and again after a playlist is read), so it does not reshuffle when you come back to a page. */
    suspend fun featured(): List<Playable> {
        val lib = library.activeId.value + "|" + profiles.activeId.value
        if (featuredFor != lib) { featuredCache = null; featuredFor = lib }
        val mix = featuredCache ?: (smartFeatured() ?: catalog.featured(30)).also { featuredCache = it }
        // The saved mix is checked again at every read, with the folder rules as they are now: a folder locked, hidden or blocked after it was built takes its titles out at once, no rebuild awaited.
        val snap = folders.visibility.snapshot(app.streamsetu.core.data.repo.Visibility.Surface.RECOMMEND)
        return mix.filter { p -> when (p) { is MoviePlayable -> snap.movieOk(p.movie); is SeriesFeature -> snap.seriesOk(p.series); else -> true } }
    }

    /** Reads a playlist, then its guide (a guide that cannot be read never fails the playlist). */
    suspend fun syncWithGuide(sourceId: String, onProgress: (app.streamsetu.core.sync.SyncProgress) -> Unit = {}): SyncService.Result {
        fill.syncStarted()
        val r = try { sync.sync(sourceId) { p -> fill.report(p); onProgress(p) } } finally { fill.syncEnded() }
        featuredCache = null
        fillIdentitiesInBackground()          // a first read leaves the identity rows to this fill
        runCatching {
            val src = sources.get(sourceId) ?: return@runCatching
            val fallback = if (src.type == SourceType.XTREAM) {
                val pass = credentials.load(SourceRepository.credentialRef(src.id)).orEmpty()
                "${app.streamsetu.core.parse.Xtream.normalizeHost(src.address)}/xmltv.php?username=${urlPart(src.username.orEmpty())}&password=${urlPart(pass)}"
            } else null
            epg.refresh(src, fallback, resolver.headers(src.id))
        }
        return r
    }

    private val identityFilling = java.util.concurrent.atomic.AtomicBoolean(false)
    /** Whether the open library is still being filled (a read or the identity fill is running): Movies and Series show a filling state, not "no titles", while it is. */
    val fill = LibraryFill()

    /** Titles without an identity row (read before the table existed, or by a first read of a playlist) get one in the background: 2,000 at a time, one job at a time, only while the remote is still, resumed where it stopped. */
    fun fillIdentitiesInBackground() {
        if (!identityFilling.compareAndSet(false, true)) return
        appScope.launch(Dispatchers.IO) {
            fill.identityRunning(true)
            try {
                runCatching {
                    val identity = app.streamsetu.core.data.repo.smartmix.IdentityStore(db)
                    var filled = 0
                    while (true) {
                        InputClock.awaitIdle(2000)
                        val n = MaintenanceGate.lock.withLock { identity.backfillStep() }
                        if (n == 0) break
                        filled += n; kotlinx.coroutines.delay(60)
                    }
                    if (filled > 0) { app.streamsetu.core.data.repo.smartmix.SourceTwins.recompute(db); identity.announceBackfill(filled); smartMix.invalidate() }
                }
            } finally { identityFilling.set(false); fill.identityRunning(false) }
        }
    }

    private var guideAt = 0L
    private var guideBusy = false
    /** Pulls the provider's programme guide when Live TV or the TV Guide is opened and the guide held is empty (or was last pulled more than six hours ago): once at a time, in the background. */
    fun ensureGuide(force: Boolean = false) {
        val id = library.activeId.value ?: return
        if (guideBusy) return
        appScope.launch {
            if (guideBusy) return@launch
            guideBusy = true
            try {
                val empty = runCatching { epg.programmeCount(db) == 0 }.getOrDefault(true)
                if (!force && !empty && (guideAt == 0L || System.currentTimeMillis() - guideAt < 6 * 3600_000L)) { if (guideAt == 0L) guideAt = System.currentTimeMillis(); return@launch }
                val src = sources.get(id) ?: return@launch
                val fallback = if (src.type == SourceType.XTREAM) "${app.streamsetu.core.parse.Xtream.normalizeHost(src.address)}/xmltv.php?username=${urlPart(src.username.orEmpty())}&password=${urlPart(credentials.load(SourceRepository.credentialRef(src.id)).orEmpty())}" else null
                runCatching { epg.refresh(src, fallback, resolver.headers(src.id)) }
                guideAt = System.currentTimeMillis()
            } finally { guideBusy = false }
        }
    }

    /** Saves the guide address for a connection and reads that guide now. Returns the number of programmes found. */
    suspend fun setGuideAddress(sourceId: String, url: String?): Int {
        sources.setGuide(sourceId, url)
        val src = sources.get(sourceId) ?: return 0
        val fallback = if (src.type == SourceType.XTREAM) "${app.streamsetu.core.parse.Xtream.normalizeHost(src.address)}/xmltv.php?username=${urlPart(src.username.orEmpty())}&password=${urlPart(credentials.load(SourceRepository.credentialRef(src.id)).orEmpty())}" else null
        return runCatching { epg.refresh(src, fallback, resolver.headers(src.id)) }.getOrDefault(-1)
    }

    /** The live channel watched before the current one (the iPhone app's Last Channel). */
    var previousLive: Playable? = null
    fun lastChannel() { previousLive?.let { play(it, queue) } }

    /** The other copies of the title that was just started, best first: if the one playing fails for good, the next is tried. */
    private var fallbackCopies: List<Playable> = emptyList()

    /** The copies of a film, best first: the film itself when the setting is off or it has no other copy. A tie keeps the one the person opened first. */
    suspend fun movieCopies(movie: Movie): List<Movie> {
        if (!settings.bestVersionFirst.value) return listOf(movie)
        val variants = runCatching { search.movieVariants(movie.title) }.getOrDefault(emptyList())
        if (variants.size < 2) return listOf(movie)
        val folderNames = runCatching { folders.folders(ContentKind.MOVIE).first().associate { it.id to it.providerName } }.getOrDefault(emptyMap())
        // Only copies in the same language (and the same dub) count as the same film here: a Hindi version opened from Other languages plays in Hindi, never the Tamil copy
        // that happens to carry the same title.
        fun lang(m: Movie) = app.streamsetu.core.data.repo.OtherVersions.languageOf(m.title, folderNames[m.categoryId]).let { it.name to it.dubbed }
        val mine = lang(movie)
        val all = listOf(movie) + variants.filter { it.id != movie.id && lang(it) == mine }
        return app.streamsetu.core.data.repo.BestVersion.order(all) { m -> listOf(m.title, folderNames[m.categoryId]) }
    }

    /** Starts a film with its best copy, remembering the others to fall back on. */
    fun playBestMovie(movie: Movie, onStart: (Playable) -> Unit) {
        appScope.launch {
            val copies = movieCopies(movie)
            val chosen = copies.first()
            kotlinx.coroutines.withContext(Dispatchers.Main) {
                onStart(MoviePlayable(chosen))
                fallbackCopies = copies.drop(1).map { MoviePlayable(it) }
                if (chosen.id != movie.id) android.widget.Toast.makeText(context, "Playing the best copy of this film", android.widget.Toast.LENGTH_SHORT).show()
            }
        }
    }

    /** A live channel just started: the same channel in the person's other connections is kept as the last resort if this one stops working. */
    private var copiesJob: kotlinx.coroutines.Job? = null
    /** A user name or password as one part of a web address: a `&`, `#`, `+`, `%` or space in it no longer cuts or changes the query. */
    private fun urlPart(s: String) = java.net.URLEncoder.encode(s, "UTF-8")
    private fun rememberChannelCopies(item: ChannelPlayable) {
        copiesJob?.cancel()          // zapping through channels: only the one you stopped on is looked up (the lookup reads every channel, and a cancelled one is interrupted)
        copiesJob = appScope.launch {
            val copies = runCatching { catalog.channelCopiesElsewhere(item.channel) }.getOrDefault(emptyList()).map { ChannelPlayable(it) }
            kotlinx.coroutines.withContext(Dispatchers.Main) { if (playback.current.value?.id == item.id) fallbackCopies = copies }
        }
    }

    private fun tryNextCopy() {
        val next = fallbackCopies.firstOrNull() ?: return
        fallbackCopies = fallbackCopies.drop(1)
        val what = if (next is ChannelPlayable) "That channel did not play. Trying it on another playlist." else "That copy did not play. Trying another."
        // This runs on a worker thread (the failure is collected on the app scope); a toast can only be shown from the main thread, and one shown from here crashed the app.
        android.os.Handler(android.os.Looper.getMainLooper()).post { android.widget.Toast.makeText(context, what, android.widget.Toast.LENGTH_SHORT).show() }
        play(next, listOf(next), keepCopies = true)
    }

    /** `privately` null carries on as it is (a channel change, the next episode or another copy while something private plays); true or false starts afresh. */
    fun play(item: Playable, queue: List<Playable> = listOf(item), startOver: Boolean = false, keepCopies: Boolean = false, privately: Boolean? = null, onResult: ((PlayStart) -> Unit)? = null) {
        blockNow()?.let { viewingBlock.value = it; onResult?.invoke(PlayStart.REJECTED); return }
        PrivateWatch.on = PrivateWatch.resolve(privately, PrivateWatch.on, playback.current.value != null)
        if (!keepCopies) fallbackCopies = emptyList()
        playback.current.value?.takeIf { it.isLive && it.id != item.id }?.let { previousLive = it }
        this.queue = queue
        if (item is ChannelPlayable) { if (!PrivateWatch.on) settings.lastChannelId = item.id; if (!keepCopies) rememberChannelCopies(item) }
        queueIndex = queue.indexOfFirst { it.id == item.id }.coerceAtLeast(0)
        UISound.play(UISoundEvent.PLAYBACK_START)
        val generation = ++playGeneration
        pendingPlayback.value = PendingPlayback(item.id, if (item is app.streamsetu.core.model.EpisodePlayable) item.series.title else item.title, generation)
        appScope.launch {
            var result = PlayStart.REJECTED
            try {
            if (!mayPlay(item)) {
                if (generation != playGeneration) result = PlayStart.SUPERSEDED
                if (generation == playGeneration) kotlinx.coroutines.withContext(Dispatchers.Main) { android.widget.Toast.makeText(context, "That is not available: its folder is locked or hidden for this profile, or its connection is off.", android.widget.Toast.LENGTH_LONG).show() }
                return@launch
            }
            val resume = if (item.isLive || !item.tracksProgress || startOver) 0 else if (settings.resumeAutomatically.value) user.progress(item.id)?.takeIf { !it.completed }?.positionMs ?: 0 else 0
            kotlinx.coroutines.withContext(Dispatchers.Main) { if (generation == playGeneration) { playback.play(item, resume); result = PlayStart.STARTED } else result = PlayStart.SUPERSEDED }          // a newer choice made while this was checked wins
            } finally { if (pendingPlayback.value?.generation == generation) pendingPlayback.value = null; onResult?.invoke(result) }
        }
    }

    /** Channel up / down, or the next episode. */
    fun step(delta: Int) {
        if (queue.isEmpty()) return
        queueIndex = (queueIndex + delta).mod(queue.size)
        play(queue[queueIndex], queue)
    }

}

/** How a request to [AppContainer.play] ended, reported once: handed to the player, refused (a viewing limit, a locked or hidden folder, a connection that is off), or overtaken by a newer request. */
enum class PlayStart { STARTED, REJECTED, SUPERSEDED }

@HiltAndroidApp
class StreamSetuApp : Application(), coil.ImageLoaderFactory {
    @Inject lateinit var container: AppContainer
    /** Artwork downloads share the connection with the video, so while something plays only a few run at once. */
    private val images = okhttp3.Dispatcher().apply { maxRequests = 16; maxRequestsPerHost = 6 }

    private val decodeDispatcher = java.util.concurrent.Executors.newFixedThreadPool(2) { r -> Thread { android.os.Process.setThreadPriority(android.os.Process.THREAD_PRIORITY_BACKGROUND); r.run() }.apply { name = "artwork-decode" } }.asCoroutineDispatcher()
    /**
     * Reading a picture from the disk cache, and copying a downloaded one into it, waits on storage and the network, not on the cores: it has its own few threads, so a slow download
     * no longer holds one of the two decode threads while pictures already on the device wait behind it.
     */
    private val fetchDispatcher = java.util.concurrent.Executors.newFixedThreadPool(4) { r -> Thread { android.os.Process.setThreadPriority(android.os.Process.THREAD_PRIORITY_BACKGROUND); r.run() }.apply { name = "artwork-fetch" } }.asCoroutineDispatcher()

    override fun newImageLoader(): coil.ImageLoader = coil.ImageLoader.Builder(this)
        .okHttpClient(okhttp3.OkHttpClient.Builder().dispatcher(images).addInterceptor(ImageRetry()).addNetworkInterceptor(ArtworkAuth(container.sources, container.credentials)).build())          // per hop: a redirect to another host never carries the Plex token
        // Keyed by the picture's address (many titles share one poster, so it is fetched and kept once). Bounded: 100 MB on a low-end box, 160 MB elsewhere; memory 12 % / 22 % of what the app may use.
        .diskCache { coil.disk.DiskCache.Builder().directory(java.io.File(cacheDir, "image_cache")).maxSizeBytes((if (Perf.lowEnd(this)) 100L else 160L) * 1024 * 1024).build() }
        .crossfade(if (Perf.lowEnd(this)) 0 else 180)          // artwork fades into its card; on a low-end stick it just appears
        .memoryCache { coil.memory.MemoryCache.Builder(this).maxSizePercent(if (Perf.lowEnd(this)) 0.12 else 0.22).build() }
        // Pictures are decoded on two threads of low priority, never on every core: a held scroll used to start hundreds of decodes that took the cores from drawing.
        .decoderDispatcher(decodeDispatcher)
        .fetcherDispatcher(fetchDispatcher)
        // The rounded corners are drawn into each poster on the CPU; on Coil's default (the IO pool, up to 64 threads) a held scroll ran them on every core at once. Same two threads as decoding.
        .transformationDispatcher(decodeDispatcher)
        .allowRgb565(true)                  // posters have no transparency: half the memory and decoding work
        .build()

    /** Test builds only (registered when [app.streamsetu.tv.trace.TestHooks.on]): one scenario command; the answer is logged under SSTEST as JSON. */
    private fun testCommand(cmd: String) {
        val verb = cmd.substringBefore(' '); val arg = cmd.substringAfter(' ', "")
        val c = container
        fun answer(vararg kv: Pair<String, Any?>) {
            val o = org.json.JSONObject(); o.put("cmd", cmd); for ((k, v) in kv) o.put(k, v ?: org.json.JSONObject.NULL)
            android.util.Log.w("SSTEST", o.toString())          // warn: release-type builds strip Log.v/d/i (proguard-rules.pro)
        }
        c.appScope.launch(Dispatchers.Main) {
            suspend fun movie() = kotlinx.coroutines.withContext(Dispatchers.IO) { c.catalog.search(arg, 5).movies.firstOrNull { it.title.contains(arg, ignoreCase = true) } }
            when (verb) {
                "play" -> movie()?.let { c.playback.play(MoviePlayable(it)); answer("id" to it.id) } ?: answer("error" to "no movie")
                "seek" -> { c.playback.goTo(((arg.toDoubleOrNull() ?: 0.0) * 1000).toLong()); answer() }
                "pause", "resume" -> { val playing = c.playback.state.value == app.streamsetu.core.playback.PlaybackState.Playing; if ((verb == "pause") == playing) c.playback.togglePause(); answer() }
                "stop" -> { c.playback.stop(); answer() }
                "fav", "watched", "unwatched" -> {
                    val m = movie() ?: return@launch answer("error" to "no movie")
                    kotlinx.coroutines.withContext(Dispatchers.IO) {
                        when (verb) {
                            "fav" -> c.user.setFavourite(m.id, ContentKind.MOVIE, m.id !in c.user.favouriteIds().first())
                            "watched" -> c.user.setWatched(m.id, ContentKind.MOVIE, null, true)
                            else -> { c.user.setWatched(m.id, ContentKind.MOVIE, null, false); c.user.clearResumePoint(m.id) }
                        }
                    }
                    answer("id" to m.id)
                }
                "marks" -> {
                    val m = movie() ?: return@launch answer("error" to "no movie")
                    val store = app.streamsetu.tv.ui.components.TitleMarksStore.latest
                    val fav = kotlinx.coroutines.withContext(Dispatchers.IO) { m.id in c.user.favouriteIds().first() }
                    answer("id" to m.id, "progress" to (store?.progress(m.id) ?: -1f).toDouble(), "watched" to (store?.watched(m.id) ?: false), "favorite" to fav)
                }
                "perf" -> when (arg) {
                    "on" -> { app.streamsetu.tv.trace.TestCounters.reset(); app.streamsetu.tv.trace.TestCounters.collecting = true; answer() }
                    "off" -> { app.streamsetu.tv.trace.TestCounters.collecting = false; answer() }
                    else -> answer("counts" to org.json.JSONObject(app.streamsetu.tv.trace.TestCounters.snapshot() as Map<*, *>))
                }
                "state" -> answer("position" to c.playback.positionMs / 1000.0, "playing" to (c.playback.current.value != null), "state" to c.playback.state.value.toString())
                else -> answer("error" to "unknown command")
            }
        }
    }

    override fun onCreate() {
        super.onCreate()
        // The database opens (and, after an update, upgrades) on its own thread from the first moment, while the opening plays; the wiring that needs it gets the same object.
        // (Not under the unit-test harness: there every test makes its own app, and a real database opened in the background for each of hundreds of tests used up the test process's memory.)
        if (android.os.Build.FINGERPRINT != "robolectric") app.streamsetu.core.data.db.DatabaseWarmup.start(this, logQueries = app.streamsetu.tv.trace.TestHooks.on, queryThreads = if (Perf.lowEnd(this)) 2 else 4)
        UISound.init(this, settings = {
            val u = container.ui
            SoundSettings(u.soundsEnabled.value, u.soundTheme.value, u.soundVolume.value, u.navTones.value, u.selectionTones.value, u.confirmationTones.value, u.errorTones.value, u.soundsDuringPlayback.value)
        }, videoPlaying = { container.playback.current.value != null && container.playback.state.value == app.streamsetu.core.playback.PlaybackState.Playing })
        container.appScope.launch(Dispatchers.IO) {
            // Not needed for the first screen: a recording the last process did not finish is marked interrupted, scheduled ones are armed again, local sync starts, and the
            // search word list is warmed so the first search is quick. All of it runs off the main thread, after the first screen has had its time.
            kotlinx.coroutines.delay(1500)
            app.streamsetu.tv.record.ScheduledRecordings.recover(this@StreamSetuApp)
            app.streamsetu.tv.record.ScheduledRecordings.rearm(this@StreamSetuApp)
            if (app.streamsetu.tv.sports.SportsFeature.enabled) container.sportsRecordings.start(container.appScope)          // the Sports rows follow the recordings
            container.lan.startIfEnabled(container.profiles.isMainActive)
            // The search word list is warmed when the remote has been still for a while, and never at the same time as another background job (one at a time, so the screen is not starved).
            InputClock.awaitIdle(5000)
            MaintenanceGate.lock.withLock { runCatching { container.globalSearch.warmUp() } }
            // Titles read before the identity table existed get their identity in the background (see AppContainer.fillIdentitiesInBackground).
            container.fillIdentitiesInBackground()
        }
        CrashReporter.install(this, runCatching { packageManager.getPackageInfo(packageName, 0).versionName }.getOrNull() ?: "?")
        container.appScope.launch {
            // "Refresh on app start": after the screen has settled, each connection is read once, one after another, and never while something plays.
            kotlinx.coroutines.delay(6000)
            if (container.settings.refreshOnStart.value) container.sources.all().filter { !it.draft && it.enabled }.forEach { s ->
                InputClock.awaitIdle(6000)          // not while the remote is being used, and one job at a time
                if (container.playback.current.value == null) MaintenanceGate.lock.withLock { runCatching { container.syncWithGuide(s.id) } }
            }
        }
        container.appScope.launch {
            // Guide alerts: every 20 minutes, after the screen has settled.
            kotlinx.coroutines.delay(45_000)
            while (true) { runCatching { container.guideAlerts.scan(container) }; kotlinx.coroutines.delay(20 * 60_000L) }
        }
        container.appScope.launch {
            // "Delete after watching": a saved title is removed once it was watched to the end, never while something plays.
            while (true) {
                kotlinx.coroutines.delay(60_000)
                if (!container.downloads.deleteWhenWatched || container.playback.current.value != null) continue
                val watched = runCatching { container.db.openHelper.readableDatabase.query("SELECT itemId FROM progress WHERE completed = 1").use { c -> buildSet { while (c.moveToNext()) add(c.getString(0)) } } }.getOrDefault(emptySet())
                container.downloads.sweepWatched(watched)
            }
        }
        if (app.streamsetu.tv.trace.TestHooks.on) {          // test hooks only (see TestHooks): `adb shell am broadcast -a app.streamsetu.tv.test.PROJECTOR -p app.streamsetu.tv --ez on true` turns Projector Mode on or off, so the same remote workload can be run in both modes
            val flip = object : android.content.BroadcastReceiver() { override fun onReceive(c: android.content.Context, i: android.content.Intent) { container.ui.setProjectorMode(i.getBooleanExtra("on", false)) } }
            androidx.core.content.ContextCompat.registerReceiver(this, flip, android.content.IntentFilter("app.streamsetu.tv.test.PROJECTOR"), androidx.core.content.ContextCompat.RECEIVER_EXPORTED)
            // The scenario commands of the device tests, the same words as the iPhone test copy: `am broadcast -a app.streamsetu.tv.test.CMD -p <package> --es cmd "seek 120"`.
            // Each answer is one log line, tag SSTEST, as JSON.
            val cmds = object : android.content.BroadcastReceiver() { override fun onReceive(ctx: android.content.Context, i: android.content.Intent) { testCommand(i.getStringExtra("cmd").orEmpty()) } }
            androidx.core.content.ContextCompat.registerReceiver(this, cmds, android.content.IntentFilter("app.streamsetu.tv.test.CMD"), androidx.core.content.ContextCompat.RECEIVER_EXPORTED)
        }
        container.appScope.launch {
            // The language chosen in Settings (Appearance), now and whenever it changes.
            container.ui.language.collect { setting -> kotlinx.coroutines.withContext(Dispatchers.Main) { app.streamsetu.tv.ui.i18n.I18n.apply(this@StreamSetuApp, setting) } }
        }
        container.appScope.launch {
            // The theme and accent chosen in Settings (Appearance) apply to every screen, now and whenever they change.
            // (Projector Mode is applied with them: the root of the television app also applies all three before its first frame, see MainActivity.)
            kotlinx.coroutines.flow.combine(container.ui.theme, container.ui.accent, container.ui.projectorMode) { t, a, p -> Triple(app.streamsetu.tv.ui.theme.Theme.of(t), app.streamsetu.tv.ui.theme.Accent.of(a), p) }
                .collect { (t, a, p) -> kotlinx.coroutines.withContext(Dispatchers.Main) { app.streamsetu.tv.ui.theme.Tokens.apply(t, a, p) } }
        }
        container.appScope.launch {
            // App DNS: the resolver chosen in Settings applies to every request from the shared client, now and whenever it changes.
            val s = container.settings
            kotlinx.coroutines.flow.combine(s.appDnsEnabled, s.appDnsProvider, s.appDnsName, s.appDnsUrl, s.appDnsBootstrap) { on, p, n, u, b ->
                app.streamsetu.core.net.AppDns.Config(on, app.streamsetu.core.net.AppDns.Provider.of(p), n, u, b.split(',', ';', ' ').map { it.trim() }.filter { it.isNotEmpty() })
            }.kotlinx_combineLocal(s.appDnsLocalUsesSystem).collect { cfg -> app.streamsetu.core.net.AppDns.configure(cfg, container.context.cacheDir) }
        }
        container.appScope.launch {
            // The proxy chosen in Settings applies to every request, now and whenever it changes.
            kotlinx.coroutines.flow.combine(container.settings.proxyKind, container.settings.proxyHost, container.settings.proxyPort) { k, h, p -> app.streamsetu.core.net.Http.makeProxy(k, h, p) }
                .collect { app.streamsetu.core.net.Http.proxy = it }
        }
        container.appScope.launch {
            // Once a day, a little after start and never while something plays: is there a newer release? (Settings, About, Updates.)
            kotlinx.coroutines.delay(20_000)
            container.updates.checkIfDue()
        }
        container.appScope.launch {
            container.playback.state.collect { st ->
                val busy = st == app.streamsetu.core.playback.PlaybackState.Playing || st == app.streamsetu.core.playback.PlaybackState.Buffering
                images.maxRequests = if (busy) 4 else 16; images.maxRequestsPerHost = if (busy) 2 else 6
            }
        }
        // Re-asserts the background refresh the person chose (a no-op when it is already scheduled).
        val hours = getSharedPreferences("settings", MODE_PRIVATE).getInt("bgSyncHours", 0)
        CatalogSyncWorker.schedule(this, hours)
        AutoBackupWorker.schedule(this, container.settings.automaticBackups.value)
        TmdbRefreshWorker.schedule(this)
        GuideHubWorker.schedule(this)
        container.appScope.launch { runCatching { container.guideHub.loadOverlay() } }
        TmdbMatchWorker.schedule(this, container.ui.artworkMatching.value, container.ui.artworkMatchingCellular.value)
    }
}

/** Plays a movie or episode from its saved copy on this device. */
fun playSaved(c: AppContainer, nav: app.streamsetu.tv.nav.Navigator, t: app.streamsetu.core.data.repo.SavedTitle) {
    c.appScope.launch {
        when (t.kind) {
            ContentKind.MOVIE -> c.catalog.movie(t.itemId)?.let { play(c, nav, MoviePlayable(it)) }
            ContentKind.EPISODE -> {
                val e = c.catalog.episode(t.itemId) ?: return@launch
                val series = c.catalog.series(e.seriesId) ?: return@launch
                play(c, nav, EpisodePlayable(e, series))
            }
            else -> {}
        }
    }
}

/** A title the AI suggested that is in the library: opens its page. */
class FoundTitle(val title: String, val year: Int?, val isSeries: Boolean, val movie: Movie? = null, val series: Series? = null) {
    fun open(nav: app.streamsetu.tv.nav.Navigator) {
        movie?.let { nav.open(app.streamsetu.tv.nav.Overlay.MovieDetail(it)) }
        series?.let { nav.open(app.streamsetu.tv.nav.Overlay.SeriesDetail(it)) }
    }
}

private fun kotlinx.coroutines.flow.Flow<app.streamsetu.core.net.AppDns.Config>.kotlinx_combineLocal(local: kotlinx.coroutines.flow.Flow<Boolean>) =
    kotlinx.coroutines.flow.combine(this, local) { c, l -> c.copy(localUsesSystem = l) }


/** When the remote was last used, kept by the activity for every key; background jobs that are not needed for the screen wait for it to be still. */
object InputClock {
    @Volatile private var last = android.os.SystemClock.elapsedRealtime()          // the app has only just started: it is not yet "idle"
    fun note() { last = android.os.SystemClock.elapsedRealtime() }
    /** Returns when no key has been pressed for [quietMs] (at once if none has been pressed). */
    suspend fun awaitIdle(quietMs: Long) { while (android.os.SystemClock.elapsedRealtime() - last < quietMs) kotlinx.coroutines.delay(500) }
}

/** One background job at a time (the catalog refresh, the search warm-up): they read and write the same database and share four slow cores with the screen. */
object MaintenanceGate { val lock = kotlinx.coroutines.sync.Mutex() }
