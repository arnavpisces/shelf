import Foundation
import Combine

// The SDK accepts short resource names (inherit the manifest filters) and
// resource descriptors (use the descriptor's own filters).
struct StreamAddon: Codable, Identifiable, Equatable, Sendable {
    struct Rule: Codable, Equatable, Sendable {
        let types: [String]
        let idPrefixes: [String]?
        func matches(_ type: String, _ id: String) -> Bool {
            types.contains(type) && (idPrefixes?.contains(where: { id.hasPrefix($0) }) ?? true)
        }
    }
    private struct Manifest: Decodable {
        struct Hints: Decodable { let configurationRequired: Bool? }
        struct Resource: Decodable {
            let name: String
            let types, idPrefixes: [String]?
        }
        enum Entry: Decodable {
            case short(String), full(Resource)
            init(from decoder: Decoder) throws {
                let value = try decoder.singleValueContainer()
                if let name = try? value.decode(String.self) { self = .short(name) }
                else { self = .full(try value.decode(Resource.self)) }
            }
        }
        let name, id: String
        let types, idPrefixes: [String]?
        let resources: [Entry]
        let behaviorHints: Hints?
    }

    let id: UUID
    let name: String
    let manifest: URL
    let rules: [Rule]
    var enabled = true
    let remember: Bool
    var host: String { manifest.host ?? "" }
    var formats: String {
        ["movie","series"].filter { type in rules.contains { $0.types.contains(type) } }
            .map { $0 == "movie" ? "Movies" : "TV shows" }.joined(separator:" & ")
    }
    func accepts(_ kind: String, _ video: String) -> Bool {
        enabled && rules.contains { $0.matches(kind,video) }
    }

    static func address(_ input: String) throws -> URL {
        var link = input.trimmingCharacters(in:.whitespacesAndNewlines)
        if link.lowercased().hasPrefix("stremio://") { link = "https://" + link.dropFirst(10) }
        guard link.utf8.count <= 8192, !link.contains("\\"),
              var parts = URLComponents(string:link), parts.scheme?.lowercased() == "https",
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil, parts.percentEncodedPath.hasSuffix("/manifest.json"),
              (1...65535).contains(parts.port ?? 443) else {
            throw Failure("Paste an HTTPS or stremio:// install link ending in /manifest.json.")
        }
        parts.scheme = "https"
        parts.host = host.lowercased()
        if parts.port == 443 { parts.port = nil }
        guard let url = parts.url else { throw Failure("Invalid add-on address.") }
        return url
    }

    static func parse(_ data: Data, at url: URL, remember: Bool) throws -> Self {
        guard let m = try? JSONDecoder().decode(Manifest.self, from:data),
              !m.id.isEmpty, !m.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
            throw Failure("This link did not return a valid add-on manifest.")
        }
        guard m.behaviorHints?.configurationRequired != true else {
            throw Failure("Configure this add-on on its website first, then paste its configured install link.")
        }
        let rules = m.resources.compactMap { resource -> Rule? in
            switch resource {
            case .short("stream"): return Rule(types:m.types ?? [],idPrefixes:m.idPrefixes)
            case .full(let r) where r.name == "stream": return Rule(types:r.types ?? [],idPrefixes:r.idPrefixes)
            default: return nil
            }
        }
        guard rules.contains(where:{ rule in
            rule.types.contains(where:{ ["movie","series"].contains($0) }) &&
            (rule.idPrefixes?.contains(where:{ "tt".hasPrefix($0) || $0.hasPrefix("tt") }) ?? true)
        }) else { throw Failure("This add-on does not provide movie or TV streams for IMDb titles.") }
        let title = m.name.components(separatedBy:.newlines).joined(separator:" ")
        return Self(id:UUID(),name:String(title.prefix(64)),manifest:url,rules:rules,remember:remember)
    }

    func streamURL(_ kind: String, _ video: String) throws -> URL {
        guard accepts(kind,video), ["movie","series"].contains(kind),
              video.range(of:"^tt[0-9]{6,12}(:[0-9]+:[0-9]+)?$",options:.regularExpression) != nil,
              let url = URL(string:String(manifest.absoluteString.dropLast("manifest.json".count)) +
                            "stream/\(kind)/\(video).json") else {
            throw Failure("This add-on cannot serve this title.")
        }
        return url
    }
}

private final class AddonTransport: NSObject, URLSessionTaskDelegate {
    // Never forward configured links to another origin via redirects.
    func urlSession(_ session:URLSession, task:URLSessionTask,
                    willPerformHTTPRedirection response:HTTPURLResponse, newRequest request:URLRequest,
                    completionHandler:@escaping (URLRequest?) -> Void) {
        guard let a = task.originalRequest?.url, let b = request.url,
              b.scheme == "https", a.host == b.host, a.port == b.port,
              b.user == nil, b.password == nil else { completionHandler(nil); return }
        completionHandler(request)
    }
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 20
        return URLSession(configuration:config,delegate:AddonTransport(),delegateQueue:nil)
    }()
}

