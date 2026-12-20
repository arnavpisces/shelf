import SwiftUI

struct Entry: Codable, Identifiable {
    var movie: Movie
    var position, duration: Int
    var id: String { movie.id }
    var fraction: Double { Double(position) / Double(max(duration,1)) }
    var timestamp: String { String(format: "%d:%02d:%02d",position/3600,position/60%60,position%60) }
}

@MainActor final class Library: ObservableObject {
    @Published var saved: [Movie] = load("saved") {
        didSet { Self.write(saved,"saved") }
    }
    @Published var recent: [Entry] = load("recent") {
        didSet { Self.write(recent,"recent") }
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
    func progress(_ movie: Movie) -> Entry? { recent.first { $0.id == movie.id && (movie.episode == nil || $0.movie.streamID == movie.streamID) } }
    func remember(_ entry: Entry) {
        guard entry.position >= 5 else { return }
        var next = recent.filter { $0.id != entry.id }
        if entry.fraction < 0.97 { next.insert(entry,at:0) }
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
    @Published var title = ""
    @Published var status = ""
    @Published var stats = ""
    @Published var error: String?
    @Published var installMessage: String?
    @Published var installing = false
    func setupPlayer() {
        guard !installing else { return }
        let process = Process()
        process.executableURL = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("shelf-engine")
        process.arguments = ["--setup"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        installing = true
        let failure = "Player setup failed. Check your connection and available disk space."
        process.terminationHandler = { [weak self] result in
            Task { @MainActor in
                self?.installMessage = result.terminationStatus == 0 ? nil : failure
                self?.installing = false
            }
        }
        do {
            try process.run()
            Task {
                try? await Task.sleep(for:.milliseconds(250))
                if installing { installMessage = "Setting up mpv from GitHub · 49 MB once. Browse while it downloads." }
            }
        } catch { installMessage = failure; installing = false }
    }
    private var active: EngineSession?
    private var prepared: EngineSession?

    // The DHT can bootstrap in the picker. Send the hash only on explicit selection.
    func prepare() {
        guard prepared == nil, active == nil else { return }
        prepared = try? EngineSession(prepare:true)
    }
    func discardPrepared() { prepared = nil }
    private var last: Entry?
    private var library: Library?
    private var generation = 0

    func stop() {
        generation += 1
        if let last { library?.remember(last) }
        last = nil
        active?.close()
        active = nil
        title = ""; status = ""; stats = ""
    }
    func start(_ movie: Movie, _ stream: Stream, _ resume: Bool, _ library: Library) {
        stop()
        self.library = library
        error = nil
        let token = generation
        let response: Pipe
        defer { discardPrepared() }
        let start = resume ? max(0,(library.progress(movie)?.position ?? 0) - 3) : 0
        var payload: [String: Any] = ["title":movie.playbackTitle,"start":start]
        if let hash = stream.infoHash {
            payload["infoHash"] = hash
            payload["fileIdx"] = stream.fileIdx
        } else { payload["url"] = stream.url }
        do {
            let line = try JSONSerialization.data(withJSONObject:payload) + Data([10])
            let session: EngineSession
            if stream.infoHash != nil, let ready = prepared, ready.helper.isRunning {
                session = ready
            } else {
                session = try EngineSession(prepare:false)
            }
            active = session
            response = session.output
            try session.input.fileHandleForWriting.write(contentsOf:line)
        } catch {
            stop(); self.error = "Could not launch the playback helper."; return
        }
        title = movie.playbackTitle
        status = stream.infoHash == nil ? "Opening stream…" : "Finding peers…"
        Task {
            do {
                for try await line in response.fileHandleForReading.bytes.lines {
                    guard generation == token else { return }
                    let parts = line.split(separator:" ")
                    switch parts.first {
                    case "buffer": status = "Loading video…"
                    case "stats" where parts.count == 3: stats = "\(parts[1]) peers   ·   \(parts[2]) MiB/s"
                    case "position" where parts.count == 3:
                        if let p = Int(parts[1]), let d = Int(parts[2]), d > 0 {
                            let entry = Entry(movie:movie,position:p,duration:d)
                            if last == nil || abs(p - (library.progress(movie)?.position ?? 0)) >= 15 {
                                library.remember(entry)
                            }
                            last = entry
                            status = "Playing in mpv   ·   \(entry.timestamp)"
                        }
                    case "error": error = String(line.dropFirst(6))
                    default: break
                    }
                }
            } catch { if generation == token { self.error = "Playback helper disconnected." } }
            if generation == token {
                if last == nil && error == nil { error = "Playback ended before video started. Try another source." }
                stop()
            }
        }
    }
}
