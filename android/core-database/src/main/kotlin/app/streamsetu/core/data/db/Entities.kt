package app.streamsetu.core.data.db

import androidx.room.ColumnInfo
import androidx.room.Entity
import androidx.room.Index
import androidx.room.PrimaryKey

@Entity(tableName = "sources")
data class SourceEntity(
    @PrimaryKey val id: String,
    val name: String,
    val type: String,
    val address: String,
    val username: String?,
    val epgUrl: String?,
    val enabled: Boolean,
    val lastSyncAt: Long,
    val status: String,
    val sortOrder: Int = 0,
    /** Set aside before it was tested: not a working library yet. */
    val draft: Boolean = false,
    /** What the last good read found, so the library chooser can preview it without a network request. */
    val channelCount: Int = 0,
    val movieCount: Int = 0,
    val seriesCount: Int = 0,
    val lastError: String? = null,
    val lastOpenedAt: Long = 0,
    val userAgent: String? = null,
)

/** What the last good catalog write for a source looked like (a fingerprint of everything shown or played, in order), so an unchanged provider writes nothing after a restart too. */
@Entity(tableName = "catalog_fingerprints")
data class CatalogFingerprintEntity(@PrimaryKey val sourceId: String, val fingerprint: Long, val rows: Int, val version: Int)

@Entity(tableName = "categories", primaryKeys = ["id"], indices = [Index("sourceId", "kind")])
data class CategoryEntity(val id: String, val sourceId: String, val kind: String, val name: String, val sortOrder: Int)

@Entity(tableName = "channels", indices = [Index("sourceId", "categoryId"), Index("categoryId"), Index("name"), Index("epgId"), Index("sourceId", "addedAt")])
data class ChannelEntity(
    @PrimaryKey val id: String,
    val sourceId: String,
    val categoryId: String?,
    val name: String,
    val number: Int?,
    val logoUrl: String?,
    val streamRef: String,
    val epgId: String?,
    val catchupDays: Int,
    val sortOrder: Int,
    val addedAt: Long = 0,
    val isRadio: Boolean = false,
)

/** What TMDB said a matched title is rated (one-decimal text, only when credible), and when it was asked: a title is asked once. Removed with the rest of TMDB's data. */
@Entity(tableName = "rating_checks", indices = [Index("checkedAt")])
data class RatingCheckEntity(@PrimaryKey val itemId: String, val tmdbRating: String?, val checkedAt: Long)

@Entity(tableName = "movies", indices = [Index("sourceId", "categoryId"), Index("categoryId"), Index("title"), Index("sourceId", "addedAt"), Index("sourceId", "categoryId", "addedAt"), Index("titleSort", "id"), Index(value = ["year", "id"], orders = [Index.Order.DESC, Index.Order.ASC])])
data class MovieEntity(
    @PrimaryKey val id: String,
    val sourceId: String,
    val categoryId: String?,
    val title: String,
    val posterUrl: String?,
    val year: Int?,
    val rating: String?,
    val plot: String?,
    val streamRef: String,
    val addedAt: Long,
    /** The title in lower case, kept by the database itself (triggers made with the table and by the 11 to 12 step), so "A to Z" can be read straight from an index. Empty when a row is made: the catalog write fills it with SortKey.of(title) (and the trigger does it for a row saved without one). */
    @ColumnInfo(defaultValue = "''") val titleSort: String = "",
)

@Entity(tableName = "series", indices = [Index("sourceId", "categoryId"), Index("categoryId"), Index("title"), Index("sourceId", "addedAt"), Index("sourceId", "categoryId", "addedAt"), Index("titleSort", "id"), Index(value = ["year", "id"], orders = [Index.Order.DESC, Index.Order.ASC])])
data class SeriesEntity(
    @PrimaryKey val id: String,
    val sourceId: String,
    val categoryId: String?,
    val title: String,
    val posterUrl: String?,
    val backdropUrl: String?,
    val year: Int?,
    val rating: String?,
    val plot: String?,
    val providerId: String,
    val addedAt: Long = 0,
    @ColumnInfo(defaultValue = "''") val titleSort: String = "",
)

