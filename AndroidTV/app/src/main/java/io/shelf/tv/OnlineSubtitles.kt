package io.shelf.tv

import android.content.Context
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.extractor.text.Subtitle
import androidx.media3.extractor.text.subrip.SubripParser
import org.json.JSONObject
import java.net.URI
import java.nio.ByteBuffer
import java.util.concurrent.CancellationException
import kotlin.math.abs

/** Only the catalog ID is sent to the subtitle service. Release matching stays on the TV. */
internal data class CaptionSource(val id: String, val release: String, val testPort: Int = 0) {
    val episode = id.split(':')
    val endpoint: String? get() {
        val type = when {
            id.matches(Regex("tt[0-9]{6,12}")) -> "movie"
            id.matches(Regex("tt[0-9]{6,12}:[0-9]+:[0-9]+")) -> "series"
            else -> return null
        }
        val base = if (BuildConfig.BUILD_TYPE == "benchmark" && testPort in 1..65535)
            "http://127.0.0.1:$testPort" else "https://opensubtitles-v3.strem.io"
        return "$base/subtitles/$type/$id.json"
    }
}

internal enum class CaptionSize(val title: String, val fraction: Float) {
    SMALL("Small",.043f), MEDIUM("Medium",.055f), LARGE("Large",.073f)
}

internal enum class Language(val title: String, val code: String, vararg val aliases: String) {
    EN("English","en","eng"), HI("Hindi","hi","hin"), TA("Tamil","ta","tam"),
    TE("Telugu","te","tel"), ML("Malayalam","ml","mal"), KN("Kannada","kn","kan"),
    BN("Bengali","bn","ben"), MR("Marathi","mr","mar"), UR("Urdu","ur","urd"),
    PA("Punjabi","pa","pan"), ES("Spanish","es","spa"), FR("French","fr","fra","fre"),
    DE("German","de","deu","ger"), IT("Italian","it","ita"), PT("Portuguese","pt","por"),
    ZH("Chinese","zh","zho","chi"), JA("Japanese","ja","jpn"), KO("Korean","ko","kor"),
    AR("Arabic","ar","ara"), RU("Russian","ru","rus"), OFF("Off","off");

    fun matches(raw: String?): Boolean {
        val base = raw?.lowercase()?.substringBefore('-')?.substringBefore('_')
        return this != OFF && (code == base || base in aliases)
    }

    fun embeddedScore(f: Format): Int {
        val label = OnlineSubtitles.tokens(f.label.orEmpty())
        val inferred = (f.language.isNullOrBlank() || f.language == "und") && title.lowercase() in label
        if (this == OFF || (!matches(f.language) && !inferred) ||
            f.selectionFlags and C.SELECTION_FLAG_FORCED != 0 ||
            f.roleFlags and C.ROLE_FLAG_COMMENTARY != 0 || "forced" in label || "commentary" in label) return -1
        return (if (f.selectionFlags and C.SELECTION_FLAG_DEFAULT != 0) 1 else 0) +
            (if ("sdh" in label || f.roleFlags and C.ROLE_FLAG_DESCRIBES_MUSIC_AND_SOUND != 0) 0 else 2)
    }
}

internal class CaptionPrefs(context: Context) {
    private val prefs = context.getSharedPreferences("captions",Context.MODE_PRIVATE)
    var size: CaptionSize
        get() = CaptionSize.entries.find { it.name == prefs.getString("size",null) } ?: CaptionSize.MEDIUM
        set(value) { prefs.edit().putString("size",value.name).apply() }
    var language: Language
        get() = Language.entries.find { it.code == prefs.getString("language",null) } ?: Language.EN
        set(value) { prefs.edit().putString("language",value.code).apply() }
    var online: Boolean
        get() = prefs.getBoolean("online",true)
        set(value) { prefs.edit().putBoolean("online",value).apply() }
}

