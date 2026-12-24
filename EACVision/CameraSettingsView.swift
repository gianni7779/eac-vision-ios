import AVFoundation
import SwiftUI

/// Impostazioni della telecamera: tutto quello che Home Assistant offre (EZVIZ e ONVIF).
struct CameraSettingsView: View {
    let camera: NvrCamera
    let onQuick: (CamQuick) -> Void
    @EnvironmentObject private var store: NvrStore
    @Environment(\.dismiss) private var dismiss
    @State private var items: [CamSetting]?
    @State private var error = ""
    @State private var busy: String?
    @State private var confirm: CamSetting?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if !error.isEmpty {
                        Text(error).font(.footnote).foregroundStyle(.orange)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    }
                    if let items {
                        if items.isEmpty {
                            card("NESSUNA IMPOSTAZIONE", symbol: "info.circle") {
                                Text("Home Assistant non offre impostazioni per questa telecamera.\n\nPer sirena, faretto, segui il movimento e le altre opzioni EZVIZ aggiungi in Home Assistant l'integrazione EZVIZ con il tuo account. Se la telecamera non viene abbinata da sola, scegli il dispositivo EZVIZ nel pannello EAC Vision di Home Assistant (scheda della telecamera).")
                                    .font(.footnote).foregroundStyle(Theme.dim)
                            }
                        } else {
                            let main = items.filter { $0.category != "diagnostic" }
                            let diag = items.filter { $0.category == "diagnostic" }
                            ForEach(groups(main), id: \.self) { group in
                                card(group, symbol: group == "EZVIZ" ? "slider.horizontal.3" : "video") {
                                    ForEach(main.filter { $0.group == group }) { row($0) }
                                }
                            }
                            if !diag.isEmpty {
                                card("DIAGNOSTICA", symbol: "gearshape") { ForEach(diag) { row($0) } }
                            }
                            Text("Le impostazioni arrivano da Home Assistant (integrazioni EZVIZ e ONVIF) e cambiano subito sulla telecamera.")
                                .font(.caption2).foregroundStyle(Theme.dim)
                        }
                    } else {
                        ProgressView().tint(Theme.accent).padding(40)
                    }
                }
                .padding(14)
            }
            .background(LinearGradient(colors: [Theme.bgTop, Theme.bgBottom], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
            .navigationTitle("Impostazioni")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Chiudi") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { load() } label: { Image(systemName: "arrow.clockwise") }
                }
            }
            .alert(confirm?.name ?? "", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } })) {
                Button("Invia") { if let s = confirm { apply(s, "1") }; confirm = nil }
                Button("Annulla", role: .cancel) { confirm = nil }
            } message: { Text("Inviare il comando alla telecamera?") }
        }
        .preferredColorScheme(.dark)
        .task { load() }
    }

    private func groups(_ list: [CamSetting]) -> [String] {
        var seen: [String] = []
        for s in list where !seen.contains(s.group) { seen.append(s.group) }
        return seen
    }

    private func card<Content: View>(_ title: String, symbol: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: symbol).font(.caption.bold()).foregroundStyle(Theme.accent)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Theme.line))
    }

    @ViewBuilder
    private func row(_ s: CamSetting) -> some View {
        let isBusy = busy == s.entity
        switch s.kind {
        case "switch", "siren", "light":
            VStack(alignment: .leading, spacing: 6) {
                Toggle(isOn: Binding(get: { s.state == "on" }, set: { on in if !isBusy && s.available { apply(s, on ? "1" : "0") } })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.name).foregroundStyle(.white)
                        if !s.available { Text("Non disponibile ora").font(.caption).foregroundStyle(Theme.dim) }
                        else if isBusy { Text("Invio…").font(.caption).foregroundStyle(Theme.dim) }
                        else if s.kind == "siren" { Text("Suona sulla telecamera").font(.caption).foregroundStyle(Theme.dim) }
                    }
                }
                .tint(Theme.accent)
                if s.kind == "light", s.dimmable == true, s.state == "on" {
                    BrightnessSlider(value: Double(max(1, min(100, s.brightness ?? 100)))) { apply(s, String(Int($0))) }
                }
            }
        case "select":
            HStack {
                Text(s.name).foregroundStyle(.white)
                Spacer()
                Menu {
                    ForEach(s.options ?? [], id: \.self) { o in
                        Button(title(o)) { if o != s.state { apply(s, o) } }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(isBusy ? "Invio…" : title(s.state)).lineLimit(1)
                        Image(systemName: "chevron.down").font(.caption)
                    }
                    .font(.subheadline).foregroundStyle(Theme.accentSoft)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 10))
                }
                .disabled(isBusy || !s.available)
            }
        case "number":
            NumberRow(setting: s, busy: isBusy) { apply(s, $0) }
        case "button":
            HStack {
                Text(s.name).foregroundStyle(.white)
                Spacer()
                Button(isBusy ? "Invio…" : "Esegui") { confirm = s }
                    .buttonStyle(.bordered).tint(Theme.accentSoft).disabled(isBusy)
            }
        default:
            EmptyView()
        }
    }

    private func title(_ o: String) -> String {
        let t = o.replacingOccurrences(of: "_", with: " ")
        return t.prefix(1).uppercased() + t.dropFirst()
    }

    private func load() {
        error = ""
        Task {
            do {
                let r = try await store.cameraSettings(camera)
                items = r.items; onQuick(r.quick)
            } catch {
                self.error = error.localizedDescription
                if items == nil { items = [] }
            }
        }
    }

    private func apply(_ s: CamSetting, _ value: String) {
        busy = s.entity; error = ""
        Task {
            do {
                let r = try await store.setCameraSetting(camera, entity: s.entity, value: value)
                items = r.items; onQuick(r.quick); Haptics.success()
            } catch {
                self.error = error.localizedDescription; Haptics.warning()
            }
            busy = nil
        }
    }
}

