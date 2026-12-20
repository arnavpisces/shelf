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
        print("Source row summaries passed.")
        print("Legacy bookmarks, metadata merge, IMDb URL and credits round-trip passed.")
    }
}
