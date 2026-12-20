package io.shelf.tv

import android.graphics.Color
import androidx.media3.ui.CaptionStyleCompat
import android.os.Handler
import android.os.Looper
import androidx.media3.common.C
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.text.Cue
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.ui.SubtitleView
import java.util.concurrent.Executors
import java.util.concurrent.Future

/** Keeps external cues on the existing player's media clock without preparing the stream again. */
internal class CaptionController(
    private val source: CaptionSource?,
    val prefs: CaptionPrefs,
    private val view: SubtitleView,
    private val changed: () -> Unit,
    private val metric: (String) -> Unit
) {
    private val main = Handler(Looper.getMainLooper())
    private var player: ExoPlayer? = null
    private var task: Future<*>? = null
    private var generation = 0
    private var match: OnlineSubtitles.Match? = null
    private var lastCues: List<Cue> = emptyList()
    private var reviewed = false
    private var off = false
    private var manual = false
    var note = ""
        private set

    init {
        view.setApplyEmbeddedStyles(false)
        view.setStyle(CaptionStyleCompat(Color.WHITE,Color.TRANSPARENT,Color.TRANSPARENT,
            CaptionStyleCompat.EDGE_TYPE_OUTLINE,Color.BLACK,null))
        resize(prefs.size)
    }

    fun resize(size: CaptionSize) {
        if (size != prefs.size) prefs.size = size
        view.setFractionalTextSize(size.fraction)
        metric("caption size=${size.name}")
    }

    fun attach(p: ExoPlayer) {
        player = p
        reviewed = false
        if (match != null) sync()
    }

    fun ready() {
        val p = player ?: return
        if (reviewed || off || manual || match != null) return
        reviewed = true
        val language = prefs.language
        if (language == Language.OFF) { disable();return }
        var best = -1
        var choice: TrackSelectionOverride? = null
        for (group in p.currentTracks.groups.filter { it.type == C.TRACK_TYPE_TEXT }) {
            for (i in 0 until group.length) {
                if (!group.isTrackSupported(i)) continue
                val score = language.embeddedScore(group.getTrackFormat(i))
                if (score > best) {
                    best = score
                    choice = TrackSelectionOverride(group.mediaTrackGroup,i)
                }
            }
        }
        if (choice != null) {
            p.trackSelectionParameters = p.trackSelectionParameters.buildUpon()
                .setTrackTypeDisabled(C.TRACK_TYPE_TEXT,false).setOverrideForType(choice).build()
            metric("embedded preferred")
        } else if (source != null && prefs.online) {
            search()
        }
    }

    private fun cancel() {
        generation++
        task?.cancel(true)
        task = null
        note = ""
    }

    private fun disable() {
        val p = player ?: return
        p.trackSelectionParameters = p.trackSelectionParameters.buildUpon()
            .clearOverridesOfType(C.TRACK_TYPE_TEXT).setTrackTypeDisabled(C.TRACK_TYPE_TEXT,true).build()
        view.setCues(emptyList())
    }

    private fun clear() {
        cancel()
        main.removeCallbacks(refresh)
        match = null
        lastCues = emptyList()
        view.setCues(emptyList())
    }

    fun language(value: Language) {
        val p = player ?: return
        prefs.language = value
        clear()
        manual = false
        off = value == Language.OFF
        reviewed = false
        p.trackSelectionParameters = p.trackSelectionParameters.buildUpon()
            .setPreferredTextLanguage(value.code).clearOverridesOfType(C.TRACK_TYPE_TEXT)
            .setTrackTypeDisabled(C.TRACK_TYPE_TEXT,off).build()
        if (!off) ready()
        changed()
    }

    fun embedded(cues: List<Cue>) {
        if (!off && match == null) view.setCues(cues)
    }

    private val refresh = Runnable { sync() }
    fun sync() {
        main.removeCallbacks(refresh)
        val sub = match?.subtitle ?: return
        val p = player ?: return
        val now = p.currentPosition * 1000
        val cues = sub.getCues(now)
        if (lastCues != cues) {
            view.setCues(cues)
            lastCues = cues
            if (cues.isNotEmpty()) metric("online cues rendered")
        }
        if (!p.isPlaying) return
        val next = sub.getNextEventTimeIndex(now)
        if (next >= 0) {
            val wait = ((sub.getEventTime(next)-now)/1000).coerceIn(16,1000)
            main.postDelayed(refresh,wait)
        }
    }

    private fun search() {
        val p = player ?: return
        val src = source ?: return
        val lang = prefs.language
        if (!prefs.online || lang == Language.OFF || task != null) return
        val ticket = ++generation
        val start = match?.index?.plus(1) ?: 0
        val fps = p.videoFormat?.frameRate ?: 0f
        note = "Finding ${lang.title} subtitles…"
        metric("online lookup")
        task = workers.submit {
            val result = runCatching { OnlineSubtitles.fetch(src,lang,fps,start) }
            main.post {
                if (ticket != generation || p !== player) return@post
                task = null
                val found = result.getOrNull()
                if (found == null) {
                    note = if (result.isFailure) "Couldn’t load subtitles" else "No ${lang.title} match"
                    metric("online unavailable")
                } else {
                    off = false
                    manual = false
                    match = found
                    lastCues = emptyList()
                    disable()
                    note = "OpenSubtitles   ·   ${found.index+1} of ${found.count}"
                    metric("online loaded index=${found.index} count=${found.count}")
                    sync()
                }
                changed()
            }
        }
        changed()
    }

    fun choices(tracks: Tracks): List<Choice> {
        val items = mutableListOf<Choice>()
        items.add(Choice("Off",match == null && !tracks.isTypeSelected(C.TRACK_TYPE_TEXT)) {
            off = true
            manual = true
            clear()
            disable()
            metric("subtitles off")
        })
        for (g in tracks.groups.filter { it.type == C.TRACK_TYPE_TEXT }) {
            for (i in 0 until g.length) {
                if (!g.isTrackSupported(i)) continue
                val f = g.getTrackFormat(i)
                val title = Language.entries.find { it.matches(f.language) }?.title ?: f.language
                val name = listOfNotNull(title,f.label).distinct().joinToString("  ·  ").ifBlank { "Track ${items.size}" }
                items.add(Choice(name,match == null && g.isTrackSelected(i)) {
                    manual = true
                    off = false
                    clear()
                    val p = player ?: return@Choice
                    p.trackSelectionParameters = p.trackSelectionParameters.buildUpon()
                        .setTrackTypeDisabled(C.TRACK_TYPE_TEXT,false)
                        .setOverrideForType(TrackSelectionOverride(g.mediaTrackGroup,i)).build()
                    view.setCues(p.currentCues.cues)
                    metric("track type=${C.TRACK_TYPE_TEXT} index=$i")
                })
            }
        }
        val selected = match
        if (selected != null) items.add(Choice("${prefs.language.title}  ·  OpenSubtitles",true) {})
        if (source != null && prefs.online && prefs.language != Language.OFF && task == null &&
            (selected == null || selected.count > 1)) {
            items.add(Choice(if (selected == null) "Find online" else "Try another",false,::search))
        }
        return items
    }

    val disabled get() = off || match != null || (prefs.language == Language.OFF && !manual)
    fun detach() {
        cancel()
        main.removeCallbacksAndMessages(null)
        player = null
        lastCues = emptyList()
        if (!off && match == null) manual = false
    }
    companion object {
        private val workers = Executors.newFixedThreadPool(2)
    }
}
