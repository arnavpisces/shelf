import Foundation
@main struct Check {
    static func main() async throws {
        let base = try API.endpoint("stremio://torrentio.strem.fun/qualityfilter=cam/manifest.json")
        precondition(base == API.provider + "/qualityfilter=cam")
        precondition((try? API.endpoint("https://torrentio.strem.fun.example.org/manifest.json")) == nil)
        let fast = Stream(name:nil,title:"Sample 👤 20 💾 1.5 GB",description:nil,infoHash:String(repeating:"0",count:40),url:nil,fileIdx:0)
        precondition(fast.megabytes == 1536 && fast.seeders == 20)
        precondition(fast.requiredRate(minutes:128) == 0.2)
        let page = try await API.movies("")
        let search = try await API.movies("Big Buck Bunny")
        let demo = try await API.movies("tt1254207")
        let streams = try await API.streams(demo[0].id, base: API.provider)
        let poster = await Artwork.shared.image(page[0].poster, size: 432)
        print(page.count,search.count,demo[0].name,streams.count,streams.first?.seeders ?? -1,poster?.height ?? 0)
        precondition(!page.isEmpty && !search.isEmpty && streams.contains { $0.infoHash != nil } && poster != nil)
    }
}
