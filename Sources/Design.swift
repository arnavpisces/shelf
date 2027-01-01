import SwiftUI

let amber = Color(red:1,green:0.72,blue:0.36)
let ink = Color(red:0.058,green:0.062,blue:0.077)
let muted = Color(white:0.69)

struct Art: View {
    let url: String?
    var size = 480
    @State private var image: CGImage?
    var body: some View {
        Color.white.opacity(0.045).overlay {
            if let image {
                Image(decorative:image,scale:2).resizable().scaledToFill()
            } else {
                Image(systemName:"film").font(.title).foregroundStyle(.white.opacity(0.2))
            }
        }
        // A scaled-to-fill image can extend past its crop. Keep poster taps inside the frame.
        .clipped().contentShape(Rectangle()).task(id:url) {
            image = nil
            let item = await Artwork.shared.image(url,size:size)
            if !Task.isCancelled { image = item }
        }.onDisappear { image = nil }
    }
}

struct Pill: ButtonStyle {
    var primary = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size:13,weight:.semibold)).padding(.horizontal,17).frame(height:36)
            .foregroundStyle(primary ? ink : .white)
            .background(primary ? amber : .white.opacity(0.12),in:Capsule())
            .opacity(configuration.isPressed ? 0.65 : 1)
    }
}

struct SaveButton: View {
    @EnvironmentObject var library: Library
    let movie: Movie
    var body: some View {
        Button { library.toggle(movie) } label: {
            let saved = library.contains(movie)
            Label(saved ? "Saved" : "Save",systemImage:saved ? "bookmark.fill" : "bookmark")
        }.buttonStyle(Pill())
    }
}

struct Rating: View {
    let movie: Movie
    var showIMDb = false
    private var score: String? {
        guard let value = movie.imdbRating, let n = Double(value), n > 0, n <= 10 else { return nil }
        return value
    }
    var body: some View {
        if let url = movie.imdbURL, score != nil || showIMDb {
            Link(destination:url) {
                HStack(spacing:4) {
                    if let score {
                        Image(systemName:"star.fill").font(.system(size:10))
                        Text(score)
                    }
                    if showIMDb { Text("IMDb") }
                    Image(systemName:"arrow.up.right").font(.system(size:9,weight:.bold))
                }.font(.system(size:12,weight:.semibold)).foregroundStyle(amber)
                    .padding(.vertical,2).contentShape(Rectangle())
            }.buttonStyle(.plain).fixedSize().help("Open \(movie.name) on IMDb")
                .accessibilityLabel("IMDb \(score ?? "") · Open \(movie.name) on IMDb")
        } else if let score {
            Label(score,systemImage:"star.fill").font(.caption).foregroundStyle(amber)
        }
    }
}

