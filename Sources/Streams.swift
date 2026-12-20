import SwiftUI

private enum SheetLayout {
    static let poster: CGFloat = 110
    static let gutter: CGFloat = 18
}

// SwiftUI's macOS Menu centers an intrinsic-width label. Use a native popup
// for hit testing and keyboard navigation over the entire drawn field.
private struct Popup: NSViewRepresentable {
    let title: String
    let items: [String]
    let index: Int
    let choose: (Int) -> Void

    final class Coordinator: NSObject {
        var select: ((Int) -> Void)?
        @objc func changed(_ sender: NSPopUpButton) { select?(sender.indexOfSelectedItem) }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame:.zero,pullsDown:false)
        button.isTransparent = true
        button.target = context.coordinator
        button.action = #selector(Coordinator.changed(_:))
        button.setAccessibilityLabel(title)
        return button
    }
    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.select = choose
        if button.itemTitles != items {
            button.removeAllItems()
            button.addItems(withTitles:items)
        }
        if button.indexOfSelectedItem != index { button.selectItem(at:index) }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSPopUpButton, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}

private struct DetailMenu<Selection: Equatable>: View {
    let title: String
    @Binding var selection: Selection
    let options: [(Selection,String)]
    @State private var hover = false

    var body: some View {
        let index = options.firstIndex { $0.0 == selection } ?? 0
        let value = options.isEmpty ? title : options[index].1
        HStack(spacing:6) {
            Text(value).font(.system(size:13,weight:.medium)).lineLimit(1)
            Spacer(minLength:0)
            Image(systemName:"chevron.down").font(.system(size:10,weight:.semibold))
                .foregroundStyle(muted)
        }.padding(.horizontal,12).frame(maxWidth:.infinity).frame(height:32)
            .accessibilityHidden(true)
            .background(.white.opacity(hover ? 0.115 : 0.075),in:RoundedRectangle(cornerRadius:8))
            .overlay {
                Popup(title:title,items:options.map(\.1),index:index) { i in
                    if options.indices.contains(i) { selection = options[i].0 }
                }
            }.onHover { hover = $0 }.help("\(title) · \(value)")
    }
}

