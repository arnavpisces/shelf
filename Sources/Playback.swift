import SwiftUI
import CryptoKit

// Re-resolve the original choice through the same installed provider on explicit Resume.
// Never persist a provider link, signed media URL or raw peer identifier in history.
struct ResumeSource: Codable {
    let provider: UUID
    let fingerprint: Data
    let peer: Bool

    init?(_ stream: Stream) {
        guard let id = stream.addonID, let key = Self.key(stream) else { return nil }
        provider = id
        fingerprint = key
        peer = stream.infoHash != nil
    }

    private static func key(_ stream: Stream) -> Data? {
        let identity = stream.infoHash.map { "p2p:\($0.lowercased()):\(stream.fileIdx ?? -1)" }
            ?? stream.url.map { "url:" + $0 }
        return identity.map { Data(SHA256.hash(data:Data($0.utf8))) }
    }

    func matches(_ stream: Stream) -> Bool {
        provider == stream.addonID && Self.key(stream) == fingerprint
    }
}

struct Entry: Codable, Identifiable {
    var movie: Movie
    var position, duration: Int
    var source: ResumeSource?
    var finished: Bool { fraction >= 0.97 }
    var remaining: String { "\(max(1,(duration-position+59)/60)) min left" }
    var id: String { movie.id }
    var fraction: Double { Double(position) / Double(max(duration,1)) }
    var timestamp: String { String(format: "%d:%02d:%02d",position/3600,position/60%60,position%60) }
}

// A matching provider and fingerprint are the only path to automatic playback.
// Legacy history and expired links always need a new, explicit choice.
enum ResumeLookup {
    case exact(Stream)
    case suggest(Stream)
    case unavailable(String)

    typealias Lookup = @Sendable (String, String, StreamAddon) async throws -> [Stream]

    static func resolve(_ entry: Entry, providers: [StreamAddon],
                        load: @escaping Lookup = { try await AddonAPI.streams($0, kind:$1, addon:$2) }) async throws -> Self {
        let movie = entry.movie
        let eligible = providers.filter { $0.accepts(movie.kind, movie.streamID) }
        guard !eligible.isEmpty else { return .unavailable("Enable a stream add-on for this title.") }
        var batches = Array(repeating:[Stream](),count:eligible.count)
        let original = eligible.firstIndex { $0.id == entry.source?.provider }
        if let original, let source = entry.source {
            try Task.checkCancellation()
            batches[original] = (try? await load(movie.streamID,movie.kind,eligible[original])) ?? []
            try Task.checkCancellation()
            if let match = batches[original].first(where:source.matches) { return .exact(match) }
        }
        try Task.checkCancellation()
        await withTaskGroup(of:(Int,[Stream]).self) { group in
            for (i,provider) in eligible.enumerated() where i != original {
                group.addTask { (i,(try? await load(movie.streamID,movie.kind,provider)) ?? []) }
            }
            for await (i,streams) in group { batches[i] = streams }
        }
        try Task.checkCancellation()
        let choices = batches.flatMap { $0 }
        guard let best = StreamList.fastest(choices) else {
            return .unavailable("No streams available right now. Try again or check your add-ons.")
        }
        return .suggest(best)
    }
}

struct ResumeOffer {
    let entry: Entry
    let fromStart: Bool
    let result: ResumeLookup
}

@MainActor final class Library: ObservableObject {
    @Published var saved: [Movie] = load("saved") {
        didSet { Self.write(saved,"saved") }
    }
    @Published var recent: [Entry] = load("recent") {
        didSet { Self.write(recent,"recent") }
    }
    @Published private(set) var watchedEpisodes: [String] = load("watchedEpisodes") {
        didSet { Self.write(watchedEpisodes,"watchedEpisodes") }
    }
    private static func load<T: Decodable>(_ key: String) -> [T] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([T].self,from:data)) ?? []
    }
    private static func write<T: Encodable>(_ value: T, _ key: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(value),forKey:key)
    }
    func contains(_ movie: Movie) -> Bool { saved.contains { $0.id == movie.id } }
    func toggle(_ movie: Movie) {
        if contains(movie) { saved.removeAll { $0.id == movie.id } }
        else { saved.insert(movie.seriesRoot,at:0) }
    }
    func progress(_ movie: Movie) -> Entry? { recent.first { !$0.finished && $0.id == movie.id && (movie.episode == nil || $0.movie.streamID == movie.streamID) } }
    func remember(_ entry: Entry) {
        guard entry.position > 0 else { return }
        if entry.movie.kind == "series", entry.movie.episode != nil, entry.fraction >= 0.97,
           !watchedEpisodes.contains(entry.movie.streamID) {
            watchedEpisodes.append(entry.movie.streamID)
        }
        var next = recent.filter { $0.id != entry.id }
        next.insert(entry,at:0)
        recent = Array(next.prefix(40))
    }
}

