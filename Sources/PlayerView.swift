import SwiftUI
import UniformTypeIdentifiers

private struct Video: NSViewRepresentable {
    let surface: ShelfSurface
    func makeNSView(context: Context) -> ShelfSurface { surface }
    func updateNSView(_ view: ShelfSurface, context: Context) {}
}

private func timecode(_ value: Double) -> String {
    let t = max(0,Int(value))
    return t >= 3600 ? String(format:"%d:%02d:%02d",t/3600,t/60%60,t%60) : String(format:"%d:%02d",t/60,t%60)
}

private struct Timeline: View {
    @ObservedObject var player: PlayerSession
    @State private var preview: Double?
    @State private var dragging = false
    var body: some View {
        HStack(spacing:14) {
            Text(timecode(player.position))
            GeometryReader { proxy in
                let width = max(1,proxy.size.width)
                let total = max(1,player.duration)
                let x = min(1,max(0,player.position/total))*width
                ZStack(alignment:.leading) {
                    Capsule().fill(.white.opacity(0.22)).frame(height:4)
                    ForEach(player.ranges.indices,id:\.self) { i in
                        let range = player.ranges[i]
                        let left = min(1,range.lowerBound/total)*width
                        Capsule().fill(.white.opacity(0.38))
                            .frame(width:max(0,min(1,range.upperBound/total)*width-left),height:4).offset(x:left)
                    }
                    Capsule().fill(amber).frame(width:x,height:4)
                    Circle().fill(.white).frame(width:12,height:12).offset(x:x-6)
                    if let preview {
                        Text(timecode(preview*player.duration)).fixedSize()
                            .padding(.horizontal,9).padding(.vertical,5).background(.black.opacity(0.82),in:Capsule())
                            .position(x:min(width-25,max(25,width*preview)),y:-13)
                    }
                }
                .frame(width:width,height:28,alignment:.leading).contentShape(Rectangle())
                .onContinuousHover { phase in
                    guard !dragging else { return }
                    if case .active(let p) = phase { preview = min(1,max(0,p.x/width)) }
                    else { preview = nil }
                }
                .gesture(DragGesture(minimumDistance:0).onChanged {
                    dragging = true
                    preview = min(1,max(0,$0.location.x/width))
                }.onEnded {
                    player.seek(min(1,max(0,$0.location.x/width))*player.duration)
                    preview = nil
                    dragging = false
                })
                .accessibilityElement().accessibilityLabel("Playback position")
                .accessibilityValue(timecode(player.position))
                .accessibilityAdjustableAction { player.seek($0 == .increment ? 15 : -15,relative:true) }
            }.frame(height:28).disabled(player.duration <= 0)
            Text(timecode(player.duration))
        }.font(.system(size:13,weight:.medium)).monospacedDigit()
    }
}

private struct CaptionPanel: View {
    @ObservedObject var player: PlayerSession
    let dismiss: () -> Void
    let openFile: () -> Void
    private let swatches: [(String,String,Color)] = [
        ("White","#FFFFFF",.white), ("Ivory","#FFE9BA",Color(red:1,green:0.91,blue:0.73)),
        ("Yellow","#FFFF00",.yellow), ("Cyan","#00FFFF",Color(red:0,green:1,blue:1)), ("Green","#99FF99",Color(red:0.6,green:1,blue:0.6))
    ]

    private func stepper(_ label: String, text: String, change: @escaping (Double) -> Void) -> some View {
        HStack {
            Text(label)
            Spacer()
            Button { change(-0.1) } label: { Image(systemName:"minus").frame(width:26,height:24) }
                .accessibilityLabel("Decrease \(label)")
            Button(text) { change(0) }.monospacedDigit().frame(width:65).help("Reset \(label.lowercased())")
            Button { change(0.1) } label: { Image(systemName:"plus").frame(width:26,height:24) }
                .accessibilityLabel("Increase \(label)")
        }
    }

