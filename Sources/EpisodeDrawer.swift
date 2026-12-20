import SwiftUI

struct EpisodeDrawer: View {
    let movie: Movie
    let episodes: [Episode]
    let providers: [StreamAddon]
    let failed: Bool
    @Binding var picked: Episode?
    let retry: () -> Void
    let close: () -> Void

    @EnvironmentObject private var library: Library
    @State private var season = 0
    @State private var hovering: Int?

    private var seasons: [Int] { Set(episodes.compactMap(\.season)).sorted() }
    private var currentSeason: Int { season == 0 ? (movie.season ?? 1) : season }

    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(alignment:.top,spacing:12) {
                VStack(alignment:.leading,spacing:6) {
                    Text(movie.name).font(.system(size:23,weight:.bold)).lineLimit(2)
                    HStack(spacing:12) {
                        if let rating = movie.imdbRating, let url = movie.imdbURL {
                            Link(destination:url) {
                                Label(rating + " IMDb",systemImage:"star.fill").foregroundStyle(amber)
                            }
                        }
                        Text([movie.releaseInfo,movie.runtime].compactMap { $0 }.joined(separator:"   ·   "))
                            .foregroundStyle(muted).lineLimit(1)
                    }.font(.system(size:12,weight:.medium))
                }
                Spacer(minLength:0)
                Button(action:close) {
                    Image(systemName:"xmark").font(.system(size:13,weight:.semibold))
                        .frame(width:28,height:28).background(.white.opacity(0.1),in:Circle())
                }.help("Close episodes (Esc)").accessibilityLabel("Close episodes")
            }.padding(.horizontal,20).padding(.top,38).padding(.bottom,18)
            if let picked {
                Button { self.picked = nil } label: {
                    Label("Episodes",systemImage:"chevron.left").foregroundStyle(amber)
                        .frame(height:32)
                }.padding(.horizontal,20)
                EpisodeSources(movie:movie.selecting(picked),episode:picked,providers:providers)
                    .id(movie.selecting(picked).streamID)
            } else if !episodes.isEmpty {
                DetailMenu(title:"Season",selection:Binding(get:{ currentSeason },set:{ season = $0 }),
                           options:seasons.map { ($0,"Season \($0)") })
                    .frame(width:142).padding(.horizontal,20).padding(.bottom,14)
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing:4) {
                            ForEach(episodes.filter { $0.season == currentSeason },id:\.index) { ep in
                                row(ep).id(ep.index)
                            }
                        }.padding(10)
                    }
                    .onAppear {
                        if movie.season == currentSeason, let index = movie.episode {
                            proxy.scrollTo(index,anchor:.center)
                        }
                    }
                }.id(currentSeason)
            } else if failed {
                Text("Couldn’t load episodes.").foregroundStyle(muted).padding(.horizontal,20)
                Button("Try again",action:retry).foregroundStyle(amber).padding(20)
            } else {
                ProgressView("Loading episodes…").controlSize(.small).frame(maxWidth:.infinity).padding()
            }
            Spacer(minLength:0)
        }
        .buttonStyle(.plain)
        .frame(maxHeight:.infinity,alignment:.top)
        .background(ink.opacity(0.94))
        .overlay(alignment:.leading) { Rectangle().fill(.white.opacity(0.13)).frame(width:1) }
    }

    private func row(_ ep: Episode) -> some View {
        let item = movie.selecting(ep)
        let current = item.streamID == movie.streamID
        let watched = library.watchedEpisodes.contains(item.streamID)
        return Button {
            if current { close() } else { picked = ep }
        } label: {
            HStack(spacing:12) {
                Art(url:ep.thumbnail ?? movie.background,size:224)
                    .frame(width:98,height:56).clipShape(RoundedRectangle(cornerRadius:7))
                    .overlay {
                        if current {
                            Image(systemName:"play.fill").font(.caption)
                                .frame(width:26,height:26).background(.black.opacity(0.7),in:Circle())
                        }
                    }
                VStack(alignment:.leading,spacing:6) {
                    Text(ep.label).font(.system(size:14,weight:.semibold)).lineLimit(2)
                    HStack(spacing:7) {
                        if current {
                            Text("Now playing").foregroundStyle(amber)
                        } else {
                            if let value = ep.released, let date = try? Date(value,strategy:.iso8601) {
                                Text(date,format:.dateTime.month(.abbreviated).day().year())
                                    .foregroundStyle(muted)
                            }
                            if watched { Label("Watched",systemImage:"checkmark.circle.fill").foregroundStyle(amber) }
                        }
                    }.font(.system(size:11,weight:.medium)).lineLimit(1)
                }
                Spacer(minLength:0)
            }
            .padding(10).contentShape(Rectangle())
            .background(current ? amber.opacity(0.14) : Color.white.opacity(hovering == ep.index ? 0.09 : 0),
                        in:RoundedRectangle(cornerRadius:11))
        }.onHover { hovering = $0 ? ep.index : nil }
    }
}

