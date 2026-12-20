import SwiftUI

struct AddonSettings: View {
    @ObservedObject var store: AddonStore
    @Environment(\.dismiss) private var dismiss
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
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Text("Stream add-ons").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text("Paste a Stremio-compatible manifest link for movies or TV. Enabled add-ons receive the title or episode ID when you open its sources.")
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
                }.frame(height:min(190,CGFloat(store.items.count)*66))
            }
        }.padding(24).frame(width:510).background(ink)
            .onDisappear { work?.cancel() }
            .alert("Remove this add-on?",isPresented:Binding(get:{removing != nil},set:{if !$0 {removing = nil}}),presenting:removing) { item in
                Button("Remove",role:.destructive) { change { try store.remove(item.id) } }
                Button("Cancel",role:.cancel) {}
            } message: { item in Text("\(item.name) will stop providing sources. You can add it again using its install link.") }
    }
}
