import SwiftUI
import UniformTypeIdentifiers

private struct MP3Track: Decodable, Identifiable {
    let id: String
    let name: String
    let size: Int
    let duration: Double
}

private struct MP3Catalog: Decodable {
    struct Player: Decodable {
        let id: String
        let active: Bool
        let name: String?
        let message: String
        let elapsed: Double
        let duration: Double
        let cameras: [Camera]
        struct Camera: Decodable {
            let name: String
            let state: String
            let volume: Int?
        }
    }
    let player: Player
    let tracks: [MP3Track]
    let note: String?
}

struct MP3LibraryButton: View {
    @EnvironmentObject private var store: NvrStore
    @State private var show = false
    var body: some View {
        if store.baseURL?.port != 8766 {
            Button { show = true } label: { Chip(title: "MP3", symbol: "music.note.list") }
                .buttonStyle(.plain)
                .accessibilityLabel("Libreria MP3 sulle telecamere")
                .sheet(isPresented: $show) { MP3Library().environmentObject(store) }
        }
    }
}

private struct MP3Library: View {
    @EnvironmentObject private var store: NvrStore
    @Environment(\.dismiss) private var dismiss
    @State private var catalog: MP3Catalog?
    @State private var choosing = false
    @State private var busy = false
    @State private var note = ""
    @State private var error = ""
    @State private var remove: MP3Track?
    @State private var revision = 0

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        OceanHeading(category: "Tutte le telecamere", title: "Libreria MP3", symbol: "music.note.list")
                        Text("Riproduzione a volume massimo. L’antifurto ha la precedenza.")
                            .foregroundStyle(Theme.dim).font(.subheadline)
                        if let player = catalog?.player, player.active || !player.message.isEmpty {
                            playerView(player)
                        }
                        Button { choosing = true } label: {
                            HStack {
                                if busy { ProgressView() }
                                Label("Carica MP3", systemImage: "plus.circle.fill").bold()
                            }.frame(maxWidth: .infinity).padding(.vertical, 7)
                        }.buttonStyle(.borderedProminent).tint(Theme.accent).foregroundStyle(Theme.bgBottom)
                            .disabled(busy || catalog == nil)
                        Text("Fino a 25 MB e 15 min. I brani restano sul server di casa e partono solo con Riproduci.")
                            .font(.footnote).foregroundStyle(Theme.dim)
                        if !error.isEmpty { Text(error).font(.callout).foregroundStyle(.orange) }
                        if !note.isEmpty { Text(note).font(.callout).foregroundStyle(Theme.accentSoft) }
                        if let data = catalog {
                            Text("Brani salvati · \(data.tracks.count)").font(.headline)
                            if data.tracks.isEmpty { Text("Carica il primo brano da File.").foregroundStyle(Theme.dim) }
                            ForEach(data.tracks) { track in row(track, active: data.player.active) }
                        } else if error.isEmpty { ProgressView() }
                    }.frame(maxWidth: 620, alignment: .leading).padding(18)
                }.refreshable { await load() }
            }
            .foregroundStyle(.white)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("Aggiorna libreria")
                }
            }
        }
        .preferredColorScheme(.dark)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.mp3]) { result in
            if case let .success(file) = result { Task { await send("upload", file: file) } }
            else if case let .failure(e) = result { error = e.localizedDescription }
        }
        .alert("Rimuovere il brano dal server?", isPresented: Binding(get: { remove != nil }, set: { if !$0 { remove = nil } }), presenting: remove) { track in
            Button("Rimuovi", role: .destructive) { Task { await send("remove", id: track.id) } }
            Button("Annulla", role: .cancel) {}
        } message: { track in Text(track.name) }
        .task {
            while !Task.isCancelled {
                await load()
                do { try await Task.sleep(nanoseconds: catalog?.player.active == true ? 1_500_000_000 : 8_000_000_000) }
                catch { return }
            }
        }
    }

    private func playerView(_ player: MP3Catalog.Player) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            if let title = player.name, !title.isEmpty { Text(title).bold().lineLimit(2) }
            Text(player.message).font(.subheadline)
            if player.active {
                if player.duration > 0 {
                    ProgressView(value: min(player.elapsed, player.duration), total: player.duration)
                        .tint(Theme.accent)
                }
                Button(role: .destructive) { Task { await send("stop", id: player.id) } } label: {
                    Label("Ferma MP3", systemImage: "stop.fill").frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent)
            }
            if !player.cameras.isEmpty {
                DisclosureGroup("Altoparlanti") {
                    ForEach(player.cameras.indices, id: \.self) { i in
                        let c = player.cameras[i]
                        VStack(alignment: .leading) {
                            Text(c.name).font(.caption.bold())
                            Text(c.state + (c.volume.map { " · \($0)%" } ?? " · Volume da verificare"))
                                .font(.caption).foregroundStyle(Theme.dim)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 3)
                    }
                }
            }
        }.padding().background(Theme.panel, in: RoundedRectangle(cornerRadius: 18))
    }

    private func row(_ track: MP3Track, active: Bool) -> some View {
        HStack(spacing: 12) {
            Button { Task { await send("start", id: track.id) } } label: {
                Image(systemName: "play.circle.fill").font(.system(size: 38)).foregroundStyle(Theme.accentSoft)
            }.disabled(active || busy).accessibilityLabel("Riproduci \(track.name) su tutte le telecamere")
            VStack(alignment: .leading, spacing: 4) {
                Text(track.name).font(.headline).lineLimit(2)
                Text(String(format: "%d:%02d · %.1f MB", Int(track.duration)/60, Int(track.duration)%60, Double(track.size)/1048576))
                    .font(.caption.monospacedDigit()).foregroundStyle(Theme.dim)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button { remove = track } label: { Image(systemName: "trash").frame(width: 40, height: 44) }
                .disabled(active || busy).accessibilityLabel("Rimuovi \(track.name)")
        }.padding(12).background(Theme.glass, in: RoundedRectangle(cornerRadius: 16))
    }

    @MainActor private func load() async {
        guard !busy else { return }
        let current = revision
        do {
            let data = try await request("library")
            guard current == revision, !busy, !Task.isCancelled else { return }
            catalog = data
            if error == "Server non disponibile." { error = "" }
        } catch {
            if !Task.isCancelled && current == revision { self.error = error.localizedDescription }
        }
    }

    @MainActor private func send(_ action: String, id: String = "", file: URL? = nil) async {
        guard !busy || action == "stop" else { return }
        revision += 1
        let current = revision
        busy = true
        error = ""
        note = ""
        defer { if current == revision { busy = false } }
        do {
            let data = try await request(action, id: id, file: file)
            if current == revision { catalog = data; note = data.note ?? "" }
        } catch { if current == revision { self.error = error.localizedDescription } }
    }

    @MainActor private func request(_ action: String, id: String = "", file: URL? = nil) async throws -> MP3Catalog {
        let args = id.isEmpty ? [] : [URLQueryItem(name: action == "stop" ? "job" : "track", value: id)]
        guard let url = store.endpoint("/eacnvr/mp3/" + action, query: args) else { throw NvrError(message: "Server non disponibile.") }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: file == nil ? 12 : 150)
        if action != "library" {
            req.httpMethod = "POST"
            req.setValue("mp3", forHTTPHeaderField: "X-EAC-Control")
        }
        if let file {
            let data = try await Task.detached(priority: .userInitiated) { () throws -> Data in
                let access = file.startAccessingSecurityScopedResource()
                defer { if access { file.stopAccessingSecurityScopedResource() } }
                let reader = try FileHandle(forReadingFrom: file)
                defer { try? reader.close() }
                let limit = 25 * 1024 * 1024
                guard let bytes = try reader.read(upToCount: limit+1), !bytes.isEmpty, bytes.count <= limit else {
                    throw NvrError(message: "Scegli un MP3 fino a 25 MB.")
                }
                return bytes
            }.value
            req.setValue(Data(file.lastPathComponent.utf8).base64EncodedString(), forHTTPHeaderField: "X-EAC-Name")
            req.setValue("audio/mpeg", forHTTPHeaderField: "Content-Type")
            req.httpBody = data
        }
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw NvrError(message: "Server non disponibile.") }
        if http.statusCode == 404 && action == "library" { throw NvrError(message: "La libreria richiede EAC Vision AI 0.2.69.") }
        guard http.statusCode == 200 else {
            let message = String(decoding: data.prefix(180), as: UTF8.self)
            throw NvrError(message: message.isEmpty ? "Operazione non riuscita." : message)
        }
        return try JSONDecoder().decode(MP3Catalog.self, from: data)
    }
}