private struct EpisodeSources: View {
    let movie: Movie
    let episode: Episode
    let providers: [StreamAddon]
    @EnvironmentObject private var playback: Playback
    @EnvironmentObject private var library: Library
    @State private var list = StreamList([])
    @State private var loading = true
    @State private var retry = 0
    @State private var size = SizeBand.all
    @State private var quality = ""
    @State private var hover: Int?

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text(movie.episodeTag + "  ·  " + (episode.name ?? "Choose a source"))
                .font(.headline).lineLimit(2).padding(.horizontal,20)
            if !list.all.isEmpty {
                HStack {
                    DetailMenu(title:"Quality",selection:$quality,options:[("","All qualities")] + list.qualities.map { ($0,$0) })
                    DetailMenu(title:"Size",selection:$size,options:SizeBand.allCases.map { ($0,$0.rawValue) })
                }.padding(.horizontal,20)
            }
            Divider()
            let rows = list.results(order:"Fast start",quality:quality,size:size)
            if rows.isEmpty {
                if loading {
                    ProgressView("Finding sources…").controlSize(.small).frame(maxWidth:.infinity)
                } else if list.all.isEmpty {
                    Text("No sources found for this episode.").foregroundStyle(muted).padding(.horizontal,20)
                    Button("Try again") { retry += 1 }.foregroundStyle(amber).padding(.horizontal,20)
                } else {
                    Button("Clear filters") { size = .all; quality = "" }.foregroundStyle(amber).padding(.horizontal,20)
                }
            } else {
                ScrollView {
                    LazyVStack(spacing:6) {
                        ForEach(rows.indices,id:\.self) { i in
                            let stream = rows[i]
                            Button { playback.start(movie,stream,true,library) } label: {
                                VStack(alignment:.leading,spacing:5) {
                                    HStack {
                                        Text(stream.quality).foregroundStyle(amber)
                                        Text(stream.addonName ?? "").foregroundStyle(muted)
                                        Spacer()
                                        Image(systemName:"play.circle.fill")
                                    }.font(.system(size:13,weight:.semibold)).lineLimit(1)
                                    Text(stream.releaseName).lineLimit(2).truncationMode(.middle)
                                    Text(stream.summary).font(.caption).foregroundStyle(muted).lineLimit(1)
                                }.padding(12).contentShape(Rectangle())
                                    .background(.white.opacity(hover == i ? 0.13 : 0.06),in:RoundedRectangle(cornerRadius:10))
                            }.onHover { hover = $0 ? i : nil }.help(stream.label)
                        }
                    }.padding(.horizontal,12).padding(.bottom,12)
                }
            }
        }.padding(.top,8)
        .task(id:retry) {
            loading = true
            let active = providers.filter { $0.accepts(movie.kind,movie.streamID) }
            await AddonAPI.collect(movie.streamID,kind:movie.kind,providers:active,fresh:retry > 0) { choices,_,_ in
                list = StreamList(choices)
            }
            loading = false
        }
    }
}