internal object OnlineSubtitles {
    data class Match(val subtitle: Subtitle, val index: Int, val count: Int)
    private val separators = Regex("[^\\p{L}\\p{N}]+")
    fun tokens(s: String) = s.take(1024).lowercase().split(separators).filter { it.length > 1 }.toSet()
    private val host = Regex("""subs[0-9]*\.strem\.io""")
    private val header = Regex("""^\s*(?:[0-9]+\s+)?\d{1,3}:\d{2}:\d{2}[,.]\d{3}\s*-->\s*\d{1,3}:\d{2}:\d{2}[,.]\d{3}""")
    private val numbered = Regex("""(?m)^\d{1,3}:\d{2}:\d{2}[,.]\d{3}\s*-->""")

    private fun trusted(url: String): Boolean {
        if (!Catalog.safe(url)) return false
        val u = URI(url)
        return host.matches(u.host) && u.port == -1 && "/download/" in u.rawPath
    }

    fun rank(data: ByteArray, source: CaptionSource, language: Language, fps: Float): List<String> {
        val release = tokens(source.release)
        val parts = source.episode
        val rows = JSONObject(data.toString(Charsets.UTF_8)).optJSONArray("subtitles").items()
        return rows.mapNotNull { s ->
            val url = s.str("url")
            if (!language.matches(s.str("lang")) || !trusted(url)) return@mapNotNull null
            if (parts.size == 3 && ((!s.isNull("season") && s.optInt("season",-1) != parts[1].toIntOrNull()) ||
                    (!s.isNull("episode") && s.optInt("episode",-1) != parts[2].toIntOrNull()))) return@mapNotNull null
            val words = tokens(s.str("subtitleFileName")+" "+s.str("movieReleaseName"))
            if ("forced" in words || "commentary" in words) return@mapNotNull null
            var score = words.intersect(release).size.coerceAtMost(12)
            if (s.str("releaseGroup").lowercase() in release) score += 10
            val rate = s.optInt("fpsMilli",0) / 1000f
            if (rate > 0 && fps > 0) {
                val delta = abs(rate-fps)
                score += if (delta < .05f) 6 else if (delta > .5f) -12 else 0
            }
            if ("sdh" in words || "hi" in words) score--
            url to score
        }.sortedByDescending { it.second }.map { it.first }.distinct()
    }

    private fun parse(bytes: ByteArray): Subtitle {
        require(bytes.size in 1..(2 shl 20) && 0.toByte() !in bytes)
        val text = Charsets.UTF_8.newDecoder().decode(ByteBuffer.wrap(bytes)).toString().trimStart('\uFEFF')
        require(header.containsMatchIn(text.take(1024)))
        // Some providers omit sequence numbers. Media3's SubRip decoder requires them.
        val payload = if (text.trimStart().firstOrNull()?.isDigit() == true && numbered.containsMatchIn(text.trimStart().lineSequence().first())) {
            var i = 0
            numbered.replace(text) { "${++i}\n${it.value}" }.toByteArray()
        } else bytes
        return SubripParser().parseToLegacySubtitle(payload,0,payload.size).also { require(it.eventTimeCount > 0) }
    }

    private fun checkActive() {
        if (Thread.currentThread().isInterrupted) throw CancellationException()
    }

    fun fetch(source: CaptionSource, language: Language, fps: Float, start: Int): Match? {
        val endpoint = source.endpoint ?: return null
        if (language == Language.OFF) return null
        checkActive()
        val data = Catalog.bytes(endpoint,1 shl 20,redirects=false)
        val urls = rank(data,source,language,fps)
        if (urls.isEmpty()) return null
        repeat(minOf(3,urls.size)) { offset ->
            checkActive()
            val i = (start+offset) % urls.size
            val url = if (BuildConfig.BUILD_TYPE == "benchmark" && source.testPort in 1..65535)
                "http://127.0.0.1:${source.testPort}"+URI(urls[i]).rawPath else urls[i]
            try {
                val file = Catalog.bytes(url,2 shl 20,redirects=false)
                checkActive()
                return Match(parse(file),i,urls.size)
            } catch (e: CancellationException) { throw e }
            catch (_: Exception) { /* Try another ranked file on a broken link or invalid SRT. */ }
        }
        error("No readable subtitle files")
    }
}
