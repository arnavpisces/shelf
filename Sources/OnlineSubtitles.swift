import Foundation

enum CaptionLanguage: String, CaseIterable {
    case english = "eng", hindi = "hin", tamil = "tam", telugu = "tel", malayalam = "mal"
    case kannada = "kan", bengali = "ben", marathi = "mar", urdu = "urd", punjabi = "pan"
    case spanish = "spa", french = "fre", german = "ger", italian = "ita", portuguese = "por"
    case chinese = "chi", japanese = "jpn", korean = "kor", arabic = "ara", russian = "rus"
    case off = "off"

    static let key = "subtitles.preferred"
    static let onlineKey = "subtitles.online"
    static var preferred: Self {
        Self(rawValue:UserDefaults.standard.string(forKey:key) ?? "") ?? .english
    }
    static var online: Bool { UserDefaults.standard.object(forKey:onlineKey) as? Bool ?? true }
    var label: String { String(describing:self).capitalized }
    var aliases: [String] {
        let two = ["fre":"fr","ger":"de","chi":"zh"][rawValue] ?? Locale.Language(identifier:rawValue).languageCode?.identifier(.alpha2)
        return [rawValue,two,["fre":"fra","ger":"deu","chi":"zho"][rawValue]].compactMap { $0 }
    }
    func matches(_ code: String?) -> Bool {
        guard self != .off, let key = code?.lowercased().split(whereSeparator:{ "-_".contains($0) }).first else { return false }
        return aliases.contains(String(key))
    }

    func embedded(_ tracks: [[String:Any]]) -> Int? {
        guard self != .off else { return nil }
        var best: (id:Int, score:Int)?
        for track in tracks where track["type"] as? String == "sub" {
            guard let id = track["id"] as? Int, track["forced"] as? Bool != true else { continue }
            let title = (track["title"] as? String ?? "").lowercased()
            let words = title.split(whereSeparator:{ !$0.isLetter })
            let lang = track["lang"] as? String
            let inferred = (lang == nil || lang == "und" || lang == "") && words.contains(Substring(label.lowercased()))
            guard matches(lang) || inferred, !words.contains("forced"), !words.contains("commentary") else { continue }
            let score = (track["external"] as? Bool == true ? 0 : 4)
                + (track["default"] as? Bool == true ? 1 : 0)
                + (track["hearing-impaired"] as? Bool == true || words.contains("sdh") ? 0 : 2)
            if score > (best?.score ?? -1) { best = (id,score) }
        }
        return best?.id
    }
}

enum OnlineSubtitles {
    struct Candidate: Decodable, Sendable {
        let url: String
        let lang: String
        let subtitleFileName, movieReleaseName, releaseGroup: String?
        let fpsMilli, season, episode: Int?
        var link: URL? {
            guard let link = URL(string:url), link.scheme == "https", link.user == nil, link.password == nil,
                  link.port == nil, let host = link.host,
                  host.range(of:#"^subs[0-9]*\.strem\.io$"#,options:.regularExpression) != nil,
                  link.path.contains("/download/") else { return nil }
            return link
        }
    }
    struct Match: Sendable {
        let data: Data
        let index, count: Int
    }

    static func endpoint(_ movie: Movie) -> URL? {
        guard movie.imdbURL != nil else { return nil }
        if movie.kind == "series" {
            guard let season = movie.season, season >= 0, let episode = movie.episode, episode >= 0 else { return nil }
        } else if movie.season != nil || movie.episode != nil { return nil }
        return URL(string:"https://opensubtitles-v3.strem.io/subtitles/\(movie.kind)/\(movie.streamID).json")
    }

    private static func tokens(_ s: String) -> Set<String> {
        Set(s.lowercased().split { !$0.isLetter && !$0.isNumber }.filter { $0.count > 1 }.map(String.init))
    }

    // Only the ID is sent to the catalog. Compare the release and frame rate locally.
    static func ranked(_ data: Data, movie: Movie, language: CaptionLanguage, release: String, fps: Double) throws -> [URL] {
        struct Row: Decodable {
            let entry: Candidate?
            init(from decoder: Decoder) throws { entry = try? Candidate(from:decoder) }
        }
        struct Response: Decodable { let subtitles: [Row] }
        let rows = try JSONDecoder().decode(Response.self,from:data).subtitles
        let terms = tokens(String(release.prefix(1024)))
        var scored = [(url:URL, score:Int)]()
        var seen = Set<URL>()
        for row in rows {
            guard let s = row.entry, language.matches(s.lang), let url = s.link, seen.insert(url).inserted else { continue }
            if movie.kind == "series" {
                if let season = s.season, season != movie.season { continue }
                if let episode = s.episode, episode != movie.episode { continue }
            }
            let words = tokens([s.subtitleFileName,s.movieReleaseName].compactMap { $0 }.joined(separator:" "))
            guard !words.contains("forced"), !words.contains("commentary") else { continue }
            var score = min(12,words.intersection(terms).count)
            if let group = s.releaseGroup?.lowercased(), terms.contains(group) { score += 10 }
            if let rate = s.fpsMilli, rate > 0, fps > 0 {
                let delta = abs(Double(rate)/1000 - fps)
                score += delta < 0.05 ? 6 : (delta > 0.5 ? -12 : 0)
            }
            if !words.isDisjoint(with:["hi","sdh"]) { score -= 1 }
            scored.append((url,score))
        }
        return scored.sorted { $0.score > $1.score }.map(\.url)
    }

    private static let cache = LookupCache<Data>()
    static func valid(_ data: Data) -> Bool {
        guard data.count <= 2*1024*1024, !data.contains(0), let text = String(data:data,encoding:.utf8) else { return false }
        return String(text.prefix(1024)).trimmingCharacters(in:CharacterSet(charactersIn:"\u{FEFF}")).range(of:#"^\s*(?:[0-9]+\s+)?\d{1,3}:\d{2}:\d{2}[,.]\d{3}\s*-->\s*\d{1,3}:\d{2}:\d{2}[,.]\d{3}"#,options:.regularExpression) != nil
    }

    static func fetch(movie: Movie, language: CaptionLanguage, release: String, fps: Double, from start: Int) async throws -> Match? {
        guard language != .off, let url = endpoint(movie) else { return nil }
        let data: Data
        if let hit = await cache.get(url.absoluteString) { data = hit }
        else {
            data = try await AddonAPI.data(url,limit:1024*1024)
            try Task.checkCancellation()
            await cache.put(data,for:url.absoluteString)
        }
        let files = try ranked(data,movie:movie,language:language,release:release,fps:fps)
        guard !files.isEmpty else { return nil }
        for offset in 0..<min(3,files.count) {
            try Task.checkCancellation()
            let index = (start+offset)%files.count
            let file = files[index]
            if let hit = await cache.get(file.absoluteString) {
                return Match(data:hit,index:index,count:files.count)
            }
            guard let srt = try? await AddonAPI.data(file,limit:2*1024*1024), valid(srt) else { continue }
            try Task.checkCancellation()
            await cache.put(srt,for:file.absoluteString)
            return Match(data:srt,index:index,count:files.count)
        }
        throw Failure("Couldn’t load subtitles")
    }
}
