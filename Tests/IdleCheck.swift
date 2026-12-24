import SwiftUI

// A separate defaults domain, synthetic catalog and loopback-only test peer.
@main @MainActor struct Capture {
    static let demoSources: [Stream] = []
    static let playback = Playback()
    static let library = Library()
    static let activeTest = ProcessInfo.processInfo.environment["IDLE_ACTIVE"] != nil
    static let window = NSWindow(contentRect:NSRect(x:0,y:0,width:activeTest ? 1728 : 1120,height:activeTest ? 1085 : 790),
        styleMask:[.titled,.closable,.resizable,.fullSizeContentView],backing:.buffered,defer:false)
    static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    static func wait(_ stage: String,_ check: () -> Bool) async throws {
        let limit = now + 12
        while !check() {
            if let error = playback.error { throw Failure(error) }
            if now > limit { throw Failure("Timed out: " + stage) }
            try await Task.sleep(for:.milliseconds(2))
        }
    }
    static func run() async throws {
        let env = ProcessInfo.processInfo.environment
        print("pid",ProcessInfo.processInfo.processIdentifier,env["MallocSpaceEfficient"] ?? "default")
        let items = (1...50).map { Movie(id:"sample-\($0)",name:"Test \($0)",releaseInfo:"2026",runtime:nil,
            imdbRating:nil,description:"Private clip.",poster:nil,background:nil,genres:nil) }
        UserDefaults.standard.removeObject(forKey:PlayerSession.sleepKey)
        UserDefaults.standard.set(false,forKey:CaptionLanguage.onlineKey)
        UserDefaults.standard.set(true,forKey:"setup.dismissed")
        library.recent = []
        window.contentView = NSHostingView(rootView:Home(sampleTitles:items).environmentObject(library)
            .environmentObject(playback).preferredColorScheme(.dark))
        if activeTest {
            window.setFrame(NSRect(x:0,y:0,width:1728,height:1085),display:true)
            window.orderBack(nil)
            print("window",window.windowNumber,window.backingScaleFactor,window.contentView!.bounds)
        } else { window.orderFrontRegardless() }
        try await Task.sleep(for:.milliseconds(800))
        print("measure catalog")
        let stream = Stream(name:nil,title:nil,description:nil,infoHash:env["IDLE_HASH"]!,url:nil,fileIdx:1,addonID:UUID())
        let start = now
        playback.start(items[0],stream,false,library)
        guard let p = playback.session else { throw Failure("Missing session") }
        try await wait("first frame") { p.firstFrame != nil && p.restart != nil }
        print("startup",Int(1000*(p.firstFrame!-start)),p.decoder)
        guard p.decoder.hasPrefix("videotoolbox") else { throw Failure("Hardware decoder inactive") }
        try await wait("playing") { p.position > 1.1 }
        if activeTest {
            try await benchmark(p)
            return
        }
        weak let firstSurface = p.surface
        let subs = env["IDLE_TRACK"]
        if let subs {
            if subs == "embedded" { p.chooseSubtitle(1) }
            else if subs == "download" {
                guard p.attach(Data("1\n00:00:00,000 --> 00:00:12,000\nFixture\n".utf8),language:"eng",title:"Fixture") else { throw Failure("Failed to attach") }
            } else { p.addSubtitle(URL(fileURLWithPath:subs)) }
            p.adjustDelay(0.3)
            p.set("sub-scale","1.15")
            p.set("speed","1.25")
            try await wait("caption") { p.sid > 0 && p.hasSubtitleText && !p.autoSync }
        }
        p.set("mute","yes")
        p.set("volume","78")
        if env["IDLE_DISABLE"] != nil { UserDefaults.standard.set(false,forKey:PlayerSession.sleepKey) }
        p.togglePause()
        try await wait("pause") { p.paused && p.muted && p.volume == 78 }
        try await Task.sleep(for:.milliseconds(350))
        if env["IDLE_DISABLE"] != nil {
            try await Task.sleep(for:.seconds(1))
            UserDefaults.standard.removeObject(forKey:PlayerSession.sleepKey)
            guard playback.session === p else { throw Failure("Paused player slept while disabled") }
        }
        print("measure paused")
        let t = now
        p.togglePause()
        try await wait("short resume") { !p.paused && p.surface!.frameTime > t }
        print("short",Int(1000*(p.surface!.frameTime-t)))
        if env["IDLE_BURST"] != nil {
            // Sample different phases of the display and video frame clocks.
            for index in 0..<20 {
                try await Task.sleep(for:.milliseconds(75 + index % 5 * 9))
                p.togglePause()
                try await wait("burst pause") { p.paused }
                try await Task.sleep(for:.milliseconds(100 + index % 7 * 7))
                let click = now
                p.togglePause()
                try await wait("burst resume") { !p.paused && p.surface!.frameTime > click }
                print("burst",Int(1000*(p.surface!.frameTime-click)))
            }
        }
        for cycle in 1...max(1, Int(env["IDLE_REPEAT"] ?? "") ?? 1) {
            try await wait("progress") { p.position > 2.1 }
            p.togglePause()
            try await wait("pause 2") { p.paused }
            try await Task.sleep(for:.milliseconds(250))
            let wherePaused = p.position
            try await wait("deep sleep") { playback.sleeping != nil }
            guard p.still != nil else { throw Failure("No preview") }
            try await Task.sleep(for:.milliseconds(1800))
            guard firstSurface == nil, p.surface == nil else { throw Failure("Video surface leaked") }
            print("measure idle")
            try await Task.sleep(for:.milliseconds(Int(env["IDLE_HOLD"] ?? "") ?? 200))
            if env["IDLE_BACK"] != nil {
                playback.stop()
                guard playback.session == nil, playback.sleeping == nil, library.progress(items[0]) != nil else { throw Failure("Back lost progress") }
                break
            }
            let wake = now
            playback.resumeSleeping()
            try await wait("wake") { playback.session.map { !$0.paused && $0.surface!.frameTime > wake && $0.restart != nil } == true }
            let q = playback.session!
            print("wake",Int(1000*(q.surface!.frameTime-wake)))
            try await wait("position") { q.position > 0 && q.muted && q.volume == 78 }
            guard abs(q.position-wherePaused)<0.5 else { throw Failure("Lost position") }
            try await wait("moving") { q.position > wherePaused + 0.35 }
            if subs != nil {
                print("track",q.sid,q.hasSubtitleText,q.autoSync,q.scale,q.delay,q.speed)
                try await wait("caption restored") { q.sid > 0 && q.hasSubtitleText && !q.autoSync && abs(q.scale-1.15)<0.01 && abs(q.delay-0.3)<0.01 && q.speed == 1.25 }
            }
            print("restored",cycle,wherePaused,q.position)
        }
        playback.stop()
        try await Task.sleep(for:.milliseconds(600))
        print("measure closed")
        try await Task.sleep(for:.milliseconds(125))
    }
    static func benchmark(_ p: PlayerSession) async throws {
        let env = ProcessInfo.processInfo.environment
        guard let surface = p.surface else { throw Failure("Missing surface") }
        if env["IDLE_TRACK"] != nil {
            let text = "1\n00:00:01,000 --> 00:00:06,000\nShelf • Subtitle check\n"
            guard p.attach(Data(text.utf8),language:"eng",title:"Fixture") else { throw Failure("Subtitle") }
            try await wait("subtitle") { p.hasSubtitleText }
        }
        try await wait("settled playback") { p.position >= 3.25 }
        print("measure active")
        let first = surface.frames
        let drops = surface.droppedFrames()
        let t = now
        try await Task.sleep(for:.milliseconds(Int(env["IDLE_HOLD"] ?? "") ?? 2100))
        print("fps",Double(surface.frames-first)/(now-t),"renderer",surface.presentation)
        print("measure steady")
        print("dropped",surface.droppedFrames()-drops)
        if let expected = env["IDLE_EXPECT"], surface.presentation != expected { throw Failure("Wrong renderer") }
        for target in [0.76,0.18,0.53,0.10] {
            let start = now
            let goal = target*p.duration
            p.seek(goal)
            try await wait("seek") { (p.restart ?? 0) > start && surface.frameTime >= start && abs(p.position-goal) < 0.45 }
            print("seek",Int(1000*(surface.frameTime-start)),goal,p.position)
            try await Task.sleep(for:.milliseconds(160))
        }
        p.togglePause()
        try await wait("pause") { p.paused }
        try await Task.sleep(for:.milliseconds(200))
        if env["IDLE_VERIFY"] != nil {
            guard surface.verifyFrame() else { throw Failure("Incorrect displayed pixels") }
            print("pixels match")
        }
        let resume = now
        p.togglePause()
        try await wait("resume") { !p.paused && surface.frameTime > resume }
        print("short",Int(1000*(surface.frameTime-resume)))
        if env["IDLE_VERIFY"] != nil {
            print("verify")
            try await Task.sleep(for:.seconds(1))
        }
        playback.stop()
        try await Task.sleep(for:.milliseconds(750))
        print("measure closed")
        try await Task.sleep(for:.milliseconds(150))
    }
    static func main() {
        setbuf(stdout,nil)
        _ = NSApplication.shared
        Task {
            do { try await run(); exit(0) }
            catch { print("FAIL",error); playback.stop(); exit(1) }
        }
        NSApp.run()
    }
}