private final class EngineSession {
    let helper = Process(), input = Pipe(), output = Pipe()
    init(prepare: Bool) throws {
        helper.executableURL = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("shelf-engine")
        helper.arguments = prepare ? ["--prepare"] : []
        helper.standardInput = input
        helper.standardOutput = output
        helper.standardError = FileHandle.nullDevice
        try helper.run()
    }
    func close() { try? input.fileHandleForWriting.close() }
    deinit { close() }
}

@MainActor final class Playback: ObservableObject {
    @Published private(set) var session: PlayerSession?
    @Published var error: String?
    private var active: EngineSession?
    private var prepared: EngineSession?

    // Bootstrap routing only. No title or hash leaves Shelf until selection.
    func prepare() {
        guard prepared == nil, session == nil else { return }
        prepared = try? EngineSession(prepare:true)
    }
    func discardPrepared() { prepared = nil }

    func stop() {
        session?.close()
        session = nil
        active?.close()
        active = nil
    }

    func start(_ movie: Movie, _ stream: Stream, _ resume: Bool, _ library: Library) {
        stop()
        error = nil
        defer { discardPrepared() }
        let player = PlayerSession(movie:movie,library:library,resume:resume,release:stream.label,source:ResumeSource(stream))
        session = player
        player.finish = { [weak self, weak player] failure in
            guard let self, let player, player === self.session else { return }
            self.stop()
            self.error = failure
        }
        if let hash = stream.infoHash {
            player.status = "Finding peers…"
            do {
                let engine: EngineSession
                if let ready = prepared, ready.helper.isRunning { engine = ready }
                else { engine = try EngineSession(prepare:false) }
                active = engine
                var payload: [String:Any] = ["infoHash":hash]
                payload["fileIdx"] = stream.fileIdx
                let data = try JSONSerialization.data(withJSONObject:payload) + Data([10])
                try engine.input.fileHandleForWriting.write(contentsOf:data)
                listen(engine.output,player)
            } catch {
                player.finish("Could not launch the streaming engine.")
                return
            }
        } else {
            guard let address = stream.url, let url = URL(string:address),
                  url.scheme?.lowercased() == "https", url.host?.isEmpty == false, url.user == nil, url.password == nil else {
                player.finish("Unsupported stream URL.")
                return
            }
            player.address = address
        }
        // Yield to SwiftUI so the source sheet can dismiss and the player
        // can be cancelled while the helper is acquiring metadata.
        Task { [weak self, weak player] in
            guard let player, self?.session === player else { return }
            player.start()
        }
    }

    private func listen(_ output: Pipe, _ player: PlayerSession) {
        Task { [weak self, weak player] in
            do {
                for try await line in output.fileHandleForReading.bytes.lines {
                    guard let player, self?.session === player else { return }
                    let parts = line.split(separator:" ")
                    switch parts.first {
                    case "ready" where parts.count == 2:
                        let address = String(parts[1])
                        guard let url = URL(string:address), url.scheme == "http",
                              url.host == "127.0.0.1", url.port != nil, player.address == nil else {
                            player.finish("Invalid stream address.")
                            return
                        }
                        player.address = address
                    case "stats" where parts.count == 3: player.stats = "\(parts[1]) peers   ·   \(parts[2]) MiB/s"
                    case "error": player.finish(String(line.dropFirst(6))); return
                    default: break
                    }
                }
            } catch { /* The engine also closes its pipe on normal cancellation. */ }
            if let player, self?.session === player { player.finish("Streaming engine disconnected.") }
        }
    }
}

struct PlayerTrack: Identifiable {
    let id: Int
    let name: String
}