struct Poster: View {
    @EnvironmentObject var library: Library
    @State private var hover = false
    let movie: Movie
    let select: () -> Void
    var body: some View {
        VStack(alignment:.leading,spacing:6) {
            Button(action:select) {
                VStack(alignment:.leading,spacing:8) {
                    Art(url:movie.poster).aspectRatio(2/3,contentMode:.fit)
                        .overlay(alignment:.bottomLeading) {
                            if let entry = library.progress(movie) {
                                GeometryReader { box in
                                    ZStack(alignment:.leading) {
                                        Color.black.opacity(0.6)
                                        amber.frame(width:box.size.width * entry.fraction)
                                    }
                                }.frame(height:5)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius:11))
                        .overlay(RoundedRectangle(cornerRadius:11).stroke(hover ? amber : .white.opacity(0.08),lineWidth:hover ? 2 : 1))
                    Text(movie.playbackTitle).font(.system(size:14,weight:.semibold)).lineLimit(1)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            HStack {
                Button(action:select) {
                    Text(movie.year).frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                }.buttonStyle(.plain)
                Rating(movie:movie)
            }.font(.system(size:12)).foregroundStyle(muted)
        }.onHover { hover = $0 }
        .contextMenu {
            Button(library.contains(movie) ? "Remove from Saved" : "Save") { library.toggle(movie) }
            if library.progress(movie) != nil {
                Button("Remove from Continue Watching") { library.recent.removeAll { $0.id == movie.id } }
            }
        }
    }
}

struct Feature: View {
    let movie: Movie
    let action: () -> Void
    var body: some View {
        ZStack(alignment:.leading) {
            // On wide windows the uncropped backdrop reaches into Recently Watched.
            Art(url:movie.background,size:1440).allowsHitTesting(false)
            LinearGradient(colors:[Color.black.opacity(0.93),.black.opacity(0.73),.black.opacity(0.11),.clear],startPoint:.leading,endPoint:.trailing)
                .allowsHitTesting(false)
            VStack(alignment:.leading,spacing:12) {
                Text("SPOTLIGHT").tracking(2.5).font(.system(size:11,weight:.bold)).foregroundStyle(amber)
                Text(movie.name).font(.system(size:38,weight:.bold,design:.rounded)).lineLimit(2).minimumScaleFactor(0.7)
                HStack(spacing:14) { Rating(movie:movie); Text(movie.facts).foregroundStyle(.white.opacity(0.82)) }
                Text(movie.description ?? "").font(.system(size:14)).lineSpacing(3).lineLimit(3).foregroundStyle(Color(white:0.84))
                HStack(spacing:10) {
                    Button(action:action) { Label(movie.kind == "series" ? "View episodes" : "View streams",systemImage:"play.fill") }.buttonStyle(Pill(primary:true))
                    SaveButton(movie:movie)
                }.padding(.top,6)
            }.frame(maxWidth:455,alignment:.leading).padding(32)
        }.frame(height:292).clipShape(RoundedRectangle(cornerRadius:18))
            .overlay(RoundedRectangle(cornerRadius:18).stroke(.white.opacity(0.08)))
    }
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

struct DetailMenu<Selection: Equatable>: View {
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

struct RecentCard: View {
    let entry: Entry
    let busy: Bool
    let offer: ResumeOffer?
    let confirm: (ResumeOffer) -> Void
    let play: (Bool) -> Void
    let cancel, details, remove: () -> Void
    @State private var hovering = false

    private var action: String { entry.finished ? "Play again" : "Resume" }
    private var label: String {
        let movie = entry.movie
        return [movie.episodeTag.isEmpty ? movie.year : movie.episodeTag,
                entry.finished ? "Watched" : entry.remaining].filter { !$0.isEmpty }.joined(separator:"  ·  ")
    }
    @ViewBuilder private var options: some View {
        Button("Choose source",action:details)
        if !entry.finished {
            Button("Start over") { play(true) }
        }
        Divider()
        Button("Remove from Recently Watched",action:remove)
    }

    var body: some View {
        HStack(spacing:12) {
            Button(action:details) {
                Art(url:entry.movie.poster,size:160).frame(width:64,height:96)
                    .clipShape(RoundedRectangle(cornerRadius:7))
            }.help("Show details").accessibilityLabel("Details for " + entry.movie.name)
            VStack(alignment:.leading,spacing:6) {
                HStack(spacing:6) {
                    Button(action:details) {
                        Text(entry.movie.name).font(.system(size:15,weight:.semibold)).lineLimit(1)
                    }.help(entry.movie.playbackTitle)
                    Spacer(minLength:0)
                    Menu { options } label: {
                        Image(systemName:"ellipsis").frame(width:22,height:20).contentShape(Rectangle())
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .accessibilityLabel("More options for " + entry.movie.name)
                }
                Text(label).font(.system(size:12,weight:.medium)).foregroundStyle(muted)
                GeometryReader { geometry in
                    Capsule().fill(.white.opacity(0.15)).overlay(alignment:.leading) {
                        Capsule().fill(amber).frame(width:geometry.size.width * (entry.finished ? 1 : min(1,max(0,entry.fraction))))
                    }
                }.frame(height:3).padding(.vertical,3)
                HStack(spacing:8) {
                    Button {
                        if busy { cancel() } else { play(entry.finished) }
                    } label: {
                        Label(busy ? "Cancel" : action,systemImage:busy ? "xmark" : "play.fill")
                            .font(.system(size:12,weight:.bold)).foregroundStyle(ink)
                            .padding(.horizontal,12).frame(height:27).background(amber,in:Capsule())
                            .contentShape(Capsule())
                    }
                    .popover(isPresented:Binding(get:{ offer != nil },set:{ if !$0 && offer != nil { cancel() } }),
                             arrowEdge:.bottom) {
                        if let offer {
                            ResumeConfirmation(offer:offer,confirm:{ confirm(offer) },details:details,
                                               retry:{ play(offer.fromStart) },cancel:cancel)
                        }
                    }
                    .help(busy ? "Cancel lookup" : (entry.source == nil ? "Review a suggested source" :
                        action + (entry.finished ? "" : " at " + entry.timestamp) + (entry.source?.peer == true ? " using the same P2P source" : "")))
                    if busy { ProgressView().controlSize(.small) }
                    else if entry.source?.peer == true { Text("P2P").font(.caption).foregroundStyle(muted) }
                }
            }
        }.padding(10).padding(.trailing,4).frame(width:292,height:116)
            .background(.white.opacity(hovering ? 0.11 : 0.065),in:RoundedRectangle(cornerRadius:13))
            .buttonStyle(.plain).contextMenu { options }.onHover { hovering = $0 }
    }
}

private struct ResumeConfirmation: View {
    let offer: ResumeOffer
    let confirm, details, retry, cancel: () -> Void

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text(offer.entry.movie.playbackTitle).font(.headline).lineLimit(2)
                Spacer(minLength:8)
                Button(action:cancel) {
                    Image(systemName:"xmark.circle.fill").font(.system(size:17)).foregroundStyle(muted)
                }.buttonStyle(.plain).accessibilityLabel("Cancel").keyboardShortcut(.cancelAction)
            }
            switch offer.result {
            case .suggest(let stream):
                Text(offer.entry.source == nil ? "No source was saved. Use this one?" :
                     "Your previous source is unavailable. Use this one?")
                    .foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
                VStack(alignment:.leading,spacing:5) {
                    Text([stream.addonName,stream.quality].compactMap { $0 }.joined(separator:"  ·  "))
                        .foregroundStyle(amber).fontWeight(.semibold).lineLimit(1)
                    Text(stream.releaseName).lineLimit(2).truncationMode(.middle)
                    Text(stream.summary).foregroundStyle(muted).lineLimit(2)
                }.padding(12).frame(maxWidth:.infinity,alignment:.leading)
                    .background(.white.opacity(0.065),in:RoundedRectangle(cornerRadius:10))
                if stream.infoHash != nil {
                    Text("Playing this source shares your IP with peers and trackers.")
                        .foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
                }
                HStack {
                    Button("Choose another",action:details).buttonStyle(.plain)
                    Spacer()
                    Button(offer.fromStart ? "Play from start" : "Resume at " + offer.entry.timestamp,
                           action:confirm).buttonStyle(Pill(primary:true))
                }
            case .unavailable(let reason):
                Text(reason).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
                HStack {
                    Button("Manage add-ons",action:confirm).buttonStyle(.plain)
                    Spacer()
                    Button("Try again",action:retry).buttonStyle(Pill(primary:true))
                }
            case .exact:
                EmptyView()
            }
        }.font(.system(size:13)).padding(18).frame(width:364)
            .foregroundStyle(.white).preferredColorScheme(.dark)
    }
}
