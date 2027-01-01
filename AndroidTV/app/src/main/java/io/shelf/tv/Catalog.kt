package io.shelf.tv

import android.content.Context
import android.net.Uri
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.URI
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import kotlin.math.sqrt

// Loaded only after an explicit source selection.
internal object Peer {
    init { System.loadLibrary("shelf") }
    external fun begin(cache: String, hash: String, index: Int, fixture: Int): Long
    external fun poll(id: Long): String
    external fun transfer(id: Long): String
    external fun end(id: Long)
}

internal fun JSONArray?.items() = (0 until (this?.length() ?: 0)).mapNotNull { this?.optJSONObject(it) }
private fun JSONArray?.strings() = (0 until (this?.length() ?: 0)).mapNotNull { this?.opt(it) as? String }
internal fun JSONObject.str(k: String) = (opt(k) as? String)?.trim().orEmpty()
internal data class Episode(val season: Int, val number: Int, val title: String)
internal data class Film(val id: String, val kind: String, val name: String, val poster: String,
    val backdrop: String, val facts: String, val plot: String, val cast: String, val episodes: List<Episode>) {
    // Catalog episodes are sorted and filtered for release date. Keep specials
    // separate so a series finale never leads to a season-zero bonus.
    fun nextAfter(current: Episode): Episode? = episodes.firstOrNull {
        (it.season == 0) == (current.season == 0) &&
            (it.season > current.season || it.season == current.season && it.number > current.number)
    }

    fun video(e: Episode?) = if (e == null) id else "$id:${e.season}:${e.number}"
}
internal data class CatalogPage(val films: List<Film>, val rawCount: Int = films.size)

internal class CatalogRows(first: CatalogPage) {
    val films = mutableListOf<Film>()
    private val seen = hashSetOf<String>()
    var offset = 0
        private set
    var finished = false
        private set

    init { append(first) }

    fun append(page: CatalogPage) {
        val before = films.size
        // Count the raw feed entries, even if some were filtered or repeated.
        offset += page.rawCount
        for (film in page.films) if (seen.add(film.id)) films.add(film)
        finished = page.rawCount == 0 || films.size == before
    }
}

internal data class Option(val provider: String, val title: String, val link: String, val hash: String,
    val index: Int, val seeds: Int, val gb: Double, val quality: String, val providerKey: String = "") {
    val rank get() = (if (link.isNotEmpty()) 1e6 else seeds / sqrt(gb.coerceAtLeast(0.5))) *
        (if (quality == "4K") 0.1 else 1.0)
    val identity get() = link.ifEmpty { "$hash:$index" }
}
internal data class Addon(val url: String, val manifest: JSONObject) {
    val name = manifest.str("name").take(48)
    fun accepts(kind: String, video: String): Boolean {
        val resources = manifest.optJSONArray("resources") ?: return false
        return (0 until resources.length()).any {
            val rule = if (resources.opt(it) == "stream") manifest else resources.optJSONObject(it)
                ?.takeIf { obj -> obj.str("name") == "stream" } ?: return@any false
            val types = (rule.optJSONArray("types") ?: manifest.optJSONArray("types")).strings()
            kind in types && (rule.optJSONArray("idPrefixes")?.strings()?.any(video::startsWith) ?: true)
        }
    }
}

internal object Catalog {
    const val base = "https://v3-cinemeta.strem.io"
    private val id = Regex("tt[0-9]{6,12}")
    private val hash = Regex("[a-fA-F0-9]{40}")
    private val size = Regex("""(?i)([\d.]+)\s*([MGT])i?B\b""")
    private val quality = Regex("""(?i)\b(2160p|4k|1080p|720p|480p)\b""")
    private val seeds = Regex("""(?:👤|SEEDS?[: ]+)\s*(\d+)""",RegexOption.IGNORE_CASE)

    fun safe(value: String) = value.length in 1..8192 && runCatching {
        val uri = URI(value)
        uri.scheme.equals("https",true) && !uri.host.isNullOrEmpty() && uri.userInfo == null &&
            (uri.port == -1 || uri.port in 1..65535) && uri.fragment == null
    }.getOrDefault(false)

    fun address(input: String): String {
        val url = input.trim().let { if (it.startsWith("stremio://",true)) "https://" + it.drop(10) else it }
        require(safe(url) && url.endsWith("/manifest.json") && URI(url).rawQuery == null)
        return url
    }

    fun bytes(url: String, limit: Int = 4 shl 20, redirects: Boolean = true): ByteArray {
        require(safe(url) || (BuildConfig.BUILD_TYPE == "benchmark" && url.startsWith("http://127.0.0.1:")))
        val c = URI(url).toURL().openConnection() as HttpURLConnection
        try {
            c.connectTimeout = 6500
            c.readTimeout = 12000
            c.useCaches = false
            c.instanceFollowRedirects = redirects
            c.setRequestProperty("User-Agent","ShelfTV/" + BuildConfig.VERSION_NAME)
            require(c.responseCode == 200 && c.contentLengthLong <= limit)
            return c.inputStream.use { input ->
                val bytes = ByteArrayOutputStream()
                val buffer = ByteArray(16384)
                while (true) {
                    if (Thread.currentThread().isInterrupted) throw java.util.concurrent.CancellationException()
                    val n = input.read(buffer)
                    if (n < 0) break
                    require(bytes.size() + n <= limit)
                    bytes.write(buffer,0,n)
                }
                bytes.toByteArray()
            }
        } finally { c.disconnect() }
    }
    private fun json(url: String, limit: Int = 4 shl 20) = JSONObject(bytes(url,limit).toString(Charsets.UTF_8))

