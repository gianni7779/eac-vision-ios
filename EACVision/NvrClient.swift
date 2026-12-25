import Foundation
import Security
import SwiftUI
import UIKit

struct NvrCamera: Identifiable, Decodable, Hashable {
    let sub: Bool?
    let id: String
    let name: String
    let recorded: Bool?
    let recording: Bool?
    /// Il registratore dice se sta mandando video (EAC Vision AI 0.2.14 e successivi); nil = non lo dice.
    let online: Bool?
    let recordedAudio: Bool?
    let ezPtz: Bool?
    let ezSiren: Bool?
    let ezLight: Bool?
    let talk: Bool?
    let settings: Bool?

    /// Il registratore la dà per staccata (spenta o senza rete).
    var declaredOffline: Bool { online == false }

    /// Con i registratori che non dicono se è collegata: ha registrazioni ma ora non registra. È solo un indizio,
    /// finché il live non dimostra il contrario.
    var looksOffline: Bool { online == nil && recorded == true && recording == false }
}

/// Tasti rapidi della telecamera (da Home Assistant: EZVIZ / ONVIF).
struct CamQuick: Decodable, Equatable {
    var ptz: Bool = false
    var siren: Bool = false
    var light: Bool = false
    var sirenOn: Bool = false
    var lightOn: Bool = false
    var talk: Bool = false
    var ezviz: Bool = false

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ptz = (try? c.decode(Bool.self, forKey: .ptz)) ?? false
        siren = (try? c.decode(Bool.self, forKey: .siren)) ?? false
        light = (try? c.decode(Bool.self, forKey: .light)) ?? false
        sirenOn = (try? c.decode(Bool.self, forKey: .sirenOn)) ?? false
        lightOn = (try? c.decode(Bool.self, forKey: .lightOn)) ?? false
        talk = (try? c.decode(Bool.self, forKey: .talk)) ?? false
        ezviz = (try? c.decode(Bool.self, forKey: .ezviz)) ?? false
    }
    enum CodingKeys: String, CodingKey { case ptz, siren, light, sirenOn, lightOn, talk, ezviz }
}

/// Una impostazione della telecamera (interruttore, selettore, numero, pulsante...).
struct CamSetting: Decodable, Identifiable, Hashable {
    let entity: String
    let kind: String
    let name: String
    let state: String
    let group: String
    let category: String
    let available: Bool
    let options: [String]?
    let min: Double?
    let max: Double?
    let step: Double?
    let unit: String?
    let brightness: Int?
    let dimmable: Bool?
    var id: String { entity }
}

struct CamSettingsResponse: Decodable {
    let quick: CamQuick
    let items: [CamSetting]
}

struct CameraListResponse: Decodable {
    let name: String
    let cams: [NvrCamera]
}

struct NvrView: Identifiable, Decodable {
    let id: String
    let name: String
    let layout: String
    let slots: [String]
}

struct NvrDay: Decodable, Hashable { let day: String }

struct NvrSegment: Decodable, Hashable {
    let start: Double
    let dur: Double
    let name: String
    let url: String
    let live: Bool?
}

struct NvrNoiseLevel: Decodable {
    let start: Double
    let peakDB: Double

    enum CodingKeys: String, CodingKey {
        case start
        case peakDB = "peak_db"
    }
}

struct NvrEvent: Identifiable, Codable {
    let seq: Int64?
    let companion: Bool?
    let zones_only: Bool?
    let id: String
    let cam: String
    let camName: String
    let label: String
    let score: Double
    let start: Double
    let end: Double?
}

/// Salto diretto nell'archivio: seleziona camera, giorno e secondo di riproduzione.
struct RecordingJump: Hashable {
    let cameraId: String
    let day: String
    let at: Double
    let label: String
}

struct LiveCameraRequest: Hashable {
    let cameraId: String
    let nonce = UUID()
}

