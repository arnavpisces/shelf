import SwiftUI

@main struct CheckPlayback {
    @MainActor static func main() async throws {
        let playback = Playback(), library = Library()
        let sample = Movie(id:"local",name:"Local demo",releaseInfo:nil,runtime:nil,imdbRating:nil,
            description:nil,poster:nil,background:nil,genres:nil)
        let stream = Stream(name:nil,title:nil,description:nil,infoHash:String(repeating:"0",count:40),url:nil,fileIdx:1)
        playback.start(sample,stream,false,library)
        var seen = false
        for _ in 0..<30 {
            try await Task.sleep(for:.seconds(1))
            print(playback.status, playback.error ?? "")
            if playback.status.contains("Playing") { seen = true }
            if playback.title.isEmpty { break }
        }
        guard playback.error == nil, playback.title.isEmpty, seen,
              let progress = library.progress(sample), progress.position > 5 else {
            throw Failure("Playback events did not reach Swift")
        }
        library.recent.removeAll { $0.id == "local" }
    }
}
