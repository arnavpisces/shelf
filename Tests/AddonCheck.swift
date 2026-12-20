import Foundation

@main struct AddonCheck {
    @MainActor static func main() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        let file = folder.appending(path:"installed.json")
        defer { try? FileManager.default.removeItem(at:folder) }
        let store = AddonStore(file:file)
        precondition(store.items.isEmpty && !store.readError)
        let raw = #"{"name":"Example","id":"org.example.addon","resources":["stream"],"types":["movie","series"],"idPrefixes":["tt"]}"#
        let second = #"{"name":"Second","id":"org.example.second","types":["movie"],"idPrefixes":["other"],"resources":["catalog",{"name":"stream","types":["series"],"idPrefixes":["tt"]}]}"#
        let root = try StreamAddon.address("stremio://EXAMPLE.org/manifest.json")
        precondition(root.absoluteString == "https://example.org/manifest.json")
        let custom = try StreamAddon.address(" https://example.org:8443/settings%2Fvalue/manifest.json ")
        let movie = try StreamAddon.parse(Data(raw.utf8),at:root,remember:true)
        let series = try StreamAddon.parse(Data(second.utf8),at:custom,remember:false)
        precondition(movie.accepts("movie","tt1254207") && !movie.accepts("series","other"))
        precondition(!series.accepts("movie","tt1254207") && series.accepts("series","tt1254207:1:2"))
        let link = try series.streamURL("series","tt1254207:1:2")
        precondition(link.absoluteString == "https://example.org:8443/settings%2Fvalue/stream/series/tt1254207:1:2.json")
        for bad in ["", "https://example.org", "file:///manifest.json", "https://user@example.org/manifest.json",
                    "http://example.org/manifest.json", "https://example.org/manifest.json#token",
                    "https://example.org/manifest.json?key=1"] {
            precondition((try? StreamAddon.address(bad)) == nil)
        }
        for bad in ["{}", raw.replacingOccurrences(of:"stream",with:"catalog"),
                    raw.replacingOccurrences(of:"\"tt\"",with:"\"kitsu\""),
                    raw.dropLast() + #","behaviorHints":{"configurationRequired":true}}"#] {
            precondition((try? StreamAddon.parse(Data(bad.utf8),at:root,remember:true)) == nil)
        }
        try store.add(movie)
        try store.add(series)
        precondition(store.items.count == 2)
        do { try store.add(movie); fatalError("duplicate accepted") } catch {}
        let restored = AddonStore(file:file)
        precondition(restored.items == [movie])
        let mode = try FileManager.default.attributesOfItem(atPath:file.path)[.posixPermissions] as? Int
        precondition(mode == 0o600)
        try restored.setEnabled(movie.id,false)
        let disabled = AddonStore(file:file)
        precondition(!disabled.items[0].accepts("movie","tt1254207"))
        try disabled.remove(movie.id)
        precondition(AddonStore(file:file).items.isEmpty)
        let body = #"{"streams":[{"url":"https://cdn.example.org/v.mp4"},{"url":"file:///file"},{"externalUrl":"https://example.org/"},{"url":"https://user:pass@example.org/v.mp4"},{"fileIdx":"bad"},{"infoHash":"0000000000000000000000000000000000000000"}]}"#
        let playable = try AddonAPI.decode(Data(body.utf8))
        precondition(playable.count == 2)
        print("Clean profile, manifests, filters, stream formats, private storage and removal passed.")
        if let address = ProcessInfo.processInfo.environment["SHELF_TEST_MANIFEST"] {
            let url = try StreamAddon.address(address)
            let item = try await AddonAPI.install(url,remember:false)
            let streams = try await AddonAPI.streams("tt1254207",kind:"movie",addon:item)
            guard !streams.isEmpty && streams.allSatisfy({ $0.addonName == item.name }) else {
                throw Failure("No playable test streams.")
            }
            print("Live manifest and movie lookup passed (\(streams.count) results).")
        }
    }
}
