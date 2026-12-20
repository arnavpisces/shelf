package io.shelf.tv

import android.Manifest
import android.app.Activity
import android.content.*
import android.content.pm.PackageManager
import android.graphics.*
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.*
import android.provider.MediaStore
import android.text.InputType
import android.view.*
import android.view.KeyEvent.*
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.*
import androidx.media3.common.C
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.SubtitleView
import java.util.Locale
import kotlin.math.roundToInt

class MainActivity : Activity() {
    private val amber = 0xffffb768.toInt()
    private val ink = 0xff101014.toInt()
    private val dim = 0xffc1bec4.toInt()
    private val ui = Handler(Looper.getMainLooper())
    private val prefs by lazy { getSharedPreferences("progress", MODE_PRIVATE) }
    private val font by lazy { resources.getFont(R.font.instrument) }
    private val debug get() = BuildConfig.BUILD_TYPE != "release"
    private val history by lazy { History(this) }
    private var watching: Watch? = null
    private val browser by lazy {
        Browser(this,history,::browse,::enterLink,::localVideo) { uri,title,item,probe,release,restart ->
            load(uri,title,probe,item.video,if(probe) null else CaptionSource(item.video,release),item,restart) }
    }
    private var session: Playback? = null
    private var source: Uri? = null
    private var key = ""
    private var sourceTitle = ""
    private var captionSource: CaptionSource? = null
    private var captionSheet = false
    private var languageMenu = false
    private var test = false
    private var lastPosition = 0L
    private var resume = true
    private var error = false
    private var page = 0
    private var fromLibrary = false
    private var screen = 0
    private var lastSave = 0L
    private lateinit var stage: FrameLayout
    private lateinit var captions: SubtitleView
    private lateinit var bar: LinearLayout
    private lateinit var clock: TextView
    private lateinit var action: TextView
    private lateinit var nextButton: TextView
    private var nextPress = false
    private var held = false
    private lateinit var message: TextView
    private lateinit var progress: ProgressBar
    private var sheet: View? = null

