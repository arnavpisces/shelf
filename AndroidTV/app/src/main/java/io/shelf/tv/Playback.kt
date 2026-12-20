package io.shelf.tv

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.view.SurfaceView
import androidx.media3.common.*
import androidx.media3.common.text.CueGroup
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.HttpDataSource
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy
import androidx.media3.exoplayer.*
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.ui.SubtitleView
import java.util.Locale

internal fun elapsed() = SystemClock.elapsedRealtime()
internal data class Choice(val label: String, val selected: Boolean, val select: () -> Unit)

/** One session per source. Never forward a media URL to another application. */
internal class Playback(
    private val context: Context,
    private val surface: SurfaceView,
    private val captions: SubtitleView,
    private val uri: Uri,
    private val test: Boolean,
    captionSource: CaptionSource?,
    captionChange: () -> Unit,
    private val aspect: (Float) -> Unit,
    private val status: (String) -> Unit,
    private val failure: (String) -> Unit,
    private val ended: () -> Unit
) {
    private val main = Handler(Looper.getMainLooper())
    private var current: ExoPlayer? = null
    // This device has a software platform AAC decoder with high startup cost.
    // Prefer our small in-process audio decoder and retain MediaCodec for video.
    private var softwareAudio = android.os.Build.BRAND.equals("OnePlus", true) && android.os.Build.MODEL == "C00"
    private var switchedAudio = false
    private var retries = 0
    private var firstMs = -1L
    private var began = 0L
    private var seeking = 0L
    private var desired = -1L
    private var closed = false
    val subtitles = CaptionController(captionSource,CaptionPrefs(context),captions,captionChange,::metric)
    private var drops = 0
    private var audioStarted = false
    private var cueShown = false
    private var audioName = ""
    private var videoName = ""
    // Keep the last decoded point until a frame at the requested time is visible.
    var beforeSeek: Long? = null
        private set
    private var failedPosition = 0L
    val rendered get() = firstMs >= 0L
    val playing get() = current?.playWhenReady == true
    val duration get() = current?.duration?.coerceAtLeast(0) ?: 0
    val position get() = if (desired >= 0) desired else current?.currentPosition ?: failedPosition
    val buffered get() = current?.bufferedPosition ?: 0L
    val seekable get() = current?.isCurrentMediaItemSeekable == true

    private fun metric(message: String) {
        if (test) Log.i("ShelfTest", message)
    }

    fun start(offset: Long = 0, play: Boolean = true) {
        began = elapsed()
        open(offset, play)
    }

    private fun open(offset: Long, play: Boolean) {
        if (closed) return
        dispose()
        val renderers = DefaultRenderersFactory(context)
            .setEnableDecoderFallback(true)
            .setExtensionRendererMode(if (softwareAudio) DefaultRenderersFactory.EXTENSION_RENDERER_MODE_PREFER
                else DefaultRenderersFactory.EXTENSION_RENDERER_MODE_ON)
        val load = DefaultLoadControl.Builder()
            .setBufferDurationsMs(4000, 16000, 240, 950)
            .setTargetBufferBytes(20 * 1024 * 1024)
            .setPrioritizeTimeOverSizeThresholds(false)
            .setBackBuffer(17000, true)
            .build()
        val http = DefaultHttpDataSource.Factory().setConnectTimeoutMs(6000).setReadTimeoutMs(if (uri.host == "127.0.0.1") 20000 else 8000)
        val sources = DefaultMediaSourceFactory(DefaultDataSource.Factory(context, http),ShelfExtractors(::metric))
            .setLoadErrorHandlingPolicy(object : DefaultLoadErrorHandlingPolicy(2) {
                override fun getRetryDelayMsFor(info: LoadErrorHandlingPolicy.LoadErrorInfo): Long {
                    val code = (info.exception as? HttpDataSource.InvalidResponseCodeException)?.responseCode
                    // Do not keep retrying expired, missing or forbidden links.
                    if (code != null && code in 400..499 && code !in listOf(408,429)) return C.TIME_UNSET
                    return super.getRetryDelayMsFor(info)
                }
            })
        val p = ExoPlayer.Builder(context, renderers)
            .setMediaSourceFactory(sources).setLoadControl(load)
            .setAudioAttributes(AudioAttributes.Builder().setUsage(C.USAGE_MEDIA)
                .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE).build(), true)
            .build()
        current = p
        subtitles.attach(p)
        firstMs = -1L
        audioStarted = false
        videoName = ""
        audioName = ""
        p.setVideoSurfaceView(surface)
        p.trackSelectionParameters = p.trackSelectionParameters.buildUpon()
            .setPreferredTextLanguage(subtitles.prefs.language.code)
            .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, subtitles.disabled)
            .setMaxVideoSize(1920,1080)
            .setPreferredAudioMimeTypes(MimeTypes.AUDIO_AAC, MimeTypes.AUDIO_AC3)
            .build()
        if (test) p.volume = 0f
        p.addListener(object : Player.Listener {
            override fun onRenderedFirstFrame() {
                if (current !== p) return
                val now = elapsed()
                if (desired < 0) beforeSeek = null
                if (firstMs < 0L) {
                    firstMs = now - began
                    metric("firstMs=$firstMs video=$videoName audio=$audioName position=${p.currentPosition}")
                } else if (seeking > 0L) {
                    metric("seekMs=${now-seeking} position=${p.currentPosition}")
                    seeking = 0
                }
            }
            override fun onCues(cueGroup: CueGroup) {
                if (p !== current) return
                subtitles.embedded(cueGroup.cues)
                if (cueGroup.cues.isNotEmpty() && !cueShown) {
                    cueShown = true
                    metric("captions rendered")
                }
            }

            override fun onIsPlayingChanged(isPlaying: Boolean) {
                if (current === p) subtitles.sync()
            }
            override fun onPositionDiscontinuity(oldPosition: Player.PositionInfo, newPosition: Player.PositionInfo, reason: Int) {
                if (current === p) subtitles.sync()
            }
            override fun onVideoSizeChanged(size: VideoSize) {
                if (p === current && size.height > 0) aspect(size.width * size.pixelWidthHeightRatio / size.height)
            }

            override fun onPlaybackStateChanged(state: Int) {
                if (p !== current) return
                main.removeCallbacks(buffering)
                when (state) {
                    Player.STATE_READY -> {
                        status("")
                        val tracks = p.currentTracks
                        if (!tracks.isTypeSelected(C.TRACK_TYPE_VIDEO)) {
                            fail("No playable video track. Try another source.")
                        } else if (tracks.containsType(C.TRACK_TYPE_AUDIO) && !tracks.isTypeSelected(C.TRACK_TYPE_AUDIO)) {
                            recoverAudio()
                        } else subtitles.ready()
                    }
                    Player.STATE_BUFFERING -> main.postDelayed(buffering, 550)
                    Player.STATE_ENDED -> {
                        metric("ended")
                        main.post { if (p === current) ended() }
                    }
                }
            }
            override fun onPlayerError(error: PlaybackException) {
                if (p !== current) return
                val renderer = (error as? ExoPlaybackException)?.rendererFormat?.sampleMimeType?.let { MimeTypes.getTrackType(it) }
                metric("error code=${error.errorCode} renderer=$renderer")
                when {
                    renderer == C.TRACK_TYPE_AUDIO || error.errorCode in 5001..5004 -> recoverAudio()
                    error.errorCode in 2000..2002 && retries < 1 -> {
                        retries++
                        status("Reconnecting…")
                        val at = p.currentPosition
                        val resume = p.playWhenReady
                        main.postDelayed({ if (p === current) open(at, resume) }, 350)
                    }
                    error.errorCode in 2000..2999 -> fail("Source unavailable. Check the link or try again.")
                    error.errorCode == PlaybackException.ERROR_CODE_PARSING_CONTAINER_MALFORMED ->
                        fail("Shelf couldn’t read this part of the video.")
                    error.errorCode in 6000..6999 -> fail("This source requires a playback licence.")
                    error.errorCode in 4000..4999 -> fail("The TV couldn’t decode this video format.")
                    else -> fail("Playback stopped (${error.errorCodeName}).")
                }
            }
        })
        if (test) p.addAnalyticsListener(object : AnalyticsListener {
            override fun onVideoDecoderInitialized(t: AnalyticsListener.EventTime, name: String, at: Long, ms: Long) {
                videoName = name
                metric("video=$name initMs=$ms")
            }
            override fun onAudioDecoderInitialized(t: AnalyticsListener.EventTime, name: String, at: Long, ms: Long) {
                audioName = name
                metric("audio=$name initMs=$ms")
            }
            override fun onAudioPositionAdvancing(t: AnalyticsListener.EventTime, start: Long) {
                audioStarted = true
                metric("audio advancing")
            }
            override fun onDroppedVideoFrames(t: AnalyticsListener.EventTime, count: Int, ms: Long) {
                drops += count
                metric("dropped=$count")
            }
            override fun onAudioUnderrun(t: AnalyticsListener.EventTime, size: Int, ms: Long, since: Long) {
                metric("audio underrun")
            }
        })
        p.setMediaItem(MediaItem.fromUri(uri), offset.coerceAtLeast(0))
        p.playWhenReady = play
        p.prepare()
        if (test) main.postDelayed(object : Runnable {
            override fun run() {
                if (current !== p) return
                val count = p.videoDecoderCounters?.renderedOutputBufferCount ?: 0
                if (count > 0 && firstMs >= 0) metric("rendered=$count firstMs=$firstMs audio=$audioStarted")
                if (count == 0 || firstMs < 0 || !audioStarted) main.postDelayed(this,500)
            }
        },1500)
    }

    private val buffering = Runnable { if (current?.playbackState == Player.STATE_BUFFERING) status("Buffering…") }

    private fun recoverAudio() {
        val p = current ?: return
        if (switchedAudio) {
            fail("No usable audio track. Try another source.")
            return
        }
        switchedAudio = true
        softwareAudio = !softwareAudio
        status("Changing audio decoder…")
        val pos = p.currentPosition
        val play = p.playWhenReady
        main.post { if (current === p) open(pos, play) }
    }

    private fun fail(message: String) {
        val p = current ?: return
        failedPosition = p.currentPosition
        main.post {
            if (current === p) {
                dispose()
                metric("in-app error")
                failure(message)
            }
        }
    }

    fun setPlaying(play: Boolean) {
        current?.playWhenReady = play
        metric("play=$play position=$position")
    }

    fun seekBy(delta: Long) {
        if (!seekable || duration <= 0) return
        if (beforeSeek == null) beforeSeek = position
        desired = (position + delta).coerceIn(0L, (duration - 250L).coerceAtLeast(0))
        seeking = elapsed()
        main.removeCallbacks(commitSeek)
        main.postDelayed(commitSeek, 55)
    }

    private val commitSeek = Runnable {
        if (desired >= 0) current?.seekTo(desired)
        desired = -1
    }

    fun choices(type: Int): List<Choice> {
        val p = current ?: return emptyList()
        val items = mutableListOf<Choice>()
        if (type == C.TRACK_TYPE_TEXT) return subtitles.choices(p.currentTracks)
        for (g in p.currentTracks.groups.filter { it.type == type }) {
            for (i in 0 until g.length) {
                if (!g.isTrackSupported(i)) continue
                val format = g.getTrackFormat(i)
                val language = format.language?.let { Locale.forLanguageTag(it).displayLanguage }
                    ?.takeUnless { it.isBlank() || it == "und" }
                val codec = format.sampleMimeType?.substringAfterLast("/")?.uppercase()
                val title = listOfNotNull(language ?: format.label ?: "Track ${items.size+1}",
                    if (type == C.TRACK_TYPE_AUDIO) codec else format.label).distinct().joinToString("  ·  ")
                items.add(Choice(title, g.isTrackSelected(i)) {
                    p.trackSelectionParameters = p.trackSelectionParameters.buildUpon()
                        .setTrackTypeDisabled(type,false)
                        .setOverrideForType(TrackSelectionOverride(g.mediaTrackGroup, i)).build()
                    metric("track type=$type index=$i")
                })
            }
        }
        return items
    }

    private fun dispose() {
        main.removeCallbacksAndMessages(null)
        desired = -1
        seeking = 0
        val p = current
        current = null
        subtitles.detach()
        if (p != null) {
            metric("stop pos=${p.currentPosition} audio=$audioStarted dropped=$drops")
            p.release()
        }
        captions.setCues(emptyList())
    }
    fun close() {
        closed = true
        dispose()
    }
}