@MainActor final class PlayerSession: ObservableObject {
    let surface = ShelfSurface(frame:NSRect(x:0,y:0,width:640,height:360))
    let movie: Movie
    private let library: Library
    private let startAt: Int
    private let resumeSource: ResumeSource?
    private var savedAt = 0
    private var started = false
    private var lastUpdate = 0.0
    private var lastPosition = 0.0
    private var lastCache = 0.0
    var finish: (String?) -> Void = { _ in }
    var address: String? { didSet { loadIfReady() } }
    @Published var status = "Opening video…"
    @Published var stats = ""
    @Published private(set) var paused = false
    @Published private(set) var position = 0.0
    @Published private(set) var duration = 0.0
    @Published private(set) var ranges: [ClosedRange<Double>] = []
    @Published private(set) var subtitles = [PlayerTrack]()
    @Published private(set) var audio = [PlayerTrack]()
    @Published private(set) var chapters = [(String,Double)]()
    @Published private(set) var sid = 0
    @Published private(set) var aid = 0
    @Published private(set) var delay = 0.0
    @Published private(set) var scale = 1.0
    @Published private(set) var color = "#FFFFFF"
    @Published private(set) var autoSync = true
    @Published private(set) var sync = "Listening"
    @Published private(set) var speed = 1.0
    @Published private(set) var volume = 100.0
    @Published private(set) var muted = false
    private(set) var decoder = ""
    private(set) var firstFrame: TimeInterval?
    private(set) var restart: TimeInterval?

    @Published private(set) var captionLanguage = CaptionLanguage.preferred
    @Published private(set) var captionNote = ""
    @Published private(set) var findingCaptions = false
    private var captionTask: Task<Void,Never>?
    private var captionRows = [[String:Any]]()
    private var reviewed = false
    private var nextMatch = 0
    private var fps = 0.0
    private let release: String
    #if SHELF_TEST
    private(set) var hasSubtitleText = false
    #endif

    init(movie: Movie, library: Library, resume: Bool, release: String = "", source: ResumeSource? = nil) {
        resumeSource = source
        self.release = release
        self.movie = movie
        self.library = library
        startAt = resume ? max(0,library.progress(movie)?.position ?? 0) : 0
    }

    func start() {
        surface.event = { [weak self] name, value in self?.receive(name,value) }
        guard surface.start() else { finish("Could not initialize video playback."); return }
        started = true
        loadIfReady()
    }

    private func loadIfReady() {
        guard started, let address else { return }
        status = "Opening video…"
        surface.send(["loadfile",address,"replace","-1","start=\(startAt)"])
    }

    func close() {
        cancelLookup()
        if started { save() }
        started = false
        finish = { _ in }
        surface.stop()
    }

    private func save() {
        guard restart != nil, duration > 0, lastPosition > 0 else { return }
        savedAt = Int(lastPosition)
        library.remember(Entry(movie:movie,position:savedAt,duration:Int(duration),source:resumeSource))
    }

    func togglePause() { surface.send(["cycle","pause"]) }
    func seek(_ value: Double, relative: Bool = false) {
        surface.send(["seek",String(value),relative ? "relative+exact" : "absolute+exact"])
    }
    func set(_ key: String, _ value: String) { surface.send(["set",key,value]) }
    func setAuto(_ on: Bool) { surface.send(["script-message","shelf-sync",on ? "yes" : "no"]) }
    func adjustDelay(_ seconds: Double) {
        setAuto(false)
        set("sub-delay",String(seconds))
    }
    func addSubtitle(_ url: URL) {
        guard url.isFileURL, ["srt","vtt","ass","ssa","sub","sup"].contains(url.pathExtension.lowercased()) else { return }
        cancelLookup()
        surface.send(["sub-add",url.path,"select"])
    }

    private func cancelLookup() {
        reviewed = true
        captionTask?.cancel()
        captionTask = nil
        findingCaptions = false
        captionNote = ""
    }

    func chooseSubtitle(_ id: Int) {
        cancelLookup()
        set("sid",id == 0 ? "no" : String(id))
    }

    func setCaptionLanguage(_ language: CaptionLanguage) {
        UserDefaults.standard.set(language.rawValue,forKey:CaptionLanguage.key)
        captionLanguage = language
        nextMatch = 0
        cancelLookup()
        reviewed = false
        selectCaptions()
    }

    private func selectCaptions() {
        guard !reviewed, started, captionRows.contains(where:{ $0["type"] as? String == "video" }) else { return }
        reviewed = true
        if let id = captionLanguage.embedded(captionRows) {
            chooseSubtitle(id)
        } else {
            chooseSubtitle(0)
            findCaptions()
        }
    }

    var canSearch: Bool {
        CaptionLanguage.online && captionLanguage != .off && OnlineSubtitles.endpoint(movie) != nil
    }

