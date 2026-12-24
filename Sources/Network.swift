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
    func selecting(_ item: Episode) -> Movie {
        var copy = self
        copy.season = item.season
        copy.episode = item.index
        return copy
    }
    func nextEpisode(in released: [Episode]) -> Episode? {
        guard kind == "series", let season, let episode else { return nil }
        return released.first { ($0.season ?? 0, $0.index) > (season,episode) }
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
    let name, released, thumbnail: String?
    var index: Int { episode ?? number ?? 0 }
    var label: String { "\(index). " + (name ?? "Episode \(index)") }
}

enum SizeBand: String, CaseIterable {
    case all = "All sizes", small = "Under 1 GB", medium = "1–2 GB", large = "2–5 GB"
    case hd = "5–10 GB", high = "10–20 GB", huge = "20 GB+", unknown = "Unknown size"

    func includes(_ mb: Double?) -> Bool {
        if self == .all { return true }
        guard let mb else { return self == .unknown }
        switch mb / 1024 {
        case ..<1: return self == .small
        case ..<2: return self == .medium
        case ..<5: return self == .large
        case ..<10: return self == .hd
        case ..<20: return self == .high
        default: return self == .huge
        }
    }
}

struct StreamList {
    let all: [Stream]
    private struct Row {
        let quality: String
        let size: Double?
        let score: Double
        let seeders: Int
        init(_ item: Stream) {
            quality = item.quality
            size = item.megabytes
            seeders = item.seeders
            if item.infoHash == nil { score = .greatestFiniteMagnitude }
            else if seeders > 0 { score = Double(seeders) / sqrt(max(128,size ?? 2048)) }
            else { score = seeders == 0 ? -2 : -1 }
        }
    }
    // Reuse Fast start scoring without sorting four full lists for a single pick.
    static func fastest(_ streams: [Stream]) -> Stream? {
        var best: Stream?
        var score = -Double.infinity
        for stream in streams {
            let candidate = Row(stream).score
            if candidate > score { best = stream; score = candidate }
        }
        return best
    }

    private let rows: [Row]
    private let fast, seeded, smallest, largest: [Int]
    let qualities: [String]

    init(_ items: [Stream]) {
        all = items
        let parsed = items.map(Row.init)
        rows = parsed
        qualities = Set(parsed.map(\.quality)).filter { !$0.isEmpty }.sorted()
        fast = items.indices.sorted { parsed[$0].score > parsed[$1].score }
        seeded = items.indices.sorted { parsed[$0].seeders > parsed[$1].seeders }
        smallest = items.indices.sorted { (parsed[$0].size ?? .infinity) < (parsed[$1].size ?? .infinity) }
        largest = items.indices.sorted { (parsed[$0].size ?? -1) > (parsed[$1].size ?? -1) }
    }

    func results(order: String, quality: String, size: SizeBand) -> [Stream] {
        let indices: [Int]
        switch order {
        case "Fast start": indices = fast
        case "Most seeders": indices = seeded
        case "Smallest first": indices = smallest
        case "Largest first": indices = largest
        default: indices = Array(all.indices)
        }
        return indices.compactMap { i in
            let row = rows[i]
            guard quality.isEmpty || row.quality == quality, size.includes(row.size) else { return nil }
            return all[i]
        }
    }
}

struct Stream: Codable {
    let name, title, description, infoHash, url: String?
    let fileIdx: Int?
    var addonName: String?
    var addonID: UUID?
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
        if let size = label.range(of:"💾"), megabytes != nil, behaviorHints?.videoSize == nil {
            let parts = label[size.upperBound...].split(whereSeparator:\.isWhitespace)
            fields.append(parts.prefix(parts.first?.last?.isLetter == true ? 1 : 2).joined(separator:" "))
        }
        if let mb = megabytes, !label.contains("💾") || behaviorHints?.videoSize != nil {
            fields.append(mb >= 1024 ? String(format:"%.2f GB",mb / 1024) : String(format:"%.0f MB",mb))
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
    // Prefer the add-on's byte count. Many manifests only include a human-readable size.
    struct Hints: Codable {
        let videoSize: Double?
        init(from decoder: Decoder) throws {
            let fields = try? decoder.container(keyedBy:CodingKeys.self)
            let number = try? fields?.decode(Double.self,forKey:.videoSize)
            let string = try? fields?.decode(String.self,forKey:.videoSize)
            let bytes = number ?? string.flatMap(Double.init) ?? 0
            videoSize = bytes.isFinite && bytes > 0 ? bytes : nil
        }
    }
    var behaviorHints: Hints?
    private static let sizePattern = try! NSRegularExpression(
        pattern:#"(?i)(?<![\d.,])(\d+(?:[.,]\d+)?)\s*(Mi?B|Gi?B|Ti?B)\b"#)
    var megabytes: Double? {
        if let bytes = behaviorHints?.videoSize, bytes > 0 && bytes.isFinite { return bytes / 1048576 }
        let text = label.components(separatedBy:"💾").last ?? label
        guard let match = Self.sizePattern.firstMatch(in:text,range:NSRange(text.startIndex...,in:text)),
              let value = Range(match.range(at:1),in:text), let unit = Range(match.range(at:2),in:text),
              let n = Double(text[value].replacingOccurrences(of:",",with:".")), n > 0, n.isFinite else { return nil }
        switch text[unit].uppercased().first {
        case "T": return n*1024*1024
        case "G": return n*1024
        default: return n
        }
    }
    func requiredRate(minutes: Int?) -> Double? {
        guard let mb = megabytes, let minutes, minutes > 0 else { return nil }
        return mb / (60 * Double(minutes))
    }
    var playable: Bool {
        if let hash = infoHash { return hash.count == 40 && hash.allSatisfy(\.isHexDigit) && (fileIdx ?? 0) >= 0 }
        guard let url, let u = URL(string:url), u.scheme == "https", u.host?.isEmpty == false,
              u.user == nil, u.password == nil else { return false }
        return true
    }
}

struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum API {
    static let catalog = "https://v3-cinemeta.strem.io"
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 16
        config.timeoutIntervalForResource = 25
        return URLSession(configuration: config)
    }()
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
}

actor LookupCache<Value: Sendable> {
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
    func trim() { cache.removeAllObjects() }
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