    private fun dp(i: Int) = (i * resources.displayMetrics.density).roundToInt()
    private fun rect(w: Int = -1, h: Int = -2, gravity: Int = Gravity.CENTER) =
        FrameLayout.LayoutParams(if (w < 0) w else dp(w), if (h < 0) h else dp(h), gravity)
    private fun box(color: Int, radius: Int = 10) = GradientDrawable().apply {
        setColor(color)
        cornerRadius = dp(radius).toFloat()
    }
    private fun label(s: String, size: Float = 16f, color: Int = Color.WHITE) = TextView(this).apply {
        text = s
        textSize = size
        setTextColor(color)
        includeFontPadding = false
    }
    private fun stack() = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
    private fun button(name: String, click: () -> Unit) = label(name).apply {
        isFocusable = true
        isClickable = true
        isSingleLine = true
        ellipsize = android.text.TextUtils.TruncateAt.END
        gravity = Gravity.CENTER_VERTICAL
        setPadding(dp(18),0,dp(18),0)
        layoutParams = LinearLayout.LayoutParams(-1,dp(46)).apply { topMargin = dp(9) }
        background = box(0xff26262c.toInt())
        setOnFocusChangeListener { _, yes ->
            setTextColor(if (yes) ink else Color.WHITE)
            background = box(if (yes) amber else 0xff26262c.toInt())
        }
        setOnClickListener { click() }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (!debug) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        window.decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_FULLSCREEN or
            View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
        launch(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        stopPlayer()
        launch(intent)
    }

    private fun launch(intent: Intent) {
        fromLibrary = false
        browser.reset()
        source = null
        if (BuildConfig.BUILD_TYPE == "benchmark" && intent.action == "io.shelf.tv.FIXTURE") {
            browser.probe(intent.getIntExtra("api",0),intent.getIntExtra("port",0))
            return
        }
        val uri = intent.data
        if (intent.action == Intent.ACTION_VIEW && uri != null && allowed(uri)) {
            val probe = debug && uri.host == "127.0.0.1" && intent.getBooleanExtra("probe",false)
            val sample = if (BuildConfig.BUILD_TYPE == "benchmark" && probe) when(intent.getStringExtra("captionTest")) {
                "series" -> CaptionSource("tt0000001:2:3","Studio.1080p-Demo",uri.port)
                "movie" -> CaptionSource("tt1727587","Sintel")
                else -> null
            } else null
            val offset = if (probe && BuildConfig.BUILD_TYPE == "benchmark")
                intent.getLongExtra("probeOffset",0L).coerceAtLeast(0L) else 0L
            load(uri,"Shelf",probe,subtitles=sample,probeOffset=offset)
        } else home()
    }

    private fun allowed(uri: Uri): Boolean {
        if (uri.scheme == "content") return uri.authority?.isNotBlank() == true
        if (!uri.isHierarchical || uri.host.isNullOrBlank() || uri.userInfo != null) return false
        return uri.scheme == "https" || (debug && uri.scheme == "http" && uri.host == "127.0.0.1")
    }

    private fun page(title: String, hint: String, body: LinearLayout.() -> Unit) {
        screen++
        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        val backdrop = FrameLayout(this).apply {
            background = GradientDrawable(GradientDrawable.Orientation.TR_BL,
                intArrayOf(0xff512819.toInt(),0xff191418.toInt(),ink,ink))
        }
        val column = stack()
        column.addView(label(title,54f).apply { typeface=font })
        column.addView(label(hint,16f,dim).apply { setPadding(0,dp(8),0,dp(20)) })
        column.body()
        backdrop.addView(column,rect(438))
        setContentView(backdrop)
    }

    private fun home(hint: String = "") {
        source = null
        fromLibrary = false
        page = 0
        screen++
        if(hint.isNotBlank()) Toast.makeText(this,hint,Toast.LENGTH_LONG).show()
        browser.home()
    }

    private val videoPermission get() = if (Build.VERSION.SDK_INT >= 33)
        Manifest.permission.READ_MEDIA_VIDEO else Manifest.permission.READ_EXTERNAL_STORAGE

    private fun localVideo(item:Watch, restart:Boolean) {
        if (checkSelfPermission(videoPermission) != PackageManager.PERMISSION_GRANTED) {
            browse()
            return
        }
        load(Uri.parse(item.video),item.film.name,item=item,restart=restart)
    }

    private fun browse() {
        if (checkSelfPermission(videoPermission) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(arrayOf(videoPermission), 7)
            return
        }
        page = 1
        val list = ListView(this).apply {
            divider = null
            dividerHeight = dp(4)
            selector = box(0xff6b412a.toInt())
        }
        val info = label("Finding videos…",16f,dim)
        page("Videos","Videos indexed by Android on this TV and connected drives.") {
            addView(info)
            addView(list,LinearLayout.LayoutParams(-1,dp(272)))
        }
        val generation = screen
        Thread {
            val videos = mutableListOf<Pair<String,Uri>>()
            val collection = MediaStore.Video.Media.EXTERNAL_CONTENT_URI
            val ok = runCatching {
                contentResolver.query(collection,arrayOf("_id","_display_name"),null,null,"date_added DESC")?.use {
                    while (it.moveToNext() && videos.size < 1000) {
                        videos.add((it.getString(1) ?: "Video") to ContentUris.withAppendedId(collection,it.getLong(0)))
                    }
                }
            }.isSuccess
            runOnUiThread {
                if (generation != screen || isDestroyed) return@runOnUiThread
                if (videos.isEmpty()) {
                    info.text = if (ok) "No videos found. Press Back to open a link." else "Unable to read videos. Check permissions."
                } else {
                    info.visibility = View.GONE
                    list.adapter = ArrayAdapter(this,android.R.layout.simple_list_item_1,videos.map { it.first })
                    list.setOnItemClickListener { _,_,i,_ ->
                        fromLibrary = true
                        val (title,uri) = videos[i]
                        localVideo(Watch(Film(uri.toString(),"file",title,"","","Local video","","",emptyList()),null),false)
                    }
                    list.requestFocus()
                }
            }
        }.start()
    }

    override fun onRequestPermissionsResult(code: Int, permissions: Array<out String>, results: IntArray) {
        super.onRequestPermissionsResult(code,permissions,results)
        if (code == 7 && results.firstOrNull() == PackageManager.PERMISSION_GRANTED) browse()
        else home("Allow video access in Settings, or open a direct link.")
    }

    private fun enterLink() {
        page = 2
        val input = EditText(this).apply {
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI
            imeOptions = EditorInfo.IME_ACTION_GO or EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING
            isSingleLine = true
            isSaveEnabled = false
            importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO
            hint = "https://"
        }
        fun go() {
            val uri = Uri.parse(input.text.toString().trim())
            if (uri.scheme != "https" || !allowed(uri)) {
                input.error = "Enter a direct HTTPS video link"
                return
            }
            getSystemService(InputMethodManager::class.java).hideSoftInputFromWindow(input.windowToken,0)
            load(uri,"Shelf")
        }
        page("Open video","Use a direct HTTPS link to a video or playlist.") {
            addView(input)
            addView(button("Play") { go() })
        }
        input.setOnEditorActionListener { _, action, _ ->
            if (action == EditorInfo.IME_ACTION_GO) { go(); true } else false
        }
        input.requestFocus()
    }

    private fun load(uri: Uri, title: String, probe: Boolean = false, identity: String = uri.toString(), subtitles: CaptionSource? = null, item: Watch? = null, restart: Boolean = false, probeOffset: Long = 0L) {
        watching = item
        captionSource = subtitles
        source = uri
        sourceTitle = title
        test = probe
        key = digest(identity)
        lastPosition = if (restart || test && item == null) probeOffset else prefs.getLong(key,0L)
        resume = true
        startPlayer()
    }

    private fun startPlayer() {
        val uri = source ?: return
        screen++
        error = false
        sheet = null
        lastSave = elapsed()
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        stage = FrameLayout(this).apply { setBackgroundColor(Color.BLACK) }
        val surface = SurfaceView(this)
        val frame = AspectRatioFrameLayout(this).apply { addView(surface,rect(-1,-1)) }
        stage.addView(frame,rect(-1,-1))
        captions = SubtitleView(this).apply {
            setBottomPaddingFraction(0.08f)
        }
        stage.addView(captions,rect(-1,-1))
        message = label("",17f).apply {
            background = box(0xe61b1b20.toInt())
            setPadding(dp(24),dp(16),dp(24),dp(16))
            visibility = View.GONE
            gravity = Gravity.CENTER
        }
        stage.addView(message,rect(-2))
        bar = stack().apply {
            setPadding(dp(36),dp(45),dp(36),dp(22))
            background = GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM,intArrayOf(0,0xdc000000.toInt()))
        }
        clock = label("",15f)
        action = label("",15f,amber).apply { setPadding(0,dp(8),0,0) }
        progress = ProgressBar(this,null,android.R.attr.progressBarStyleHorizontal).apply { max=10000 }
        bar.addView(clock)
        bar.addView(progress, LinearLayout.LayoutParams(-1,dp(14)))
        val controls = LinearLayout(this).apply { gravity = Gravity.CENTER_VERTICAL }
        controls.addView(action, LinearLayout.LayoutParams(0,-2,1f))
        nextButton = label("",15f).apply {
            visibility = View.GONE
            gravity = Gravity.CENTER
            setPadding(dp(14),0,dp(14),0)
            background = box(0xe62a2828.toInt())
            val icon = getDrawable(android.R.drawable.ic_media_next)?.mutate()
            icon?.setTint(amber)
            icon?.setBounds(0,0,dp(21),dp(21))
            setCompoundDrawablesRelative(icon,null,null,null)
            compoundDrawablePadding = dp(7)
        }
        controls.addView(nextButton, LinearLayout.LayoutParams(-2,dp(38)).apply { topMargin=dp(8) })
        bar.addView(controls)
        bar.visibility = View.GONE
        stage.addView(bar,rect(-1,-2,Gravity.BOTTOM))
        setContentView(stage)
        val player = Playback(this,surface,captions,uri,test,captionSource,browser::transfer,{
            if (captionSheet && !languageMenu && sheet != null) tracks(C.TRACK_TYPE_TEXT)
        },frame::setAspectRatio,
            { text ->
                if (message.text != text) message.text = text
                message.visibility = if (text.isBlank()) View.GONE else View.VISIBLE
            },
            { reason ->
                error = true
                hide()
                closeSheet()
                val previous = if (session?.beforeSeek != null) "Left to return     ·     " else ""
                message.text = "$reason\n\n${previous}OK to retry     ·     Back to exit"
                message.visibility = View.VISIBLE
                window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            }, {
                lastPosition = 0
                if (!test || watching != null) prefs.edit().remove(key).apply()
                val duration = session?.duration ?: 0L
                watching?.let { history.record(it,duration,duration) }
                leave(false)
            })
        session = player
        player.start(lastPosition,resume)
        watching?.takeIf { it.episode != null }?.let { item ->
            browser.findNext(item) { show, next ->
                if (session === player) {
                    nextButton.text = "Next episode   S${next.season} E${next.number}    ·    Hold OK"
                    nextButton.setOnClickListener {
                        if (session === player && !error) {
                            stopPlayer()
                            source = null
                            browser.nextSources(show, next)
                        }
                    }
                    nextButton.visibility = View.VISIBLE
                }
            }
        }
        if (!test) show()
        ui.post(tick)
    }