struct Details: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var playback: Playback
    @Environment(\.dismiss) var dismiss
    let movie: Movie
    @ObservedObject var addons: AddonStore
    @State private var settings = false
    @State private var failures: [String] = []
    @State private var pending = 0
    @State private var detail: Movie?
    @State private var expanded = false
    @State private var streams: [Stream] = []
    @State private var error: String?
    @State private var loading = true
    @State private var retry = 0
    @State private var quality = ""
    @State private var order = "Fast start"
    @State private var resume = true

    @State private var episodes: [Episode] = []
    @State private var season = 0
    @State private var number = 0
    @State private var loadedID = ""
    @State private var fast: [Stream] = []
    @State private var seeded: [Stream] = []
    private var target: Movie {
        var item = detail ?? movie
        if movie.kind == "series" {
            item.season = season
            item.episode = number
        }
        return item
    }
    var results: [Stream] {
        let sorted = order == "Fast start" ? fast : order == "Most seeders" ? seeded : streams
        return quality.isEmpty ? sorted : sorted.filter { $0.quality == quality }
    }
    var episodePicker: some View {
        let seasonSelection = Binding(get:{ season },set:{ value in
            season = value
            number = episodes.first { $0.season == value }?.index ?? 0
        })
        let available = episodes.filter { $0.season == season }
        let seasons = Set(episodes.compactMap(\.season)).sorted()
        return HStack(spacing:SheetLayout.gutter) {
            DetailMenu(title:"Season",selection:seasonSelection,
                       options:seasons.map { ($0,"Season \($0)") }).frame(width:SheetLayout.poster)
            DetailMenu(title:"Episode",selection:$number,options:available.map { episode in
                let suffix = episode.name.map { "  ·  " + $0 } ?? ""
                return (episode.index,"Episode \(episode.index)" + suffix)
            })
        }
    }

    private var sourceToolbar: some View {
        HStack(spacing:10) {
            Button { settings = true } label: {
                Label("Add-ons",systemImage:"puzzlepiece.extension").font(.system(size:14,weight:.semibold))
            }.buttonStyle(.plain).foregroundStyle(amber).help("Manage stream add-ons")
            if !loading {
                let count = results.count
                Text(count == 1 ? "1 source" : "\(count) sources")
                    .font(.system(size:12)).foregroundStyle(muted).monospacedDigit()
            }
            if pending > 0 { ProgressView().controlSize(.small) }
            if !failures.isEmpty {
                Button { retry += 1 } label: { Image(systemName:"exclamationmark.arrow.triangle.2.circlepath") }
                    .buttonStyle(.plain).foregroundStyle(amber)
                    .help("Retry unavailable add-ons: " + failures.joined(separator:", "))
            }
            Spacer()
            let qualities = Set(streams.map(\.quality)).filter { !$0.isEmpty }.sorted()
            DetailMenu(title:"Quality",selection:$quality,
                       options:[("","All qualities")] + qualities.map { ($0,$0) }).frame(width:128)
            DetailMenu(title:"Order",selection:$order,
                       options:["Fast start","Most seeders","Add-on order"].map { ($0,$0) }).frame(width:144)
                .help("Fast start favors smaller files with more reported seeders. Actual speeds depend on connected peers.")
        }
    }

    private func present(_ choices: [Stream], for id: String) {
        streams = choices
        fast = choices.map { ($0,$0.startupScore) }.sorted { $0.1 > $1.1 }.map { $0.0 }
        seeded = choices.map { ($0,$0.seeders) }.sorted { $0.1 > $1.1 }.map { $0.0 }
        loadedID = id
        loading = false
    }

    private struct Request: Hashable {
        let id: String
        let retry: Int
        let enabled: [UUID]
    }
    private var request: Request {
        Request(id:target.streamID,retry:retry,enabled:addons.items.filter(\.enabled).map(\.id))
    }

    private func fetchStreams() async {
        loading = true; error = nil; quality = ""; resume = true
        streams = []; fast = []; seeded = []; failures = []; pending = 0
        do {
            if movie.kind == "series" && episodes.isEmpty {
                let series = try await API.seriesDetails(movie.id,fresh:retry > 0)
                try Task.checkCancellation()
                detail = movie.enriched(with:series.title)
                let all = series.episodes
                guard !all.isEmpty else { throw Failure("No released episodes found.") }
                let previous = library.progress(movie)?.movie
                let initial = all.first { $0.season == previous?.season && $0.index == previous?.episode } ?? all[0]
                episodes = all
                season = initial.season!
                number = initial.index
                return
            }
            let id = target.streamID
            #if CAPTURE
            present(Capture.demoSources,for:id)
            #else
            let kind = movie.kind, fresh = retry > 0
            let providers = addons.items.filter { $0.accepts(kind,id) }
            if providers.isEmpty {
                playback.discardPrepared()
                if addons.readError { error = "Couldn’t read saved add-ons." }
                else if addons.items.isEmpty { error = "Add a stream add-on to find sources for this title." }
                else if !addons.items.contains(where: \.enabled) { error = "Enable a stream add-on to see sources." }
                else { error = "No enabled add-on supports this title." }
                present([],for:id)
                return
            }
            pending = providers.count
            // Show the first usable results without waiting for the slowest server.
            // Preserve installation order when the user chooses add-on order.
            await withTaskGroup(of:(Int,[Stream]?).self) { group in
                for (i,addon) in providers.enumerated() {
                    group.addTask {
                        (i,try? await AddonAPI.streams(id,kind:kind,addon:addon,fresh:fresh))
                    }
                }
                var batches = Array(repeating:[Stream](),count:providers.count)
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
                    if !choices.isEmpty || pending == 0 {
                        present(choices,for:id)
                        if choices.contains(where:{ $0.infoHash != nil }) { playback.prepare() }
                    }
                }
            }
            #endif
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
            loading = false
        }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(alignment:.top,spacing:SheetLayout.gutter) {
                Art(url:movie.poster).frame(width:SheetLayout.poster,height:165).clipShape(RoundedRectangle(cornerRadius:10))
                VStack(alignment:.leading,spacing:9) {
                    let info = detail ?? movie
                    Text(info.name).font(.title.bold()).lineLimit(2)
                    HStack(spacing:12) {
                        Rating(movie:info,showIMDb:true)
                        Text(info.facts).foregroundStyle(muted).lineLimit(1)
                    }
                    TitleSummary(movie:info,expanded:$expanded)
                    HStack(spacing:14) {
                        SaveButton(movie:info.seriesRoot)
                        Button { expanded.toggle() } label: {
                            HStack(spacing:4) {
                                Text(expanded ? "Show less" : "Read more")
                                Image(systemName:expanded ? "chevron.up" : "chevron.down").font(.caption2.bold())
                            }.font(.system(size:13,weight:.semibold)).foregroundStyle(amber)
                                .padding(.vertical,7).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        if let progress = library.progress(target) {
                            Toggle("Resume at \(progress.timestamp)",isOn:$resume).toggleStyle(.checkbox)
                        }
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
                Button { dismiss() } label: { Image(systemName:"xmark.circle.fill").font(.title2).foregroundStyle(muted) }
                    .buttonStyle(.plain).keyboardShortcut(.cancelAction)
            }.frame(minHeight:165,alignment:.top).fixedSize(horizontal:false,vertical:true)
            if !episodes.isEmpty {
                episodePicker.padding(.top,16)
            }
            sourceToolbar.padding(.top,16).padding(.bottom,10)
            if loading || (error == nil && loadedID != target.streamID) {
                ProgressView(movie.kind == "series" && episodes.isEmpty ? "Finding episodes…" : "Finding streams…").frame(maxWidth:.infinity,maxHeight:.infinity)
            } else if results.isEmpty {
                VStack(spacing:16) {
                    Text(error ?? (failures.isEmpty ? "No playable streams found for this title." : "Couldn’t reach " + failures.joined(separator:", ") + "."))
                        .lineLimit(2).multilineTextAlignment(.center)
                    HStack {
                        if !addons.items.isEmpty || (movie.kind == "series" && episodes.isEmpty) {
                            Button("Try again") { retry += 1 }.buttonStyle(Pill())
                        }
                        Button(addons.items.isEmpty ? "Add a stream add-on" : "Manage add-ons") { settings = true }
                            .buttonStyle(Pill(primary:true))
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing:6) {
                        let items = results
                        ForEach(items.indices,id:\.self) { i in
                            let source = items[i]
                            Button {
                                playback.start(target,source,resume,library)
                                dismiss()
                            } label: { SourceRow(source:source, runtime:(detail ?? movie).runtime) }.buttonStyle(.plain)
                                .disabled(playback.installing || playback.installMessage != nil)
                        }
                    }
                }.id("\(loadedID)-\(quality)-\(order)")
            }
            if let message = playback.installMessage {
                Text(message).font(.callout).foregroundStyle(muted).padding(.top,12)
            } else if streams.contains(where:{ $0.infoHash != nil }) {
                Text("Peer discovery may reveal your IP. Selecting a torrent shares your IP and the torrent ID with peers and trackers.")
                    .font(.caption).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true).padding(.top,12)
            }
        }.padding(.horizontal,24).padding(.top,24).padding(.bottom,18).frame(width:735,height:605).background(ink)
        .sheet(isPresented:$settings) { AddonSettings(store:addons) }
        .task(id:request) { await fetchStreams() }
        .onDisappear { playback.discardPrepared() }.task {
            // Old bookmarks can predate credits. Never delay the source list for them.
            if movie.kind == "movie", movie.needsSynopsis || movie.cast?.isEmpty != false,
               let metadata = try? await API.movie(movie.id), !Task.isCancelled {
                detail = movie.enriched(with:metadata)
            }
        }
    }
}