    var body: some View {
        VStack(spacing:10) {
            HStack {
                Text("Subtitles").font(.headline)
                Spacer()
                Button { openFile() } label: { Image(systemName:"folder").frame(width:26,height:22) }.help("Open subtitles…")
                Button { dismiss() } label: { Image(systemName:"xmark").frame(width:22,height:22) }.help("Close subtitles")
            }
            HStack {
                Text("Auto-load")
                Spacer()
                DetailMenu(title:"Preferred subtitles",selection:Binding(get:{ player.captionLanguage },set:player.setCaptionLanguage),
                    options:CaptionLanguage.allCases.map { ($0,$0.label) }).frame(width:150)
            }
            DetailMenu(title:"Subtitle track",selection:Binding(get:{ player.sid },set:player.chooseSubtitle),
                options:[(0,"Off")] + player.subtitles.map { ($0.id,$0.name) })
            if player.canSearch {
                HStack {
                    Text(player.captionNote.isEmpty ? "OpenSubtitles" : player.captionNote).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    if player.findingCaptions {
                        Button("Cancel") { player.chooseSubtitle(player.sid) }
                    } else if player.captionNote != "One match" {
                        Button(player.captionNote.hasPrefix("Match ") ? "Try another" : "Find online",action:player.findCaptions)
                    }
                }.foregroundStyle(amber)
            }
            HStack {
                Text("Auto sync")
                Spacer()
                Text(player.sync).foregroundStyle(.secondary)
                Toggle("Auto sync",isOn:Binding(get:{ player.autoSync },set:player.setAuto))
                    .toggleStyle(.switch).controlSize(.small).labelsHidden().tint(amber)
            }
            Divider()
            stepper("Delay",text:String(format:"%+.1f s",player.delay)) {
                player.adjustDelay($0 == 0 ? 0 : (10*(player.delay+$0)).rounded()/10)
            }
            stepper("Size",text:"\(Int((player.scale*100).rounded()))%") {
                player.set("sub-scale",String($0 == 0 ? 1 : min(2,max(0.5,player.scale+$0))))
            }
            HStack(spacing:12) {
                Text("Colour")
                Spacer()
                ForEach(swatches,id:\.0) { name,hex,colour in
                    Button {
                        player.set("sub-ass-override","force")
                        player.set("sub-color",hex)
                    } label: {
                        Circle().fill(colour).frame(width:16,height:16)
                            .overlay { if player.color.hasSuffix(hex.dropFirst()) { Circle().stroke(.white,lineWidth:1).padding(-3) } }
                    }.accessibilityLabel(name).help(name)
                }
            }.padding(.vertical,4)
        }.buttonStyle(.plain).padding(16).frame(width:282)
            .background(.black.opacity(0.89),in:RoundedRectangle(cornerRadius:16))
            .overlay(RoundedRectangle(cornerRadius:16).stroke(.white.opacity(0.15)))
            .environment(\.colorScheme,.dark)
    }
}

struct PlayerView: View {
    @ObservedObject var player: PlayerSession
    @AppStorage(PieceCache.preference) private var keepBuffer = true
    @AppStorage(PlayerSession.sleepKey) private var sleepOnPause = true
    var providers: [StreamAddon] = []
    @State private var episodes: [Episode] = []
    @State private var loadAttempt = 0
    @State private var loadFailed = false
    @State private var drawer = false
    @State private var picked: Episode?
    private var isEpisode: Bool { player.movie.kind == "series" && player.movie.episode != nil }
    private var next: Episode? { player.movie.nextEpisode(in:episodes) }

