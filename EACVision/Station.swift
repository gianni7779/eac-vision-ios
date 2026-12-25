import SwiftUI
import WebKit
import Security
import CryptoKit

private struct VisionSite: Identifiable, Codable {
    let name: String
    let address: String
    let secret: String
    var id: String { address }
}
private enum SiteVault {
    static var query: [String:Any] { [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:"it.eac.vision.sites",kSecAttrAccount as String:"sites"] }
    static func get() -> [VisionSite] {
        var q = query
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary,&item) == errSecSuccess, let d = item as? Data else { return [] }
        return (try? JSONDecoder().decode([VisionSite].self,from:d)) ?? []
    }
    static func put(_ sites: [VisionSite]) -> Bool {
        guard let d = try? JSONEncoder().encode(sites) else { return false }
        let values = [kSecValueData as String:d]
        let code = SecItemUpdate(query as CFDictionary,values as CFDictionary)
        if code != errSecItemNotFound { return code == errSecSuccess }
        var q = query
        q[kSecValueData as String] = d
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(q as CFDictionary,nil) == errSecSuccess
    }
}
private struct StationUI: UIViewRepresentable {
    let url: URL
    func makeCoordinator() -> Guard { Guard(url) }
    final class Guard: NSObject, WKNavigationDelegate {
        let root: URL
        init(_ u:URL) { root = u }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy)->Void) {
            guard let u = action.request.url, u.scheme == root.scheme, u.host == root.host, u.port == root.port else { decisionHandler(.cancel);return }
            decisionHandler(.allow)
        }
    }
    func makeUIView(context:Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        cfg.allowsInlineMediaPlayback = true
        let v = WKWebView(frame:.zero,configuration:cfg)
        v.navigationDelegate = context.coordinator
        v.load(URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData))
        return v
    }
    func updateUIView(_ uiView:WKWebView, context:Context) {}
}
struct StationButtons: View {
    @EnvironmentObject private var store: NvrStore
    @State private var section = 0
    @State private var opened = false
    var body: some View {
        Button { section = 0; opened = true } label: { Chip(title:"Centrale",symbol:"shield.checkered") }
            .buttonStyle(.plain)
            .sheet(isPresented:$opened) { SitePanel(section:section).environmentObject(store) }
    }
}
private struct SitePanel: View {
    @EnvironmentObject private var store: NvrStore
    @Environment(\.dismiss) private var dismiss
    @State var section: Int
    @State private var sites = SiteVault.get()
    @State private var label = ""
    @State private var addr = ""
    @State private var secret = ""
    @State private var note = ""
    @State private var busy = false
    @State private var file: URL?
    @State private var available = ""
    @State private var digest = ""
    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                Picker("Sezione",selection:$section) {
                    Text("Centrale").tag(0)
                    Text("Impianti").tag(1)
                    Text("Aggiorna").tag(2)
                }.pickerStyle(.segmented).padding(.horizontal)
                if section == 0, let url = store.endpoint("/eacnvr/centro") {
                    StationUI(url:url).id(url)
                } else if section == 1 {
                    Form {
                        Section("Impianto attivo") {
                            Text(store.baseURL?.absoluteString ?? store.address)
                            TextField("Nome impianto",text:$label)
                            Button("Salva impianto attuale") { saveCurrent() }.disabled(label.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                        }
                        Section("I tuoi impianti") {
                            ForEach(sites) { site in
                                Button { switchTo(site) } label: {
                                    VStack(alignment:.leading) { Text(site.name); Text(site.address).font(.caption).foregroundStyle(.secondary) }
                                }.swipeActions { Button("Rimuovi",role:.destructive) { persist(sites.filter{$0.id != site.id}) } }
                            }
                        }
                        Section("Nuovo impianto") {
                            TextField("Nome sede",text:$label)
                            TextField("Indirizzo del registratore",text:$addr).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                            SecureField("Codice personale",text:$secret)
                            Button("Collega e salva") { switchTo(VisionSite(name:label,address:addr,secret:secret)) }.disabled(label.isEmpty || addr.isEmpty || secret.isEmpty)
                        }
                    }.disabled(busy)
                } else {
                    Form {
                        Section("EAC Vision per iPhone") {
                            Text("Versione installata " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""))
                            Button("Controlla aggiornamenti") { Task { await update(false) } }.disabled(busy)
                            if !available.isEmpty {
                                Button("Scarica IPA " + available) { Task { await update(true) } }.disabled(busy)
                            }
                            if let file { ShareLink(item:file) { Label("Salva o condividi IPA",systemImage:"square.and.arrow.up") } }
                            Text("Per installare il pacchetto IPA serve la firma iOS.").font(.footnote)
                        }
                    }
                }
                if busy { ProgressView() }
                if !note.isEmpty { Text(note).font(.footnote).padding(.horizontal) }
            }
            .navigationTitle("EAC Vision").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Chiudi") { dismiss() } } }
        }.preferredColorScheme(.dark)
    }
    private func persist(_ list:[VisionSite]) {
        guard SiteVault.put(list) else { note = "Salvataggio nel portachiavi non riuscito.";return }
        sites = list;note = "Elenco impianti aggiornato."
    }
    private func saveCurrent() {
        let address = store.baseURL?.absoluteString ?? store.address
        persist(sites.filter{$0.address != address} + [VisionSite(name:label,address:address,secret:store.key)])
        label = ""
    }
    private func switchTo(_ site:VisionSite) {
        busy = true; note = ""
        let previous = store.baseURL?.absoluteString ?? store.address
        if !previous.isEmpty && !sites.contains(where:{$0.address == previous}) {
            persist(sites + [VisionSite(name:store.name,address:previous,secret:store.key)])
            guard sites.contains(where:{$0.address == previous}) else { busy = false;return }
        }
        Task { @MainActor in
            defer { busy = false }
            do {
                try await store.connect(address:site.address,key:site.secret)
                label = site.name; saveCurrent();secret = "";addr = "";file = nil;available = "";digest = ""
                note = "Collegato a " + site.name
            } catch { note = "Impianto non raggiungibile o codice non valido." }
        }
    }
    @MainActor private func update(_ download:Bool) async {
        guard let url = store.endpoint("/eacnvr/update/" + (download ? "iphone":"list")) else { return }
        busy = true;note = "";defer { busy = false }
        do {
            let (d,r) = try await URLSession.shared.data(for: URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:60))
            guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            if download {
                guard SHA256.hash(data:d).map({String(format:"%02x",$0)}).joined() == digest.lowercased() else { throw URLError(.cannotDecodeContentData) }
                let dest = FileManager.default.temporaryDirectory.appendingPathComponent("EACVision-"+available+"-unsigned.ipa")
                try d.write(to:dest,options:.atomic);file = dest;note = "IPA verificata."
            } else {
                available = "";file = nil
                guard let data = try JSONSerialization.jsonObject(with:d) as? [String:Any],
                      let item = data["iphone"] as? [String:Any],let version = item["version"] as? String,
                      version.range(of:"^[0-9]+[.][0-9]+[.][0-9]+$",options:.regularExpression) != nil,
                      let sha = item["sha256"] as? String else { throw URLError(.badServerResponse) }
                let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
                if version.compare(current,options:.numeric) == .orderedDescending { available = version;digest = sha }
                else { note = "Hai già la versione più recente disponibile sul server." }
            }
        } catch { note = "Aggiornamento non disponibile. Verifica il registratore e l’archivio aggiornamenti." }
    }
}
