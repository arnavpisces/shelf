import Foundation

@main struct PagingCheck {
    static func main() async throws {
        func title(_ index: Int, region: String = "United States") throws -> Movie {
            let row = ["id":"tt\(1000000+index)","name":"Film \(index)","poster":"poster",
                       "type":"movie","country":region]
            return try JSONDecoder().decode(Movie.self,from:JSONEncoder().encode(row))
        }
        let movies = try (0..<170).map { try title($0) }
        let initial: [Feed:[Movie]] = [.popular:Array(movies[0..<49]),.spotlight:Array(movies[36..<86])]
        let first = Recommendations(pages:initial,region:"US").mix(0.5)
        precondition(first.count == 86)
        var grid = DiscoveryGrid(day:0,pages:initial,picks:first)
        precondition(grid.offsets == [.popular:49,.spotlight:50])
        precondition(Feed.popular.url("series",skip:49).hasSuffix("/series/top/skip=49.json"))
        precondition(Feed.spotlight.url("movie",skip:50,day:0).hasSuffix("/movie/top/genre=Thriller&skip=50.json"))
        grid.append([.popular:Array(movies[48..<98])],region:"US",weight:0.5,saved:[],recent:[movies[97]],shuffle:0)
        precondition(grid.offsets == [.popular:99,.spotlight:50])
        precondition(grid.items.count == 97 && grid.items.prefix(86).elementsEqual(first))
        let before = grid.items
        grid.append([:],region:"US",weight:0.5,saved:[],recent:[],shuffle:0)
        precondition(grid.retry && grid.items == before)
        grid.resume()
        let next = Array(movies[95..<160])
        grid.append([.popular:next,.spotlight:next],region:"US",weight:0.5,saved:[],recent:[],shuffle:0)
        precondition(!grid.retry && grid.items.count == 160 && Set(grid.items.map(\.id)).count == 160)
        grid.append([.popular:[],.spotlight:next],region:"US",weight:0.5,saved:[],recent:[],shuffle:0)
        precondition(grid.offsets.isEmpty)
        var local = DiscoveryGrid(pages:initial,picks:first)
        for n in 86..<89 {
            local.append([.popular:[movies[n]],.spotlight:[]],region:"GB",weight:0,saved:[],recent:[],shuffle:0)
        }
        precondition(local.sparse && local.items == first)
        local.resume()
        let domestic = try title(90,region:"United Kingdom")
        local.append([.popular:[movies[89],domestic]],region:"GB",weight:0,saved:[],recent:[],shuffle:0)
        precondition(!local.sparse && local.items == first + [domestic])
        print("Paging passed: overlap, stable order, retries, short pages, repeated feeds and regions.")

        guard CommandLine.arguments.contains("--network") else { return }
        for kind in ["movie","series"] {
            var live = DiscoveryGrid()
            for _ in 0..<4 {
                let old = live.items
                let pages = await DiscoveryGrid.fetch(kind,offsets:live.offsets,day:live.day)
                live.append(pages,region:"IN",weight:0.5,saved:[],recent:[],shuffle:0)
                print(kind,live.items.count,live.offsets)
                precondition(live.items.count > old.count && live.items.prefix(old.count).elementsEqual(old))
                precondition(Set(live.items.map(\.id)).count == live.items.count && live.items.allSatisfy { $0.kind == kind })
            }
        }
    }
}