    fun addon(url: String): Addon {
        val manifest = json(address(url),256 shl 10)
        val item = Addon(url, manifest)
        require(item.name.isNotBlank() && manifest.str("id").isNotBlank() &&
            manifest.optJSONObject("behaviorHints")?.optBoolean("configurationRequired") != true &&
            (item.accepts("movie","tt1234567") || item.accepts("series","tt1234567:1:1")))
        return item
    }
    fun film(m: JSONObject, kind: String): Film? {
        val key = m.str("id")
        if (!id.matches(key) || m.str("name").isBlank()) return null
        val rating = m.str("imdbRating").takeIf { it.toDoubleOrNull() != null }?.let { "★ $it" }
        val facts = listOfNotNull(rating,m.str("releaseInfo").ifBlank { m.optString("year") },
            m.str("runtime"),m.optJSONArray("genres").strings().take(2).joinToString(" · "))
            .filter(String::isNotBlank).joinToString("    ")
        val episodes = m.optJSONArray("videos").items().mapNotNull { v ->
            val season = v.optInt("season",-1)
            val ep = v.optInt("episode",-1)
            val date = runCatching { java.time.Instant.parse(v.str("released")) }.getOrNull()
            if (season < 0 || ep <= 0 || date?.isAfter(java.time.Instant.now()) == true) null
            else Episode(season,ep,v.str("title").ifBlank { v.str("name").ifBlank { "Episode $ep" } })
        }.distinctBy { it.season to it.number }.sortedWith(compareBy({it.season == 0},{it.season},{it.number}))
        return Film(key,kind,m.str("name"),m.str("poster"),m.str("background"),facts,m.str("description"),
            m.optJSONArray("cast").strings().take(4).joinToString(", "),episodes)
    }
    fun list(kind: String, query: String, skip: Int = 0): CatalogPage {
        if (id.matches(query)) return CatalogPage(listOf(detail(kind,query)))
        val extra = when {
            query.isNotBlank() -> "/search=" + Uri.encode(query)
            skip > 0 -> "/skip=$skip"
            else -> ""
        }
        val rows = json("$base/catalog/$kind/top$extra.json").getJSONArray("metas")
        return CatalogPage(rows.items().mapNotNull { film(it,kind) },rows.length())
    }
    fun detail(kind: String, key: String, catalog: String = base): Film {
        require(id.matches(key))
        val m=json("$catalog/meta/$kind/$key.json").getJSONObject("meta")
        require(m.str("type").isBlank() || m.str("type")==kind)
        return requireNotNull(film(m,kind)).also {
            require(it.id == key)
        }
    }
    fun options(addon: Addon, kind: String, video: String): List<Option> {
        require(Regex("""tt\d{6,12}(:\d+:\d+)?""").matches(video))
        val baseUrl = addon.url.removeSuffix("manifest.json")
        val providerKey = digest(addon.url)
        return json("${baseUrl}stream/$kind/$video.json").optJSONArray("streams").items()
            .take(750).mapNotNull { stream(it,addon.name)?.copy(providerKey=providerKey) }
    }
    fun stream(s: JSONObject, provider: String): Option? {
        val link = s.str("url")
        val info = s.str("infoHash").lowercase()
        val hints = s.optJSONObject("behaviorHints")
        if (link.isNotEmpty()) {
            if (!safe(link) || hints?.has("proxyHeaders") == true) return null
        } else if (!hash.matches(info)) return null
        val file = if (s.isNull("fileIdx")) -1 else s.opt("fileIdx").toString().toIntOrNull()?.takeIf { it >= 0 } ?: return null
        val text = s.str("title").ifBlank { s.str("description") }
        val name = s.str("name")
        val label = text.lineSequence().first().ifBlank { hints?.str("filename").orEmpty().ifBlank { name.ifBlank { provider } } }
        val q = quality.find("$name $text")?.value?.lowercase().orEmpty()
        val match = size.find(text)?.groupValues
        val gb = hints?.optLong("videoSize",0)?.takeIf { it > 0 }?.div(1e9)
            ?: ((match?.get(1)?.toDoubleOrNull() ?: 0.0) * when(match?.get(2)?.uppercase()) {
                "M" -> 0.001; "T" -> 1000.0; else -> 1.0
            })
        return Option(provider,label.take(220),link,info,file,
            seeds.find(text)?.groupValues?.get(1)?.toIntOrNull() ?: 0,gb,
            if (q == "2160p" || q == "4k") "4K" else q)
    }
}

// Keep configured paths (which may contain account tokens) out of backups and logs.
internal class Vault(context: Context) {
    private val prefs = context.getSharedPreferences("providers",Context.MODE_PRIVATE)
    private val alias = "shelf.providers"
    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(alias,null) as? SecretKey)?.let { return it }
        val generator = KeyGenerator.getInstance("AES","AndroidKeyStore")
        generator.init(KeyGenParameterSpec.Builder(alias,KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
        return generator.generateKey()
    }
    fun save(addons: List<Addon>) {
        val json = JSONArray()
        addons.forEach { json.put(JSONObject().put("url",it.url).put("manifest",it.manifest)) }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE,key())
        val data = cipher.iv + cipher.doFinal(json.toString().toByteArray())
        check(prefs.edit().putString("data",Base64.encodeToString(data,Base64.NO_WRAP)).commit())
    }
    fun load(): List<Addon> {
        val data = Base64.decode(prefs.getString("data",null) ?: return emptyList(),Base64.NO_WRAP)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE,key(),GCMParameterSpec(128,data,0,12))
        return JSONArray(cipher.doFinal(data,12,data.size-12).toString(Charsets.UTF_8)).items()
            .map { Addon(Catalog.address(it.getString("url")),it.getJSONObject("manifest")) }
    }
}