    private val tick = object : Runnable {
        override fun run() {
            val p = session ?: return
            if (error) return
            if (bar.visibility == View.VISIBLE) update(p)
            if (elapsed() - lastSave >= 10000) save()
            ui.postDelayed(this,if (bar.visibility == View.VISIBLE) 250 else 1000)
        }
    }

    private fun save() {
        val p = session ?: return
        lastSave = elapsed()
        if (!p.rendered || p.duration <= 0 || !p.seekable) return
        lastPosition = p.beforeSeek ?: p.position
        if (test && watching == null) return
        watching?.let { history.record(it,lastPosition,p.duration) }
        val edit = prefs.edit()
        val complete = if (watching != null) lastPosition >= p.duration * 0.97 else lastPosition >= p.duration - 5000
        if (lastPosition >= 5000 && !complete) edit.putLong(key,lastPosition)
        else edit.remove(key)
        edit.apply()
    }

    private fun stopPlayer(remember: Boolean = true) {
        val p = session ?: return
        if (remember && !error) save()
        resume = p.playing
        ui.removeCallbacksAndMessages(null)
        session = null
        nextPress = false
        p.close()
        sheet = null
        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    private fun leave(remember: Boolean = true) {
        stopPlayer(remember)
        source = null
        if (intent.action == Intent.ACTION_VIEW) finish()
        else if (fromLibrary) browse() else if (!browser.returnToList()) home()
    }

    private val hideLater = Runnable { if (session?.playing == true) hide() }
    private fun hide() {
        bar.visibility = View.GONE
        captions.setBottomPaddingFraction(0.08f)
    }
    private fun show() {
        val p = session ?: return
        update(p)
        captions.setBottomPaddingFraction(0.22f)
        bar.visibility = View.VISIBLE
        ui.removeCallbacks(hideLater)
        ui.postDelayed(hideLater,2900)
    }
    private fun time(ms: Long): String {
        val s = ms.coerceAtLeast(0) / 1000
        return if (s >= 3600) "%d:%02d:%02d".format(s/3600,s/60%60,s%60) else "%d:%02d".format(s/60,s%60)
    }
    private fun update(p: Playback) {
        val duration = p.duration
        val times = if (duration > 0) "${time(p.position)}   /   ${time(duration)}" else time(p.position)
        clock.text = "$times     ${sourceTitle.take(55)}"
        progress.progress = (10000 * p.position / duration.coerceAtLeast(1)).toInt()
        progress.secondaryProgress = (10000 * p.buffered / duration.coerceAtLeast(1)).toInt()
        val seek = if (p.seekable) "←  15s  →       " else ""
        action.text = "${seek}OK  ${if (p.playing) "Pause" else "Play"}       ↑  Subtitles       ↓  Audio"
    }

    private fun closeSheet() {
        captionSheet = false
        languageMenu = false
        sheet?.let { stage.removeView(it) }
        sheet = null
    }

    private fun tracks(type: Int, languages: Boolean = false, sizeFocus: CaptionSize? = null) {
        val player = session ?: return
        val controller = player.subtitles
        val prefs = controller.prefs
        val focused = if (captionSheet && !languageMenu) currentFocus?.tag else null
        closeSheet()
        hide()
        captionSheet = type == C.TRACK_TYPE_TEXT
        languageMenu = languages
        val panel = stack().apply {
            background=box(0xf4121215.toInt(),14)
            setPadding(dp(16),dp(14),dp(16),dp(16))
        }
        val title = when {
            languages -> "Auto-load language"
            captionSheet -> "Subtitles"
            else -> "Audio"
        }
        panel.addView(label(title,21f))
        var focus: View? = null
        var selected: View? = null
        if (captionSheet && !languages) {
            val sizes = LinearLayout(this)
            val current = prefs.size
            for (size in CaptionSize.entries) {
                val active = size == current
                val b = button(size.title) {
                    controller.resize(size)
                    tracks(type,sizeFocus=size)
                }.apply {
                    tag = size
                    gravity = Gravity.CENTER
                    textSize = 14f
                    setPadding(0,0,0,0)
                    isSelected = active
                    fun paint(focused: Boolean) {
                        setTextColor(if (focused) ink else if (active) amber else Color.WHITE)
                        background = box(if (focused) amber else if (active) 0xff543620.toInt() else 0xff28282d.toInt(),8)
                    }
                    paint(false)
                    setOnFocusChangeListener { _, yes -> paint(yes) }
                }
                sizes.addView(b,LinearLayout.LayoutParams(0,dp(36),1f).apply {
                    if (size != CaptionSize.SMALL) marginStart=dp(5)
                })
                if (size == (sizeFocus ?: focused)) focus = b
            }
            panel.addView(sizes,LinearLayout.LayoutParams(-1,dp(36)).apply { topMargin=dp(12) })
            val auto = button("Auto-load    ·    "+prefs.language.title+"    ›") { tracks(type,true) }
            auto.tag="auto"
            panel.addView(auto)
            if (focused == auto.tag && sizeFocus == null) focus = auto
            val note = controller.note.ifBlank {
                if (captionSource != null && !prefs.online) "Online lookup is off in Add-ons" else ""
            }
            if (note.isNotEmpty()) panel.addView(label(note,14f,dim).apply { setPadding(0,dp(9),0,0) })
        }
        val items = if (languages) Language.entries.map { l ->
            Choice(l.title,l == prefs.language) { controller.language(l) }
        } else player.choices(type)
        if (items.isEmpty()) panel.addView(label("No other tracks available",14f,dim))
        val entries = stack()
        val scroll = ScrollView(this)
        scroll.addView(entries)
        for (item in items) {
            val view = button((if (item.selected) "✓  " else "") + item.label) {
                closeSheet()
                item.select()
                if (languages) tracks(type) else show()
            }
            view.tag = "option-"+item.label
            entries.addView(view)
            if (item.selected) selected = view
            if (sizeFocus == null && focused == view.tag) focus = view
        }
        val count = if (captionSheet && !languages) 3 else 5
        panel.addView(scroll,LinearLayout.LayoutParams(-1,dp(minOf(items.size,count)*55)))
        sheet = panel
        stage.addView(panel,rect(310,-2,Gravity.END or Gravity.BOTTOM).apply {
            bottomMargin=dp(30); marginEnd=dp(34)
        })
        (focus ?: selected ?: entries.getChildAt(0))?.requestFocus()
    }

    // A short press keeps the usual play/pause or retry action. Commit on
    // release so a held key cannot also select the first source on the next page.
    private val highlightNext = Runnable {
        if (nextPress) {
            held = true
            nextButton.background = box(amber)
            nextButton.setTextColor(ink)
            nextButton.compoundDrawablesRelative[0]?.setTint(ink)
        }
    }

    private fun nextKey(event: KeyEvent, player: Playback): Boolean {
        if (event.keyCode == KEYCODE_MEDIA_NEXT) {
            if (event.action == ACTION_DOWN && event.repeatCount == 0) nextButton.performClick()
            return true
        }
        if (event.action == ACTION_DOWN) {
            if (event.repeatCount == 0) {
                nextPress = true
                held = false
                show()
                ui.removeCallbacks(hideLater)
                ui.postDelayed(highlightNext, ViewConfiguration.getLongPressTimeout().toLong())
            } else if (event.isLongPress) highlightNext.run()
        } else if (event.action == ACTION_UP && nextPress) {
            ui.removeCallbacks(highlightNext)
            nextPress = false
            if (!event.isCanceled && held) {
                nextButton.performClick()
            } else {
                nextButton.background = box(0xe62a2828.toInt())
                nextButton.setTextColor(Color.WHITE)
                nextButton.compoundDrawablesRelative[0]?.setTint(amber)
                if (!event.isCanceled && !player.handleStall(true,false)) player.setPlaying(!player.playing)
                show()
            }
        }
        return true
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        val p = session ?: return super.dispatchKeyEvent(event)
        val code = event.keyCode
        val ok = code == KEYCODE_DPAD_CENTER || code == KEYCODE_ENTER
        if (sheet != null) {
            if (code != KEYCODE_BACK) return super.dispatchKeyEvent(event)
            if (event.action == ACTION_DOWN) {
                if (languageMenu) tracks(C.TRACK_TYPE_TEXT) else { closeSheet(); show() }
            }
            return true
        }
        if (!error && nextButton.visibility == View.VISIBLE && (ok || code == KEYCODE_MEDIA_NEXT))
            return nextKey(event,p)
        if (event.action != ACTION_DOWN) return if (ok) true else super.dispatchKeyEvent(event)
        if (code == KEYCODE_BACK) { leave(); return true }
        if (error) {
            if (ok || code == KEYCODE_DPAD_LEFT && p.beforeSeek != null) {
                lastPosition = if (ok) p.position else p.beforeSeek ?: return true
                stopPlayer()
                resume = true
                startPlayer()
            }
            return true
        }
        if (event.repeatCount == 0 && p.handleStall(ok,code == KEYCODE_DPAD_LEFT)) return true
        if (event.repeatCount > 0 && code != KEYCODE_DPAD_LEFT && code != KEYCODE_DPAD_RIGHT)
            return super.dispatchKeyEvent(event)
        when {
            ok || code == KEYCODE_MEDIA_PLAY_PAUSE -> p.setPlaying(!p.playing)
            code == KEYCODE_MEDIA_PLAY -> p.setPlaying(true)
            code == KEYCODE_MEDIA_PAUSE -> p.setPlaying(false)
            code == KEYCODE_DPAD_LEFT || code == KEYCODE_MEDIA_REWIND -> p.seekBy(-15000)
            code == KEYCODE_DPAD_RIGHT || code == KEYCODE_MEDIA_FAST_FORWARD -> p.seekBy(15000)
            code == KEYCODE_DPAD_UP || code == KEYCODE_CAPTIONS -> { tracks(C.TRACK_TYPE_TEXT); return true }
            code == KEYCODE_DPAD_DOWN || code == KEYCODE_MENU -> { tracks(C.TRACK_TYPE_AUDIO); return true }
            code == KEYCODE_MEDIA_STOP -> { leave(); return true }
            else -> return super.dispatchKeyEvent(event)
        }
        show()
        return true
    }

    @Deprecated("Android TV remote")
    override fun onBackPressed() {
        if (session != null) leave()
        else if (page != 0) home()
        else if (!browser.back()) finish()
    }
    override fun onStart() {
        super.onStart()
        browser.resume()
        if (source != null && session == null) startPlayer()
    }
    override fun onStop() {
        stopPlayer()
        if (browser.stop()) source = null
        super.onStop()
    }
    override fun onDestroy() {
        browser.close()
        super.onDestroy()
    }
}