struct NotifyChoice: Codable {
    let zone_alerts: Bool?
    let enabled: Bool
    let labels: [String]
}

struct NotifySettings: Decodable {
    let targets: [String]
    let labels: [String]?
    let subscriptions: [String: NotifyChoice]
}

struct AICameraState: Decodable {
    let zone: [Double]?
    let name: String
    let detect: Bool
    let sensitivity: Int
    let labels: [String: Bool]
    let watching: Bool
    let error: String
    let limited: Bool
}

struct AIState: Decodable {
    let zonesOnly: Bool?
    let enabled: Bool
    let available: Bool
    let maxCameras: Int
    let latency: Int
    /// Resta qualche registrazione precedente all'orario di arrivo: per quella vale la correzione scelta a mano.
    /// False = il registratore mette a posto l'orario da solo (EAC Vision AI 0.2.14 e successivi); nil = non lo dice.
    let latencyNeeded: Bool?
    let cams: [String: AICameraState]

    enum CodingKeys: String, CodingKey {
        case zonesOnly = "zones_only"
        case enabled, available, latency, cams
        case maxCameras = "max_cameras"
        case latencyNeeded = "latency_needed"
    }
}

struct NvrError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private enum KeyStore {
    static let account = "eac-vision-nvr-key"
    static func read() -> String {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrAccount as String: account,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }
    static func save(_ value: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrAccount as String: account]
        SecItemDelete(query as CFDictionary)
        guard !value.isEmpty else { return }
        var item = query
        item[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(item as CFDictionary, nil)
    }
}

@MainActor
final class NvrStore: ObservableObject {
    @Published var cameras: [NvrCamera] = []
    @Published var allCameras: [NvrCamera] = []
    @Published var name = "EAC Vision NVR"
    @Published var viewName = "Principale"
    @Published var layoutName = "4 riquadri"
    @Published var error = ""
    @Published var connected = false
    @Published private(set) var reconnecting = false
    @Published var gridAudioCameraId = UserDefaults.standard.string(forKey: "nvr-grid-audio") ?? ""
    @Published var availableViews: [NvrView] = []
    @Published var selectedViewId = UserDefaults.standard.string(forKey: "nvr-view-id") ?? ""
    @Published var address = UserDefaults.standard.string(forKey: "nvr-address") ?? ""
    @Published var selectedTab: AppTab = .live
    @Published var pendingJump: RecordingJump?
    @Published var pendingLiveCamera: LiveCameraRequest?
    /// Rilevamento appena arrivato dal registratore: mostra il banner in app finché lo apri o scade.
    @Published var detection: NvrEvent?
    private(set) var baseURL: URL?
    private(set) var key = KeyStore.read()
    private var detectionTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private struct AlertInbox: Codable {
        var cursor: Int64 = 0
        var waiting: [NvrEvent] = []
        var legacy: [String] = []
    }
    private var inbox = AlertInbox()
    private var inboxKey = ""

    var zoneAlerts: Bool {
        get { UserDefaults.standard.bool(forKey: "eac-zone-alerts") }
        set { UserDefaults.standard.set(newValue, forKey: "eac-zone-alerts") }
    }

