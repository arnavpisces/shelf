// Render real SwiftUI product views in a clean, noninteractive demo session.
// No user library, personal links, swarm access or playable demo URLs.
import SwiftUI

@main struct Capture {
    static let demoSources: [Stream] = [
        ("1080p","Fallout · S01E01 · The End · HEVC","216","860 MB"),
        ("720p","Fallout · S01E01 · The End · H.264","112","540 MB"),
        ("4K HDR","Fallout · S01E01 · The End · HDR10","88","2.8 GB"),
        ("1080p","Fallout · S01E01 · The End · AV1","60","780 MB")
    ].map { quality, title, count, size in
        Stream(name:quality,title:"\(title)\n👤 \(count) 💾 \(size)",description:nil,infoHash:nil,url:nil,fileIdx:nil)
    }

    @MainActor static func save<V:View>(_ content: V, _ size: CGSize, _ name:String) async throws {
        let library = Library()
        guard library.saved.isEmpty, library.recent.isEmpty else { throw Failure("Run in a clean demo bundle.") }
        defer { library.recent = [] }
        if let home = content as? Home, home.sampleTitles.count >= 6 {
            var show = try await API.movie("tt12637874",kind:"series")
            show.type = "series"
            show.season = 1
            show.episode = 4
            library.recent = [
                Entry(movie:show,position:1290,duration:3150),
                Entry(movie:home.sampleTitles[3],position:5100,duration:10140),
                Entry(movie:home.sampleTitles[1],position:6820,duration:6960),
                Entry(movie:home.sampleTitles[5],position:2540,duration:10560)
            ]
        }
        let frame = NSRect(origin:.zero,size:size)
        let view = NSHostingView(rootView: content.environmentObject(library).environmentObject(Playback()).preferredColorScheme(.dark).frame(width:size.width,height:size.height))
        let window = NSWindow(contentRect:frame,styleMask:[.borderless],backing:.buffered,defer:false)
        window.appearance = NSAppearance(named:.darkAqua)
        window.contentView = view
        window.setFrameOrigin(NSPoint(x:-5000,y:0))
        window.orderBack(nil)
        try await Task.sleep(for:.seconds(5))
        view.layoutSubtreeIfNeeded()
        let rep = view.bitmapImageRepForCachingDisplay(in:frame)!
        view.cacheDisplay(in:frame,to:rep)
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:".build/\(name).png"))
        window.orderOut(nil)
    }
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let titles = ["tt15239678","tt2543164","tt2582802","tt0816692","tt2278388","tt1877830","tt6751668"]
        let movies = try await withThrowingTaskGroup(of:Movie.self) { g in
            for id in titles { g.addTask { try await API.movie(id) } }
            var rows:[String:Movie] = [:]
            for try await item in g {rows[item.id] = item}
            return titles.compactMap {rows[$0]}
        }
        try await save(Home(sampleTitles:movies),CGSize(width:1120,height:772),"discover")
        let show = try await API.movie("tt12637874",kind:"series")
        try await save(Details(movie:show,addons:AddonStore(file:URL(fileURLWithPath:".build/preview-addons.json"))),CGSize(width:735,height:605),"episodes")
    }
}