private struct TitleSummary: View {
    let movie: Movie
    @Binding var expanded: Bool
    @State private var height: CGFloat = 98

    private func credits(_ heading: String, _ names: [String]) -> some View {
        HStack(alignment:.firstTextBaseline,spacing:8) {
            Text(heading).foregroundStyle(muted).fixedSize().frame(width:expanded ? 60 : nil,alignment:.leading)
            Text(names.joined(separator:", ")).lineLimit(expanded ? nil : 1)
        }.font(.system(size:12,weight:.medium))
    }

    private var content: some View {
        VStack(alignment:.leading,spacing:8) {
            if let description = movie.description, !description.isEmpty {
                Text(description).font(.system(size:13)).lineSpacing(2)
                    .lineLimit(expanded ? nil : 2)
            }
            if let cast = movie.cast, !cast.isEmpty {
                credits("Cast",expanded ? cast : Array(cast.prefix(3)))
            }
            if expanded {
                if let director = movie.director, !director.isEmpty {
                    credits(director.count == 1 ? "Director" : "Directors",director)
                }
                if let url = movie.imdbURL {
                    Link(destination:url.appending(path:"fullcredits/")) {
                        Label("Full cast and crew on IMDb",systemImage:"arrow.up.right")
                            .font(.system(size:12,weight:.medium)).foregroundStyle(amber)
                    }.buttonStyle(.plain)
                }
            }
        }.frame(maxWidth:.infinity,alignment:.leading).fixedSize(horizontal:false,vertical:true)
    }

