import Foundation
import ImageIO

struct Movie: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let releaseInfo, runtime, imdbRating: String?
    var description: String?
    let poster, background: String?
    let genres: [String]?
    var type, country, released: String?
    var cast, director: [String]?
    var season, episode: Int?
    var imdbURL: URL? {
        guard id.range(of:"^tt[0-9]{6,12}$",options:.regularExpression) != nil else { return nil }
        return URL(string:"https://www.imdb.com/title/\(id)/")
    }
    var needsSynopsis: Bool {
        let text = description?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        return text.isEmpty || text.hasSuffix("...") || text.hasSuffix("…")
    }
    func enriched(with metadata: Movie) -> Movie {
        guard id == metadata.id else { return self }
        var result = self
        if cast?.isEmpty != false { result.cast = metadata.cast }
        if director?.isEmpty != false { result.director = metadata.director }
        if needsSynopsis && !metadata.needsSynopsis { result.description = metadata.description }
        return result
    }
    var kind: String { type == "series" ? "series" : "movie" }
    var seriesRoot: Movie {
        var item = self
        item.season = nil
        item.episode = nil
        return item
    }
    var episodeTag: String {
        guard let season, let episode else { return "" }
        return String(format:"S%02dE%02d",season,episode)
    }
    var playbackTitle: String { episodeTag.isEmpty ? name : name + "  ·  " + episodeTag }
    var streamID: String {
        guard let season, let episode else { return id }
        return "\(id):\(season):\(episode)"
    }
    var year: String { String((releaseInfo ?? "").prefix(4)) }
    var facts: String { [year, runtime ?? "", genres?.prefix(2).joined(separator: " · ") ?? ""].filter { !$0.isEmpty }.joined(separator: "   •   ") }
}

// Cinemeta sends string ratings and years. Regional feeds can send numbers.
extension Movie {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy:CodingKeys.self)
        func string(_ key: CodingKeys) -> String? { try? c.decode(String.self,forKey:key) }
        id = try c.decode(String.self,forKey:.id)
        name = try c.decode(String.self,forKey:.name)
        releaseInfo = string(.releaseInfo) ?? (try? c.decode(Int.self,forKey:.releaseInfo)).map { String($0) }
        runtime = string(.runtime)
        imdbRating = string(.imdbRating) ?? (try? c.decode(Double.self,forKey:.imdbRating)).map { String($0) }
        description = string(.description)
        poster = string(.poster)
        background = string(.background)
        genres = try? c.decode([String].self,forKey:.genres)
        func names(_ key: CodingKeys) -> [String]? {
            let values = (try? c.decode([String].self,forKey:key)) ?? string(key).map { [$0] }
            return values?.map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        cast = names(.cast)
        director = names(.director)
        type = string(.type)
        country = string(.country)
        released = string(.released)
        season = try? c.decode(Int.self,forKey:.season)
        episode = try? c.decode(Int.self,forKey:.episode)
    }
}

struct Episode: Decodable {
    let season, number, episode: Int?
    let name, released: String?
    var index: Int { episode ?? number ?? 0 }
    var label: String { "\(index). " + (name ?? "Episode \(index)") }
}

