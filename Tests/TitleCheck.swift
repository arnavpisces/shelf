import Foundation

@main struct TitleCheck {
    static func main() async throws {
        let decoder = JSONDecoder()
        func row(_ json: String) throws -> Movie {
            try decoder.decode(Movie.self,from:Data(json.utf8))
        }
        let saved = try row(#"{"id":"tt0497465","name":"Older bookmark","description":"A short excerpt…"}"#)
        let details = try row(#"{"id":"tt0497465","name":"Film","cast":[" Actor One ","","Actor Two"],"director":"Director One","description":"An entire synopsis."}"#)
        let enriched = saved.enriched(with:details)
        precondition(enriched.cast == ["Actor One","Actor Two"] && enriched.director == ["Director One"])
        precondition(enriched.description == details.description && enriched.name == saved.name)
        precondition(enriched.imdbURL?.absoluteString == "https://www.imdb.com/title/tt0497465/")
        let invalid = try row(#"{"id":"tt0497465/other","name":"Other"}"#)
        precondition(invalid.imdbURL == nil && invalid.enriched(with:details).cast == nil)
        let episodes = try decoder.decode([Episode].self,from:Data(#"[{"season":1,"number":3},{"season":1,"episode":5},{"season":2,"episode":1,"name":"Start","thumbnail":"https://example.org/still.jpg"}]"#.utf8))
        var series = saved
        series.type = "series"
        precondition(series.nextEpisode(in:episodes) == nil)
        let current = series.selecting(episodes[0])
        precondition(current.nextEpisode(in:episodes)?.index == 5)
        let next = series.selecting(episodes[1]).nextEpisode(in:episodes)!
        precondition(next.thumbnail != nil && series.selecting(next).streamID == "tt0497465:2:1")
        precondition(series.selecting(next).nextEpisode(in:episodes) == nil)
        precondition(saved.selecting(episodes[0]).nextEpisode(in:episodes) == nil)
        let data = try JSONEncoder().encode(enriched)
        let restored = try decoder.decode(Movie.self,from:data)
        precondition(restored == enriched)
        func source(_ text: String) -> Stream {
            Stream(name:"Example\n1080p",title:text,description:nil,infoHash:"demo",url:nil,fileIdx:nil)
        }
        let pack = source("Season 1\nEpisode 1.mkv\n👤 532 💾 727.77 MB ⚙️ ThePirateBay 🇯🇵 / 🇷🇺 / 🇮🇳 / 🇺🇸")
        precondition(pack.releaseName == "Season 1" && pack.quality == "1080p")
        precondition(pack.summary == "532 seeders   ·   727.77 MB   ·   ThePirateBay   ·   🇯🇵 🇷🇺 🇮🇳 +1")
        precondition(source("Title\n👤 1 💾 1.2 GB ⚙ Example").summary == "1 seeder   ·   1.2 GB   ·   Example")
        precondition(source("Title\nAlternate details").summary == "Alternate details")
        precondition(source("Title").summary == "Torrent")
        let hint = try decoder.decode(Stream.self,from:Data(#"{"title":"Size 10 GB","behaviorHints":{"videoSize":"1073741824"}}"#.utf8))
        let numeric = try decoder.decode(Stream.self,from:Data(#"{"title":"Other","behaviorHints":{"videoSize":2147483648}}"#.utf8))
        let unknown = try decoder.decode(Stream.self,from:Data(#"{"title":"Unknown","behaviorHints":{"videoSize":false}}"#.utf8))
        precondition(hint.megabytes == 1024 && numeric.megabytes == 2048 && unknown.megabytes == nil)
        precondition(source("4,5 GiB").megabytes == 4608 && source("1 TB").megabytes == 1048576)
        precondition(source("Film 1080p 20Mbps").megabytes == nil)
        for (band,gb) in zip([SizeBand.small,.medium,.large,.hd,.high,.huge],[0.99,1,2,5,10,20]) {
            precondition(SizeBand.allCases.filter { $0.includes(gb*1024) } == [.all,band])
        }
        let list = StreamList([numeric,unknown,hint,pack,source("5.4 GB")])
        precondition(list.results(order:"Smallest first",quality:"",size:.all).first?.title == pack.title)
        precondition(list.results(order:"Largest first",quality:"",size:.all).last?.title == unknown.title)
        precondition(list.results(order:"Fast start",quality:"1080p",size:.hd).map(\.title) == ["5.4 GB"])
        precondition(list.results(order:"Fast start",quality:"1080p",size:.medium).isEmpty)
        precondition(list.results(order:"Add-on order",quality:"",size:.unknown).count == 1)
        let many = StreamList(Array(repeating:pack,count:500))
        let start = ProcessInfo.processInfo.systemUptime
        for _ in 0..<100 {
            let filtered = many.results(order:"Smallest first",quality:"1080p",size:.small)
            precondition(filtered.count == 500)
        }
        print("500 sources, mean filter time", (ProcessInfo.processInfo.systemUptime-start)*10, "ms")
        print("Source rows, file sizes, filters and ordering passed.")
        print("Legacy bookmarks, metadata merge, IMDb URL and credits round-trip passed.")
    }
}