    private func browse(_ episode: Episode? = nil) {
        volumeOpen = false
        cc = false
        picked = episode
        withAnimation(.easeOut(duration:0.18)) { drawer = true }
    }
    private func dismissDrawer() {
        withAnimation(.easeOut(duration:0.16)) { drawer = false }
        reveal()
    }
    @State private var cc = false
    @State private var volumeOpen = false
    @State private var visible = true
    @State private var hide: Task<Void,Never>?
    @State private var keys: Any?
    private var window: NSWindow? { player.surface?.window }
    private func reveal() {
        if player.paused { player.activity() }
        visible = true
        hide?.cancel()
        hide = Task {
            try? await Task.sleep(for:.seconds(2.6))
            if !Task.isCancelled { withAnimation(.easeOut(duration:0.18)) { visible = false } }
        }
    }
    private func back() {
        if drawer {
            if picked != nil { picked = nil } else { dismissDrawer() }
        } else if volumeOpen { volumeOpen = false; reveal() }
        else if cc { cc = false; reveal() }
        else if window?.styleMask.contains(.fullScreen) == true { window?.toggleFullScreen(nil) }
        else { player.finish(nil) }
    }
    private func openFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["srt","vtt","ass","ssa","sup","sub"].compactMap { UTType(filenameExtension:$0) }
        panel.begin { result in
            if result == .OK, let url = panel.url { player.addSubtitle(url) }
        }
    }
    func handle(_ event: NSEvent) -> NSEvent? {
        guard event.window === window, event.modifierFlags.intersection([.command,.control,.option]).isEmpty else { return event }
        switch event.keyCode {
        case 53: back()
        case 49: if !event.isARepeat { player.togglePause() }
        case 123,124: player.seek(event.keyCode == 123 ? -5 : 5,relative:true)
        case 125,126:
            if player.muted { player.set("mute","no") }
            player.surface?.send(["add","volume",event.keyCode == 125 ? "-5" : "5"])
        default:
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "j": player.seek(-10,relative:true)
            case "l": player.seek(10,relative:true)
            case "k": if !event.isARepeat { player.togglePause() }
            case let digit? where digit.count == 1 && digit.first?.isNumber == true:
                if let n = Int(digit), player.duration > 0 { player.seek(player.duration * Double(n) / 10) }
            case "f": window?.toggleFullScreen(nil)
            case "q": player.finish(nil)
            case "n": if !event.isARepeat, let next { browse(next) }
            case "e": if !event.isARepeat && isEpisode { if drawer { dismissDrawer() } else { browse() } }
            case "c": if drawer { dismissDrawer() }; volumeOpen = false; cc.toggle()
            case "m": if !event.isARepeat { player.surface?.send(["cycle","mute"]) }
            default: return event
            }
        }
        reveal()
        return nil
    }
    @ViewBuilder private var extras: some View {
        if !player.audio.isEmpty {
            Menu("Audio track") {
                ForEach(player.audio) { track in
                    Button((track.id == player.aid ? "✓  " : "") + track.name) { player.set("aid",String(track.id)) }
                }
            }
        }
        Menu("Playback speed") {
            ForEach([0.5,0.75,1,1.25,1.5,1.75,2],id:\.self) { rate in
                Button((rate == player.speed ? "✓  " : "") + "\(rate.formatted())×") { player.set("speed",String(rate)) }
            }
        }
        Menu("Volume · \(Int(player.volume))%") {
            Button(player.muted ? "Unmute" : "Mute") { player.surface?.send(["cycle","mute"]) }
            ForEach([25,50,75,100,125,150],id:\.self) { volume in
                Button("\(volume)%") { adjustVolume(Double(volume)) }
            }
        }
        if !player.chapters.isEmpty {
            Menu("Chapters") {
                ForEach(player.chapters.indices,id:\.self) { i in
                    Button(player.chapters[i].0) { player.seek(player.chapters[i].1) }
                }
            }
        }
        Toggle("Sleep after 15 minutes paused",isOn:$sleepOnPause)
        Toggle("Keep last stream buffered for 24 hours",isOn:$keepBuffer)
        Button("Open subtitles…",action:openFile)
        Divider()
        Button("Close video") { player.finish(nil) }
    }
    private func icon(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action:action) {
            Image(systemName:symbol).font(.system(size:21,weight:.medium))
                .frame(width:40,height:40).contentShape(Rectangle())
        }.buttonStyle(.plain).help(label).accessibilityLabel(label)
    }
    private func adjustVolume(_ value: Double) {
        player.set("volume",String(min(150,max(0,value.rounded()))))
        if player.muted { player.set("mute","no") }
        reveal()
    }
    private var speaker: String {
        if player.muted || player.volume == 0 { return "speaker.slash.fill" }
        if player.volume <= 33 { return "speaker.wave.1.fill" }
        return player.volume <= 66 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
    }
    private var volumePanel: some View {
        HStack(spacing:10) {
            icon(speaker,player.muted ? "Unmute" : "Mute") {
                player.surface?.send(["cycle","mute"])
                reveal()
            }
            Slider(value:Binding(get:{ player.volume },set:adjustVolume),in:0...150,step:1)
                .tint(amber).frame(width:146).accessibilityLabel("Playback volume")
                .accessibilityValue("\(Int(player.volume)) percent")
            Button("\(Int(player.volume))%") { adjustVolume(100) }
                .monospacedDigit().frame(width:46).buttonStyle(.plain)
                .foregroundStyle(player.volume > 100 ? amber : Color.white)
                .help("Reset to 100%").accessibilityLabel("Reset to 100 percent")
        }
        .padding(.horizontal,12).padding(.vertical,6)
        .background(.black.opacity(0.9),in:RoundedRectangle(cornerRadius:14))
        .overlay(RoundedRectangle(cornerRadius:14).stroke(.white.opacity(0.15)))
    }
    private var controls: some View {
        VStack(spacing:0) {
            HStack(spacing:10) {
                icon("chevron.left","Close video") { player.finish(nil) }
                Text(player.movie.playbackTitle).font(.headline).lineLimit(1)
                Spacer()
                Text(player.stats).monospacedDigit().foregroundStyle(.secondary)
            }.padding(.top,30).padding(.horizontal,20).padding(.bottom,38)
                .background(LinearGradient(colors:[.black.opacity(0.8),.clear],startPoint:.top,endPoint:.bottom))
            Spacer()
            VStack(spacing:4) {
                Timeline(player:player)
                HStack(spacing:8) {
                    icon("gobackward.15","Back 15 seconds") { player.seek(-15,relative:true) }
                    icon(player.paused ? "play.fill" : "pause.fill",player.paused ? "Play" : "Pause",player.togglePause)
                    icon("goforward.15","Forward 15 seconds") { player.seek(15,relative:true) }
                    if let next {
                        icon("forward.end.fill","Next episode · " + player.movie.selecting(next).episodeTag + " (N)") { browse(next) }
                    }
                    Spacer()
                    icon(speaker,"Volume · \(Int(player.volume))%") {
                        cc = false; volumeOpen.toggle(); reveal()
                    }.foregroundStyle(volumeOpen ? amber : Color.white)
                    icon("captions.bubble\(cc ? ".fill" : "")","Subtitles") { volumeOpen = false; cc.toggle(); reveal() }
                        .foregroundStyle(cc ? amber : Color.white)
                    icon(window?.styleMask.contains(.fullScreen) == true ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right","Full screen") { window?.toggleFullScreen(nil) }
                }
            }.padding(.horizontal,26).padding(.bottom,16).padding(.top,42)
                .background(LinearGradient(colors:[.clear,.black.opacity(0.86)],startPoint:.top,endPoint:.bottom))
                .overlay(alignment:.bottomTrailing) {
                    if volumeOpen {
                        volumePanel.padding(.trailing,26).padding(.bottom,94)
                    } else if cc {
                        CaptionPanel(player:player,dismiss:{ cc = false; reveal() },openFile:openFile)
                            .padding(.trailing,26).padding(.bottom,94)
                    }
                }
        }
    }
    var body: some View {
        ZStack {
            Color.black
            if let surface = player.surface { Video(surface:surface).allowsHitTesting(false) }
            if let still = player.still { StillFrame(image:still).allowsHitTesting(false) }
            Color.clear.contentShape(Rectangle())
                .onTapGesture(count:2) { window?.toggleFullScreen(nil) }
                .onTapGesture { if volumeOpen { volumeOpen = false } else { player.togglePause() }; reveal() }
                .contextMenu { extras }
            if !player.status.isEmpty {
                VStack(spacing:10) {
                    ProgressView().controlSize(.small)
                    Text(player.status)
                }.padding(18).background(.black.opacity(0.65),in:RoundedRectangle(cornerRadius:14))
                    .allowsHitTesting(false)
            }
            if drawer {
                Color.clear.contentShape(Rectangle()).onTapGesture(perform:dismissDrawer)
                GeometryReader { geo in
                    EpisodeDrawer(movie:player.movie,episodes:episodes,providers:providers,
                                  failed:loadFailed,picked:$picked,retry:{ loadAttempt += 1 },close:dismissDrawer)
                        .frame(width:min(geo.size.width,max(336,min(396,geo.size.width * 0.38))))
                        .frame(maxWidth:.infinity,alignment:.trailing)
                }.transition(.move(edge:.trailing))
            } else if visible || volumeOpen || cc || player.paused || !player.status.isEmpty {
                controls
                if isEpisode && !cc && !volumeOpen {
                    Button { browse() } label: {
                        Image(systemName:"chevron.left").font(.system(size:18,weight:.semibold))
                            .frame(width:36,height:76)
                            .background(.black.opacity(0.68),in:UnevenRoundedRectangle(topLeadingRadius:36,bottomLeadingRadius:36))
                    }.buttonStyle(.plain).help("Episodes (E)").accessibilityLabel("Episodes")
                        .frame(maxWidth:.infinity,alignment:.trailing)
                }
            }
        }
        .foregroundStyle(.white).preferredColorScheme(.dark)
        .onContinuousHover { if case .active = $0 { reveal() } }
        .onDrop(of:[UTType.fileURL],isTargeted:nil) { items in
            guard let item = items.first else { return false }
            item.loadDataRepresentation(forTypeIdentifier:UTType.fileURL.identifier) { data,_ in
                guard let data, let url = URL(dataRepresentation:data,relativeTo:nil) else { return }
                Task { @MainActor in player.addSubtitle(url) }
            }
            return true
        }
        .task(id:loadAttempt) {
            guard isEpisode else { return }
            loadFailed = false
            do {
                let items = try await API.episodes(player.movie.id,fresh:loadAttempt > 0)
                guard !Task.isCancelled else { return }
                episodes = items
                loadFailed = items.isEmpty
            } catch { if !Task.isCancelled { loadFailed = true } }
        }
        .onChange(of:sleepOnPause) { player.activity() }
        .onChange(of:player.paused) { reveal() }
        .onChange(of:player.status) { reveal() }
        .onAppear {
            reveal()
            keys = NSEvent.addLocalMonitorForEvents(matching:.keyDown,handler:handle)
        }
        .onDisappear {
            if let keys { NSEvent.removeMonitor(keys); self.keys = nil }
            hide?.cancel()
        }
    }
}