struct Stream: Codable {
    let name, title, description, infoHash, url: String?
    let fileIdx: Int?
    var label: String { description ?? title ?? "Video" }
    var quality: String { name?.components(separatedBy: .newlines).last ?? "Auto" }
    var releaseName: String {
        label.split(whereSeparator:\.isNewline).first.map(String.init) ?? "Video"
    }
    // Keep the full provider text in the row's tooltip. The compact second
    // line should stay legible even when a release lists many languages.
    var summary: String {
        let fallback = infoHash == nil ? "HTTPS" : "Torrent"
        let count = seeders
        var fields: [String] = []
        if count >= 0 { fields.append(count == 1 ? "1 seeder" : "\(count) seeders") }
        if let size = label.range(of:"💾"), megabytes != nil {
            let parts = label[size.upperBound...].split(whereSeparator:\.isWhitespace)
            fields.append(parts.prefix(2).joined(separator:" "))
        }
        if let marker = label.firstIndex(where:{ $0.unicodeScalars.first?.value == 0x2699 }) {
            let provider = label[marker...].dropFirst()
            if let name = provider.split(whereSeparator:\.isWhitespace).first { fields.append(String(name)) }
        }
        let flags = label.filter { char in
            let scalars = char.unicodeScalars
            return scalars.count == 2 && scalars.allSatisfy { (0x1F1E6...0x1F1FF).contains($0.value) }
        }
        if !flags.isEmpty {
            let more = flags.count > 3 ? " +\(flags.count-3)" : ""
            fields.append(flags.prefix(3).map(String.init).joined(separator:" ") + more)
        }
        if !fields.isEmpty { return fields.joined(separator:"   ·   ") }
        let detail = label.split(whereSeparator:\.isNewline).dropFirst().joined(separator:"  ")
        return detail.isEmpty ? fallback : detail
    }
    var seeders: Int {
        guard let text = label.components(separatedBy: "👤").dropFirst().first else { return -1 }
        return Int(text.trimmingCharacters(in: .whitespaces).prefix(while: { $0.isNumber })) ?? -1
    }
    // Torrentio reports file sizes in the second line of its display title.
    var megabytes: Double? {
        guard let detail = label.components(separatedBy:"💾").dropFirst().first else { return nil }
        let parts = detail.split(whereSeparator: { $0.isWhitespace })
        guard parts.count >= 2, let n = Double(parts[0]), n > 0, n.isFinite else { return nil }
        switch parts[1].uppercased() {
        case "GB", "GIB": return n*1024
        case "MB", "MIB": return n
        default: return nil
        }
    }
    func requiredRate(minutes: Int?) -> Double? {
        guard let mb = megabytes, let minutes, minutes > 0 else { return nil }
        return mb / (60 * Double(minutes))
    }
    var startupScore: Double {
        // A heuristic, not a claim that advertised seeders are reachable.
        if infoHash == nil { return .greatestFiniteMagnitude }
        guard seeders > 0 else { return seeders == 0 ? -2 : -1 }
        return Double(seeders) / sqrt(max(128,megabytes ?? 2048))
    }
    var playable: Bool {
        if let hash = infoHash { return hash.count == 40 && hash.allSatisfy(\.isHexDigit) && (fileIdx ?? 0) >= 0 }
        return url?.hasPrefix("https://") == true
    }
}

struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum API {
    static let provider = "https://torrentio.strem.fun"
    static let catalog = "https://v3-cinemeta.strem.io"
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 16
        config.timeoutIntervalForResource = 25
        return URLSession(configuration: config)
    }()
    static func endpoint(_ text: String) throws -> String {
        let link = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "stremio://", with: "https://")
        if link.isEmpty { return provider }
        guard let u = URL(string: link), u.scheme == "https", u.host == "torrentio.strem.fun",
              u.user == nil, u.password == nil, u.port == nil, u.query == nil, u.fragment == nil,
              u.absoluteString.hasSuffix("/manifest.json") else {
            throw Failure("Paste a Torrentio install link ending in /manifest.json.")
        }
        return String(u.absoluteString.dropLast("/manifest.json".count))
    }
    static func fetch<T: Decodable>(_ path: String, _ type: T.Type) async throws -> T {
        guard let url = URL(string: path) else { throw Failure("Invalid request.") }
        let (data,response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw Failure(status == 404 ? "No matching title found." : "Service unavailable (\(status)). Try again shortly.")
        }
        do { return try JSONDecoder().decode(type, from: data) }
        catch { throw Failure("The service returned an unreadable response.") }
    }
    static func movies(_ query: String, kind: String = "movie") async throws -> [Movie] {
        struct Results: Decodable { let metas: [Movie] }
        if query.range(of: "^tt[0-9]{6,12}$", options: .regularExpression) != nil { return [try await movie(query,kind:kind)] }
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        let extra = query.isEmpty ? "" : "/search=" + encoded
        return try await fetch("\(catalog)/catalog/\(kind)/top\(extra).json", Results.self).metas
    }
    static func movie(_ id: String, kind: String = "movie") async throws -> Movie {
        struct Detail: Decodable { let meta: Movie }
        return try await fetch("\(catalog)/meta/\(kind)/\(id).json", Detail.self).meta
    }
    private static let recentSeries = LookupCache<SeriesDetails>()
    private static let recentStreams = LookupCache<[Stream]>()
    static func episodes(_ id: String, fresh: Bool = false) async throws -> [Episode] {
        let result = try await seriesDetails(id,fresh:fresh)
        if result.episodes.isEmpty { throw Failure("No released episodes found.") }
        return result.episodes
    }
    struct SeriesDetails {
        let title: Movie
        let episodes: [Episode]
    }
    static func seriesDetails(_ id: String, fresh: Bool = false) async throws -> SeriesDetails {
        if !fresh, let cached = await recentSeries.get(id) { return cached }
        // Decode credits from the same response as the episode list.
        struct Series: Decodable {
            let title: Movie
            let videos: [Episode]
            enum Key: String, CodingKey { case videos }
            init(from decoder: Decoder) throws {
                title = try Movie(from:decoder)
                let c = try decoder.container(keyedBy:Key.self)
                videos = try c.decodeIfPresent([Episode].self,forKey:.videos) ?? []
            }
        }
        struct Detail: Decodable { let meta: Series }
        let meta = try await fetch("\(catalog)/meta/series/\(id).json",Detail.self).meta
        let all = meta.videos
        let today = Date.now.ISO8601Format()
        var seen = Set<String>()
        let episodes = all.filter {
            guard let season = $0.season, season > 0, $0.index > 0,
                  ($0.released ?? "").prefix(10) <= today.prefix(10) else { return false }
            return seen.insert("\(season):\($0.index)").inserted
        }.sorted { ($0.season!, $0.index) < ($1.season!, $1.index) }
        let result = SeriesDetails(title:meta.title,episodes:episodes)
        await recentSeries.put(result,for:id)
        return result
    }
    static func streams(_ id: String, base: String, kind: String = "movie", fresh: Bool = false) async throws -> [Stream] {
        struct Results: Decodable { let streams: [Stream] }
        let link = "\(base)/stream/\(kind)/\(id).json"
        if !fresh, base == provider, let cached = await recentStreams.get(link) { return cached }
        let choices = try await fetch(link, Results.self).streams.filter(\.playable)
        // Custom providers and potentially signed HTTPS URLs are always fetched live.
        if base == provider && !choices.isEmpty && choices.allSatisfy({ $0.url == nil }) {
            await recentStreams.put(choices,for:link)
        }
        return choices
    }
}

private actor LookupCache<Value: Sendable> {
    private var entries: [String:(ContinuousClock.Instant,Value)] = [:]
    func get(_ key: String) -> Value? {
        guard let (date, value) = entries[key], date.duration(to:.now) < .seconds(90) else { return nil }
        return value
    }
    func put(_ value: Value, for key: String) {
        if entries.count >= 6, let oldest = entries.min(by:{ $0.value.0 < $1.value.0 }) {
            entries.removeValue(forKey:oldest.key)
        }
        entries[key] = (.now,value)
    }
}

// Downsample before decoding. Keep compressed artwork on disk and only a few thumbnails in RAM.
actor Artwork {
    static let shared = Artwork()
    private let cache = NSCache<NSString, CGImage>()
    private let session: URLSession
    init() {
        cache.totalCostLimit = 10 * 1024 * 1024
        let config = URLSessionConfiguration.default
        let folder = URL.cachesDirectory.appending(path:"local.shelf.movieplayer/Posters",directoryHint:.isDirectory)
        try? FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        config.urlCache = URLCache(memoryCapacity: 512 * 1024, diskCapacity: 80 * 1024 * 1024, directory:folder)
        config.httpMaximumConnectionsPerHost = 5
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 12
        session = URLSession(configuration: config)
    }
    func image(_ link: String?, size: Int) async -> CGImage? {
        guard let link, let u = URL(string: link), u.scheme == "https" else { return nil }
        let key = "\(size)\(link)" as NSString
        if let existing = cache.object(forKey: key) { return existing }
        guard let (data,_) = try? await session.data(from: u), !Task.isCancelled,
              let src = CGImageSourceCreateWithData(data as CFData,nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: size,
            kCGImageSourceShouldCacheImmediately: true]
        guard let img = CGImageSourceCreateThumbnailAtIndex(src,0,options as CFDictionary) else { return nil }
        cache.setObject(img, forKey: key, cost: img.bytesPerRow * img.height)
        return img
    }
}
