package app.streamsetu.tv.ui.i18n

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.setValue
import org.json.JSONObject

/**
 * The app's words in other languages (Hindi and Telugu). Screens write their text in English; every piece of text drawn by [app.streamsetu.tv.ui.components.Label] is looked up here
 * and replaced when the chosen language has it, and left in English when it does not. Texts with a changing part ("Season 3", "12 min left") are matched by a template.
 * The tables are in assets/i18n/<code>.json. A language is chosen in Settings, Appearance; "System" follows the device.
 */
object I18n {
    /** Bumped whenever the language changes, so every Label that read it draws again. */
    private var revision by mutableIntStateOf(0)

    private var strings: Map<String, String> = emptyMap()
    private var templates: List<Pair<Regex, String>> = emptyList()
    @Volatile private var active = "en"

    val languages = listOf("SYSTEM" to "System", "en" to "English", "hi" to "हिन्दी", "te" to "తెలుగు")

    /** Chooses the language from the setting ("SYSTEM", "en", "hi" or "te"). */
    fun apply(context: Context, setting: String) {
        val code = if (setting == "SYSTEM") java.util.Locale.getDefault().language else setting
        val use = if (code == "hi" || code == "te") code else "en"
        if (use == active && (use == "en" || strings.isNotEmpty())) return
        synchronized(matched) { matched.clear() }
        if (use == "en") { strings = emptyMap(); templates = emptyList() }
        else runCatching {
            val root = JSONObject(context.assets.open("i18n/$use.json").bufferedReader().use { it.readText() })
            strings = root.getJSONObject("strings").let { o -> o.keys().asSequence().associateWith { o.getString(it) } }
            templates = root.getJSONObject("templates").let { o -> o.keys().asSequence().sortedByDescending { k -> k.replace("{}", "").length }.map { k -> templateRegex(k) to o.getString(k) }.toList() }          // the most specific template first ("{} · {} versions ▾" before "{} versions ▾"), so the order never depends on the file
        }.onFailure { strings = emptyMap(); templates = emptyList() }
        active = use
        app.streamsetu.core.model.Plurals.language = use
        revision++
    }

    /** "Season {}" to ^Season (.+?)$ */
    fun templateRegex(key: String): Regex = Regex("^" + key.split("{}").joinToString("(.+?)") { Regex.escape(it) } + "$")

    /** The text in the chosen language, or [s] itself. */
    fun tr(s: String): String {
        @Suppress("UNUSED_VARIABLE") val read = revision                    // makes a composable that calls this draw again when the language changes
        if (strings.isEmpty() || s.isBlank()) return s
        strings[s]?.let { return it }
        // Every title on a poster is not in the table, and each was tried against every template on every redraw of its card: the answer for a text is kept (bounded, emptied with the language).
        synchronized(matched) { matched[s] }?.let { return it }
        var out = s
        for ((re, form) in templates) {
            val m = re.matchEntire(s) ?: continue
            var i = 0
            out = Slot.replace(form) { m.groupValues.getOrNull(++i) ?: "" }
            break
        }
        synchronized(matched) { matched[s] = out }
        return out
    }

    private val Slot = Regex("\\{\\}")
    /** Texts already worked out against the templates (most are titles that stay as they are). Least recently used first out, at most [MATCHED_MAX]. */
    private val matched = object : LinkedHashMap<String, String>(256, 0.75f, true) { override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, String>?) = size > MATCHED_MAX }
    private const val MATCHED_MAX = 4000
}
