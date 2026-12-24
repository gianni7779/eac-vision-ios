import SwiftUI
import UIKit

@main
struct EACVisionApp: App {
    @StateObject private var store = NvrStore()
    @AppStorage("eac-local-mode") private var localMode = false

    init() {
        let appearance = UITabBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = UIColor(red: 0.04, green: 0.115, blue: 0.18, alpha: 1)
        appearance.shadowColor = UIColor.white.withAlphaComponent(0.17)
        for item in [appearance.stackedLayoutAppearance, appearance.inlineLayoutAppearance, appearance.compactInlineLayoutAppearance] {
            item.normal.iconColor = UIColor(Theme.dim)
            item.normal.titleTextAttributes = [.foregroundColor: UIColor(Theme.dim)]
            item.selected.iconColor = UIColor(Theme.accent)
            item.selected.titleTextAttributes = [.foregroundColor: UIColor(Theme.accent)]
        }
        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
    }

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
                        .tabItem { Label("Telecamere", systemImage: "video.fill") }
                        .tag(AppTab.live)
                    NavigationStack { RecordingsView() }
                        .tabItem { Label("Archivio", systemImage: "clock.arrow.circlepath") }
                        .tag(AppTab.recordings)
                    NavigationStack { EventsView() }
                        .tabItem { Label("Eventi", systemImage: "bell.badge.fill") }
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
                            withAnimation { store.dismissDetection() }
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

/// Avviso testuale di un rilevamento: niente caricamento di immagini sopra al live.
struct DetectionBanner: View {
    @EnvironmentObject private var store: NvrStore
    let event: NvrEvent
    let onOpen: () -> Void
    let onClose: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 12) {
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
        if event.zones_only == true { return "Possibile intrusione" }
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