    var inAppNotify: Bool {
        get { UserDefaults.standard.object(forKey: "eac-inapp-notify") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "eac-inapp-notify") }
    }

    init() {
        let saved = UserDefaults.standard.string(forKey: "nvr-base-url")
        if !address.isEmpty, !key.isEmpty,
           let url = saved.flatMap(URL.init(string:)) ?? (try? Self.parseAddress(address)) {
            baseURL = url
            connected = true
        }
        startDetectionWatcher()
        if connected { startReconnectLoop() }
    }

    // MARK: Notifiche in app (rilevamenti del registratore mentre l'app è aperta)

    private func startDetectionWatcher() {
        guard detectionTask == nil else { return }
        detectionTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                await self?.pollDetections()
            }
        }
    }

    private func persistInbox() {
        guard !inboxKey.isEmpty, let data = try? JSONEncoder().encode(inbox) else { return }
        UserDefaults.standard.set(data, forKey: inboxKey)
    }

    private func showNextDetection() {
        guard UIApplication.shared.applicationState == .active, detection == nil else { return }
        while !inbox.waiting.isEmpty {
            let item = inbox.waiting.removeFirst()
            persistInbox()
            guard item.zones_only == true ? (item.label == "persona" && (inAppNotify || zoneAlerts)) : inAppNotify else { continue }
            withAnimation { detection = item }
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if self?.detection?.id == item.id { self?.dismissDetection() }
            }
            break
        }
    }

    func dismissDetection() {
        detection = nil
        showNextDetection()
    }

    private func pollDetections() async {
        guard connected, let base = baseURL, UIApplication.shared.applicationState == .active else { return }
        let storageKey = "eac-alerts48-" + base.absoluteString
        if inboxKey != storageKey {
            inboxKey = storageKey
            detection = nil
            let data = UserDefaults.standard.data(forKey: storageKey) ?? Data()
            inbox = (try? JSONDecoder().decode(AlertInbox.self, from: data)) ?? AlertInbox()
        }
        showNextDetection()
        let device = UserDefaults.standard.string(forKey: "notify-device") ?? ""
        do {
            for _ in 0..<10 {
                let items: [NvrEvent] = try await fetch("/eacnvr/events", query: [
                    URLQueryItem(name: "limit", value: "100"),
                    URLQueryItem(name: "after_seq", value: String(inbox.cursor)),
                    URLQueryItem(name: "companion", value: device)
                ])
                guard connected, baseURL == base, storageKey == inboxKey else { return }
                let previous = inbox.cursor
                for item in items {
                    if let seq = item.seq {
                        guard seq > inbox.cursor else { continue }
                        inbox.cursor = seq
                    } else {
                        guard !inbox.legacy.contains(item.id),
                              item.start > Date().timeIntervalSince1970 * 1000 - 60000 else { continue }
                        inbox.legacy.append(item.id)
                        if inbox.legacy.count > 500 { inbox.legacy.removeFirst() }
                    }
                    guard item.companion != true else { continue }
                    let eligible = item.zones_only == true ? (item.label == "persona" && (inAppNotify || zoneAlerts)) : inAppNotify
                    if eligible { inbox.waiting.append(item) }
                }
                if !items.isEmpty { persistInbox() }
                showNextDetection()
                if items.count < 100 || previous == inbox.cursor { break }
            }
        } catch {
            // Resume from the last saved page on reconnect.
        }
    }


    /// Il tocco sul banner: apre il live della telecamera del rilevamento.
    func openDetection() {
        guard let ev = detection else { return }
        pendingLiveCamera = LiveCameraRequest(cameraId: ev.cam)
        selectedTab = .live
        dismissDetection()
    }

    /// Controlla il server senza chiudere la vista live dopo un riavvio.
    func requestReconnect() {
        guard connected, baseURL != nil, !key.isEmpty else { return }
        startReconnectLoop()
    }

    private func startReconnectLoop() {
        guard reconnectTask == nil, connected, baseURL != nil, !key.isEmpty else { return }
        reconnectTask = Task { [weak self] in
            guard let self else { return }
            reconnecting = true
            var wait: UInt64 = 250_000_000
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: wait)
                if Task.isCancelled { break }
                await refreshCameras()
                if error.isEmpty { break }
                wait = min(wait * 2, 8_000_000_000)
            }
            reconnecting = false
            reconnectTask = nil
        }
    }

    func handleDeepLink(_ link: URL) {
        guard link.scheme?.lowercased() == "eacvision", link.host?.lowercased() == "live",
              let id = URLComponents(url: link, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "cam" })?.value,
              id.range(of: #"^cam_[0-9a-f]{12}$"#, options: .regularExpression) != nil else { return }
        pendingLiveCamera = LiveCameraRequest(cameraId: id)
        selectedTab = .live
        if connected { Task { await refreshCameras() } }
    }

    static func parseAddress(_ text: String) throws -> URL {
        guard let first = try candidateAddresses(text).first else { throw NvrError(message: "Indirizzo non valido") }
        return first
    }

    static func candidateAddresses(_ text: String) throws -> [URL] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw NvrError(message: "Inserisci l'indirizzo del registratore") }
        let value = trimmed.contains("://") ? trimmed : "http://" + trimmed
        guard var components = URLComponents(string: value),
              let scheme = components.scheme?.lowercased(),
              let host = components.host?.lowercased(), !host.isEmpty,
              scheme == "http" || scheme == "https" else {
            throw NvrError(message: "Indirizzo non valido")
        }
        if scheme == "http" && !privateHost(host) {
            throw NvrError(message: "Per DuckDNS usa un proxy HTTPS; per Tailscale usa l'IP 100.x.y.z")
        }
        let originalPort = components.port
        components.path = ""
        components.query = nil
        components.fragment = nil
        if privateHost(host) && (originalPort == nil || originalPort == 8123) {
            var httpsURL: URL?
            if scheme == "https" {
                var https = components
                https.port = 443
                httpsURL = https.url
            }
            components.scheme = "http"
            components.port = 8766
            guard let basic = components.url else { throw NvrError(message: "Indirizzo non valido") }
            components.port = 8767
            guard let ai = components.url else { throw NvrError(message: "Indirizzo non valido") }
            return [basic, ai] + (httpsURL.map { [$0] } ?? [])
        }
        if originalPort == 8123 {
            throw NvrError(message: "DuckDNS sulla porta 8123 apre solo Home Assistant: configura il proxy HTTPS per /eacnvr/")
        }
        components.port = originalPort ?? (scheme == "https" ? 443 : 8766)
        guard let url = components.url else { throw NvrError(message: "Indirizzo non valido") }
        if privateHost(host) && scheme == "http" && components.port == 8766 {
            components.port = 8767
            if let ai = components.url { return [url, ai] }
        }
        return [url]
    }

    private static func privateHost(_ host: String) -> Bool {
        if host == "localhost" || host.hasSuffix(".local") || host.hasSuffix(".lan") || host.hasSuffix(".ts.net") || !host.contains(".") { return true }
        let parts = host.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4, parts.allSatisfy({ (0...255).contains($0) }) else { return false }
        return parts[0] == 10 || parts[0] == 127 || (parts[0] == 192 && parts[1] == 168)
            || (parts[0] == 172 && (16...31).contains(parts[1]))
            || (parts[0] == 100 && (64...127).contains(parts[1]))
    }

    private func url(_ path: String, query: [URLQueryItem] = [], base: URL? = nil, key: String? = nil) -> URL? {
        guard let base = base ?? baseURL,
              let resolved = URL(string: path, relativeTo: base)?.absoluteURL,
              var components = URLComponents(url: resolved, resolvingAgainstBaseURL: false) else { return nil }
        components.queryItems = (components.queryItems ?? []) + query + [URLQueryItem(name: "key", value: key ?? self.key)]
        return components.url
    }

    func endpoint(_ path: String, query: [URLQueryItem] = []) -> URL? { url(path, query: query) }

    /// Il live della telecamera c'è? Il registratore risponde con una scaletta vuota (o un errore) quando non la
    /// raggiunge. nil = nemmeno il registratore risponde: non si sa.
    func liveAvailable(_ address: URL) async -> Bool? { await liveSession(address).available }

    /// Come liveAvailable, ma restituisce anche l'indirizzo del flusso appena aperto dal registratore: il player lo
    /// usa direttamente. Prima il player richiedeva di nuovo la scaletta e il registratore apriva un secondo flusso
    /// da zero (altra attesa del fotogramma completo): il live partiva con il doppio del ritardo.
    func liveSession(_ address: URL) async -> (available: Bool?, url: URL?) {
        var request = URLRequest(url: address)
        request.timeoutInterval = 3
        request.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { return (nil, nil) }
            guard http.statusCode == 200, !data.isEmpty else { return (false, nil) }
            let text = String(decoding: data, as: UTF8.self)
            // scaletta principale: la riga del flusso (hls/playlist.m3u8?id=...) è la sessione già avviata
            let variant = text.split(whereSeparator: \.isNewline).map(String.init)
                .first { !$0.hasPrefix("#") && !$0.trimmingCharacters(in: .whitespaces).isEmpty && $0.contains("playlist.m3u8") }
            let session = variant.flatMap { URL(string: $0.trimmingCharacters(in: .whitespaces), relativeTo: address)?.absoluteURL }
            return (true, session)
        } catch { return (nil, nil) }
    }

    private func fetch<T: Decodable>(_ path: String, query: [URLQueryItem] = [], base: URL? = nil, key: String? = nil, timeout: TimeInterval = 20) async throws -> T {
        guard let address = url(path, query: query, base: base, key: key) else { throw NvrError(message: "NVR non configurato") }
        var request = URLRequest(url: address)
        request.timeoutInterval = timeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw NvrError(message: "Risposta NVR non valida") }
        if http.statusCode == 403 { throw NvrError(message: "Codice NVR errato") }
        guard http.statusCode == 200 else { throw NvrError(message: "NVR: errore HTTP \(http.statusCode)") }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func post<T: Decodable>(_ path: String, body: [String: Any]) async throws -> T {
        guard let address = url(path) else { throw NvrError(message: "NVR non configurato") }
        var request = URLRequest(url: address)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw NvrError(message: "Risposta NVR non valida") }
        if http.statusCode == 403 { throw NvrError(message: "Password delle app errata") }
        guard http.statusCode == 200 else {
            if path == "/eacnvr/ai/config" && (http.statusCode == 404 || http.statusCode == 405) {
                throw NvrError(message: "Aggiorna EAC Vision AI su Home Assistant alla versione 0.1.26 o successiva.")
            }
            let detail = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw NvrError(message: detail.isEmpty ? "NVR: errore HTTP \(http.statusCode)" : detail)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func selectView(_ cameras: [NvrCamera], from views: [NvrView]) -> [NvrCamera] {
        availableViews = views
        let preferred = selectedViewId == "principale" && views.first?.layout == "L8" ? views.first : views.first(where: { $0.id == selectedViewId })
        guard let view = preferred ?? views.first else { return cameras }
        selectedViewId = view.id
        viewName = view.name
        layoutName = view.layout == "L8" ? "1+7" : view.layout == "L7" ? "3+2+2" : view.layout == "L16" ? "16 riquadri" : view.layout == "L9" ? "9 riquadri" : "4 riquadri"
        let byId = Dictionary(uniqueKeysWithValues: cameras.map { ($0.id, $0) })
        let visible = view.slots.compactMap { byId[$0] }
        // La vista principale L8 deve mantenere la camera grande scelta dal registratore.
        if view.id == "principale" && view.layout == "L8" { return visible }
        let saved = UserDefaults.standard.stringArray(forKey: "nvr-grid-order-\(view.id)") ?? []
        guard !saved.isEmpty else { return visible }
        let positions = Dictionary(uniqueKeysWithValues: saved.enumerated().map { ($0.element, $0.offset) })
        return visible.enumerated().sorted {
            (positions[$0.element.id] ?? (saved.count + $0.offset)) <
            (positions[$1.element.id] ?? (saved.count + $1.offset))
        }.map { $0.element }
    }

    func toggleGridAudio(_ cameraId: String) {
        gridAudioCameraId = gridAudioCameraId == cameraId ? "" : cameraId
        UserDefaults.standard.set(gridAudioCameraId, forKey: "nvr-grid-audio")
    }

    func swapGridCameras(_ firstId: String, _ secondId: String) {
        guard let first = cameras.firstIndex(where: { $0.id == firstId }),
              let second = cameras.firstIndex(where: { $0.id == secondId }) else { return }
        cameras.swapAt(first, second)
        UserDefaults.standard.set(cameras.map(\.id), forKey: "nvr-grid-order-\(selectedViewId)")
    }

    func chooseView(_ id: String) {
        guard availableViews.contains(where: { $0.id == id }) else { return }
        selectedViewId = id
        UserDefaults.standard.set(id, forKey: "nvr-view-id")
        Task { await refreshCameras() }
    }

    func connect(address proposed: String, key proposedKey: String) async throws {
        let candidates = try Self.candidateAddresses(proposed)
        let secret = proposedKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !secret.isEmpty else { throw NvrError(message: "Inserisci il codice delle app mostrato su Home Assistant") }
        var selected: URL?
        var response: CameraListResponse?
        var wrongKey = false
        var lastError = ""
        for candidate in candidates {
            do {
                response = try await fetch("/eacnvr/cameras", base: candidate, key: secret, timeout: 8)
                selected = candidate
                break
            } catch {
                lastError = error.localizedDescription
                if lastError.contains("Codice NVR errato") { wrongKey = true }
            }
        }
        guard let parsed = selected, let response else {
            if wrongKey { throw NvrError(message: "Codice delle app errato. Copialo dalle impostazioni dell'add-on EAC Vision.") }
            throw NvrError(message: "Servizio video non raggiungibile. Controlla in HA → EAC Vision → Rete che la porta 8766 (senza AI) o 8767 (AI) sia pubblicata. Con Tailscale prova prima l'indirizzo /eacnvr/info in Safari. Dettaglio: \(lastError)")
        }
        let views: [NvrView] = (try? await fetch("/eacnvr/views", base: parsed, key: secret)) ?? []
        if baseURL != parsed || key != secret {
            pendingJump = nil
            pendingLiveCamera = nil
            detection = nil
            quickZones = nil
            zoneRevision += 1
            inboxKey = ""
            inbox = AlertInbox()
        }
        address = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
        baseURL = parsed
        key = secret
        KeyStore.save(secret)
        UserDefaults.standard.set(address, forKey: "nvr-address")
        UserDefaults.standard.set(parsed.absoluteString, forKey: "nvr-base-url")
        allCameras = response.cams
        cameras = selectView(response.cams, from: views)
        name = response.name
        error = ""
        selectedTab = .live
        connected = true
    }

    func disconnect() {
        reconnectTask?.cancel()
        reconnectTask = nil
        reconnecting = false
        pendingJump = nil
        cameras = []
        allCameras = []
        availableViews = []
        detection = nil
        quickZones = nil
        zoneRevision += 1
        inboxKey = ""
        inbox = AlertInbox()
        KeyStore.save("")
        UserDefaults.standard.removeObject(forKey: "nvr-address")
        UserDefaults.standard.removeObject(forKey: "nvr-base-url")
        key = ""
        address = ""
        baseURL = nil
        connected = false
    }

    func refreshCameras() async {
        do {
            let response: CameraListResponse = try await fetch("/eacnvr/cameras")
            let views: [NvrView] = (try? await fetch("/eacnvr/views")) ?? []
            allCameras = response.cams
            cameras = selectView(response.cams, from: views)
            name = response.name
            error = ""
            connected = true
            reconnecting = false
        } catch {
            self.error = error.localizedDescription
            if connected { reconnecting = true; startReconnectLoop() }
        }
    }

    func days(for camera: NvrCamera) async throws -> [NvrDay] {
        try await fetch("/eacnvr/days", query: [URLQueryItem(name: "cam", value: camera.id)])
    }

    func dayProtected(for camera: NvrCamera, day: String) async throws -> Bool {
        let data: Data = try await control("/eacnvr/storage", query: [])
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let days = (object?["protected_recordings"] as? [String: Any])?[camera.id] as? [String] ?? []
        return days.contains(day)
    }

    func setDayProtected(for camera: NvrCamera, day: String, protected: Bool) async throws -> Bool {
        let body = try JSONSerialization.data(withJSONObject: ["cam": camera.id, "day": day, "protected": protected])
        _ = try await control("/eacnvr/recordings/protection", query: [], method: "POST", body: body,
                              contentType: "application/json")
        return protected
    }

    func segments(for camera: NvrCamera, day: String) async throws -> [NvrSegment] {
        try await fetch("/eacnvr/segments", query: [URLQueryItem(name: "cam", value: camera.id), URLQueryItem(name: "day", value: day)])
    }

    func noise(for camera: NvrCamera, day: String) async throws -> [NvrNoiseLevel] {
        try await fetch("/eacnvr/noise", query: [URLQueryItem(name: "cam", value: camera.id), URLQueryItem(name: "day", value: day)])
    }

    func events(limit: Int = 100) async throws -> [NvrEvent] {
        try await fetch("/eacnvr/events", query: [URLQueryItem(name: "limit", value: String(limit))])
    }

    func events(on day: String) async throws -> [NvrEvent] {
        if name == "EAC Vision AI Home Assistant" {
            return try await fetch("/eacnvr/events", query: [URLQueryItem(name: "day", value: day)])
        }
        var result: [NvrEvent] = []
        for camera in allCameras {
            try Task.checkCancellation()
            result += try await events(for: camera, day: day).filter { $0.cam == camera.id }
        }
        return result
    }

    func events(for camera: NvrCamera, day: String) async throws -> [NvrEvent] {
        try await fetch("/eacnvr/events", query: [URLQueryItem(name: "cam", value: camera.id),
                                                  URLQueryItem(name: "day", value: day),
                                                  URLQueryItem(name: "limit", value: "500")])
    }

    func eventImage(_ event: NvrEvent) -> URL? {
        endpoint("/eacnvr/event.jpg", query: [URLQueryItem(name: "id", value: event.id)])
    }

    @discardableResult
    private func control(_ path: String, query: [URLQueryItem], method: String = "GET", body: Data? = nil,
                         contentType: String? = nil, timeout: TimeInterval = 15) async throws -> Data {
        guard let address = url(path, query: query) else { throw NvrError(message: "NVR non configurato") }
        var request = URLRequest(url: address)
        request.timeoutInterval = timeout
        request.httpMethod = method
        if let contentType { request.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        request.httpBody = body
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw NvrError(message: "Comando telecamera non riuscito") }
        guard http.statusCode == 200 else {
            let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if http.statusCode == 404 && text.contains("404: Not Found") {
                throw NvrError(message: "Aggiorna il registratore: questo comando arriva con EAC Vision AI 0.2.6 / EAC Vision 0.5.15")
            }
            throw NvrError(message: text.isEmpty ? "Comando telecamera non riuscito" : String(text.prefix(160)))
        }
        return data
    }

    /// Tasti rapidi aggiornati (stato faretto e sirena). Nil se il registratore non li supporta.
    func cameraControls(_ camera: NvrCamera) async -> CamQuick? {
        guard let data = try? await control("/eacnvr/controls", query: [URLQueryItem(name: "cam", value: camera.id)]) else { return nil }
        return try? JSONDecoder().decode(CamQuick.self, from: data)
    }

    func setLight(camera: NvrCamera, on: Bool) async throws {
        try await control("/eacnvr/light", query: [URLQueryItem(name: "cam", value: camera.id),
                                                  URLQueryItem(name: "on", value: on ? "1" : "0")])
    }

    func cameraSettings(_ camera: NvrCamera) async throws -> CamSettingsResponse {
        let data = try await control("/eacnvr/camsettings", query: [URLQueryItem(name: "cam", value: camera.id)])
        return try JSONDecoder().decode(CamSettingsResponse.self, from: data)
    }

    func setCameraSetting(_ camera: NvrCamera, entity: String, value: String) async throws -> CamSettingsResponse {
        let data = try await control("/eacnvr/camsettings", query: [URLQueryItem(name: "cam", value: camera.id),
                                                                   URLQueryItem(name: "entity", value: entity),
                                                                   URLQueryItem(name: "value", value: value)], method: "POST")
        return try JSONDecoder().decode(CamSettingsResponse.self, from: data)
    }

    /// Parla: invia alla telecamera il messaggio vocale registrato (AAC .m4a).
    func talk(camera: NvrCamera, file: URL) async throws {
        let data = try Data(contentsOf: file)
        try await control("/eacnvr/talk", query: [URLQueryItem(name: "cam", value: camera.id)], method: "POST",
                          body: data, contentType: "audio/mp4", timeout: 40)
    }

    func ezvizPtz(camera: NvrCamera, direction: String, action: String) async throws {
        guard ["up", "down", "left", "right"].contains(direction),
              ["start", "stop"].contains(action) else {
            throw NvrError(message: "PTZ EZVIZ non disponibile")
        }
        let query = [URLQueryItem(name: "cam", value: camera.id), URLQueryItem(name: "dir", value: direction)]
        try await control("/eacnvr/ptz", query: query + [URLQueryItem(name: "action", value: action)])
    }

    func ezvizSiren(camera: NvrCamera, enabled: Bool) async throws {
        try await control("/eacnvr/siren", query: [URLQueryItem(name: "cam", value: camera.id),
                                                  URLQueryItem(name: "on", value: enabled ? "1" : "0")])
    }

    func notifySettings() async throws -> NotifySettings { try await fetch("/eacnvr/notify") }

    @Published private(set) var quickZones: Bool?
    @Published private(set) var changingZones = false
    private var zoneRevision = 0

    func allSirens(_ enabled: Bool) async throws {
        let data = try await control("/eacnvr/sirens", query: [
            URLQueryItem(name: "on", value: enabled ? "1" : "0")
        ], method: "POST", timeout: 20)
        guard let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              reply["ok"] as? Bool == true else {
            throw NvrError(message: "Comando sirene non confermato dal server")
        }
    }

    func readQuickZones() async {
        guard connected, let base = baseURL, base.port != 8766, !changingZones else { return }
        let revision = zoneRevision
        let result = try? await aiSettings()
        guard baseURL == base, revision == zoneRevision, !changingZones, !Task.isCancelled else { return }
        quickZones = result?.zonesOnly
    }

    func applyQuickZones(_ enabled: Bool) async throws {
        guard !changingZones, connected, let base = baseURL else { return }
        changingZones = true
        zoneRevision += 1
        defer { changingZones = false }
        let updated = try await saveAISettings(["zones_only": enabled])
        guard baseURL == base else { return }
        quickZones = updated.zonesOnly
        guard quickZones == enabled else { throw NvrError(message: "Il server non ha confermato il cambio.") }
    }

    func aiSettings() async throws -> AIState { try await fetch("/eacnvr/state") }

    func saveAISettings(_ changes: [String: Any]) async throws -> AIState {
        try await post("/eacnvr/ai/config", body: changes)
    }

    func saveNotify(target: String, enabled: Bool, zoneAlerts: Bool, labels: [String]) async throws -> NotifySettings {
        try await post("/eacnvr/notify", body: ["target": target, "enabled": enabled, "zone_alerts": zoneAlerts, "labels": labels])
    }

    func testNotify(target: String) async throws {
        struct Sent: Decodable { let sent: Bool }
        let result: Sent = try await post("/eacnvr/notify-test", body: ["target": target])
        guard result.sent else { throw NvrError(message: "Notifica non inviata") }
    }
}