    var body: some View {
        if expanded {
            ScrollView {
                content.textSelection(.enabled)
                    .onGeometryChange(for:CGFloat.self) { $0.size.height } action: { height = $0 }
            }.frame(height:min(175,height))
        } else {
            content
        }
    }
}

struct SourceRow: View {
    let source: Stream
    let runtime: String?
    @State private var hover = false
    private var rate: String? {
        guard let runtime, runtime.hasSuffix(" min"),
              let speed = source.requiredRate(minutes:Int(runtime.dropLast(4))) else { return nil }
        return String(format:"~%.2f MiB/s",speed)
    }

    var body: some View {
        HStack(spacing:SheetLayout.gutter) {
            Text(source.quality).font(.system(size:13,weight:.bold)).foregroundStyle(amber)
                .lineLimit(1).minimumScaleFactor(0.8).frame(width:SheetLayout.poster)
            VStack(alignment:.leading,spacing:5) {
                Text(source.releaseName).font(.system(size:13,weight:.medium))
                    .lineLimit(1).truncationMode(.middle)
                Text((source.addonName.map { $0 + "   ·   " } ?? "") + source.summary).font(.system(size:11.5)).foregroundStyle(muted).lineLimit(1)
            }.frame(maxWidth:.infinity,alignment:.leading)
            if let rate {
                Text(rate).font(.system(size:11.5).monospacedDigit()).foregroundStyle(muted)
                    .fixedSize().help("Estimated download speed needed for smooth playback")
                    .accessibilityLabel("Estimated speed needed \(rate)")
            }
            Image(systemName:"play.circle.fill").font(.system(size:18))
                .foregroundStyle(hover ? amber : .white).padding(.trailing,15)
        }.frame(maxWidth:.infinity).frame(height:60)
            .background(.white.opacity(hover ? 0.12 : 0.06),in:RoundedRectangle(cornerRadius:10))
            .contentShape(Rectangle()).onHover { hover = $0 }.help(source.label)
            .accessibilityHint(source.label)
    }
}