    func findCaptions() {
        guard started, canSearch, !findingCaptions else { return }
        cancelLookup()
        findingCaptions = true
        captionNote = "Finding subtitles…"
        captionTask = Task { [weak self,movie,captionLanguage,release,fps,nextMatch] in
            do {
                let result = try await OnlineSubtitles.fetch(movie:movie,language:captionLanguage,
                    release:release,fps:fps,from:nextMatch)
                guard !Task.isCancelled, let self, self.started else { return }
                self.findingCaptions = false
                guard let result else { self.captionNote = "No \(captionLanguage.label) match"; return }
                self.nextMatch = (result.index + 1) % result.count
                let title = "OpenSubtitles \(result.index + 1)"
                self.captionNote = result.count > 1 ? "Match \(result.index + 1) of \(result.count)" : "One match"
                if let track = self.captionRows.first(where:{ $0["title"] as? String == title && $0["lang"] as? String == captionLanguage.rawValue }),
                   let id = track["id"] as? Int {
                    self.set("sid",String(id))
                } else if !self.surface.attachSubtitle(result.data,language:captionLanguage.rawValue,title:title) {
                    self.captionNote = "Couldn’t load subtitles"
                }
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.findingCaptions = false
                self.captionNote = "Subtitles unavailable"
            }
        }
    }

    private func receive(_ name: String, _ value: Any) {
        let n = value as? NSNumber
        let number = n?.doubleValue ?? 0
        guard number.isFinite, abs(number) < 1e12 else { return }
        let now = ProcessInfo.processInfo.systemUptime
        switch name {
        #if SHELF_TEST
        case "sub-text": hasSubtitleText = !(value as? String ?? "").isEmpty
        #endif
        case "container-fps": fps = number
        case "caption-failed": captionNote = "Couldn’t load subtitles"
        case "frame": firstFrame = now
        case "playing": restart = now; status = ""; if movie.imdbURL != nil { selectCaptions() }
        case "failed": finish("Could not play this video. Try another source.")
        case "finished":
            if duration > 0 { lastPosition = duration }
            finish(nil)
        case "time-pos" where n != nil:
            lastPosition = number
            if now - lastUpdate >= 0.18 || abs(position-number) > 1 || paused {
                position = number
                lastUpdate = now
            }
            // Save the first playable second, then checkpoint and flush again on Back.
            if (savedAt == 0 && number >= 1) || abs(Int(number)-savedAt) >= 15 { save() }
        case "duration" where number > 0: duration = number
        case "pause": paused = n?.boolValue ?? false
        case "paused-for-cache" where restart != nil: status = n?.boolValue == true ? "Buffering…" : ""
        case "demuxer-cache-state" where now-lastCache >= 0.4:
            guard let data = value as? [String:Any], let spans = data["seekable-ranges"] as? [[String:Double]] else { return }
            let next = spans.compactMap { span -> ClosedRange<Double>? in
                guard let a = span["start"], let b = span["end"], a.isFinite, b.isFinite, a < b else { return nil }
                return max(0,a)...max(0,b)
            }
            if ranges != next { ranges = next }
            lastCache = now
        case "track-list":
            let rows = value as? [[String:Any]] ?? []
            func tracks(_ kind: String) -> [PlayerTrack] {
                rows.compactMap { row in
                    guard row["type"] as? String == kind, let id = row["id"] as? Int else { return nil }
                    let lang = (row["lang"] as? String).map { Locale.current.localizedString(forLanguageCode:$0) ?? $0 }
                    let text = [lang,row["title"] as? String].compactMap { $0 }.joined(separator:" · ")
                    return PlayerTrack(id:id,name:text.isEmpty ? "Track \(id)" : "\(id). \(text.prefix(64))")
                }
            }
            subtitles = tracks("sub")
            audio = tracks("audio")
            captionRows = rows
            if restart != nil && movie.imdbURL != nil { selectCaptions() }
        case "chapter-list":
            chapters = (value as? [[String:Any]] ?? []).enumerated().compactMap { i,row in
                guard let time = row["time"] as? Double else { return nil }
                return (row["title"] as? String ?? "Chapter \(i+1)",time)
            }
        case "sid": sid = n?.intValue ?? 0
        case "aid": aid = n?.intValue ?? 0
        case "sub-delay": delay = number
        case "sub-scale": scale = number
        case "sub-color": color = (value as? String ?? "#FFFFFF").uppercased()
        case "speed": speed = number
        case "volume": volume = number
        case "mute": muted = n?.boolValue ?? false
        case "hwdec-current": decoder = value as? String ?? ""
        case "user-data/shelf/sync-status": sync = value as? String ?? "Listening"
        case "user-data/shelf/auto": autoSync = n?.boolValue ?? true
        default: break
        }
    }
}
