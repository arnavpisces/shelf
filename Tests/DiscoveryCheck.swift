import Foundation

@main struct DiscoveryCheck {
    static func main() async throws {
        for kind in ["movie","series"] {
            var pages: [Feed:[Movie]] = [:]
            for feed in Feed.allCases {
                let start = ContinuousClock.now
                let data = try await feed.load(kind)
                let cold = start.duration(to:.now)
                let warm = ContinuousClock.now
                let cached = try await feed.load(kind)
                print(kind,feed,data.count,cold,"repeat",warm.duration(to:.now))
                precondition(!data.isEmpty && cached == data && data.allSatisfy { $0.kind == kind })
                pages[feed] = data
            }
            let r = Recommendations(pages:pages)
            let picks = r.mix(0.5)
            print("blend",picks.prefix(6).map(\.name))
            precondition(picks.count > 10 && Set(picks.map(\.id)).count == picks.count)
            precondition(!r.global.isEmpty && r.mix(1) == r.global && r.mix(0) == r.local && !r.local.isEmpty)
            let shuffled = Recommendations(pages:pages,shuffle:1)
            precondition(shuffled.mix(0.5).prefix(8) != picks.prefix(8))
            let personal = Recommendations(pages:pages,saved:[picks[1]],recent:[picks[0]])
            precondition(!personal.mix(0.5).contains { $0.id == picks[0].id })
            let image = await Artwork.shared.image(picks[0].background,size:1024)
            print("hero px",image?.width ?? 0)
        }
        let film = try await API.movie("tt0497465")
        precondition(film.cast?.isEmpty == false && !film.needsSynopsis)
        precondition(film.imdbURL?.absoluteString == "https://www.imdb.com/title/tt0497465/")
        let found = try await API.movies("Mirzapur",kind:"series")
        var show = found.first { $0.id == "tt6473300" }!
        let series = try await API.seriesDetails(show.id)
        precondition(series.title.cast?.isEmpty == false && !series.episodes.isEmpty)
        let episodes = try await API.episodes(show.id)
        show.season = episodes.first?.season
        show.episode = episodes.first?.index
        print(show.playbackTitle,show.streamID,episodes.count)
        precondition(show.streamID == "tt6473300:1:1")
        let start = ContinuousClock.now
        let streams = try await API.streams(show.streamID,base:API.provider,kind:"series")
        let first = start.duration(to:.now)
        let warm = ContinuousClock.now
        let again = try await API.streams(show.streamID,base:API.provider,kind:"series")
        print(streams.count,"episode sources",first,"repeat",warm.duration(to:.now))
        precondition(again.count == streams.count)
        precondition(!streams.isEmpty)
    }
}