@Entity(tableName = "episodes", indices = [Index("seriesId", "season", "number")])
data class EpisodeEntity(
    @PrimaryKey val id: String,
    val seriesId: String,
    val season: Int,
    val number: Int,
    val title: String,
    val plot: String?,
    val imageUrl: String?,
    val durationSec: Int?,
    val streamRef: String,
)

@Entity(tableName = "epg", primaryKeys = ["channelEpgId", "startMs"], indices = [Index("channelEpgId", "endMs")])
data class EpgEntity(val channelEpgId: String, val startMs: Long, val endMs: Long, val title: String, val description: String?)

@Entity(tableName = "favorites", primaryKeys = ["itemId", "listId"], indices = [Index("listId", "addedAt")])
data class FavoriteEntity(val itemId: String, val kind: String, val listId: String, val addedAt: Long)

@Entity(tableName = "progress", indices = [Index("seriesId"), Index("updatedAt")])
data class ProgressEntity(
    @PrimaryKey val itemId: String,
    val kind: String,
    val seriesId: String?,
    val positionMs: Long,
    val durationMs: Long,
    val updatedAt: Long,
    val completed: Boolean,
)

@Entity(tableName = "watch_log", indices = [Index("playedAt"), Index("itemId")])
data class WatchLogEntity(@PrimaryKey(autoGenerate = true) val id: Long = 0, val itemId: String, val kind: String, val title: String, val playedAt: Long)

/** A group of connections shown as one library. It holds no copy of their catalogs; screens read the members' records together. */
@Entity(tableName = "libraries")
data class LibraryEntity(@PrimaryKey val id: String, val name: String, val createdAt: Long, val lastOpenedAt: Long = 0)

@Entity(tableName = "library_members", primaryKeys = ["libraryId", "sourceId"], indices = [Index("sourceId")])
data class LibraryMemberEntity(val libraryId: String, val sourceId: String)

/** The person's own arrangement of a provider folder. The provider's playlist is never changed. [scope] is CHANNEL, MOVIE or SERIES. */
@Entity(tableName = "folder_prefs", primaryKeys = ["scope", "folderId"])
data class FolderPrefEntity(
    val scope: String,
    val folderId: String,
    val favorite: Boolean = false,
    val pinned: Boolean = false,
    val hidden: Boolean = false,
    val locked: Boolean = false,
    val alias: String? = null,
    /** -1 = provider order. */
    val sortIndex: Int = -1,
)

/** An episode that appeared after the person had already seen the series' earlier ones. Cleared when it is played or marked watched. */
@Entity(tableName = "new_episodes", indices = [Index("seriesId")])
data class NewEpisodeEntity(@PrimaryKey val episodeId: String, val seriesId: String, val discoveredAt: Long)

/** A list the person made ("Weekend movies"). [scope] is MOVIE, SERIES or CHANNEL. */
@Entity(tableName = "collections")
data class CollectionEntity(@PrimaryKey val id: String, val name: String, val scope: String, val createdAt: Long)

@Entity(tableName = "collection_items", primaryKeys = ["collectionId", "itemId"], indices = [Index("itemId")])
data class CollectionItemEntity(val collectionId: String, val itemId: String, val addedAt: Long)

/** A local correction to what the provider calls something. The provider's own data is never changed. */
@Entity(tableName = "overrides")
data class OverrideEntity(@PrimaryKey val itemId: String, val title: String?, val posterUrl: String?, val plot: String? = null)

/** Guide channel names, so a channel without a usable guide id can be matched to its programmes by name. */
@Entity(tableName = "epg_channels")
data class EpgChannelEntity(@PrimaryKey val epgId: String, val nameNorm: String)