private struct StillFrame: NSViewRepresentable {
    let image: NSImage
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let layer = CALayer()
        layer.backgroundColor = NSColor.black.cgColor
        layer.contentsGravity = .resizeAspect
        layer.contents = image.cgImage(forProposedRect:nil,context:nil,hints:nil)
        view.layer = layer
        view.wantsLayer = true
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
}

struct SleepView: View {
    let player: PlayerSession
    let play, back: () -> Void

    var body: some View {
        ZStack {
            if let still = player.still {
                StillFrame(image:still).allowsHitTesting(false)
            } else { Color.black }
            Button(action:play) {
                VStack(spacing:14) {
                    Image(systemName:"play.fill").font(.system(size:24))
                        .frame(width:64,height:64).foregroundStyle(ink).background(amber,in:Circle())
                    Text(player.movie.playbackTitle).font(.title2.bold()).lineLimit(2)
                    Text("Resume at " + timecode(player.position)).monospacedDigit()
                }.padding(22).background(.black.opacity(0.7),in:RoundedRectangle(cornerRadius:20)).frame(maxWidth:.infinity,maxHeight:.infinity).contentShape(Rectangle())
            }.buttonStyle(.plain).keyboardShortcut(.space,modifiers:[])
            Button(action:back) {
                Image(systemName:"chevron.left").font(.title2).frame(width:44,height:44)
            }.buttonStyle(.plain).accessibilityLabel("Close video").keyboardShortcut(.cancelAction)
                .padding(.top,24).padding(.leading,12).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        }.foregroundStyle(.white)
        .focusable().focusEffectDisabled()
        .onKeyPress("k") { play(); return .handled }
        .onKeyPress("q") { back(); return .handled }
    }
}
