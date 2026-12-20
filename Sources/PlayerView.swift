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
    @State private var cc = false
    @State private var visible = true
    @State private var hide: Task<Void,Never>?
    @State private var keys: Any?
    private var window: NSWindow? { player.surface.window }
    private func reveal() {
        visible = true
        hide?.cancel()
        hide = Task {
            try? await Task.sleep(for:.seconds(2.6))
            if !Task.isCancelled { withAnimation(.easeOut(duration:0.18)) { visible = false } }
        }
    }
    private func back() {
        if cc { cc = false; reveal() }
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
    private func handle(_ event: NSEvent) -> NSEvent? {
        guard event.window === window, event.modifierFlags.intersection([.command,.control,.option]).isEmpty else { return event }
        switch event.keyCode {
        case 53: back()
        case 49: player.togglePause()
        case 123,124: player.seek(event.keyCode == 123 ? -15 : 15,relative:true)
        case 125,126: player.surface.send(["add","volume",event.keyCode == 125 ? "-5" : "5"])
        default:
            switch event.charactersIgnoringModifiers {
            case "f": window?.toggleFullScreen(nil)
            case "q": player.finish(nil)
            case "c": cc.toggle()
            case "m": player.surface.send(["cycle","mute"])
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
            Button(player.muted ? "Unmute" : "Mute") { player.surface.send(["cycle","mute"]) }
            ForEach([25,50,75,100],id:\.self) { volume in
                Button("\(volume)%") { player.set("volume",String(volume)); player.set("mute","no") }
            }
        }
        if !player.chapters.isEmpty {
            Menu("Chapters") {
                ForEach(player.chapters.indices,id:\.self) { i in
                    Button(player.chapters[i].0) { player.seek(player.chapters[i].1) }
                }
            }
        }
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
                    Spacer()
                    icon("captions.bubble\(cc ? ".fill" : "")","Subtitles") { cc.toggle(); reveal() }
                        .foregroundStyle(cc ? amber : Color.white)
                    icon(window?.styleMask.contains(.fullScreen) == true ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right","Full screen") { window?.toggleFullScreen(nil) }
                }
            }.padding(.horizontal,26).padding(.bottom,16).padding(.top,42)
                .background(LinearGradient(colors:[.clear,.black.opacity(0.86)],startPoint:.top,endPoint:.bottom))
                .overlay(alignment:.bottomTrailing) {
                    if cc {
                        CaptionPanel(player:player,dismiss:{ cc = false; reveal() },openFile:openFile)
                            .padding(.trailing,26).padding(.bottom,94)
                    }
                }
        }
    }
    var body: some View {
        ZStack {
            Color.black
            Video(surface:player.surface).allowsHitTesting(false)
            Color.clear.contentShape(Rectangle())
                .onTapGesture(count:2) { window?.toggleFullScreen(nil) }
                .onTapGesture { player.togglePause(); reveal() }
                .contextMenu { extras }
            if !player.status.isEmpty {
                VStack(spacing:10) {
                    ProgressView().controlSize(.small)
                    Text(player.status)
                }.padding(18).background(.black.opacity(0.65),in:RoundedRectangle(cornerRadius:14))
                    .allowsHitTesting(false)
            }
            if visible || cc || player.paused || !player.status.isEmpty { controls }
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