/** Time spent watching, in one-hour slots of one day for one item, so the Statistics page can add it up any way it likes. Stays on the device. */
@Entity(tableName = "watch_time", primaryKeys = ["day", "hour", "itemId"])
data class WatchTimeEntity(val day: Long, val hour: Int, val itemId: String, val kind: String, val title: String, val ms: Long)

/** What the person changed about a channel: hidden, renamed, or tied to another guide channel. Kept apart from the channel rows so a refresh does not lose it. */
@Entity(tableName = "channel_prefs")
data class ChannelPrefEntity(@PrimaryKey val channelId: String, val hidden: Boolean = false, val name: String? = null, val epgId: String? = null)

/** A reminder for a programme that has not started. */
@Entity(tableName = "reminders")
data class ReminderEntity(@PrimaryKey val id: String, val channelId: String, val channelName: String, val title: String, val startMs: Long)

/**
 * What a person follows in Sports: a sport, a competition or a team/participant, found in their own provider's guide. Matched by [normKey] (accents, case and club markers removed) and shown by [displayName],
 * the name as it was when they chose it. One row per profile, kind, sport and key.
 */
@Entity(tableName = "sports_follows", indices = [Index(value = ["profileId", "kind", "sport", "normKey"], unique = true), Index(value = ["profileId"])])
data class SportsFollowEntity(
    @PrimaryKey(autoGenerate = true) val id: Long = 0,
    val profileId: String,
    val kind: String,
    val sport: String,
    val normKey: String,
    val displayName: String,
    val createdAt: Long,
)

/**
 * A reminder the person asked for. It is a durable record of normalized facts (sport, event identity, competition, sides, scheduled times), never of a stream, a login or a guide description. The
 * inferred event id is kept only as [matchedEventId], the event it is matched with right now, and is replaced whenever the guide changes. [slot] is the half hour the reminder was made for and keeps two
 * reminders for the same event from being made twice.
 */
@Entity(
    tableName = "sports_reminders",
    indices = [Index(value = ["profileId", "sport", "identity", "slot"], unique = true), Index(value = ["profileId"]), Index(value = ["identity"]), Index(value = ["startMs"]), Index(value = ["status"])],
)
data class SportsReminderEntity(
    @PrimaryKey val id: String,
    val profileId: String,
    val sport: String,
    val identity: String,
    val competitionKey: String?,
    val participantsKey: String,
    val startMs: Long,
    val endMs: Long,
    val leadMs: Long,
    val slot: Long,
    /** How many fixtures of the same sides there were close to this one when it was matched (1 = it was alone), and the channels that carried this one and none of the others. A doubleheader is told apart by those channels, or by a start time that has not moved; never by order. */
    val siblings: Int,
    val distinguishing: String,
    val matchedEventId: String?,
    val candidateChannelIds: String,
    val status: String,
    /** When the system notification was posted (0 = not yet). The in-app banner is tracked apart, in [bannerAt]. */
    val notifiedAt: Long,
    val bannerAt: Long,
    /** The person chose to keep a reminder whose event left the guide, so it is not asked about again. */
    val kept: Boolean,
    val createdAt: Long,
    val updatedAt: Long,
)

/**
 * A recording the person asked for from a Sports event. This table owns the Sports identity and its matching; the recording itself is made by the app's scheduled-recording service, which this row is
 * linked to by [scheduleId], a generated id that never changes (not the channel and start time). Nothing here is a title, a description, an address, a login or a file path. [programmeId] is empty today:
 * no stable programme id is read from the guide, and the column is there so one can be used later without changing how a recording is identified. [authStamp] is audit context (what was true when it was
 * made) and never authorizes anything.
 */
