package io.shelf.tv

import android.content.Context
import android.graphics.*
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.text.InputType
import android.text.TextUtils
import android.util.LruCache
import android.view.*
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.*
import java.util.concurrent.Executors
import kotlin.math.roundToInt

/** A lightweight TV browser. Only visible poster cells hold decoded artwork. */
internal class Browser(private val a: MainActivity, private val history: History, private val files: () -> Unit,
    private val link: () -> Unit, private val local: (Watch,Boolean) -> Unit,
    private val play: (Uri,String,Watch,Boolean,String,Boolean) -> Unit) {
    private val main = Handler(Looper.getMainLooper())
    private val pool = Executors.newFixedThreadPool(4)
    private val art = Executors.newFixedThreadPool(3)
    private val store = Executors.newSingleThreadExecutor()
    private val vault = Vault(a)
    private val cache = object : LruCache<String,Bitmap>(8 shl 20) {
        override fun sizeOf(key: String, value: Bitmap) = value.allocationByteCount
    }
    private val saved = a.getSharedPreferences("library",Context.MODE_PRIVATE)
    private val font = a.resources.getFont(R.font.instrument)
    private val amber = 0xffffbd78.toInt()
    private val ink = 0xff101014.toInt()
    private val gray = 0xffbab9c1.toInt()
    private val surface = 0xff242429.toInt()
    private val accent = 0xff513124.toInt()
    private val tabs = listOf("Movies","TV shows","Search","Saved","Add-ons","Files")
    private val catalogs = mutableMapOf<Pair<String,String>,CatalogRows>()
    private var tab = 0
    private var query = ""
    private var selected = 0
    private var historyFocus = 0
    private var playbackSeries: Film? = null
    private var restartVideo: String? = null
    @Volatile private var screen = 0
    private var previous: (() -> Unit)? = null
    private var restore: (() -> Unit)? = null
    private var peer = 0L
    private var providers: List<Addon>? = null
    private var locked = false
    private var fixture = false
    private var stopped = false
    private var waiting = false
    private var alive = true

    init {
        store.execute {
            val result = runCatching { vault.load() }
            main.post { if(!fixture) { providers = result.getOrDefault(emptyList()); locked = result.isFailure } }
        }
    }
    private fun d(n:Int) = (n*a.resources.displayMetrics.density).roundToInt()
    private fun length(n:Int) = if (n < 0) n else d(n)
    private fun lp(w:Int = -1,h:Int = -2,weight:Float=0f) = LinearLayout.LayoutParams(length(w),length(h),weight)
    private fun stack(horizontal:Boolean=false) = LinearLayout(a).apply { orientation = if (horizontal) LinearLayout.HORIZONTAL else LinearLayout.VERTICAL }
    private fun text(value:String,sp:Int=16,color:Int=Color.WHITE,lines:Int=1) = TextView(a).apply {
        text=value; textSize=sp.toFloat(); setTextColor(color); maxLines=lines
        includeFontPadding=false; ellipsize=TextUtils.TruncateAt.END
    }
    private fun box(c:Int,focus:Boolean=false) = GradientDrawable().apply {
        setColor(c); cornerRadius=d(9).toFloat()
        if (focus) setStroke(d(3),amber)
    }
    private fun button(label:String,active:Boolean=false,action:()->Unit) = text(label,15).apply {
        gravity=Gravity.CENTER
        isFocusable=true
        setPadding(d(14),0,d(14),0)
        fun style(f:Boolean) {
            background=box(if(f) amber else if(active) accent else surface)
            setTextColor(if(f) ink else if(active) amber else Color.WHITE)
        }
        style(false)
        setOnFocusChangeListener { _,f -> style(f) }
        setOnClickListener { action() }
        layoutParams=lp(-2,38).apply { marginEnd=d(6) }
    }
    private fun render(back:(()->Unit)?): LinearLayout {
        screen++
        previous=back
        val root=stack().apply {
            setPadding(d(38),d(22),d(38),d(20))
            background=GradientDrawable(GradientDrawable.Orientation.TR_BL,intArrayOf(0xff39231e.toInt(),ink,ink))
        }
        a.setContentView(root)
        return root
    }
    private fun post(token:Int,f:()->Unit) {
        main.post { if (alive && token==screen) f() }
    }
    private fun <T> fetch(job:()->T,done:(Result<T>)->Unit) {
        val token=screen
        pool.execute { val result=runCatching(job); post(token) { done(result) } }
    }
    private fun image(view:ImageView,url:String,wide:Boolean=false) {
        val key=(if(wide) "wide" else "poster")+url
        view.tag=key
        view.setImageBitmap(null)
        if (!Catalog.safe(url)) return
        cache.get(key)?.let { view.setImageBitmap(it); return }
        val token=screen
        art.execute {
            if (view.tag!=key || token!=screen) return@execute
            val b=cache.get(key) ?: runCatching {
                val data=Catalog.bytes(url,3 shl 20)
                val o=BitmapFactory.Options().apply { inSampleSize=1; inJustDecodeBounds=true }
                BitmapFactory.decodeByteArray(data,0,data.size,o)
                require(o.outWidth in 1..8192 && o.outHeight in 1..8192)
                o.inJustDecodeBounds=false
                o.inPreferredConfig=Bitmap.Config.RGB_565
                while(o.outWidth/o.inSampleSize > (if(wide) 1280 else 360) ||
                      o.outHeight/o.inSampleSize > (if(wide) 800 else 540)) o.inSampleSize*=2
                BitmapFactory.decodeByteArray(data,0,data.size,o)?.also { cache.put(key,it) }
            }.onFailure {
                if(BuildConfig.BUILD_TYPE=="benchmark") android.util.Log.i("ShelfTest","art: "+it.javaClass.simpleName)
            }.getOrNull()
            post(token) { if(view.tag==key) view.setImageBitmap(b) }
        }
    }
    private fun edit(hint:String,secret:Boolean=false,submit:(String)->Unit): EditText {
        return EditText(a).apply {
            this.hint=hint
            textSize=17f
            isSingleLine=true
            inputType=InputType.TYPE_CLASS_TEXT or if(secret) InputType.TYPE_TEXT_VARIATION_PASSWORD else InputType.TYPE_TEXT_FLAG_CAP_WORDS
            imeOptions=EditorInfo.IME_ACTION_GO or EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING
            isSaveEnabled=false
            importantForAutofill=View.IMPORTANT_FOR_AUTOFILL_NO
            setOnEditorActionListener { _,action,_ ->
                if(action==EditorInfo.IME_ACTION_GO) { submit(text.toString());true } else false
            }
        }
    }
    private fun keyboardOff(v: View) {
        a.getSystemService(InputMethodManager::class.java).hideSoftInputFromWindow(v.windowToken,0)
    }
    private fun savedFilms() = saved.all.filterKeys { it.startsWith("tt") }.values.filterIsInstance<String>().mapNotNull {
        runCatching { val m=org.json.JSONObject(it);Catalog.film(m,m.getString("type")) }.getOrNull()
    }
    private var checkedBookmarks = false
    fun home() {
        playbackSeries=null
        restartVideo=null
        val col=render(if(tab!=0) ({ tab=0;selected=0;home() }) else null)
        val nav=stack(true).apply { gravity=Gravity.CENTER_VERTICAL }
        nav.addView(text("Shelf",38).apply { typeface=font },lp(0,-2,1f))
        tabs.forEachIndexed { i,name ->
            nav.addView(button(name,i==tab) {
                if(i==2) search() else { tab=i;selected=0;home() }
            })
        }
        col.addView(nav,lp(-1,52))
        nav.getChildAt(tab+1).requestFocus()
        when(tab) {
            4 -> { providerPage(col);return }
            5 -> {
                col.addView(text("Play a video",38).apply { typeface=font },lp().apply {topMargin=d(65)})
                col.addView(text("Choose a video on your TV or USB drive, or open a direct HTTPS link.",16,gray))
                col.addView(button("Browse videos",action=files),lp(320,46).apply {topMargin=d(22)})
                col.addView(button("Open video link",action=link),lp(320,46).apply {topMargin=d(10)})
                return
            }
        }
        if(tab==3) {
            val list = savedFilms()
            grid(col,list,"Save a movie or show to see it here.")
            return
        }
        val showHistory = tab==0 || tab==1
        if(showHistory && !fixture && !checkedBookmarks) {
            checkedBookmarks=true
            history.recover(savedFilms()) { saved.getString("ep-"+it.id,null) }
        }
        if (showHistory && history.items.isNotEmpty()) recentlyWatched(col,nav)
        val note=text(if(tab==2) "Searching for “$query”…" else "Loading ${tabs[tab].lowercase()}…",18,gray)
        col.addView(note,lp().apply { topMargin=d(24) })
        val kinds=when(tab) { 0 -> listOf("movie"); 1 -> listOf("series"); else -> listOf("movie","series") }
        val term=if(tab==2) query else ""
        var pending=kinds.size
        var failed=false
        fun ready() {
            if (--pending!=0) return
            val feed=if(showHistory) catalogs[kinds.single() to term] else null
            val results=feed?.films ?: run {
                val lists=kinds.map { catalogs[it to term]?.films.orEmpty() }
                (0 until lists.maxOf { it.size }).flatMap { i -> lists.mapNotNull { it.getOrNull(i) } }
            }
            col.removeView(note)
            if(showHistory && !fixture) {
                val hadHistory=history.items.isNotEmpty()
                history.recover(results) { saved.getString("ep-"+it.id,null) }
                if(!hadHistory && history.items.isNotEmpty()) recentlyWatched(col,nav)
            }
            grid(col,results,if(failed) "Can’t load the catalog. Check your connection and select the tab to retry." else "No titles found. Try another search.", if(fixture) null else feed)
        }
        kinds.forEach { kind ->
            if(catalogs.containsKey(kind to term)) ready()
            else fetch({Catalog.list(kind,term)}) { result ->
                result.onSuccess { catalogs[kind to term]=CatalogRows(it) }.onFailure { failed=true }
                ready()
            }
        }
    }
    private fun recentlyWatched(col: LinearLayout, nav: LinearLayout) {
        val active = nav.getChildAt(tab+1)
        active.id = View.generateViewId()
        val heading = stack(true).apply { gravity=Gravity.CENTER_VERTICAL }
        heading.addView(text("Recently Watched",18).apply { typeface=Typeface.DEFAULT_BOLD },lp(0,-2,1f))
        val hint = text("Hold OK for options",13,gray)
        heading.addView(hint)
        col.addView(heading,lp(-1,30).apply { topMargin=d(4) })
        val strip = stack(true)
        val scroller = HorizontalScrollView(a).apply {
            isFocusable=false
            isHorizontalScrollBarEnabled=false
            addView(strip)
        }
        col.addView(scroller,lp(-1,88))
        val covers = mutableMapOf<Int,ImageView>()
        fun visibleCovers(center:Int) {
            val radius = (a.resources.displayMetrics.widthPixels/d(280))+1
            for ((i,view) in covers) {
                if(kotlin.math.abs(i-center)<=radius) {
                    if(view.tag==null) image(view,history.items[i].film.poster)
                } else if(view.tag!=null) {
                    view.tag=null
                    view.setImageBitmap(null)
                }
            }
        }
        history.items.forEachIndexed { index, entry ->
            val card = stack(true).apply {
                id=View.generateViewId()
                nextFocusUpId=active.id
                isFocusable=true
                gravity=Gravity.CENTER_VERTICAL
                background=box(surface)
                setPadding(d(9),0,d(11),0)
            }
            val art=ImageView(a).apply {
                scaleType=ImageView.ScaleType.CENTER_CROP
                background=box(ink);clipToOutline=true
            }
            if(entry.film.poster.isNotBlank()) {
                card.addView(art,lp(46,69).apply {marginEnd=d(10)})
                covers[index]=art
            }
            val info=stack()
            info.addView(text(entry.film.name,16).apply {typeface=Typeface.DEFAULT_BOLD})
            val tag=entry.episode?.let { "S"+it.season+" E"+it.number+"   ·   " }.orEmpty()
            info.addView(text(tag+entry.time,13,gray),lp().apply {topMargin=d(3)})
            if(entry.duration>0) {
                val bar=ProgressBar(a,null,android.R.attr.progressBarStyleHorizontal).apply {
                    max=1000
                    progress=if(entry.finished) 1000 else (entry.position*1000/entry.duration).toInt()
                    progressTintList=android.content.res.ColorStateList.valueOf(amber)
                }
                info.addView(bar,lp(-1,8).apply {topMargin=d(2)})
            }
            val action="▶  "+entry.action+if(entry.peer) "    ·    P2P" else ""
            info.addView(text(action,14,amber).apply {typeface=Typeface.DEFAULT_BOLD},lp().apply {topMargin=d(2)})
            card.addView(info,lp(0,-2,1f))
            card.contentDescription=listOf(entry.film.name,tag+entry.time,action).joinToString(", ")
            card.setOnFocusChangeListener { _,focused ->
                card.background=box(if(focused) accent else surface,focused)
                if(focused) {
                    active.nextFocusDownId=card.id
                    historyFocus=index
                    visibleCovers(index)
                }
            }
            card.setOnClickListener { resumeEntry(entry,entry.finished) }
            card.setOnLongClickListener { recentOptions(entry);true }
            strip.addView(card,lp(270,86).apply {marginEnd=d(10)})
        }
        val focus=strip.getChildAt(historyFocus.coerceIn(0,strip.childCount-1))
        visibleCovers(historyFocus)
        active.nextFocusDownId=focus.id
        if(active.hasFocus()) focus.requestFocus()
        if(fixture) {
            check(History(a).items.first().video==history.items.first().video)
            android.util.Log.i("ShelfTest","recent ready")
        }
    }

    private fun recentOptions(item: Watch) {
        val col=split(item.film,false,::home)
        col.addView(text(item.film.name,26))
        col.addView(text(item.time,16,gray),lp().apply {bottomMargin=d(16)})
        fun option(title:String, run:()->Unit) = button(title,action=run).also {
            col.addView(it,lp(300,43).apply {bottomMargin=d(8)})
        }
        val primary=option(item.action) { resumeEntry(item,item.finished) }
        if(!item.finished) option("Start over") { resumeEntry(item,true) }
        if(!item.local) option("Choose source") { sources(item.film,item.episode) }
        option("Remove from Recently Watched") { history.remove(item);home() }
        primary.requestFocus()
    }

    private fun resumeEntry(item: Watch, restart: Boolean) {
        if(item.local) { local(item,restart);return }
        val f=item.film
        val e=item.episode
        restartVideo=if(restart) item.video else null
        val col=split(f,false) { if(e==null) home() else returnToEpisodes(f,e) }
        col.addView(text(if(restart) "Opening video…" else "Resuming…",22))
        val other=button("Choose source") { sources(f,e) }
        col.addView(other,lp(220,42).apply {topMargin=d(16)})
        other.requestFocus()
        val token=screen
        fun lookup() {
            if(!alive || screen!=token || stopped) return
            if(providers==null) { main.postDelayed({ lookup() },60);return }
            val addon=providers.orEmpty().find { digest(it.url)==item.provider && it.accepts(f.kind,item.video) }
            if(addon==null || item.choice.isEmpty()) { sources(f,e);return }
            fetch({ Catalog.options(addon,f.kind,item.video).find { digest(it.identity)==item.choice } }) { result ->
                if(stopped) return@fetch
                val exact=result.getOrNull()
                if(exact==null) {
                    Toast.makeText(a,"Choose another source to continue",Toast.LENGTH_SHORT).show()
                    sources(f,e)
                } else {
                    restore=if(e==null) ::home else null
                    start(exact,f,e)
                }
            }
        }
        lookup()
    }

    private fun search() {
        val col=render(::home)
        col.addView(text("Search movies and TV shows",42).apply {typeface=font},lp().apply {topMargin=d(80)})
        fun go(s:String) {
            if (s.isBlank()) return
            keyboardOff(col)
            query=s.trim().take(140)
            catalogs.keys.removeAll { it.second.isNotEmpty() && it.second!=query }
            tab=2;selected=0;home()
        }
        val field=edit("Enter a title or IMDb ID",submit=::go)
        col.addView(field,lp(590,56))
        col.addView(button("Search") { go(field.text.toString()) })
        field.requestFocus()
    }
    private fun grid(col:LinearLayout,films:List<Film>,empty:String,feed:CatalogRows?=null) {
        if(films.isEmpty()) { col.addView(text(empty,16,gray,2),lp().apply { topMargin=d(40) });return }
        val compact = (tab==0 || tab==1) && history.items.isNotEmpty()
        val banner=FrameLayout(a).apply { background=box(ink);clipToOutline=true }
        val art=ImageView(a).apply { scaleType=ImageView.ScaleType.CENTER_CROP }
        banner.addView(art,FrameLayout.LayoutParams(d(495),-1,Gravity.END))
        banner.addView(View(a).apply { background=GradientDrawable(GradientDrawable.Orientation.LEFT_RIGHT,
            intArrayOf(ink,ink,0x12000000)) })
        val title=text("",34).apply {typeface=font}
        val facts=text("",14,amber)
        val plot=text("",15,gray,2)
        val info=stack().apply { gravity=Gravity.CENTER_VERTICAL;setPadding(d(18),0,0,0) }
        info.addView(title)
        info.addView(facts,lp().apply {topMargin=d(5)})
        if(!compact) info.addView(plot,lp().apply {topMargin=d(9)})
        banner.addView(info,FrameLayout.LayoutParams(d(485),-1))
        col.addView(banner,lp(-1,if(compact) 85 else 156).apply {topMargin=d(10);bottomMargin=d(12)})
        val active=(col.getChildAt(0) as ViewGroup).getChildAt(tab+1)
        if(!compact) active.id=View.generateViewId()
        val grid=GridView(a).apply {
            if(!compact) nextFocusUpId=active.id
            numColumns=6; horizontalSpacing=d(12);verticalSpacing=d(12)
            selector=box(0x00000000,true); isDrawSelectorOnTop=true
            isVerticalScrollBarEnabled=false
            adapter=object:BaseAdapter() {
                override fun getCount()=films.size
                override fun getItem(i:Int)=films[i]
                override fun getItemId(i:Int)=i.toLong()
                override fun getView(i:Int,old:View?,p:ViewGroup):View {
                    val frame=old as? FrameLayout ?: FrameLayout(a).apply {
                        layoutParams=AbsListView.LayoutParams(-1,d(201))
                        background=box(surface);clipToOutline=true
                        addView(text("",15,gray,3).apply { gravity=Gravity.CENTER;setPadding(10,0,10,0) },FrameLayout.LayoutParams(-1,-1))
                        addView(ImageView(a).apply {scaleType=ImageView.ScaleType.CENTER_CROP},FrameLayout.LayoutParams(-1,-1))
                    }
                    (frame.getChildAt(0) as TextView).text=films[i].name
                    image(frame.getChildAt(1) as ImageView,films[i].poster)
                    frame.contentDescription=films[i].name
                    return frame
                }
            }
            setOnItemClickListener { _,_,i,_ -> selected=i;details(films[i]) }
        }
        fun highlight(i:Int) {
            selected=i
            val f=films[i]
            title.text=f.name
            facts.text=(if(f.kind=="movie") "Movie" else "TV show")+"    "+f.facts
            plot.text=f.plot
            val token=screen
            main.postDelayed({ if(alive && token==screen && selected==i) image(art,f.backdrop,true) },140)
        }
        grid.onItemSelectedListener=object:AdapterView.OnItemSelectedListener {
            override fun onItemSelected(p:AdapterView<*>,v:View?,i:Int,id:Long) {highlight(i)}
            override fun onNothingSelected(p:AdapterView<*>) {}
        }
        val focus=selected.coerceIn(films.indices)
        col.addView(grid,lp(-1,0,1f))
        if (feed!=null) paginate(col,grid,feed,if(tab==0) "movie" else "series")
        highlight(focus)
        grid.setSelection(focus)
        if (!compact && active.hasFocus()) grid.requestFocus()
    }

    private fun paginate(col:LinearLayout, grid:GridView, feed:CatalogRows, kind:String) {
        var loading=false
        var failed=false
        val token=screen
        val retry=button("Couldn’t load more. Retry") {}
        retry.visibility=View.GONE
        col.addView(retry)

        fun more() {
            if(loading || failed || feed.finished || token!=screen || !alive) return
            loading=true
            val skip=feed.offset
            // fetch discards callbacks for screens that have since been closed.
            fetch({ Catalog.list(kind,"",skip) }) { result ->
                loading=false
                result.onSuccess { page ->
                    feed.append(page)
                    if(!feed.finished) (grid.adapter as BaseAdapter).notifyDataSetChanged()
                }.onFailure {
                    failed=true
                    retry.visibility=View.VISIBLE
                }
            }
        }
        retry.setOnClickListener {
            grid.requestFocus()
            retry.visibility=View.GONE
            failed=false
            more()
        }
        grid.setOnScrollListener(object:AbsListView.OnScrollListener {
            override fun onScrollStateChanged(view:AbsListView,state:Int) {}
            override fun onScroll(view:AbsListView,first:Int,visible:Int,total:Int) {
                if(visible>0 && first+visible+12>=total) more()
            }
        })
    }

    private fun providerPage(col:LinearLayout) {
        col.addView(text("Stream add-ons",36).apply { typeface=font },lp().apply {topMargin=d(16)})
        col.addView(text("Add a trusted provider to find streams. It receives your IP and the title or episode ID when you ask for sources. Only use media you have permission to watch.",15,gray,3),lp(700).apply {topMargin=d(6)})
        val note=text("",15,amber,2)
        if(providers==null) {
            val token=screen
            main.postDelayed({if(alive && screen==token) home()},150)
            return
        }
        if(locked) {
            col.addView(text("Unable to unlock your saved links.",16,amber))
            col.addView(button("Reset saved links") { confirm("Remove all saved links?") { persist(emptyList(),note) } })
            col.addView(note)
            return
        }
        var busy=false
        fun add(raw:String) {
            if(busy) return
            val url=runCatching {Catalog.address(raw)}.getOrNull()
            val current=providers.orEmpty()
            if(url==null) {note.text="Use an HTTPS or stremio:// link ending in /manifest.json";return}
            if(current.any {it.url==url}) { note.text="Already installed.";return }
            if(current.size>=6) {note.text="Remove an add-on first. You can keep up to six.";return}
            keyboardOff(col)
            note.text="Checking provider…"
            busy=true
            fetch({ Catalog.addon(url) }) { result ->
                busy=false
                result.onSuccess { item ->
                    confirm("Add ${item.name} from ${Uri.parse(url).host}?","Add provider") {
                        persist(current+item,note)
                    }
                }.onFailure { note.text="Check the link and connection. Use a configured movie or series stream add-on." }
            }
        }
        val row=stack(true)
        val input=edit("https://…/manifest.json",true,::add)
        row.addView(input,lp(0,50,1f))
        row.addView(button("Check link") {add(input.text.toString())})
        col.addView(row,lp(720).apply { topMargin=d(10) })
        col.addView(note)
        val prefs=CaptionPrefs(a)
        fun onlineLabel()="Find missing subtitles online   ·   "+if(prefs.online) "On" else "Off"
        lateinit var online: TextView
        online=button(onlineLabel()) {
            prefs.online=!prefs.online
            online.text=onlineLabel()
        }
        col.addView(online,lp(720,40).apply {topMargin=d(6)})
        col.addView(text("When enabled, OpenSubtitles receives your IP and the movie or episode ID if the preferred track is missing.",14,gray,2),lp(720).apply {topMargin=d(5)})
        val scroll=ScrollView(a)
        val list=stack()
        providers.orEmpty().forEach { item ->
            list.addView(button("${item.name}   ·   ${Uri.parse(item.url).host}      Remove") {
                confirm("Remove ${item.name}?") { persist(providers.orEmpty()-item,note) }
            },lp(720,41).apply {topMargin=d(6)})
        }
        scroll.addView(list)
        col.addView(scroll,lp(-1,0,1f))
        if(providers.isNullOrEmpty()) input.requestFocus()
    }
    private fun confirm(title:String,yes:String="Remove",ok:()->Unit) {
        android.app.AlertDialog.Builder(a).setTitle(title).setPositiveButton(yes) { _,_ -> ok() }
            .setNegativeButton("Cancel",null).show()
    }
    private fun persist(items:List<Addon>,note:TextView) {
        val token=screen
        store.execute {
            val result=runCatching {vault.save(items)}
            main.post {
                if(!alive) return@post
                if(result.isSuccess) {
                    providers=items;locked=false
                    if(screen==token) home()
                } else note.text="Couldn’t save the provider. Check storage and retry."
            }
        }
    }
    private fun saveButton(f:Film):TextView {
        lateinit var b:TextView
        b=button(if(saved.contains(f.id)) "Saved ✓" else "Save") {
            if(saved.contains(f.id)) { saved.edit().remove(f.id).apply();b.text="Save" }
            else {
                val m=org.json.JSONObject().put("id",f.id).put("type",f.kind).put("name",f.name)
                    .put("poster",f.poster).put("background",f.backdrop).put("description",f.plot).put("releaseInfo",f.facts)
                saved.edit().putString(f.id,m.toString()).apply()
                b.text="Saved ✓"
            }
        }
        return b
    }
    private fun split(f:Film,showInfo:Boolean=true,back:()->Unit): LinearLayout {
        val root=render(back)
        val row=stack(true)
        val left=stack()
        val poster=ImageView(a).apply {background=box(surface);clipToOutline=true;scaleType=ImageView.ScaleType.CENTER_CROP}
        image(poster,f.poster)
        left.addView(poster,lp(102,153))
        left.addView(text(f.name,30,Color.WHITE,2).apply {typeface=font},lp().apply{topMargin=d(10)})
        left.addView(text(f.facts,14,amber,2),lp().apply { topMargin=d(6) })
        if(showInfo && f.plot.isNotEmpty()) left.addView(text(f.plot,15,gray,5),lp().apply { topMargin=d(10) })
        if(showInfo) left.addView(text(f.cast,14,Color.WHITE,2),lp().apply {topMargin=d(8)})
        if(f.kind!="file") left.addView(saveButton(f),lp(-2,38).apply {topMargin=d(12)})
        row.addView(left,lp(300,-1).apply {marginEnd=d(32)})
        val right=stack()
        row.addView(right,lp(0,-1,1f))
        root.addView(row,lp(-1,0,1f))
        return right
    }
    private fun details(f:Film) {
        if(f.kind=="movie") { filmPage(f);return }
        val col=split(f,back=::home)
        val label=text("Loading episodes…",20)
        col.addView(label)
        fetch({Catalog.detail(f.kind,f.id)}) { result ->
            val show=result.getOrNull()
            if(show==null || show.episodes.isEmpty()) {
                label.text=if(show==null) "Couldn’t load episodes." else "No released episodes yet."
                col.addView(button("Retry") {details(f)}.apply { post { requestFocus() } })
            } else {
                val last=saved.getString("ep-"+f.id,null)
                val episode=show.episodes.find { show.video(it)==last } ?: show.episodes.first()
                episodes(show,episode)
            }
        }
    }
    private fun filmPage(f:Film) {
        val col=split(f,false,::home)
        col.addView(text("Watch movie",34).apply { typeface=font })
        col.addView(text("Request streams from your installed add-ons.",16,gray,2),lp().apply {topMargin=d(8);bottomMargin=d(18)})
        val next=button("Find streams") { sources(f,null) }
        col.addView(next);next.requestFocus()
        fetch({Catalog.detail(f.kind,f.id)}) { result ->
            (result.getOrNull() ?: f).let { full ->
                val info=text(full.plot,16,gray,8)
                col.addView(info,lp().apply {topMargin=d(24)})
                if(full.cast.isNotBlank()) col.addView(text("Cast   "+full.cast,15,amber,3),lp().apply {topMargin=d(10)})
            }
        }
    }
    private fun rows(col:LinearLayout,items:List<Pair<String,String>>,index:Int=0,click:(Int)->Unit) {
        val list=ListView(a).apply {
            divider=null; dividerHeight=d(6);selector=box(accent); isVerticalScrollBarEnabled=false
            adapter=object:BaseAdapter() {
                override fun getCount()=items.size
                override fun getItem(i:Int)=items[i]
                override fun getItemId(i:Int)=i.toLong()
                override fun getView(i:Int,old:View?,p:ViewGroup):View {
                    val v=old as? LinearLayout ?: stack().apply {
                        setPadding(d(14),d(10),d(14),d(10))
                        addView(text("",16))
                        addView(text("",14,amber),lp().apply {topMargin=d(4)})
                    }
                    (v.getChildAt(0) as TextView).text=items[i].first
                    (v.getChildAt(1) as TextView).text=items[i].second
                    return v
                }
            }
            setOnItemClickListener { _,_,i,_ -> click(i) }
        }
        col.addView(list,lp(-1,0,1f).apply {topMargin=d(10)})
        list.setSelection(index);list.requestFocus()
    }
    private fun fetchSeries(f: Film, ready: (Film) -> Unit) {
        val catalog = if (fixture) "http://127.0.0.1:$fixtureApi" else Catalog.base
        fetch({ Catalog.detail("series", f.id, catalog) }) { result ->
            result.getOrNull()?.let(ready)
        }
    }

    private fun returnToEpisodes(f: Film, current: Episode) {
        restartVideo = null
        // History only stores one episode. Reuse the series loaded for Next
        // and match by number even when the catalog has renamed the episode.
        val known = playbackSeries?.takeIf { it.id == f.id } ?: f.takeIf { it.episodes.size > 1 }
        fun display(show: Film) {
            val match = show.episodes.find { it.season == current.season && it.number == current.number }
            if (match != null) episodes(show, match)
            else episodes(show.copy(episodes = show.episodes + current), current)
        }
        display(known ?: f)
        // Early Back or an offline resume must still present a selectable row.
        // fetch ignores late results once the user leaves this screen.
        if (known == null) fetchSeries(f) { show ->
            playbackSeries = show
            display(show)
        }
    }

    private fun episodes(f:Film,e:Episode) {
        val col=split(f,back=::home)
        val seasons=f.episodes.distinctBy { it.season }
        val eps=f.episodes.filter {it.season==e.season}
        col.addView(button("Season ${e.season}    ▾") {
            val menu=split(f) { episodes(f,e) }
            rows(menu,seasons.map { "Season ${it.season}" to "${f.episodes.count { ep-> ep.season==it.season }} episodes" },
                seasons.indexOfFirst {it.season==e.season}) { episodes(f,seasons[it]) }
        })
        rows(col,eps.map { "${it.number}.   ${it.title}" to "Season ${it.season}    ·    Episode ${it.number}" },eps.indexOf(e)) { sources(f,eps[it]) }
    }

    private fun sources(f:Film,e:Episode?) {
        val video=f.video(e)
        val col=split(f) { if(e==null) filmPage(f) else returnToEpisodes(f,e) }
        val enabled=providers.orEmpty().filter { it.accepts(f.kind,video) }
        if(enabled.isEmpty()) {
            col.addView(text("Connect a stream provider",28))
            col.addView(text("Add a compatible manifest for ${if(e==null) "movies" else "TV shows"} to find streams.",16,gray,3),lp().apply {topMargin=d(12);bottomMargin=d(14)})
            val b=button("Open Add-ons") {tab=4;home()}
            col.addView(b);b.requestFocus()
            return
        }
        val note=text("Finding streams…",20)
        col.addView(note)
        var remaining=enabled.size
        val options=mutableListOf<Option>()
        val failed=mutableListOf<String>()
        val token=screen
        fun finish() {
            if(token==screen && options.isNotEmpty()) {
                results(f,e,options.distinctBy { it.identity }.sortedByDescending { it.rank },failed.size)
            }
        }
        enabled.forEach { addon ->
            fetch({Catalog.options(addon,f.kind,video)}) { r ->
                r.onSuccess {options.addAll(it)}.onFailure { failed.add(addon.name) }
                if(--remaining>0 && options.isNotEmpty() && col.childCount==1) {
                    note.text="Waiting for other providers…"
                    val early=button("Show available streams",action=::finish)
                    col.addView(early)
                    early.requestFocus()
                }
                if(remaining==0) {
                    if(options.isEmpty()) {
                        note.text=if(failed.isEmpty()) "No playable streams found." else "Provider unavailable. Try again."
                        val retry=button("Retry") {sources(f,e)}
                        col.addView(retry);retry.requestFocus()
                    } else finish()
                }
            }
        }
    }
    private fun results(f:Film,e:Episode?,all:List<Option>,failed:Int,small:Boolean=false,quality:String="",index:Int=0,limit:Int=0) {
        val col=split(f) { if(e==null) filmPage(f) else returnToEpisodes(f,e) }
        if (fixture && e != null) android.util.Log.i("ShelfTest", "sources ready=" + f.video(e))
        val title=if(e==null) f.name else "${f.name}   S${e.season} E${e.number}   ·   ${e.title}"
        val choices=all.filter { (quality.isBlank() || it.quality==quality) &&
                (limit==0 || it.gb>0 && it.gb<=limit) }
            .let { if(small) it.sortedBy { s->if(s.gb>0) s.gb else Double.MAX_VALUE } else it }
        col.addView(text(title,21))
        val bar=stack(true)
        val qualities=listOf("")+all.map {it.quality}.filter {it.isNotBlank()}.distinct()
        bar.addView(button(quality.ifBlank {"All qualities"}+"   ▾") {
            val menu=split(f) {results(f,e,all,failed,small,quality,index,limit)}
            rows(menu,qualities.map { (it.ifBlank {"All qualities"}) to "${all.count { opt->it.isEmpty() || opt.quality==it }} sources" },
                qualities.indexOf(quality)) { results(f,e,all,failed,small,qualities[it],limit=limit) }
        })
        val limits=listOf(0,1,2,5,10,20)
        fun sizeLabel(n:Int) = if(n==0) "All sizes" else "Up to $n GB"
        bar.addView(button(sizeLabel(limit)+"   ▾") {
            val menu=split(f) {results(f,e,all,failed,small,quality,index,limit)}
            rows(menu,limits.map { n ->
                val count=all.count { (quality.isBlank() || it.quality==quality) && (n==0 || it.gb>0 && it.gb<=n) }
                sizeLabel(n) to "$count sources"
            },limits.indexOf(limit)) { results(f,e,all,failed,small,quality,limit=limits[it]) }
        })
        bar.addView(button(if(small) "Smallest first" else "Fast start") {results(f,e,all,failed,!small,quality,limit=limit)})
        bar.addView(text("${choices.size} sources"+if(failed>0) " · $failed offline" else "",14,gray).apply {gravity=Gravity.CENTER_VERTICAL},lp(0,-1,1f))
        col.addView(bar,lp(-1,38).apply {topMargin=d(10)})
        if(choices.any { it.link.isEmpty() }) col.addView(text("Selecting a P2P source shares your IP with peers. Only stream content you’re allowed to watch.",14,gray,2),lp().apply {topMargin=d(9)})
        if(choices.isEmpty()) {
            col.addView(text("No matches. Change a filter to see more sources.",16,gray,2),lp().apply {topMargin=d(18)})
            bar.getChildAt(1).requestFocus()
            return
        }
        rows(col,choices.map { opt ->
            val fields=listOfNotNull(opt.quality.ifBlank {null},if(opt.link.isBlank()) "P2P" else "HTTPS",
                if(opt.seeds>0) "${opt.seeds} seeders" else null,if(opt.gb>0) "%.2f GB".format(opt.gb) else null,opt.provider)
            opt.title to fields.joinToString("   ·   ")
        },index) { i ->
            restore={ results(f,e,all,failed,small,quality,i,limit) }
            if(e!=null && !fixture) saved.edit().putString("ep-"+f.id,f.video(e)).apply()
            start(choices[i],f,e)
        }
    }

    // The benchmark build accepts only a loopback test server and a private peer.
    fun probe(api:Int,port:Int) {
        if(BuildConfig.BUILD_TYPE!="benchmark" || api !in 1..65535 || port !in 1..65535) return
        val col=render(::home)
        val note=text("Checking test source…")
        col.addView(note)
        fetch({
            val base="http://127.0.0.1:$api/"
            val addon=Addon(base+"manifest.json",org.json.JSONObject(Catalog.bytes(base+"manifest.json").toString(Charsets.UTF_8)))
            val f=Catalog.detail("series","tt0000001",base.removeSuffix("/"))
            val e=f.episodes.first()
            require(addon.accepts(f.kind,f.video(e)))
            val sources=Catalog.options(addon,f.kind,f.video(e)).filter {it.link.isEmpty()}
            require(sources.size==1 && sources.first().index==1)
            Triple(f,addon,sources)
        }) { result ->
            result.onSuccess { (f,addon,options) ->
                val e=f.episodes.first()
                providers=listOf(addon)
                catalogs["movie" to ""]=CatalogRows(CatalogPage(listOf(f)))
                tab=0
                fixture=true
                fixtureApi=api
                fixturePort=port
                restartVideo=f.video(e)
                results(f,e,options,0)
                android.util.Log.i("ShelfTest","fixture ready")
            }.onFailure { note.text="Test source failed" }
        }
    }
    private var fixtureApi=0
    private var fixturePort=0
    private fun start(opt:Option,f:Film,e:Episode?) {
        if(stopped) return
        val title=if(e==null) f.name else f.name+"   S"+e.season+" E"+e.number+"   ·   "+e.title
        playbackSeries = f.takeIf { e != null && it.episodes.size > 1 }
        // Back exits series playback to its episode picker, independent of
        // how playback started. Keep the source list for the explicit button.
        val chooseSource = restore ?: { sources(f,e) }
        if (e != null) restore = { returnToEpisodes(f,e) }
        val item=Watch(f.copy(episodes=listOfNotNull(e)),e,opt.providerKey,digest(opt.identity),opt.link.isEmpty())
        val restart=restartVideo==item.video
        restartVideo=null
        historyFocus=0
        screen++
        cache.evictAll()
        if(opt.link.isNotBlank()) { play(Uri.parse(opt.link),title,item,false,opt.title,restart);return }
        val col=render(::returnToList)
        col.gravity=Gravity.CENTER
        col.addView(text(title,34).apply {typeface=font;gravity=Gravity.CENTER})
        val note=text("Connecting to peers…",17,amber,2).apply {gravity=Gravity.CENTER}
        col.addView(note,lp(-1,64))
        val back=button("Choose another source") {
            endPeer()
            restore = null
            chooseSource()
        }
        col.addView(back);back.requestFocus()
        val token=screen
        waiting=true
        fun fail(reason:String) {
            endPeer()
            note.text=reason
        }
        fun poll() {
            if(!alive || token!=screen || peer==0L || stopped) return
            val state=Peer.poll(peer)
            when {
                state.startsWith("ready ") -> {
                    waiting=false
                    play(Uri.parse(state.removePrefix("ready ")),title,item,fixture,opt.title,restart)
                }
                state.startsWith("error ") -> fail(state.removePrefix("error "))
                else -> {
                    if(state.startsWith("stats ")) note.text="Finding video   ·   "+state.split(" ")[1]+" peers"
                    main.postDelayed({ poll() },100)
                }
            }
        }
        // The first dlopen and Go runtime initialisation can be slow on older TVs.
        pool.execute {
            val loaded=runCatching { Peer.hashCode() }
            post(token) {
                if(stopped) return@post
                if(loaded.isFailure) fail("This TV couldn’t start the streaming engine.")
                else {
                    peer=Peer.begin(a.cacheDir.absolutePath,opt.hash,opt.index,if(fixture) fixturePort else 0)
                    poll()
                }
            }
        }
    }
    fun findNext(item: Watch, ready: (Film, Episode) -> Unit) {
        val current = item.episode ?: return
        fun resolve(show: Film) {
            val next = show.nextAfter(current)
            if (fixture) android.util.Log.i("ShelfTest", "next available=" + (next?.let { show.video(it) } ?: "none"))
            if (next != null) ready(show, next)
        }
        val known = playbackSeries?.takeIf { it.id == item.film.id }
        if (known != null) return resolve(known)

        // History only stores the saved episode. Refresh the catalog off the
        // playback path. No stream provider is queried until the user asks.
        fetchSeries(item.film) { show ->
            playbackSeries = show
            resolve(show)
        }
    }

    fun nextSources(show: Film, next: Episode) {
        endPeer()
        restore = null
        playbackSeries = null
        restartVideo = null
        sources(show, next)
    }

    fun transfer(): String {
        if(peer==0L) return ""
        val fields=Peer.transfer(peer).split(" ")
        if(fields.size!=3 || fields[0]!="stats") return ""
        val count=fields[1].toIntOrNull() ?: return ""
        return "$count "+(if(count==1) "peer" else "peers")+"   ·   "+fields[2]+" MiB/s"
    }

    private fun endPeer() {
        waiting=false
        if(peer!=0L) Peer.end(peer)
        peer=0
    }
    fun reset() {
        endPeer()
        screen++
        previous=null;restore=null;playbackSeries=null;fixture=false;fixturePort=0
    }
    fun back():Boolean {
        val go=previous ?: return false
        go()
        return true
    }
    fun returnToList():Boolean {
        val go=restore ?: return false
        endPeer()
        restore=null
        go()
        return true
    }
    fun resume() { stopped=false }
    fun stop():Boolean {
        stopped=true
        if(peer==0L && !waiting) return false
        return returnToList()
    }
    fun close() {
        alive=false;reset()
        main.removeCallbacksAndMessages(null)
        art.shutdownNow();pool.shutdownNow();store.shutdown()
        cache.evictAll()
    }
}