enum AddonAPI {
    static func data(_ url: URL, limit: Int) async throws -> Data {
        do {
            let (bytes,response) = try await AddonTransport.session.bytes(from:url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                throw Failure("The add-on declined the request. Check the install link.")
            }
            guard response.expectedContentLength <= limit else { throw Failure("Add-on response too large.") }
            var data = Data()
            for try await byte in bytes {
                guard data.count < limit else { throw Failure("Add-on response too large.") }
                data.append(byte)
            }
            return data
        } catch let failure as Failure { throw failure }
        catch { throw Failure("Couldn’t reach this add-on. Check its address and try again.") }
    }

    static func install(_ url: URL, remember: Bool) async throws -> StreamAddon {
        let data = try await data(url,limit:512*1024)
        return try StreamAddon.parse(data,at:url,remember:remember)
    }

    // Isolate malformed or unsupported entries instead of discarding the whole list.
    static func decode(_ data: Data) throws -> [Stream] {
        struct Row: Decodable {
            let stream: Stream?
            init(from decoder: Decoder) throws { stream = try? Stream(from:decoder) }
        }
        struct Result: Decodable { let streams: [Row] }
        return try JSONDecoder().decode(Result.self,from:data).streams.compactMap(\.stream).filter(\.playable)
    }

    // Both the title sheet and episode drawer can show results as soon as one provider responds.
    @MainActor static func collect(_ id: String, kind: String, providers: [StreamAddon], fresh: Bool,
                                  update: ([Stream],Int,[String]) -> Void) async {
        await withTaskGroup(of:(Int,[Stream]?).self) { group in
            for (i,addon) in providers.enumerated() {
                group.addTask { (i,try? await streams(id,kind:kind,addon:addon,fresh:fresh)) }
            }
            var batches = Array(repeating:[Stream](),count:providers.count)
            var pending = providers.count
            var failures: [String] = []
            for await (index,rows) in group {
                guard !Task.isCancelled else { return }
                pending -= 1
                if let rows { batches[index] = rows }
                else { failures.append(providers[index].name) }
                var seen = Set<String>()
                let choices = batches.flatMap { $0 }.filter { source in
                    let key = source.infoHash.map { $0.lowercased() + ":" + String(source.fileIdx ?? -1) } ?? source.url ?? ""
                    return seen.insert(key).inserted
                }
                update(choices,pending,failures)
            }
        }
    }

    private static let recent = LookupCache<[Stream]>()
    static func streams(_ video: String, kind: String, addon: StreamAddon, fresh: Bool = false) async throws -> [Stream] {
        let url = try addon.streamURL(kind,video)
        let key = "\(addon.id)/\(kind)/\(video)"
        if !fresh, let hit = await recent.get(key) { return hit }
        var rows = try decode(await data(url,limit:4*1024*1024))
        for i in rows.indices {
            rows[i].addonName = addon.name
            rows[i].addonID = addon.id
        }
        if !rows.isEmpty && rows.allSatisfy({ $0.url == nil }) {
            await recent.put(rows,for:key)
        }
        return rows
    }
}

@MainActor final class AddonStore: ObservableObject {
    nonisolated static var location: URL {
        URL.applicationSupportDirectory.appending(path:"Shelf/Addons/installed.json")
    }
    @Published private(set) var items: [StreamAddon] = []
    @Published private(set) var readError = false
    private let file: URL

    init(file: URL = AddonStore.location) {
        self.file = file
        guard FileManager.default.fileExists(atPath:file.path) else { return }
        do {
            let saved = try JSONDecoder().decode([StreamAddon].self,from:Data(contentsOf:file))
            guard try saved.allSatisfy({ try StreamAddon.address($0.manifest.absoluteString) == $0.manifest }) else {
                throw Failure("Invalid stored link.")
            }
            items = saved
        } catch { readError = true }
    }

    func add(_ addon: StreamAddon) throws {
        guard !items.contains(where:{ $0.manifest == addon.manifest }) else {
            throw Failure("This add-on link is already installed.")
        }
        try update(items + [addon])
    }
    func setEnabled(_ id: UUID, _ value: Bool) throws {
        var next = items
        guard let i = next.firstIndex(where:{ $0.id == id }) else { return }
        next[i].enabled = value
        try update(next)
    }
    func remove(_ id: UUID) throws { try update(items.filter { $0.id != id }) }

    private func update(_ next: [StreamAddon]) throws {
        guard !readError else { throw Failure("Couldn’t read saved add-ons. Check the add-on file in Application Support.") }
        let saved = next.filter(\.remember)
        if saved != items.filter(\.remember) {
            do {
                try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),
                    withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
                try JSONEncoder().encode(saved).write(to:file,options:.atomic)
                try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
            } catch { throw Failure("Couldn’t save the add-on settings. Check folder permissions.") }
        }
        items = next
    }
}
