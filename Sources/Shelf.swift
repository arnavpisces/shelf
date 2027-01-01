import SwiftUI

#if !CAPTURE
@main struct Shelf: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var library = Library()
    @StateObject private var playback = Playback()
    var body: some Scene {
        Window("Shelf",id:"main") {
            Home().environmentObject(library).environmentObject(playback)
                .preferredColorScheme(.dark)
        }.windowStyle(.hiddenTitleBar).defaultSize(width:1120,height:790)
    }
}
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
    }
}

#endif

struct Home: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var playback: Playback
    #if CAPTURE
    var sampleTitles: [Movie] = []
    #endif
    @AppStorage(PieceCache.preference) private var keepBuffer = true
    @State private var query = ""
    @State private var saved = false
    @State private var results: [Movie] = []
    @State private var loading = false
    @State private var error: String?
    @State private var selected: Movie?
    @State private var resuming: String?
    @State private var offer: ResumeOffer?
    @State private var restartID: String?
    @State private var resumeTask: Task<Void,Never>?
    @State private var settings = false
    @AppStorage("setup.dismissed") private var dismissedSetup = false
    #if CAPTURE
    @StateObject private var addons = AddonStore(file:URL(fileURLWithPath:".build/preview-addons.json"))
    #else
    @StateObject private var addons = AddonStore()
    #endif
    @State private var refresh = 0
    @FocusState private var focused: Bool
    var search: String { query.trimmingCharacters(in:.whitespacesAndNewlines) }
    @AppStorage("discover.kind") private var kind = "movie"
    @AppStorage("discover.global") private var weight = 0.5
    @AppStorage("discover.region") private var overrideRegion = ""
    @State private var shuffle = 0
    @State private var pages: [Feed:[Movie]] = [:]
    @State private var ranking = Recommendations()
    @State private var fetching = false
    @State private var grid = DiscoveryGrid()
    @State private var nearEnd = false
    private var nextPage: [Feed:Int]? {
        #if CAPTURE
        return nil
        #else
        guard nearEnd, !saved, search.isEmpty, !fetching, selected == nil, !settings,
              !grid.items.isEmpty, !grid.offsets.isEmpty, !grid.retry, !grid.sparse else { return nil }
        return grid.offsets
        #endif
    }
    var systemRegion: String { Locale.current.region?.identifier ?? "US" }
    var region: String { overrideRegion.isEmpty ? systemRegion : overrideRegion }
    var regionName: String { Recommendations.name(region) }
    var series: Bool { kind == "series" }
    var section: String { series ? "TV Shows" : "Movies" }
    var discoveries: some View {
        HStack(spacing:13) {
            HStack(spacing:2) {
                ForEach(["movie","series"],id:\.self) { item in
                    let current = kind == item
                    Button { kind = item } label: {
                        Text(item == "movie" ? "Movies" : "TV Shows")
                            .font(.system(size:13,weight:.semibold))
                            .foregroundStyle(current ? amber : muted)
                            .frame(width:96,height:28)
                            .background(current ? amber.opacity(0.14) : .clear,in:Capsule())
                            .contentShape(Capsule())
                    }.buttonStyle(.plain).accessibilityAddTraits(current ? .isSelected : [])
                }
            }.padding(3).background(.white.opacity(0.055),in:Capsule())
            Spacer()
            if search.isEmpty && !saved {
                Menu {
                    Picker("Region",selection:$overrideRegion) {
                        Text("Mac region (\(Recommendations.name(systemRegion)))").tag("")
                        ForEach(Recommendations.regions.keys.sorted(by:{ Recommendations.name($0) < Recommendations.name($1) }),id:\.self) {
                            Text(Recommendations.name($0)).tag($0)
                        }
                    }
                } label: {
                    HStack(spacing:5) {
                        Image(systemName:"location.fill").font(.caption).foregroundStyle(amber)
                        Text(regionName).lineLimit(1)
                    }
                }.menuStyle(.borderlessButton).menuIndicator(.visible).fixedSize()
                    .help("Local recommendations use your Mac’s region. Choose another region here.")
                Divider().frame(height:15)
                Button("Local") { weight = 0 }.buttonStyle(.plain).foregroundStyle(weight <= 0.5 ? .white : muted)
                Slider(value:$weight,in:0...1,step:0.1) { Text("Global share") }
                    .labelsHidden().tint(amber).frame(width:132).controlSize(.small)
                    .help("\(Int(((1-weight)*100).rounded()))% local · \(Int((weight*100).rounded()))% global")
                Button("Global") { weight = 1 }.buttonStyle(.plain).foregroundStyle(weight >= 0.5 ? .white : muted)
                Button { shuffle += 1; rerank() } label: {
                    Image(systemName:"shuffle").font(.system(size:14,weight:.medium)).frame(width:30,height:26)
                }.buttonStyle(.plain).help("Shuffle recommendations")
            }
        }.font(.system(size:13,weight:.medium)).padding(.horizontal,30).padding(.bottom,16)
    }
    func rerank() {
        #if !CAPTURE
        ranking = Recommendations(pages:pages,region:region,saved:library.saved,recent:library.recent.map(\.movie),shuffle:shuffle)
        #endif
        grid = DiscoveryGrid(day:grid.day,pages:pages,picks:ranking.mix(weight))
    }

    private func loadMore(_ offsets: [Feed:Int]?) async {
        guard let offsets else { return }
        // Let layout settle after an append before starting another request.
        try? await Task.sleep(for:.milliseconds(90))
        guard !Task.isCancelled, nextPage == offsets else { return }
        let batch = await DiscoveryGrid.fetch(kind,offsets:offsets,day:grid.day)
        guard !Task.isCancelled, nextPage == offsets else { return }
        grid.append(batch,region:region,weight:weight,saved:library.saved,
                    recent:library.recent.map(\.movie),shuffle:shuffle)
    }
    func discover() async {
        #if CAPTURE
        ranking.global = sampleTitles
        ranking.local = sampleTitles
        rerank()
        return
        #else
        pages = [:]
        grid = DiscoveryGrid()
        let day = grid.day
        ranking = Recommendations()
        fetching = true
        await withTaskGroup(of:(Feed,[Movie]).self) { tasks in
            for feed in Feed.allCases where feed != .india || region == "IN" {
                let type = kind
                tasks.addTask { (feed, (try? await feed.load(type,day:day)) ?? []) }
            }
            for await (feed,items) in tasks {
                if Task.isCancelled { return }
                pages[feed] = items
                rerank()
            }
        }
        if !Task.isCancelled { fetching = false }
        #endif
    }
    func tab(_ name: String, _ isSaved: Bool) -> some View {
        Button {
            saved = isSaved; query = ""; focused = false
        } label: {
            Text(name).font(.system(size:14,weight:.semibold))
                .foregroundStyle(saved == isSaved && search.isEmpty ? .white : muted)
                .padding(.vertical,9).padding(.horizontal,13)
                .background(.white.opacity(saved == isSaved && search.isEmpty ? 0.1 : 0),in:Capsule())
        }.buttonStyle(.plain)
    }
    var header: some View {
        HStack(spacing:12) {
            HStack(spacing:7) {
                Image(systemName:"play.square.stack.fill").font(.system(size:24)).foregroundStyle(amber)
                Text("Shelf").font(.custom("InstrumentSerif-Regular",size:32))
            }.padding(.trailing,18)
            tab("Discover",false)
            tab("Saved",true)
            Spacer()
            HStack(spacing:8) {
                Button { focused = true } label: { Image(systemName:"magnifyingglass") }
                    .buttonStyle(.plain).keyboardShortcut("f",modifiers:.command)
                TextField(series ? "TV show or IMDb ID" : "Movie title or IMDb ID",text:$query).focused($focused).textFieldStyle(.plain)
                    .onExitCommand { query = ""; focused = false }
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName:"xmark.circle.fill") }.buttonStyle(.plain)
                } else { Text("⌘F").font(.caption).foregroundStyle(muted) }
            }.padding(.horizontal,13).frame(width:260,height:36)
                .background(.white.opacity(0.075),in:Capsule())
                .overlay(Capsule().stroke(focused ? amber : .white.opacity(0.075)))
            Button { settings = true } label: {
                Label("Add-ons",systemImage:"puzzlepiece.extension").font(.system(size:13,weight:.medium))
                    .padding(.horizontal,10).frame(height:36).contentShape(Rectangle())
            }
                .buttonStyle(.plain).help("Manage add-ons and subtitles").keyboardShortcut(",",modifiers:.command)
        }.padding(.horizontal,30).padding(.top,6).padding(.bottom,18)
    }
    private func cancelResume() {
        if resuming != nil { playback.discardPrepared(); StartupTiming.end() }
        resumeTask?.cancel()
        resumeTask = nil
        resuming = nil
        offer = nil
    }

    private func playRecent(_ entry: Entry, fromStart: Bool) {
        cancelResume()
        StartupTiming.begin()
        let providers = addons.items
        resuming = entry.id
        if let source = entry.source, source.peer,
           providers.contains(where:{ $0.id == source.provider && $0.accepts(entry.movie.kind,entry.movie.streamID) }) {
            playback.prepare(resuming:entry)
        }
        resumeTask = Task {
            guard let result = try? await ResumeLookup.resolve(entry,providers:providers),
                  !Task.isCancelled else { return }
            resuming = nil
            resumeTask = nil
            guard playback.session == nil, selected == nil, !settings, providers == addons.items,
                  library.recent.contains(where:{ $0.movie.streamID == entry.movie.streamID }) else { return }
            if case .exact(let match) = result {
                playback.start(entry.movie,match,!fromStart,library)
            } else {
                playback.discardPrepared()
                StartupTiming.end()
                offer = ResumeOffer(entry:entry,fromStart:fromStart,result:result)
            }
        }
    }

    private func confirm(_ choice: ResumeOffer) {
        guard offer?.entry.movie.streamID == choice.entry.movie.streamID else { return }
        cancelResume()
        guard case .suggest(let stream) = choice.result else { settings = true; return }
        let movie = choice.entry.movie
        guard playback.session == nil, selected == nil, !settings,
              library.recent.contains(where:{ $0.movie.streamID == movie.streamID }),
              addons.items.contains(where:{ $0.id == stream.addonID && $0.accepts(movie.kind,movie.streamID) })
        else { return }
        playback.start(movie,stream,!choice.fromStart,library)
    }

    private var recentRow: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Recently Watched").font(.system(size:21,weight:.bold))
            ScrollView(.horizontal,showsIndicators:false) {
                LazyHStack(spacing:14) {
                    ForEach(library.recent) { entry in
                        RecentCard(entry:entry,busy:resuming == entry.id,
                            offer:offer?.entry.id == entry.id ? offer : nil, confirm:confirm,
                            play:{ start in playRecent(entry,fromStart:start) },
                            cancel:cancelResume,
                            details:{
                                restartID = offer?.entry.id == entry.id && offer?.fromStart == true ? entry.movie.streamID : nil
                                cancelResume()
                                selected = entry.movie
                            },
                            remove:{
                                cancelResume()
                                library.recent.removeAll { $0.id == entry.id }
                            })
                    }
                }
            }.frame(height:116)
        }
    }

    func shelf(_ title: String, _ items: [Movie], skipFeature: Bool = false) -> some View {
        VStack(alignment:.leading,spacing:16) {
            Text(title).font(.system(size:21,weight:.bold))
            LazyVGrid(columns:[GridItem(.adaptive(minimum:148,maximum:218),spacing:18)],spacing:24) {
                ForEach(items.dropFirst(skipFeature ? 1 : 0)) { movie in
                    Poster(movie:movie) { selected = movie }
                }
            }
        }
    }
    func empty(_ message: String, _ icon: String) -> some View {
        VStack(spacing:14) {
            Image(systemName:icon).font(.largeTitle).foregroundStyle(amber)
            Text(message).font(.title3)
            if error != nil || (!saved && search.isEmpty) { Button("Retry") { refresh += 1 }.buttonStyle(Pill()) }
        }.frame(maxWidth:.infinity,minHeight:325)
    }
    @ViewBuilder var page: some View {
        if saved && search.isEmpty {
            let recent = library.recent.filter { !$0.finished }.map(\.movie).filter { $0.kind == kind }
            let bookmarks = library.saved.filter { $0.kind == kind }
            if !recent.isEmpty { shelf("Continue watching",recent) }
            if !bookmarks.isEmpty { shelf("Saved \(section)",bookmarks) }
            if recent.isEmpty && bookmarks.isEmpty { empty("Save \(section.lowercased()) to find them here.","bookmark") }
        } else if !search.isEmpty {
            if loading { ProgressView().frame(maxWidth:.infinity,minHeight:325) }
            else if let error { empty(error,"wifi.exclamationmark") }
            else if results.isEmpty { empty("No \(section.lowercased()) found. Try an IMDb ID.","magnifyingglass") }
            else { shelf("Results for “\(search)”",results) }
        } else {
            if !library.recent.isEmpty { recentRow }
            let picks = grid.items
            if let feature = picks.first {
                Feature(movie:feature) { selected = feature }
                if !fetching && weight < 1 && ranking.local.isEmpty {
                    Text("No local picks for \(regionName) right now. Showing global picks.").foregroundStyle(muted)
                } else if !fetching && weight > 0 && ranking.global.isEmpty {
                    Text("Global picks are unavailable. Showing local picks.").foregroundStyle(muted)
                }
                if picks.count > 1 {
                    shelf(weight == 0 ? "Local picks · \(regionName)" : weight == 1 ? "Around the world" : "\(section) for you",picks,skipFeature:true)
                }
                #if !CAPTURE
                if !fetching && !grid.offsets.isEmpty {
                    HStack {
                        if grid.retry || grid.sparse {
                            Button(grid.retry ? "Couldn’t load more. Retry" : "Look for more titles") { grid.resume() }
                                .buttonStyle(Pill())
                        } else if nextPage != nil {
                            ProgressView().controlSize(.small).accessibilityLabel("Loading more titles")
                        }
                    }.frame(maxWidth:.infinity,minHeight:36)
                }
                #endif
            } else if fetching {
                ProgressView().frame(maxWidth:.infinity,minHeight:325)
            } else {
                empty(weight == 0 ? "No local picks for \(regionName). Try a wider mix." : "No recommendations available.","film")
            }
        }
    }
    private var welcome: some View {
        HStack(spacing:16) {
            Image(systemName:"play.square.stack.fill").font(.system(size:26)).foregroundStyle(amber)
            VStack(alignment:.leading,spacing:4) {
                Text("Welcome to Shelf").font(.headline)
                Text("Browse and save titles now. To watch, connect a stream add-on you trust.")
                    .foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
            }
            Spacer(minLength:0)
            Button("Connect add-on") { settings = true }.buttonStyle(Pill(primary:true))
            Button { dismissedSetup = true } label: {
                Image(systemName:"xmark").padding(6).foregroundStyle(muted)
            }.buttonStyle(.plain).help("Dismiss welcome").accessibilityLabel("Dismiss welcome")
        }.padding(16).background(LinearGradient(colors:[amber.opacity(0.12),.white.opacity(0.04)],
            startPoint:.leading,endPoint:.trailing),in:RoundedRectangle(cornerRadius:14))
    }

    private var catalog: some View {
        VStack(spacing:0) {
            header
            discoveries
            ScrollView {
                VStack(alignment:.leading,spacing:22) {
                    if !dismissedSetup && addons.items.isEmpty && !addons.readError && !saved && search.isEmpty {
                        welcome
                    }
                    page
                }.padding(.horizontal,30).padding(.bottom,30)
            }
            .onScrollGeometryChange(for:Bool.self) { geometry in
                geometry.contentSize.height - geometry.visibleRect.maxY < 760
            } action: { _, close in nearEnd = close }
            .task(id:nextPage) { [nextPage] in await loadMore(nextPage) }
            .id("\(saved)-\(kind)-\(search)-\(region)-\(weight)-\(shuffle)")
        }.frame(minWidth:825,minHeight:620).background(ink.ignoresSafeArea())
    }

    var body: some View {
        ZStack {
            if let player = playback.session {
                PlayerView(player:player,providers:addons.items).id(ObjectIdentifier(player)).ignoresSafeArea()
            } else if let player = playback.sleeping {
                SleepView(player:player,play:playback.resumeSleeping,back:playback.stop)
                    .ignoresSafeArea()
            } else {
                catalog
            }
        }
        .frame(minWidth:825,minHeight:620)
        .onChange(of:playback.session != nil) { _, playing in
            if playing { cancelResume(); Task { await Artwork.shared.trim() } }
        }
        .sheet(item:$selected,onDismiss:{ restartID = nil }) { Details(movie:$0,addons:addons,restartID:restartID) }
        .sheet(isPresented:$settings) { AddonSettings(store:addons) }
        .alert("Playback",isPresented:Binding(get:{playback.error != nil},set:{if !$0 {playback.error = nil}})) {
            Button("OK") { playback.error = nil }
        } message: { Text(playback.error ?? "") }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.willTerminateNotification)) { _ in playback.stop() }
        .task(id:"\(refresh)-\(kind)-\(region)") { await discover() }
        .onChange(of:search) { cancelResume() }
        .onChange(of:saved) { cancelResume() }
        .onChange(of:kind) { cancelResume() }
        .onChange(of:keepBuffer) { if !keepBuffer { playback.clearBuffer() } }
        .onAppear { playback.pruneBuffer(library.recent,addons.items) }
        .onChange(of:addons.items) { cancelResume(); playback.pruneBuffer(library.recent,addons.items) }
        .onChange(of:library.recent.map { $0.finished ? "" : $0.movie.streamID }) {
            playback.pruneBuffer(library.recent,addons.items)
        }
        .onChange(of:settings) { cancelResume() }
        .onChange(of:selected) { cancelResume() }
        .onDisappear { cancelResume() }
        .onChange(of:weight) { rerank() }
        .onChange(of:library.recent.map(\.id)) { rerank() }
        .task(id:"\(refresh):\(kind):\(search)") {
            let q = search
            error = nil
            results = []
            guard !q.isEmpty else { loading = false; return }
            loading = true
            do {
                try await Task.sleep(for:.milliseconds(170))
                let items = try await API.movies(q,kind:kind)
                try Task.checkCancellation()
                results = items
            } catch {
                if Task.isCancelled { return }
                self.error = error.localizedDescription
            }
            loading = false
        }
    }
}
