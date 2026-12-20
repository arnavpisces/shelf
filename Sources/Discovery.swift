import Foundation

// Cache only public, normalized catalog rows. Queries, provider URLs, episodes
// and viewing history never become part of a catalog request or cache key.
enum Feed: String, CaseIterable {
    case popular, spotlight, india
    static var day: Int { Int(Date.now.timeIntervalSince1970 / 86400) }
    func url(_ kind: String) -> String {
        if self == .india {
            let id = kind == "movie" ? "trendingmovies" : "trendingtv"
            return "https://indiastreams.rdata.in/catalog/\(kind)/\(id).json"
        }
        let genres = ["Thriller","Comedy","Mystery","Adventure","Drama","Crime","Fantasy"]
        let extra = self == .spotlight ? "/genre=" + genres[Self.day % genres.count] : ""
        return "\(API.catalog)/catalog/\(kind)/top\(extra).json"
    }
    private struct Page: Codable {
        let metas: [Movie]
        var source: String?
        var updated: Date?
        var schema: Int?
    }
    func load(_ kind: String) async throws -> [Movie] {
        let folder = URL.cachesDirectory.appending(path:"local.shelf.movieplayer/Catalog",directoryHint:.isDirectory)
        let file = folder.appending(path:"\(kind)-\(rawValue).json")
        let cached = (try? Data(contentsOf:file)).flatMap { try? JSONDecoder().decode(Page.self,from:$0) }
        let link = url(kind)
        if let cached, cached.schema == 2, cached.source == link, let date = cached.updated, Date.now.timeIntervalSince(date) < 1800 {
            return cached.metas
        }
        do {
            var page = try await API.fetch(link,Page.self)
            try Task.checkCancellation()
            guard !page.metas.isEmpty else { throw Failure("No titles available.") }
            page.schema = 2 // includes credits
            page.updated = .now
            page.source = link
            try? FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            try? JSONEncoder().encode(page).write(to:file,options:.atomic)
            return page.metas
        } catch {
            try Task.checkCancellation()
            if let cached { return cached.metas }
            throw error
        }
    }
}

struct Recommendations {
    var local: [Movie] = []
    var global: [Movie] = []
    static let regions = ["IN":"India","US":"United States","GB":"United Kingdom","KR":"South Korea",
                          "JP":"Japan","CA":"Canada","FR":"France","DE":"Germany","ES":"Spain","AU":"Australia"]
    static func name(_ code: String) -> String {
        regions[code] ?? Locale(identifier:"en").localizedString(forRegionCode:code) ?? code
    }

    init(pages: [Feed:[Movie]] = [:], region: String = "IN", saved: [Movie] = [], recent: [Movie] = [], shuffle: Int = 0) {
        let today = Date.now.ISO8601Format().prefix(10)
        let salt = "\(Feed.day)-\(shuffle)"
        var tastes: [String:Double] = [:]
        for (index,movie) in (recent.prefix(15) + saved.prefix(25)).enumerated() {
            for genre in movie.genres ?? [] { tastes[genre,default:0] += 1 / sqrt(Double(index+1)) }
        }
        let watched = Set(recent.map(\.id))
        let bookmarks = Set(saved.map(\.id))
        func rank(_ movies: [Movie]) -> [Movie] {
            var seen = Set<String>()
            var scores: [(movie:Movie, score:Double)] = []
            for (i,m) in movies.enumerated() {
                guard m.poster != nil, !watched.contains(m.id), !m.name.isEmpty,
                      (m.released ?? "").prefix(10) <= today, seen.insert(m.id).inserted else { continue }
                let rating = m.imdbRating.flatMap(Double.init) ?? 0
                let quality = rating > 0 ? min(rating,9) - 6 : -0.4
                let match = (m.genres ?? []).reduce(0.0) { $0 + min(1,tastes[$1,default:0]) }
                let hash = (salt + m.id).utf8.reduce(UInt32(2166136261)) { ($0 ^ UInt32($1)) &* 16777619 }
                let variation = Double(hash % 1000)/500
                let novelty = bookmarks.contains(m.id) ? -2.5 : 0
                let score = 0.68*quality + min(match,2)*0.95 + 0.85/(1+Double(i)/10) + variation + novelty
                scores.append((m,score))
            }
            scores.sort { $0.score > $1.score }
            // Keep consecutive rows from turning into a run of the same genre.
            var result: [Movie] = []
            while !scores.isEmpty && result.count < 72 {
                let last = Set(result.suffix(2).compactMap { $0.genres?.first })
                let next = scores.prefix(5).firstIndex { !last.contains($0.movie.genres?.first ?? "") } ?? 0
                result.append(scores.remove(at:next).movie)
            }
            return result
        }
        let worldwide = (pages[.popular] ?? []) + (pages[.spotlight] ?? [])
        let country = Self.name(region)
        let domestic = worldwide.filter { $0.country?.components(separatedBy:", ").contains(country) == true }
        local = rank((region == "IN" ? pages[.india] ?? [] : []) + domestic)
        global = rank(worldwide)
    }

    func mix(_ weight: Double) -> [Movie] {
        if weight == 0 { return local }
        if weight == 1 { return global }
        var output: [Movie] = [], seen = Set<String>()
        var l = 0, g = 0, worldwide = 0
        while (l < local.count || g < global.count) && output.count < 60 {
            let target = Int((Double(output.count+1)*weight).rounded(.toNearestOrEven))
            let useGlobal = l == local.count || (g < global.count && worldwide < target)
            let m = useGlobal ? global[g] : local[l]
            if useGlobal { g += 1 } else { l += 1 }
            if seen.insert(m.id).inserted {
                output.append(m)
                if useGlobal { worldwide += 1 }
            }
        }
        return output
    }
}
