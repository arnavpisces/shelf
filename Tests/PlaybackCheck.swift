import SwiftUI

@main @MainActor struct CheckPlayback {
    static var now: Double { ProcessInfo.processInfo.systemUptime }
    static let sample = Movie(id:"local",name:"Shelf",releaseInfo:nil,runtime:nil,imdbRating:nil,
        description:nil,poster:nil,background:nil,genres:nil)
    static let stream = Stream(name:nil,title:nil,description:nil,infoHash:String(repeating:"0",count:40),url:nil,fileIdx:1,addonID:UUID())
    static let playback = Playback(), library = Library()
    static let window = NSWindow(contentRect:NSRect(x:40,y:130,width:960,height:540),
        styleMask:[.titled,.resizable,.closable,.fullSizeContentView],backing:.buffered,defer:false)
    static func wait(_ label: String, seconds: Double = 6, _ condition: () -> Bool) async throws {
        let end = now + seconds
        while !condition() {
            if let error = playback.error { throw Failure(error) }
            if now > end { throw Failure("Timed out waiting for \(label)") }
            try await Task.sleep(for:.milliseconds(10))
        }
    }
    static func show(_ p: PlayerSession) {
        let view = NSHostingView(rootView:PlayerView(player:p).ignoresSafeArea().preferredColorScheme(.dark))
        window.contentView = view
        window.orderFrontRegardless()
        print("window",window.windowNumber)
    }
    static func loaded(_ p: PlayerSession, _ t: Double) async throws {
        try await wait("render and restart") { p.firstFrame != nil && p.restart != nil && p.duration > 0 }
        print("first-render-ms",Int(1000*(p.firstFrame!-t)),"restart-ms",Int(1000*(p.restart!-t)),p.decoder)
        guard p.decoder.hasPrefix("videotoolbox") else { throw Failure("Hardware decoding inactive") }
    }
    static func direct(_ path: String) async throws {
        let t = now
        let mode = ProcessInfo.processInfo.environment["SHELF_CAPTION_TEST"]
        let title = Movie(id:"tt1254207",name:"Test",releaseInfo:nil,runtime:nil,imdbRating:nil,
            description:nil,poster:nil,background:nil,genres:nil)
        UserDefaults.standard.set(mode != "disabled",forKey:CaptionLanguage.onlineKey)
        UserDefaults.standard.set("eng",forKey:CaptionLanguage.key)
        let p = PlayerSession(movie:mode == nil ? sample : title,library:library,resume:false)
        p.finish = { failure in playback.error = failure ?? "Unexpected end" }
        p.start()
        print("setup-ms",Int((now-t)*1000))
        p.set("mute","yes")
        let track = ProcessInfo.processInfo.environment["SHELF_TRACK"]
        if let track { p.set("sid",track); p.set("speed","2") }
        p.address = path
        show(p)
        defer { p.close() }
        try await loaded(p,t)
        if let mode {
            p.set("pause","yes")
            try await wait("pause") { p.paused }
            if mode == "disabled" {
                guard !p.findingCaptions, !p.canSearch, p.sid == 0 else { throw Failure("Disabled lookup") }
            } else if mode == "cancel" {
                p.chooseSubtitle(0)
                try await Task.sleep(for:.seconds(2))
                guard p.sid == 0, !p.findingCaptions, p.subtitles.isEmpty else { throw Failure("Late attachment") }
            } else if mode == "embedded" {
                try await wait("embedded") { p.sid > 0 && p.subtitles.count == 1 }
                guard p.captionNote.isEmpty && !p.findingCaptions else { throw Failure("Unexpected search") }
            } else {
                try await wait("online track",seconds:25) { p.sid > 0 && p.subtitles.contains { $0.name.contains("OpenSubtitles") } }
                p.seek(3)
                try await wait("subtitle cue") { p.hasSubtitleText }
            }
            p.chooseSubtitle(0)
            p.seek(4)
            try await wait("manual off") { p.sid == 0 && p.position >= 3.95 && !p.hasSubtitleText }
            print("Subtitle test passed",mode)
        } else if let shot = ProcessInfo.processInfo.environment["SHELF_SHOT"] {
            p.set("sid","1")
            p.seek(67)
            try await wait("preview seek") { p.position >= 66 }
            guard let key = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:now,
                 windowNumber:window.windowNumber,context:nil,characters:"c",charactersIgnoringModifiers:"c",isARepeat:false,keyCode:8) else { throw Failure("No key") }
            NSApp.postEvent(key,atStart:false)
            try await Task.sleep(for:.milliseconds(550))
            let capture = Process()
            capture.executableURL = URL(fileURLWithPath:"/usr/sbin/screencapture")
            capture.arguments = ["-x","-o","-l",String(window.windowNumber),shot]
            try capture.run()
            capture.waitUntilExit()
            guard capture.terminationStatus == 0 else { throw Failure("Screenshot failed") }
        } else if let track {
            let expected = [1: -1.2, 2: 0.0, 3: 0.8][Int(track)!]!
            try await wait("caption sample",seconds:50) { p.position > 45 }
            print("track",p.sid,"offset",p.delay,p.sync)
            guard p.subtitles.count == 3, p.sid == Int(track), abs(p.delay-expected) < 0.16,
                  p.sync == "Aligned" || p.sync == "Adjusted" else { throw Failure("Unexpected subtitle offset") }
        } else {
            try await wait("frames") { p.position > 0.3 }
            let seek = now
            p.seek(4)
            try await wait("seek") { p.position >= 3.95 && p.restart! > seek }
            print("seek-ms",Int(1000*(p.restart!-seek)))
        }
    }
    static func checkBuffer(_ movie: Movie, _ source: Stream) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let key = PieceCache.key(movie,ResumeSource(source))!
        var alternate = movie
        alternate.episode = 5
        precondition(PieceCache.key(alternate,ResumeSource(source)) != key)
        var other = source
        other.addonID = UUID()
        precondition(PieceCache.key(movie,ResumeSource(other)) != key)
        let folder = root.appendingPathComponent(UUID().uuidString)
        do {
            let cache = try PieceCache(folder:folder)
            cache.retainForResume(key)
            for file in ["info","buffer.db"] {
                try Data([1]).write(to:folder.appendingPathComponent(file))
            }
            guard PieceCache.recover(root:root) == nil else { throw Failure("Concurrent writer") }
            withExtendedLifetime(cache) {}
        }
        do {
            guard let (saved,cache,_) = PieceCache.recover(root:root), saved == key,
                  cache.folder.lastPathComponent == folder.lastPathComponent else { throw Failure("Lost cache") }
        }
        let later = Date().addingTimeInterval(PieceCache.lifetime+1)
        guard PieceCache.recover(root:root,now:later) == nil,
              !FileManager.default.fileExists(atPath:folder.path) else { throw Failure("Expired data retained") }
        print("Resume cache identity, exclusive lease, recovery and expiry passed")
    }

    static func checkResumeLookup() async throws {
        let url = URL(string:"https://example.org/manifest.json")!
        let manifest = Data(#"{"name":"Test","id":"org.example","resources":["stream"],"types":["movie","series"]}"#.utf8)
        let original = try StreamAddon.parse(manifest,at:url,remember:true)
        let second = try StreamAddon.parse(manifest,at:url,remember:true)
        var episode = sample
        episode.type = "series"
        episode.season = 2
        episode.episode = 4
        let chosen = Stream(name:nil,title:"👤 5",description:nil,infoHash:stream.infoHash,url:nil,fileIdx:1,addonID:original.id)
        let fast = Stream(name:nil,title:"👤 150",description:nil,infoHash:stream.infoHash,url:nil,fileIdx:2,addonID:original.id)
        let rows: ResumeLookup.Lookup = { video, kind, provider in
            precondition(video == "local:2:4" && kind == "series" && provider.id == original.id)
            return [fast,chosen]
        }
        try checkBuffer(episode,chosen)
        let old = Entry(movie:episode,position:9,duration:14)
        var recent = old
        recent.source = ResumeSource(chosen)
        let saved = recent
        guard case .exact(let exact) = try await ResumeLookup.resolve(saved,providers:[second,original],load:rows),
              exact.fileIdx == 1 else { throw Failure("Did not prioritize original file") }
        guard case .suggest(let suggestion) = try await ResumeLookup.resolve(old,providers:[original],load:rows),
              suggestion.fileIdx == 2 else { throw Failure("Missing Fast start confirmation") }
        guard case .suggest = try await ResumeLookup.resolve(saved,providers:[original],load:{_,_,_ in [fast]}) else {
            throw Failure("Changed file must require confirmation")
        }
        var disabled = original
        disabled.enabled = false
        guard case .unavailable = try await ResumeLookup.resolve(saved,providers:[disabled],load:{_,_,_ in
            fatalError("Disabled provider queried")
        }) else { throw Failure("Ignored disabled provider") }
        guard case .unavailable = try await ResumeLookup.resolve(old,providers:[original],load:{_,_,_ in
            throw Failure("offline")
        }) else { throw Failure("Missing unavailable state") }
        let task = Task { try await ResumeLookup.resolve(saved,providers:[original],load:rows) }
        task.cancel()
        do { _ = try await task.value; throw Failure("Cancelled resume produced a source") }
        catch is CancellationError {}
        print("Exact episode, fallback, confirmation, disabled provider, errors and cancellation passed")
    }
    static func loopback() async throws {
        try await checkResumeLookup()
        let t = now
        playback.start(sample,stream,false,library)
        guard let p = playback.session else { throw Failure("No playback") }
        show(p)
        try await loaded(p,t)
        try await wait("initial source checkpoint") {
            library.progress(sample)?.source?.matches(stream) == true
        }
        guard let early = Library().progress(sample), (1..<5).contains(early.position),
              early.source?.matches(stream) == true else { throw Failure("Missing early source and position") }
        let view = PlayerView(player:p)
        func key(_ code: UInt16, _ chars: String = "") throws {
            guard let event = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],
                timestamp:0,windowNumber:window.windowNumber,context:nil,characters:chars,
                charactersIgnoringModifiers:chars,isARepeat:false,keyCode:code),
                view.handle(event) == nil else { throw Failure("Shortcut ignored") }
        }
        try key(49," ")
        try await wait("pause") { p.paused }
        p.seek(2)
        try await wait("shortcut origin") { abs(p.position-2)<0.2 }
        try key(124)
        try await wait("right arrow") { abs(p.position-7)<0.2 }
        try key(123)
        try await wait("left arrow") { abs(p.position-2)<0.2 }
        try key(37,"l")
        try await wait("forward") { abs(p.position-12)<0.2 }
        try key(38,"j")
        try await wait("back") { abs(p.position-2)<0.2 }
        p.set("volume","100")
        try await wait("normal volume") { p.volume == 100 }
        try key(126)
        try await wait("up arrow") { p.volume == 105 }
        try key(125)
        try await wait("down arrow") { p.volume == 100 }
        try key(46,"m")
        try await wait("mute key") { p.muted }
        try key(46,"m")
        try await wait("unmute key") { !p.muted }
        print("Keyboard checks passed")
        p.seek(8)
        try await wait("paused seek") { abs(p.position-8)<0.2 }
        p.seek(-2,relative:true)
        try await wait("relative seek") { abs(p.position-6)<0.2 }
        p.addSubtitle(URL(fileURLWithPath:".build/check.srt"))
        try await wait("subtitle file") { p.sid == 1 && p.subtitles.count == 1 }
        p.adjustDelay(0.3)
        p.set("sub-scale","1.2")
        p.set("sub-color","#FFFF00")
        try await Task.sleep(for:.milliseconds(260))
        print("captions",p.delay,p.autoSync,p.scale,p.color,p.sync)
        try await wait("subtitle appearance") { abs(p.delay-0.3) < 0.001 && !p.autoSync && abs(p.scale-1.2) < 0.001 && p.color.hasSuffix("FFFF00") }
        p.setAuto(true)
        p.set("sid","no")
        p.set("speed","1.25")
        p.set("mute","yes")
        try await wait("mute") { p.muted }
        p.set("volume","150")
        try await wait("boost") { p.volume == 150 }
        p.set("volume","25")
        try await wait("restore") { p.volume == 25 }
        p.set("mute","no")
        try await wait("unmute") { !p.muted }
        try await wait("controls") { p.sid == 0 && p.autoSync && p.speed == 1.25 && p.volume == 25 }
        p.togglePause()
        try await wait("unpause") { p.position > 7 }
        try key(53)
        guard playback.session == nil else { throw Failure("Back did not close playback") }
        guard let recent = library.progress(sample), recent.position >= 7 else { throw Failure("Missing history") }
        let restored = Library()
        guard let previous = restored.progress(sample), previous.source?.matches(stream) == true else {
            throw Failure("Resume source did not survive reload")
        }
        var other = stream
        other.addonID = UUID()
        precondition(previous.source?.matches(other) == false)
        let alternate = Stream(name:nil,title:nil,description:nil,infoHash:stream.infoHash,url:nil,fileIdx:2,addonID:stream.addonID)
        precondition(previous.source?.matches(alternate) == false)
        let link = Stream(name:nil,title:nil,description:nil,infoHash:nil,url:"https://example.org/private",fileIdx:nil,addonID:stream.addonID)
        let encoded = try JSONEncoder().encode(ResumeSource(link))
        precondition(!String(decoding:encoded,as:UTF8.self).contains("private"))
        var old = try JSONSerialization.jsonObject(with:JSONEncoder().encode(previous)) as! [String:Any]
        old.removeValue(forKey:"source")
        let legacy = try JSONDecoder().decode(Entry.self,from:JSONSerialization.data(withJSONObject:old))
        precondition(legacy.position == previous.position && legacy.source == nil)
        playback.start(sample,stream,true,restored)
        guard let second = playback.session else { throw Failure("No resumed session") }
        show(second)
        try await wait("resume") { second.restart != nil && second.firstFrame != nil && second.position > 0 }
        guard abs(second.position - Double(recent.position)) < 1 else { throw Failure("Wrong resume time") }
        second.seek(13)
        try await wait("EOF") { playback.session == nil }
        guard restored.progress(sample) == nil, restored.recent.first?.finished == true, playback.error == nil else { throw Failure("Unexpected EOF state") }
        playback.start(sample,stream,false,library)
        playback.stop()
        try await Task.sleep(for:.milliseconds(300))
        guard playback.session == nil, playback.error == nil else { throw Failure("Late event after stop") }
        print("Loopback playback, controls, resume, EOF and cancellation passed.")
    }
    static func main() {
        let app = NSApplication.shared
        setbuf(stdout,nil)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.appearance = NSAppearance(named:.darkAqua)
        Task {
            do {
                let paths = CommandLine.arguments.dropFirst()
                if paths.isEmpty { try await loopback() }
                for path in paths {
                    print(URL(fileURLWithPath:path).lastPathComponent)
                    try await direct(path)
                    window.contentView = nil
                    try await Task.sleep(for:.milliseconds(180))
                }
                try await Task.sleep(for:.milliseconds(300))
                exit(0)
            } catch {
                print("FAIL",error.localizedDescription)
                playback.stop()
                exit(1)
            }
        }
        app.run()
    }
}
