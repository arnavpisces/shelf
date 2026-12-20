package io.shelf.tv

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.security.MessageDigest

// Same key as the original player so existing per-episode positions still work.
internal fun digest(value: String) = MessageDigest.getInstance("SHA-256")
    .digest(value.toByteArray()).let { bytes ->
        val digits = "0123456789abcdef"
        buildString(64) {
            for (b in bytes) {
                append(digits[(b.toInt() ushr 4) and 15])
                append(digits[b.toInt() and 15])
            }
        }
    }

internal data class Watch(
    val film: Film, val episode: Episode?, val provider: String = "", val choice: String = "",
    val peer: Boolean = false, val position: Long = 0, val duration: Long = 0
) {
    val local get() = film.kind=="file"
    val video get() = film.video(episode)
    val finished get() = duration > 0 && position >= duration * .97
    val action get() = if (finished) "Play again" else "Resume"
    val time get() = if (finished) "Watched" else if (duration > 0)
        "${((duration-position+59999)/60000).coerceAtLeast(1)} min left"
        else "%d:%02d".format(position/60000,position/1000%60)

    fun json() = JSONObject().put("id",film.id).put("type",film.kind).put("name",film.name)
        .put("poster",film.poster).put("background",film.backdrop).put("facts",film.facts)
        .put("season",episode?.season).put("number",episode?.number).put("title",episode?.title)
        .put("provider",provider).put("choice",choice).put("peer",peer)
        .put("position",position).put("duration",duration)

    companion object {
        fun read(row: JSONObject): Watch? {
            val kind = row.str("type")
            if (kind !in listOf("movie","series","file")) return null
            val episode = if (kind=="series") Episode(row.getInt("season"),row.getInt("number"),row.str("title")) else null
            val film = if (kind=="file") {
                val id=row.str("id")
                if (!Regex("content://media/external/video/media/[0-9]+").matches(id)) return null
                Film(id,kind,row.str("name"),"","","Local video","","",emptyList())
            } else Catalog.film(row,kind)?.copy(facts=row.str("facts"),episodes=listOfNotNull(episode)) ?: return null
            return Watch(film,episode,row.str("provider"),row.str("choice"),row.optBoolean("peer"),
                row.getLong("position"),row.getLong("duration"))
        }
    }
}

internal class History(context: Context) {
    private val prefs = context.getSharedPreferences("progress",Context.MODE_PRIVATE)
    var items = runCatching {
        JSONArray(prefs.getString("recent","[]")).items().mapNotNull { runCatching { Watch.read(it) }.getOrNull() }
    }.getOrDefault(emptyList())
        private set

    private fun write(next: List<Watch>) {
        items = next.take(40)
        val rows = JSONArray()
        items.forEach { rows.put(it.json()) }
        prefs.edit().putString("recent",rows.toString()).apply()
    }

    fun record(item: Watch, position: Long, duration: Long) {
        if (position < 5000 || duration <= 0) return
        val entry = item.copy(position=position.coerceAtMost(duration),duration=duration)
        if (items.firstOrNull() == entry) return
        write(listOf(entry) + items.filterNot { it.film.id == item.film.id })
    }

    fun remove(entry: Watch) {
        prefs.edit().remove(digest(entry.video)).apply()
        write(items.filterNot { it.film.id == entry.film.id })
    }

    // Recover older timestamps only when a matching title is already available locally.
    fun recover(films: List<Film>, last: (Film) -> String?) {
        val positions = prefs.all
        if (items.size >= 40 || positions.values.none { it is Long }) return
        val known = items.map { it.film.id }.toMutableSet()
        val recovered = films.mapNotNull { film ->
            if (!known.add(film.id)) return@mapNotNull null
            val id = if (film.kind=="series") last(film) ?: return@mapNotNull null else film.id
            val pos = positions[digest(id)] as? Long ?: return@mapNotNull null
            val parts = id.split(":")
            val ep = if (film.kind=="series") Episode(parts.getOrNull(1)?.toIntOrNull() ?: return@mapNotNull null,
                parts.getOrNull(2)?.toIntOrNull() ?: return@mapNotNull null,"") else null
            Watch(film,ep,position=pos)
        }
        if (recovered.isNotEmpty()) write(items+recovered)
    }
}