@Entity(
    tableName = "sports_recordings",
    indices = [Index(value = ["profileId", "sport", "identity", "slot"], unique = true), Index(value = ["scheduleId"], unique = true), Index(value = ["profileId"]), Index(value = ["identity"]), Index(value = ["startMs"]), Index(value = ["status"])],
)
data class SportsRecordingEntity(
    @PrimaryKey val id: String,
    val profileId: String,
    val libraryKey: String,
    val sport: String,
    val identity: String,
    val competitionKey: String?,
    val participantsKey: String,
    val sourceId: String,
    val channelId: String,
    /** The programme's expected start and end as the guide gives them now, without the padding. */
    val startMs: Long,
    val endMs: Long,
    val preMs: Long,
    val postMs: Long,
    val slot: Long,
    val siblings: Int,
    val distinguishing: String,
    val programmeId: String?,
    val scheduleId: String,
    val matchedEventId: String?,
    val status: String,
    val failure: String?,
    val authStamp: String,
    val createdAt: Long,
    val updatedAt: Long,
)

// ---- Canonical content identity and the Smart Mix state (database version 11). Everything below is derived or the person's own; no playlist row is ever changed by it. ----

/**
 * One row for each movie and series: what the title IS (see IdentityKey) beside the row that says where it is. Derived from the catalog while it is written, never the other way round:
 * dropping the table returns the app to listing every copy. [inHash] is a hash of what the key was derived from, so a sync only re-derives rows whose title, folder or year changed.
 */
@Entity(
    tableName = "content_identity",
    // No foreign key to sources on purpose: saving a connection again replaces its row, and a cascade would empty its identity every time. Removing a connection clears it explicitly.
    indices = [Index("kind", "identityKey", "year"), Index("sourceId", "kind"), Index("folderKey")],
)
data class ContentIdentityEntity(
    @PrimaryKey val itemId: String,
    /** MOVIE or SERIES. */
    val kind: String,
    val sourceId: String,
    val identityKey: String,
    val year: Int?,
    /** The language's English name, or null when the title does not say. */
    val lang: String?,
    /** 5 = 4K, 4 = FHD, 3 = HD, 2 = not marked, 1 = SD, 0 = a recording made in a cinema. */
    val qualityRank: Int,
    val isCam: Boolean,
    /** Kind and the folder's normalized name, the same in every playlist: the family a lock or hide is applied to. */
    val folderKey: String?,
    val inHash: Long,
    val identVer: Int,
)

/** Whether two playlists carry the same content, per kind: how many of A's titles are also in B. */
@Entity(tableName = "source_twin", primaryKeys = ["kind", "sourceA", "sourceB"])
data class SourceTwinEntity(val kind: String, val sourceA: String, val sourceB: String, val matched: Int, val totalA: Int, val totalB: Int, val checkedAt: Long)

/** "Remove from recommendations": the person took a title out of Continue Watching. Only a marker, per profile; the progress itself is never touched. Keyed by identity so another copy is covered too. */
@Entity(tableName = "rec_dismissed", primaryKeys = ["profileId", "itemId"], indices = [Index("profileId", "identityKey")])
data class RecDismissedEntity(val profileId: String, val itemId: String, val kind: String, val identityKey: String, val year: Int?, val dismissedAt: Long)

/** Which titles a shelf showed in its last loads (identity, not address), so the next load can offer others. */
@Entity(tableName = "smartmix_shown", primaryKeys = ["profileId", "shelfId", "identityKey", "loadSeq"], indices = [Index("profileId", "shelfId", "loadSeq")])
data class SmartMixShownEntity(val profileId: String, val shelfId: String, val identityKey: String, val year: Int?, val itemId: String, val loadSeq: Int, val shownAt: Long)

@Entity(tableName = "smartmix_state", primaryKeys = ["profileId", "shelfId"])
data class SmartMixStateEntity(val profileId: String, val shelfId: String, val refreshCounter: Int = 0, val loadKey: String = "", val loadSeq: Int = 0)

/** When a folder was last opened by a profile (folder ordering). */
@Entity(tableName = "folder_recent", primaryKeys = ["profileId", "categoryId"])
data class FolderRecentEntity(val profileId: String, val categoryId: String, val lastOpenedAt: Long, val opens: Int = 1)
