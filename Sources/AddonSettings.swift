import SwiftUI

struct AddonSettings: View {
    @ObservedObject var store: AddonStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage(CaptionLanguage.onlineKey) private var online = true
    @AppStorage(CaptionLanguage.key) private var language: CaptionLanguage = .english
    @AppStorage("setup.dismissed") private var dismissedSetup = false
    @State private var connected = false
    @State private var link = ""
    @State private var remember = false
    @State private var checking = false
    @State private var message: String?
    @State private var removing: StreamAddon?
    @State private var work: Task<Void,Never>?
    private var address: URL? { try? StreamAddon.address(link) }

    private func change(_ action: () throws -> Void) {
        do { try action(); message = nil }
        catch { message = error.localizedDescription }
    }

    private func install() {
        guard !checking else { return }
        do {
            let url = try StreamAddon.address(link)
            guard !store.items.contains(where:{ $0.manifest == url }) else {
                throw Failure("This add-on link is already installed.")
            }
            message = nil
            checking = true
            work = Task {
                defer { checking = false }
                do {
                    let item = try await AddonAPI.install(url,remember:remember)
                    try Task.checkCancellation()
                    try store.add(item)
                    dismissedSetup = true
                    connected = true
                    link = ""
                } catch {
                    if !Task.isCancelled { message = error.localizedDescription }
                }
            }
        } catch { message = error.localizedDescription }
    }

    private func row(_ item: StreamAddon) -> some View {
        HStack(spacing:12) {
            Image(systemName:"puzzlepiece.extension.fill").foregroundStyle(item.enabled ? amber : muted)
            VStack(alignment:.leading,spacing:4) {
                Text(item.name).fontWeight(.semibold).lineLimit(1)
                Text(item.host + "  ·  " + item.formats + (item.remember ? "" : "  ·  Session only"))
                    .font(.caption).foregroundStyle(muted).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Toggle("Enable \(item.name)",isOn:Binding(get:{item.enabled},set:{ enabled in
                change { try store.setEnabled(item.id,enabled) }
            })).labelsHidden().toggleStyle(.switch).controlSize(.small).tint(amber)
            Button { removing = item } label: {
                Image(systemName:"trash").foregroundStyle(muted).padding(5)
            }.buttonStyle(.plain).help("Remove \(item.name)")
        }.padding(12).background(.white.opacity(0.055),in:RoundedRectangle(cornerRadius:11))
    }

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text(store.items.isEmpty ? "Connect a stream add-on" : "Add-ons & subtitles").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text("Copy the manifest link from a trusted Stremio-compatible provider. Check the address below before adding it. Enabled providers see the titles you open and your IP address.")
                .foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
            HStack(spacing:10) {
                SecureField("https://…/manifest.json or stremio://…",text:$link)
                    .textFieldStyle(.roundedBorder).controlSize(.large).onSubmit(install)
                    .onChange(of:link) {
                        remember = address?.path == "/manifest.json"
                        message = nil
                    }
                Button(checking ? "Checking…" : "Add",action:install)
                    .buttonStyle(Pill(primary:true)).disabled(link.isEmpty)
            }.disabled(checking || store.readError)
            if connected && link.isEmpty && !store.items.isEmpty && message == nil {
                Label("Connected. Choose Done, then pick a title and a source.",systemImage:"checkmark.circle.fill")
                    .foregroundStyle(amber)
            }
            if let address {
                Text("Connect to \(address.host ?? "")").fontWeight(.medium).lineLimit(2)
                Toggle("Remember after quitting",isOn:$remember).toggleStyle(.checkbox).disabled(checking)
                Text(remember ? "The full link is saved locally without encryption. Uncheck for links containing credentials." : "This link stays in memory until you quit Shelf.")
                    .font(.callout).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
            }
            if store.readError {
                Text("Couldn’t read saved add-ons. Check Shelf/Addons in Application Support.").foregroundStyle(amber)
            } else if let message {
                Text(message).foregroundStyle(amber).fixedSize(horizontal:false,vertical:true)
            }
            if !store.items.isEmpty {
                Divider()
                ScrollView {
                    VStack(spacing:7) { ForEach(store.items) { item in row(item) } }
                }.frame(height:min(130,CGFloat(store.items.count)*68))
            }
            Divider()
            HStack {
                Text("Auto-load subtitles").font(.headline)
                Spacer()
                DetailMenu(title:"Preferred subtitles",selection:$language,
                    options:CaptionLanguage.allCases.map { ($0,$0.label) }).frame(width:170)
            }
            if language != .off {
                VStack(alignment:.leading,spacing:6) {
                    Toggle("Find missing subtitles online",isOn:$online).toggleStyle(.checkbox).tint(amber)
                    Text("Shelf checks the video first. Online searches send the IMDb ID and episode number to the OpenSubtitles v3 add-on, which also sees your IP address.")
                        .foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
                }
            }
        }.padding(24).frame(width:540).background(ink)
            .onDisappear { work?.cancel() }
            .alert("Remove this add-on?",isPresented:Binding(get:{removing != nil},set:{if !$0 {removing = nil}}),presenting:removing) { item in
                Button("Remove",role:.destructive) { change { try store.remove(item.id) } }
                Button("Cancel",role:.cancel) {}
            } message: { item in Text("\(item.name) will stop providing sources. You can add it again using its install link.") }
    }
}
