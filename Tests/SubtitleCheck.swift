import Foundation

@main struct SubtitleCheck {
    static func main() throws {
        var show = Movie(id:"tt1234567",name:"Test",releaseInfo:nil,runtime:nil,imdbRating:nil,
            description:nil,poster:nil,background:nil,genres:nil)
        precondition(OnlineSubtitles.endpoint(show)?.path == "/subtitles/movie/tt1234567.json")
        show.type = "series"
        precondition(OnlineSubtitles.endpoint(show) == nil)
        show.season = 1
        show.episode = 2
        precondition(OnlineSubtitles.endpoint(show)?.path == "/subtitles/series/tt1234567:1:2.json")
        let en = CaptionLanguage.english
        precondition(en.matches("en-US") && en.matches("eng") && !en.matches("hin"))
        precondition(CaptionLanguage.hindi.matches("hi") && CaptionLanguage.french.matches("fra"))
        precondition(CaptionLanguage.chinese.matches("zh") && CaptionLanguage.german.matches("de"))
        let tracks:[[String:Any]] = [
            ["type":"sub","id":1,"lang":"en","forced":true],
            ["type":"sub","id":2,"lang":"eng","title":"Commentary"],
            ["type":"sub","id":3,"lang":"eng","title":"SDH"],
            ["type":"sub","id":4,"lang":"und","title":"English"],
            ["type":"audio","id":5,"lang":"hin"]
        ]
        precondition(en.embedded(tracks) == 4 && en.embedded(Array(tracks.prefix(2))) == nil)
        precondition(CaptionLanguage.off.embedded(tracks) == nil && CaptionLanguage.hindi.embedded(tracks) == nil)
        let catalog = Data("""
        {"subtitles":[
          {"lang":"eng","url":"https://subs5.strem.io/en/download/other","fpsMilli":25000},
          {"lang":"eng","url":"https://subs5.strem.io/en/download/right","season":1,"episode":2,"releaseGroup":"Demo","fpsMilli":23976},
          {"lang":"eng","url":"https://subs5.strem.io/en/download/right"},
          {"lang":"en","url":"https://subs5.strem.io/en/download/wrong","episode":3},
          {"lang":"eng","url":"https://subs5.strem.io/en/download/x","subtitleFileName":"forced.srt"},
          {"lang":"hin","url":"https://subs5.strem.io/en/download/hin"},
          {"lang":"eng","url":"https://subs5.strem.io.example.net/download/x"},
          {"lang":"eng","url":"https://subs5.strem.io@localhost/download/x"},
          {"lang":"eng","url":"file:///tmp/download/x"},
          {"lang":"eng","url":"http://subs.strem.io/download/x"},null
        ]}
        """.utf8)
        let results = try OnlineSubtitles.ranked(catalog,movie:show,language:en,release:"Episode.1080p-Demo",fps:23.976)
        precondition(results.map(\.lastPathComponent) == ["right","other"])
        let cue = Data("1 \r\n00:00:01,000 --> 00:00:02,250\r\nTitle".utf8)
        precondition(OnlineSubtitles.valid(cue))
        precondition(!OnlineSubtitles.valid(Data("<html>error".utf8)+cue))
        precondition(!OnlineSubtitles.valid(Data("#EXTM3U\n".utf8)+cue))
        precondition(!OnlineSubtitles.valid(cue+Data([0])))
        precondition(!OnlineSubtitles.valid(Data(repeating:65,count:2097153)))
        print("Subtitle language, episode, match ranking and payload checks passed.")
    }
}
