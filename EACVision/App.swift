import SwiftUI

@main
struct EACVisionApp: App {
    @StateObject private var store = NvrStore()
    @AppStorage("eac-local-mode") private var localMode = false

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .onOpenURL { localMode = false; store.handleDeepLink($0) }
        }
    }
}

enum AppTab: Hashable {
    case live
    case recordings
    case events
    case settings
}

struct RootView: View {
    @EnvironmentObject private var store: NvrStore
    @AppStorage("eac-local-mode") private var localMode = false

    var body: some View {
        Group {
            if localMode {
                NavigationStack { LocalCamerasView() }
            } else if store.connected {
                TabView(selection: $store.selectedTab) {
                    NavigationStack { CamerasView() }
                        .tabItem { Label("Live", systemImage: "square.grid.2x2.fill") }
                        .tag(AppTab.live)
                    NavigationStack { RecordingsView() }
                        .tabItem { Label("Registrazioni", systemImage: "clock.arrow.circlepath") }
                        .tag(AppTab.recordings)
                    NavigationStack { EventsView() }
                        .tabItem { Label("Eventi", systemImage: "sparkles") }
                        .tag(AppTab.events)
                    NavigationStack { ConnectionView() }
                        .tabItem { Label("Impostazioni", systemImage: "gearshape.fill") }
                        .tag(AppTab.settings)
                }
                .overlay(alignment: .top) {
                    if let event = store.detection {
                        DetectionBanner(event: event) {
                            withAnimation { store.openDetection() }
                        } onClose: {
                            withAnimation { store.detection = nil }
                        }
                        .padding(.horizontal, 12)
                        .padding(.top, 4)
                    }
                }
            } else {
                NavigationStack { ConnectionView() }
            }
        }
        .task { if store.connected { await store.refreshCameras() } }
    }
}

/// Banner di un rilevamento del registratore: foto, tipo e telecamera; il tocco apre il live.
struct DetectionBanner: View {
    @EnvironmentObject private var store: NvrStore
    let event: NvrEvent
    let onOpen: () -> Void
    let onClose: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 12) {
                AsyncImage(url: store.eventImage(event)) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        ZStack {
                            Rectangle().fill(Color.black)
                            Image(systemName: "video.fill").foregroundStyle(Theme.dim)
                        }
                    }
                }
                .frame(width: 96, height: 58)
                .clipShape(RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Image(systemName: symbol).foregroundStyle(Theme.accent)
                        Text(label).font(.subheadline).fontWeight(.semibold).foregroundStyle(.white)
                    }
                    Text("\(cameraName) · tocca per il live")
                        .font(.caption).foregroundStyle(Theme.dim)
                        .lineLimit(1)
                }
                Spacer(minLength: 2)
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Theme.dim)
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 14).fill(Theme.panel).overlay(
                RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.accentSoft, lineWidth: 1)
            ))
        }
        .buttonStyle(.plain)
    }

    private var label: String {
        switch event.label {
        case "persona": return "Persona rilevata"
        case "veicolo": return "Veicolo rilevato"
        case "animale": return "Animale rilevato"
        default: return "Movimento rilevato"
        }
    }

    private var symbol: String {
        switch event.label {
        case "persona": return "person.fill"
        case "veicolo": return "car.fill"
        case "animale": return "pawprint.fill"
        default: return "waveform.path"
        }
    }

    private var cameraName: String {
        let match = store.allCameras.first { $0.id == event.cam }
        return match?.name ?? event.camName
    }
}
