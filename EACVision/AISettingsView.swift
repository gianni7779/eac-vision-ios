import SwiftUI

struct AISettingsView: View {
    @EnvironmentObject private var store: NvrStore
    @State private var state: AIState?
    @State private var enabled = true
    @State private var maxCameras = 1
    @State private var latency = 0
    @State private var busy = false
    @State private var message = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SectionCard(title: "RILEVAMENTO AI", symbol: "sparkles.rectangle.stack") {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Impostazioni del registratore: le modifiche valgono anche per le altre app collegate.")
                            .foregroundStyle(Theme.dim)
                        if let state {
                            if let active = state.zonesOnly {
                                Toggle("Solo zone AI", isOn: Binding(
                                    get: { active },
                                    set: { value in Task { await saveZones(value) } }
                                )).disabled(busy)
                                Text("Per tutte le telecamere e tutti i dispositivi. Zone configurate: \(state.cams.values.filter { $0.zone?.count == 4 }.count)")
                                    .foregroundStyle(Theme.dim).font(.footnote)
                            }
                            Toggle("Attiva rilevamento AI", isOn: $enabled)
                            Stepper("Telecamere analizzate insieme: \(maxCameras)", value: $maxCameras, in: 1...16)
                            // con il registratore che mette a posto da solo l'orario delle telecamere la correzione a mano non c'è
                            if state.latencyNeeded != false {
                                Stepper("Correzione orario camere: \(latency) secondi", value: $latency, in: 0...30)
                            }
                            if !state.available {
                                Text("Modello AI non disponibile sul registratore.").foregroundStyle(.orange)
                            }
                            Button(busy ? "Salvataggio…" : "Salva impostazioni generali") {
                                Task { await saveGlobal() }
                            }
                            .buttonStyle(.borderedProminent).tint(Theme.accent).disabled(busy)
                        } else {
                            ProgressView("Caricamento…")
                        }
                        if !message.isEmpty {
                            Text(message).font(.footnote)
                                .foregroundStyle(message.hasPrefix("Errore") ? Color.orange : Color.green)
                        }
                    }
                }

                if let state {
                    ForEach(store.allCameras) { camera in
                        if let setting = state.cams[camera.id] {
                            AICameraSettingsCard(cameraId: camera.id, setting: setting) { changes in
                                let updated = try await store.saveAISettings(changes)
                                self.state = updated
                            }
                        }
                    }
                }
            }
            .font(.subheadline)
            .padding(14)
        }
        .background { Theme.background.ignoresSafeArea() }
        .navigationTitle("Rilevamento AI")
        .task {
            await load()
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { break }
                if !busy, let current = try? await store.aiSettings(), !busy, current.zonesOnly != state?.zonesOnly {
                    state = current
                }
            }
        }
        .refreshable { await load() }
    }

    private func load() async {
        do {
            let loaded = try await store.aiSettings()
            state = loaded
            enabled = loaded.enabled
            maxCameras = loaded.maxCameras
            latency = loaded.latency
            message = ""
        } catch {
            message = "Errore: \(error.localizedDescription)"
        }
    }

    private func saveZones(_ active: Bool) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            state = try await store.saveAISettings(["zones_only": active])
            message = active ? "Solo zone AI attivo" : "Filtro zone disattivato"
        } catch {
            message = "Errore: \(error.localizedDescription)"
        }
    }

    private func saveGlobal() async {
        busy = true
        defer { busy = false }
        do {
            state = try await store.saveAISettings(["enabled": enabled, "max_cameras": maxCameras,
                                                    "latency": latency])
            message = "Impostazioni salvate"
        } catch {
            message = "Errore: \(error.localizedDescription)"
        }
    }
}

private struct AICameraSettingsCard: View {
    let cameraId: String
    let setting: AICameraState
    let save: ([String: Any]) async throws -> Void

    @State private var detect: Bool
    @State private var person: Bool
    @State private var animal: Bool
    @State private var vehicle: Bool
    @State private var sensitivity: Int
    @State private var busy = false
    @State private var message = ""

    init(cameraId: String, setting: AICameraState,
         save: @escaping ([String: Any]) async throws -> Void) {
        self.cameraId = cameraId
        self.setting = setting
        self.save = save
        _detect = State(initialValue: setting.detect)
        _person = State(initialValue: setting.labels["persona"] ?? true)
        _animal = State(initialValue: setting.labels["animale"] ?? true)
        _vehicle = State(initialValue: setting.labels["veicolo"] ?? true)
        _sensitivity = State(initialValue: setting.sensitivity)
    }

    var body: some View {
        SectionCard(title: setting.name.uppercased(), symbol: "video") {
            VStack(alignment: .leading, spacing: 10) {
                if !setting.error.isEmpty {
                    Text(setting.error).foregroundStyle(.orange).font(.footnote)
                } else if setting.limited {
                    Text("Fuori dal limite di telecamere analizzate insieme.").foregroundStyle(.orange).font(.footnote)
                } else {
                    Text(setting.watching ? "Analisi in corso" : "In attesa del flusso video")
                        .foregroundStyle(Theme.dim).font(.footnote)
                }
                Toggle("Rileva", isOn: $detect)
                Toggle("Persone", isOn: $person)
                Toggle("Animali", isOn: $animal)
                Toggle("Veicoli", isOn: $vehicle)
                Picker("Sensibilità", selection: $sensitivity) {
                    Text("Bassa").tag(0)
                    Text("Normale").tag(1)
                    Text("Alta").tag(2)
                }.pickerStyle(.menu)
                Button(busy ? "Salvataggio…" : "Salva per questa telecamera") {
                    Task { await saveCamera() }
                }
                .buttonStyle(.borderedProminent).tint(Theme.accent).disabled(busy)
                if !message.isEmpty {
                    Text(message).font(.footnote)
                        .foregroundStyle(message.hasPrefix("Errore") ? Color.orange : Color.green)
                }
            }
        }
    }

    private func saveCamera() async {
        busy = true
        defer { busy = false }
        do {
            try await save(["cam": cameraId, "detect": detect, "persona": person,
                            "animale": animal, "veicolo": vehicle, "sensitivity": sensitivity])
            message = "Impostazioni salvate"
        } catch {
            message = "Errore: \(error.localizedDescription)"
        }
    }
}