private struct BrightnessSlider: View {
    @State var value: Double
    let onDone: (Double) -> Void
    var body: some View {
        Slider(value: $value, in: 1...100, step: 1) { editing in if !editing { onDone(value) } }
            .tint(Theme.accent)
    }
}

private struct NumberRow: View {
    let setting: CamSetting
    let busy: Bool
    let onSet: (String) -> Void
    @State private var value: Double = 0

    var body: some View {
        let lo = setting.min ?? 0, hi = setting.max ?? 100, step = (setting.step ?? 1) > 0 ? (setting.step ?? 1) : 1
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(setting.name).foregroundStyle(.white)
                Spacer()
                Text(busy ? "Invio…" : text(value, step) + ((setting.unit ?? "").isEmpty ? "" : " " + (setting.unit ?? "")))
                    .font(.subheadline).foregroundStyle(Theme.accentSoft)
            }
            if hi > lo {
                Slider(value: $value, in: lo...hi, step: step) { editing in if !editing { onSet(text(value, step).replacingOccurrences(of: ",", with: ".")) } }
                    .tint(Theme.accent).disabled(!setting.available)
            }
        }
        .onAppear { value = Double(setting.state) ?? lo }
        .onChange(of: setting.state) { _, new in value = Double(new) ?? lo }
    }

    private func text(_ v: Double, _ step: Double) -> String {
        step >= 1 ? String(Int(v.rounded())) : String(format: "%.1f", v)
    }
}

/// Registratore del messaggio vocale per "Parla" (tieni premuto, rilascia per inviare).
@MainActor
final class TalkRecorder: ObservableObject {
    private var recorder: AVAudioRecorder?
    private var startedAt = Date()
    private var wanted = false
    private var file: URL { FileManager.default.temporaryDirectory.appendingPathComponent("eac-parla.m4a") }

    func start(_ done: @escaping (Bool) -> Void) {
        wanted = true
        AVAudioApplication.requestRecordPermission { granted in
            Task { @MainActor in
                guard granted else { done(false); return }
                guard self.wanted else { return }      // rilasciato mentre chiedeva il permesso
                do {
                    let session = AVAudioSession.sharedInstance()
                    try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
                    try session.setActive(true)
                    try? FileManager.default.removeItem(at: self.file)
                    let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16000,
                                                   AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 48000]
                    let r = try AVAudioRecorder(url: self.file, settings: settings)
                    guard r.record(forDuration: 30) else { self.restoreSession(); done(false); return }
                    self.recorder = r
                    self.startedAt = Date()
                    done(true)
                } catch {
                    self.restoreSession()
                    done(false)
                }
            }
        }
    }

    /// Ferma e restituisce il file, o nil se troppo corto.
    func stop() -> URL? {
        wanted = false
        guard let r = recorder else { return nil }
        recorder = nil
        r.stop()
        restoreSession()
        let long = Date().timeIntervalSince(startedAt)
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
        return long < 0.6 || size < 400 ? nil : file
    }

    func cancel() {
        wanted = false
        recorder?.stop(); recorder = nil
        restoreSession()
    }

    private func restoreSession() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    }
}
