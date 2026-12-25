import AVKit
import Combine
import Photos
import SwiftUI
import UIKit

enum VisionAudio {
    static func activate() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setActive(true)
    }

    static var resumed: AnyPublisher<Void, Never> {
        NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
            .filter { note in
                guard let kind = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      kind == AVAudioSession.InterruptionType.ended.rawValue else { return false }
                let bits = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                return AVAudioSession.InterruptionOptions(rawValue: bits).contains(.shouldResume)
            }.map { _ in () }.receive(on: RunLoop.main).eraseToAnyPublisher()
    }
}

private struct GlobalSirens: View {
    @EnvironmentObject private var store: NvrStore
    @State private var confirm = false
    @State private var message = ""
    @State private var result = false
    @State private var last = UUID()
    @State private var starting = false
    var compact = false

    var body: some View {
        if store.baseURL?.port != 8766 {
            Menu {
                Button("Ferma tutte subito", systemImage: "stop.circle.fill") { send(false) }
                Button("Attiva tutte per 1 minuto", systemImage: "speaker.wave.3.fill", role: .destructive) {
                    confirm = true
                }.disabled(starting)
            } label: {
                HStack(spacing: 5) {
                    Image(uiImage: CameraThumbs.beacon).renderingMode(.template)
                        .resizable().scaledToFit().frame(width: 19, height: 19)
                    if !compact { Text("Sirene").font(.subheadline.bold()) }
                }.foregroundStyle(Color(red: 1, green: 0.62, blue: 0.59))
                    .padding(.horizontal, 10).frame(height: 37)
                    .background(Color.red.opacity(0.17), in: Capsule())
            }
            .accessibilityLabel("Sirene di tutte le telecamere")
            .alert("Attivare tutte le sirene?", isPresented: $confirm) {
                Button("Annulla", role: .cancel) {}
                Button("Suona per 1 minuto", role: .destructive) { send(true) }
            } message: { Text("Puoi interrompere l’allarme da Sirene → Ferma tutte subito.") }
            .alert(message, isPresented: $result) {
                Button("OK", role: .cancel) {}
                Button("Ferma tutte subito") { send(false) }
            }
        }
    }
    private func send(_ enabled: Bool) {
        let id = UUID()
        last = id
        starting = enabled
        Task {
            do {
                try await store.allSirens(enabled)
                guard last == id else { return }
                message = enabled ? "Avvio inviato · 1 minuto" : "Arresto inviato a tutte le sirene"
            } catch {
                guard last == id else { return }
                message = "Comando non confermato. " + error.localizedDescription
            }
            starting = false
            result = true
        }
    }
}

private struct QuickZones: View {
    @EnvironmentObject private var store: NvrStore
    @State private var failure = false
    var body: some View {
        Group {
            if let active = store.quickZones, store.baseURL?.port != 8766 {
                Button {
                    Task {
                        do { try await store.applyQuickZones(!active) }
                        catch { failure = true; await store.readQuickZones() }
                    }
                } label: {
                    Label(store.changingZones ? "Attendi…" : (active ? "Solo zone · ON" : "Solo zone"),
                          systemImage: active ? "checkmark.shield.fill" : "shield")
                        .font(.caption.bold()).lineLimit(1).fixedSize()
                        .padding(.horizontal, 12).frame(height: 40)
                        .foregroundStyle(active ? Color.black : Color.white)
                        .background(active ? Theme.accent : Theme.panel, in: Capsule())
                }
                .overlay(Capsule().stroke(Theme.line))
                .buttonStyle(PressableButtonStyle())
                .disabled(store.changingZones)
                .accessibilityLabel(active ? "Disattiva Solo zone" : "Attiva Solo zone")
                .accessibilityHint("Cambia il filtro su tutte le telecamere e tutti i dispositivi")
            } else {
                Color.clear.frame(width: 0, height: 0)
            }
        }
        .alert("Cambio Solo zone non confermato", isPresented: $failure) {
            Button("OK", role: .cancel) {}
        }
    }
}

private struct QuickZonesRefresh: ViewModifier {
    @EnvironmentObject private var store: NvrStore
    func body(content: Content) -> some View {
        content.task(id: store.baseURL) {
            while !Task.isCancelled {
                if UIApplication.shared.applicationState == .active { await store.readQuickZones() }
                do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { break }
            }
        }
    }
}

struct CamerasView: View {
    @EnvironmentObject private var store: NvrStore
    @State private var openedCamera: NvrCamera?
    @State private var tourRequested = false
    @State private var autoTourStarted = false
    @State private var reordering = false
    @State private var moveSource: String?
    @AppStorage("eac-tour-start") private var startTourOnOpen = false
    @AppStorage("eac-grid-cols") private var gridCols = 2
    @AppStorage("eac-live-grid") private var liveGrid = false
    @AppStorage("eac-show-camera-names") private var showCameraNames = true
    @AppStorage("eac-show-clock") private var showClock = false

    var body: some View {
        VStack(spacing: 0) {
            header.modifier(QuickZonesRefresh())
            if !store.error.isEmpty {
                errorBanner
            }
            if store.cameras.isEmpty {
                Spacer()
                emptyState
                Spacer()
            } else {
                ScrollView {
                    if reordering {
                        Text(moveSource == nil ? "Tocca la telecamera da spostare" : "Tocca la nuova posizione")
                            .font(.footnote).foregroundStyle(Theme.accent).padding(.vertical, 8)
                    }
                    Group {
                    if store.layoutName == "1+7" && store.cameras.count >= 7 && store.cameras.count <= 8
                        && UIScreen.main.bounds.width > UIScreen.main.bounds.height {
                        GeometryReader { geometry in
                            let small = (geometry.size.width - 24) / 4
                            let cellHeight = small * 9 / 16
                            let largeHeight = cellHeight * 3 + 16
                            VStack(spacing: 8) {
                                HStack(alignment: .top, spacing: 8) {
                                    cameraButton(store.cameras[0])
                                        .frame(width: small * 3 + 16, height: largeHeight)
                                    VStack(spacing: 8) {
                                        ForEach(store.cameras[1..<4]) { camera in
                                            cameraButton(camera).frame(width: small)
                                        }
                                    }
                                }
                                HStack(spacing: 8) {
                                    ForEach(store.cameras[4..<min(store.cameras.count, 8)]) { camera in
                                        cameraButton(camera).frame(width: small)
                                    }
                                    if store.cameras.count == 7 {
                                        Color.clear.frame(width: small, height: cellHeight)
                                    }
                                }
                            }
                        }
                        .frame(height: (UIScreen.main.bounds.width - 24) / 4 * 9 / 16 * 4 + 24)
                    } else {
                        LazyVGrid(columns: gridColumns, spacing: 8) {
                            ForEach(store.cameras) { camera in cameraButton(camera) }
                        }
                    }
                    }
                    .padding(10)
                }
                .refreshable { await store.refreshCameras() }
            }
        }
        .background { Theme.background.ignoresSafeArea() }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { openPendingLive(); startAutomaticTour() }
        // telecamere e vista si riprendono ogni mezzo minuto: una telecamera staccata o tornata cambia da sola
        .onReceive(Timer.publish(every: 30, on: .main, in: .common).autoconnect()) { _ in
            guard UIApplication.shared.applicationState == .active else { return }
            Task { await store.refreshCameras() }
        }
        .onChange(of: store.cameras) { _, _ in openPendingLive(); startAutomaticTour() }
        .onChange(of: store.allCameras) { _, _ in openPendingLive() }
        .onChange(of: store.pendingLiveCamera) { _, _ in openPendingLive() }
        .fullScreenCover(item: $openedCamera) { camera in
            NavigationStack {
                CameraDetailView(camera: camera, startTour: tourRequested)
            }
            .environmentObject(store)
            .preferredColorScheme(.dark)
        }
    }

    private func startAutomaticTour() {
        guard store.pendingLiveCamera == nil else { return }
        guard startTourOnOpen, !autoTourStarted, store.cameras.count > 1 else { return }
        autoTourStarted = true
        tourRequested = true
        // la ronda parte da una telecamera collegata
        openedCamera = store.cameras.first(where: { !$0.declaredOffline && !$0.looksOffline }) ?? store.cameras.first
    }

    private func openPendingLive() {
        guard let request = store.pendingLiveCamera,
              let camera = store.allCameras.first(where: { $0.id == request.cameraId }) else { return }
        tourRequested = false
        openedCamera = camera
        store.pendingLiveCamera = nil
    }

    private var gridColumns: [GridItem] {
        let count = max(1, min(gridCols, max(1, store.cameras.count)))
        return Array(repeating: GridItem(.flexible(), spacing: 8), count: count)
    }

    private func isLive(_ camera: NvrCamera) -> Bool {
        openedCamera == nil && (liveGrid || store.gridAudioCameraId == camera.id)
    }

    private func cameraButton(_ camera: NvrCamera) -> some View {
        Button {
            Haptics.tap()
            if reordering {
                if let source = moveSource {
                    store.swapGridCameras(source, camera.id)
                    moveSource = nil
                } else { moveSource = camera.id }
            } else {
                tourRequested = false
                openedCamera = camera
            }
        } label: {
            CameraTile(camera: camera, live: isLive(camera), showName: showCameraNames, covered: openedCamera != nil)
                .overlay(RoundedRectangle(cornerRadius: 14)
                    .stroke(moveSource == camera.id ? Theme.accent : .clear, lineWidth: 3))
        }
        .buttonStyle(PressableButtonStyle())
        .highPriorityGesture(LongPressGesture(minimumDuration: 0.55).onEnded { _ in
            if !reordering { store.toggleGridAudio(camera.id); Haptics.success() }
        })
    }

    private var header: some View {
        VStack(spacing: 10) {
            HStack(spacing: 9) {
                Image("EACLogo").resizable().scaledToFit().frame(width: 39, height: 39)
                VStack(alignment: .leading, spacing: 2) {
                    Text("EAC Vision").font(.system(size: 20, weight: .bold)).lineLimit(1).minimumScaleFactor(0.76)
                    Text("\(store.cameras.count) TELECAMERE").font(.system(size: 10, weight: .bold))
                        .tracking(1.1).foregroundStyle(Theme.accentSoft).lineLimit(1)
                }
                Spacer(minLength: 0)
                if showClock { Text(Date.now, style: .time).font(.caption.monospacedDigit()) }
                headerButton("arrow.clockwise") { Task { await store.refreshCameras() } }
                    .accessibilityLabel("Aggiorna telecamere")
                Menu {
                    Section("Vista") {
                        ForEach(store.availableViews) { view in
                            Button(view.name, systemImage: view.id == store.selectedViewId ? "checkmark" : "square.grid.2x2") {
                                store.chooseView(view.id)
                            }
                        }
                    }
                    Section("Colonne") {
                        ForEach(1...3, id: \.self) { cols in
                            Button(cols == 1 ? "Una colonna" : "\(cols) colonne",
                                   systemImage: cols == gridCols ? "checkmark" : "square.grid.2x2") { gridCols = cols }
                        }
                    }
                    Button(reordering ? "Fine" : "Sposta telecamere", systemImage: "arrow.left.arrow.right") {
                        reordering.toggle()
                        moveSource = nil
                    }
                } label: { headerIcon("slider.horizontal.3") }
                .accessibilityLabel("Vista, colonne e ordine")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if reordering {
                        Chip(title: "Fine", symbol: "checkmark", selected: true) { reordering = false; moveSource = nil }
                    } else {
                        Chip(title: liveGrid ? "Anteprime" : "Live tutte",
                             symbol: liveGrid ? "photo.on.rectangle" : "play.fill", selected: true) { liveGrid.toggle() }
                    }
                    QuickZones()
                    StationButtons()
                    GlobalSirens()
                    MP3LibraryButton()
                    Menu {
                        ForEach(store.availableViews) { view in
                            Button(view.name, systemImage: view.id == store.selectedViewId ? "checkmark" : "square.grid.2x2") {
                                store.chooseView(view.id)
                            }
                        }
                    } label: { Chip(title: store.viewName, symbol: "square.grid.2x2") }
                }.padding(.vertical, 1)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Theme.glass)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    private func headerButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { headerIcon(symbol) }.buttonStyle(.plain)
    }

    private func headerIcon(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 17, weight: .medium))
            .foregroundStyle(.white).frame(width: 42, height: 42)
            .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
    }

    private var errorBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(store.error).font(.footnote).foregroundStyle(.orange)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 10)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image("EACLogo").resizable().scaledToFit().frame(width: 96, height: 96)
                .shadow(color: Theme.accent.opacity(0.4), radius: 18)
            Text("Nessuna telecamera nella vista").font(.title3.bold())
            Text("Aggiungi le camere con ONVIF in Home Assistant e selezionale nella vista principale.")
                .font(.subheadline).foregroundStyle(Theme.dim).multilineTextAlignment(.center)
            Button { store.selectedTab = .settings } label: {
                Label("Apri Impostazioni", systemImage: "gearshape")
                    .font(.subheadline.bold())
                    .padding(.horizontal, 18).padding(.vertical, 11)
                    .background(Theme.accent, in: Capsule())
                    .foregroundStyle(Theme.bgBottom)
            }
            .buttonStyle(PressableButtonStyle())
        }
        .padding(28)
    }
}

private struct CameraTile: View {
    @EnvironmentObject private var store: NvrStore
    let camera: NvrCamera
    let live: Bool
    let showName: Bool
    let covered: Bool
    @State private var player = AVPlayer()
    @State private var snapshotTick = 0
    @State private var streamReady = false
    @State private var streamMode = 0
    @State private var lastProgress = -1.0
    @State private var stalledTicks = 0
    @State private var streamDown = false
    @State private var streamUp = false
    @State private var downTicks = 0
    /// Staccata: lo dice il registratore, oppure il suo live non arriva. L'indizio dei registratori che non lo
    /// dicono vale finché il live non dimostra il contrario.
    private var offline: Bool { camera.declaredOffline || streamDown || (camera.looksOffline && !streamUp) }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color.black
            if !offline && !streamReady {
                CameraSnapshot(camera: camera, tick: snapshotTick, quick: true, paused: covered)
                    .allowsHitTesting(false)
            }
            if live && !offline {
                PlayerSurface(player: player, onReady: { streamReady = $0 })
                    .opacity(streamReady ? 1 : 0.01).allowsHitTesting(false)
            }
            if offline {
                Text("Telecamera offline").font(.caption.bold()).foregroundStyle(.white.opacity(0.8))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if showName {
                LinearGradient(colors: [.clear, .black.opacity(0.82)], startPoint: .center, endPoint: .bottom)
                    .allowsHitTesting(false)
                HStack(spacing: 6) {
                    Circle().fill(offline ? Theme.dim : (camera.recording == true ? Color.red : Theme.accent)).frame(width: 7, height: 7)
                    Text(camera.name).font(.system(size: 12, weight: .bold)).lineLimit(1)
                }
                .shadow(color: .black, radius: 3)
                .padding(9)
            }
            statusBadge
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(8)
        }
        .aspectRatio(16/9, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.line))
        .onAppear {
            streamMode = camera.sub == true ? 1 : 0
            if checkWanted { startStream() }
        }
        .onChange(of: live) { _, enabled in
            if enabled && !camera.declaredOffline { startStream() }
            else { player.pause(); player.replaceCurrentItem(with: nil); streamReady = false }
        }
        .onChange(of: offline) { _, isOffline in
            if isOffline { player.pause(); player.replaceCurrentItem(with: nil); streamReady = false }
            else if live && !streamUp { startStream() }
        }
        .onDisappear { streamReady = false; player.pause(); player.replaceCurrentItem(with: nil) }
        .onChange(of: store.gridAudioCameraId) { previous, id in
            player.isMuted = id != camera.id
            if !covered && checkWanted && (previous == camera.id || id == camera.id) { startStream() }
        }
        .onReceive(VisionAudio.resumed) {
            if checkWanted && !covered && store.gridAudioCameraId == camera.id {
                VisionAudio.activate()
                player.play()
            }
        }
        .onReceive(Timer.publish(every: 3, on: .main, in: .common).autoconnect()) { _ in
            guard UIApplication.shared.applicationState == .active else { return }
            guard !covered else { return }
            if !streamReady { snapshotTick += 1 }
            guard live else { return }
            if offline && !camera.declaredOffline {
                // ogni 30 secondi si ricontrolla se la telecamera è tornata
                downTicks += 1
                if downTicks >= 1 { downTicks = 0; startStream() }
                return
            }
            if player.currentItem?.status == .failed {
                store.requestReconnect()
                streamMode = streamMode == 2 ? 0 : (store.baseURL?.port == 8766 ? 2 : streamMode + 1)
            }
            if player.currentItem == nil || player.currentItem?.status == .failed {
                // Il vecchio item può sparire dopo un riavvio del server senza
                // generare un errore AVPlayer: non lasciare il riquadro fermo.
                startStream()
                return
            }
            let position = player.currentTime().seconds
            if streamReady && position.isFinite && (lastProgress < 0 || abs(position - lastProgress) > 0.1) {
                lastProgress = position
                stalledTicks = 0
                return
            }
            if streamReady && player.timeControlStatus == .paused { player.play() }
            stalledTicks += 1
            // in avvio si aspetta il primo fotogramma fino a 18 s (la camera manda un'immagine completa ogni 4 s):
            // ripartire prima ricomincia da zero e il live non arriva mai; una volta partito, 9 s di blocco bastano
            if stalledTicks >= (streamReady ? (streamMode == 2 ? 4 : 3) : 6) {
                streamMode = streamMode == 2 ? 0 : (store.baseURL?.port == 8766 ? 2 : streamMode + 1)
                startStream()
            }
        }
    }

    private var recordingBadge: Bool { live && streamReady && camera.recording == true }

    private var statusBadge: some View {
        HStack(spacing: 4) {
            if store.gridAudioCameraId == camera.id {
                Image(systemName: "speaker.wave.2.fill")
            }
            if recordingBadge {
                Circle().fill(.white).frame(width: 4, height: 4)
            }
            Text(offline ? "OFFLINE" : (live && streamReady ? "LIVE" : "FOTO"))
        }
        .font(.system(size: 9, weight: .bold))
        .foregroundStyle(.white)
        .padding(.horizontal, 7).padding(.vertical, 4)
        .background(Theme.bgBottom.opacity(0.86), in: Capsule())
        .overlay(Capsule().stroke(Theme.line))
    }

    private var checkWanted: Bool { !camera.declaredOffline && live }

    private func startStream() {
        guard checkWanted else { return }
        var query = [URLQueryItem(name: "src", value: camera.id)]
        if store.gridAudioCameraId == camera.id {
            query.append(URLQueryItem(name: "audio", value: "1"))
            VisionAudio.activate()
        }
        if streamMode == 1 { query.append(URLQueryItem(name: "quality", value: "sub")) }
        if streamMode == 2 { query.append(URLQueryItem(name: "mode", value: "ts")) }
        guard let url = store.endpoint("/eacnvr/hls.m3u8", query: query) else { return }
        streamReady = false
        lastProgress = -1
        stalledTicks = 0
        downTicks = 0
        player.isMuted = store.gridAudioCameraId != camera.id
        player.replaceCurrentItem(with: bufferedLiveItem(url, grid: true))
        player.play()
        streamDown = false
        streamUp = true
    }
}

struct CameraDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: NvrStore
    let camera: NvrCamera
    @State private var activeId: String
    @State private var touring = false
    @State private var tourCountdown = 10
    @AppStorage("eac-tour-seconds") private var tourSeconds = 10
    @State private var player = AVPlayer()
    @State private var audioOn = true
    @State private var controlsVisible = true
    @State private var controlsHideTask: Task<Void, Never>?
    @State private var streamReady = false
    @State private var streamMode = 0
    @State private var lastProgress = -1.0
    @State private var stalledTicks = 0
    @State private var snapshotTick = 0
    @State private var streamMessage = ""
    @State private var streamAttempt = 0
    @State private var streamDown = false
    @State private var streamUp = false
    @State private var downTicks = 0
    @State private var controlError = ""
    @State private var showSiren = false
    @State private var showPtzPanel = false
    @State private var ptzStartTask: Task<Void, Never>?
    @State private var zoom = 1.0
    @State private var zoomRequest = 0
    @State private var savingPhoto = false
    @State private var photoMessage = ""
    @State private var shareItem: ShareItem?
    @State private var quick: CamQuick?
    @State private var showCamSettings = false
    @State private var talking = false
    @State private var sendingTalk = false
    @State private var lightBusy = false
    @StateObject private var talkRecorder = TalkRecorder()

    init(camera: NvrCamera, startTour: Bool = false) {
        self.camera = camera
        _activeId = State(initialValue: camera.id)
        _touring = State(initialValue: startTour)
        _audioOn = State(initialValue: !startTour)
    }

    private var activeCamera: NvrCamera { store.cameras.first(where: { $0.id == activeId }) ?? camera }
    private var canPtz: Bool { quick?.ptz ?? (activeCamera.ezPtz == true) }
    private var canSiren: Bool { quick?.siren ?? (activeCamera.ezSiren == true) }
    private var canLight: Bool { quick?.light ?? (activeCamera.ezLight == true) }
    private var canTalk: Bool { quick?.talk ?? (activeCamera.talk == true) }
    private var canSettings: Bool { quick != nil || activeCamera.settings == true }
    /// Staccata: lo dice il registratore, oppure il suo live non arriva. L'indizio dei registratori che non lo
    /// dicono vale finché il live non dimostra il contrario.
    private var offline: Bool { activeCamera.declaredOffline || streamDown || (activeCamera.looksOffline && !streamUp) }
    /// Modalità PTZ: sul video restano solo il pad e il pulsante per chiuderlo.
    private var ptzMode: Bool { showPtzPanel && canPtz && !offline }

    private func scheduleControlsHide() {
        controlsHideTask?.cancel()
        // col PTZ aperto i comandi restano sul video (trasparenti) finché non si chiude
        guard controlsVisible, !showPtzPanel, !talking, wide || theatre else { return }
        controlsHideTask = Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if !Task.isCancelled && !talking && !showSiren { withAnimation { controlsVisible = false } }
        }
    }

    @State private var theatre = false
    @State private var previousIdle = false
    @State private var visible = false
    @State private var ptzTarget: NvrCamera?
    @State private var backgrounded = false

    private var videoSurface: some View {
        ZStack {
            Color.black
            if offline {
                Label("Telecamera offline", systemImage: "video.slash.fill")
                    .font(.subheadline.bold()).foregroundStyle(Theme.dim)
            } else {
                if !streamReady {
                    StartupPreview(camera: activeCamera, tick: snapshotTick)
                        .id(activeCamera.id)
                }
                ZoomablePlayerSurface(player: player, onReady: { ready in
                    streamReady = ready
                    if ready { streamMessage = "" }
                }, onTap: {
                    if !wide && !theatre { theatre = true; controlsVisible = true }
                    else { controlsVisible.toggle() }
                    scheduleControlsHide()
                }, onSwipe: { step in switchCamera(step) },
                onZoom: { value in zoom = Double(value) },
                zoomRequest: zoomRequest, requestedZoom: CGFloat(zoom))
                    .opacity(streamReady ? 1 : 0.01)
            }
        }
        .overlay(alignment: .bottom) {
            if !photoMessage.isEmpty {
                Text(photoMessage).font(.footnote.weight(.medium))
                    .foregroundStyle(.white).multilineTextAlignment(.center)
                    .padding(10).background(Color.black.opacity(0.82), in: Capsule())
                    .padding(8).allowsHitTesting(false)
            }
        }
    }

    @State private var wide = false
    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            let full = landscape || theatre
            let imageHeight = min(geo.size.width * 9 / 16, geo.size.height * 0.46)
            ZStack {
                if full { Color.black.ignoresSafeArea() }
                else { Theme.background.ignoresSafeArea() }
                VStack(spacing: 0) {
                    if !full { deckTitle.padding(.horizontal, 16).padding(.vertical, 9) }
                    videoSurface
                        .frame(maxWidth: .infinity)
                        .frame(height: full ? nil : imageHeight)
                        .clipped()
                    if !full { portraitDeck }
                }
                if full && (controlsVisible || offline || ptzMode) {
                    floatingDeck
                }
            }
            .onAppear { wide = landscape }
            .onChange(of: landscape) { _, flag in
                wide = flag
                theatre = false
                controlsVisible = !touring
                scheduleControlsHide()
            }
        }
        .modifier(QuickZonesRefresh())
        .foregroundStyle(Color.white)


        .confirmationDialog("Allarme · \(activeCamera.name)", isPresented: $showSiren, titleVisibility: .visible) {
            Button("Fai suonare l'allarme", role: .destructive) { setSiren(true) }
            Button("Spegni l'allarme") { setSiren(false) }
        } message: {
            Text("La sirena della telecamera suona davvero, poi si spegne da sola.")
        }
        .sheet(isPresented: $showCamSettings) {
            CameraSettingsView(camera: activeCamera) { quick = $0 }
                .environmentObject(store)
        }
        .sheet(item: $shareItem) { item in
            ShareSheet(items: [item.image])
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            visible = true
            previousIdle = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
            if audioOn { VisionAudio.activate() }
            tourCountdown = tourSeconds
            if touring { controlsVisible = false; theatre = true }
            start()
            loadQuick()
            scheduleControlsHide()
        }
        .onDisappear {
            visible = false
            UIApplication.shared.isIdleTimerDisabled = previousIdle
            touring = false
            controlsHideTask?.cancel()
            player.pause()
            player.replaceCurrentItem(with: nil)
        }
        .onChange(of: activeId) { _, _ in
            zoom = 1
            zoomRequest += 1
            streamMode = 0
            streamMessage = ""
            streamDown = false
            streamUp = false
            controlError = ""
            photoMessage = ""
            showPtzPanel = false
            tourCountdown = tourSeconds
            start()
            loadQuick()
            scheduleControlsHide()
        }
        .onChange(of: activeCamera.online) { old, new in
            guard old != new, new == false || old == false else { return }
            streamDown = false
            if new == false || player.currentItem == nil || player.currentItem?.status == .failed { start() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            backgrounded = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            guard visible, !activeCamera.declaredOffline else { return }
            if backgrounded || player.currentItem?.status == .failed {
                backgrounded = false
                streamMode = 0
                start()
            } else if player.timeControlStatus == .paused { player.play() }
        }
        .onReceive(VisionAudio.resumed) {
            guard visible, !talking, audioOn, UIApplication.shared.applicationState == .active else { return }
            VisionAudio.activate()
            player.isMuted = false
            player.play()
        }
        .onChange(of: showPtzPanel) { _, _ in scheduleControlsHide() }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            guard visible, touring, !controlsVisible, zoom <= 1, store.cameras.count > 1 else { return }
            tourCountdown -= 1
            if tourCountdown <= 0 { switchCamera(1) }
        }
        .onReceive(Timer.publish(every: 3, on: .main, in: .common).autoconnect()) { _ in
            guard visible, UIApplication.shared.applicationState == .active else { return }
            if !streamReady { snapshotTick += 1 }
            if offline && !activeCamera.declaredOffline {
                // ogni 30 secondi si ricontrolla se la telecamera è tornata
                downTicks += 1
                if downTicks >= 1 { downTicks = 0; start() }
                return
            }
            if player.currentItem?.status == .failed {
                store.requestReconnect()
                streamMode = streamMode == 2 ? 0 : (store.baseURL?.port == 8766 ? 2 : streamMode + 1)
            }
            if player.currentItem == nil || player.currentItem?.status == .failed {
                // Dopo un riavvio di Home Assistant l'HLS precedente può essere
                // rimosso senza error callback: ricollega anche da qui.
                start()
                return
            }
            let position = player.currentTime().seconds
            if streamReady && position.isFinite && (lastProgress < 0 || abs(position - lastProgress) > 0.1) {
                lastProgress = position
                stalledTicks = 0
                return
            }
            if streamReady && player.timeControlStatus == .paused { player.play() }
            stalledTicks += 1
            // in avvio si aspetta il primo fotogramma fino a 18 s (la camera manda un'immagine completa ogni 4 s):
            // ripartire prima ricomincia da zero e il live non arriva mai; una volta partito, 9 s di blocco bastano
            if stalledTicks >= (streamReady ? (streamMode == 2 ? 4 : 3) : 6) {
                streamMode = streamMode == 2 ? 0 : (store.baseURL?.port == 8766 ? 2 : streamMode + 1)
                start()
            }
        }
    }

    private var cameraNumber: String {
        guard let i = store.cameras.firstIndex(where: { $0.id == activeId }) else { return "EAC VISION" }
        return String(format: "CAM %02d   /   %02d", i + 1, store.cameras.count)
    }

    private func roundIcon(_ icon: String, on: Bool = false) -> some View {
        Image(systemName: icon).font(.system(size: 17, weight: .semibold))
            .frame(width: 44, height: 44).foregroundStyle(on ? Theme.bgBottom : Color.white)
            .background(on ? Theme.accentSoft : Color.white.opacity(0.1), in: Circle())
            .overlay(Circle().strokeBorder(Theme.line))
            .contentShape(Circle())
    }

    private var deckTitle: some View {
        HStack(spacing: 12) {
            Button { dismiss() } label: { roundIcon("chevron.left") }
                .accessibilityLabel("Torna alla griglia")
            Menu {
                ForEach(store.cameras) { cam in
                    Button(cam.name, systemImage: cam.id == activeId ? "checkmark" : "video") {
                        selectCamera(cam.id)
                    }
                }
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(touring ? "RONDA   /   \(tourSeconds) S" : cameraNumber)
                        .tracking(1.3).font(.system(size: 10, weight: .bold))
                        .monospacedDigit().foregroundStyle(Theme.accentSoft)
                    HStack(spacing: 6) {
                        Text(activeCamera.name).font(.system(size: 21, weight: .bold))
                            .lineLimit(1).minimumScaleFactor(0.74)
                        Image(systemName: "chevron.down").font(.caption2.bold()).foregroundStyle(Theme.dim)
                    }
                }
            }.disabled(talking || ptzTarget != nil)
            Spacer(minLength: 0)
            more
        }.buttonStyle(.plain)
    }

    private var more: some View {
        Menu {
            if !offline {
                if canSettings {
                    Button("Impostazioni telecamera", systemImage: "slider.horizontal.3") { showCamSettings = true }
                }
                Button("Salva foto", systemImage: "camera") { Task { await savePhoto() } }.disabled(savingPhoto)
                Button("Condividi foto", systemImage: "square.and.arrow.up") { Task { await sharePhoto() } }
                if canLight {
                    Button(quick?.lightOn == true ? "Spegni faretto" : "Accendi faretto", systemImage: "flashlight.on.fill") { toggleLight() }
                }
                if canSiren {
                    Button(role: .destructive) { showSiren = true } label: {
                        Label { Text(quick?.sirenOn == true ? "Gestisci allarme attivo" : "Sirena") }
                        icon: { Image(uiImage: CameraThumbs.beacon).renderingMode(.template) }
                    }
                }
            }
            Section {
                if store.cameras.count > 1 {
                    Button(touring ? "Ferma ronda" : "Avvia ronda", systemImage: touring ? "stop.fill" : "play.square.stack") {
                        touring.toggle(); tourCountdown = tourSeconds
                        if touring {
                            theatre = !wide; controlsVisible = false; audioOn = false; player.isMuted = true
                            showPtzPanel = false
                        } else { theatre = false; controlsVisible = true }
                    }
                }
                Button("Adatta il video", systemImage: "arrow.down.right.and.arrow.up.left") { zoom = 1; zoomRequest += 1 }
                Button("Ricollega il video", systemImage: "arrow.clockwise") { streamMode = 0; start() }
            }
        } label: { roundIcon("ellipsis") }.accessibilityLabel("Altri comandi della telecamera")
    }

    private var streamState: some View {
        HStack(spacing: 6) {
            Circle().fill(offline ? Color.gray : (streamReady ? Color.mint : Color.orange)).frame(width: 7, height: 7)
            Text(offline ? "OFFLINE" : (streamReady ? "LIVE" : "AVVIO"))
                .font(.system(size: 11, weight: .bold)).tracking(0.8)
            if activeCamera.recording == true && !offline {
                Text("REC").font(.system(size: 10, weight: .heavy)).foregroundStyle(Color(red: 1, green: 0.55, blue: 0.55))
            }
        }.fixedSize()
    }

    private var monitorBar: some View {
        HStack(spacing: 8) {
            streamState
            Spacer(minLength: 0)
            GlobalSirens(compact: true)
            QuickZones()
            Button { theatre = true; controlsVisible = true; scheduleControlsHide() } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right").font(.body.bold()).frame(width: 44, height: 44)
            }.accessibilityLabel("Apri a tutto schermo")
        }
        .padding(.leading, 17).padding(.trailing, 8).padding(.vertical, 5)
        .background(Color.black.opacity(0.24))
    }

    private var portraitDeck: some View {
        VStack(spacing: 0) {
            monitorBar
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 18) {
                    if !streamMessage.isEmpty && !offline {
                        Text(streamMessage).font(.caption).foregroundStyle(Theme.dim)
                    }
                    if ptzMode { directionPad }
                    else if !offline {
                        rightNow
                    }
                    primaryActions
                    if store.cameras.count > 1 {
                        VStack(spacing: 6) {
                            HStack {
                                Text("Telecamere").font(.system(size: 18, weight: .semibold))
                                Spacer()
                                Button { switchCamera(-1) } label: { roundIcon("chevron.left") }.accessibilityLabel("Precedente")
                                Button { switchCamera(1) } label: { roundIcon("chevron.right") }.accessibilityLabel("Successiva")
                            }.padding(.horizontal, 16)
                            CameraRibbon(playing: streamReady && visible, current: activeId) { selectCamera($0) }
                        }
                    }
                }.padding(.top, 16).padding(.bottom, 22)
            }
        }
    }

    private var rightNow: some View {
        HStack(alignment: .top, spacing: 4) {
            LiveTool(name: audioOn ? "Silenzia" : "Audio", icon: audioOn ? "speaker.wave.2.fill" : "speaker.slash", active: audioOn) { toggleAudio() }
            LiveTool(name: savingPhoto ? "Salvo…" : "Foto", icon: "camera") { if !savingPhoto { Task { await savePhoto() } } }
            if canPtz {
                LiveTool(name: "Muovi", icon: "arrow.up.and.down.and.arrow.left.and.right") { showPtzPanel = true }
            }
            if canLight {
                LiveTool(name: "Faretto", icon: quick?.lightOn == true ? "flashlight.on.fill" : "flashlight.off.fill",
                         active: quick?.lightOn == true, tint: .orange) { toggleLight() }
            } else if canSettings {
                LiveTool(name: "Regola", icon: "slider.horizontal.3") { showCamSettings = true }
            }
            if canSiren {
                LiveTool(name: "Sirena", icon: "eac.siren", active: quick?.sirenOn == true, tint: .red) { showSiren = true }
            }
        }.padding(.horizontal, 12)
    }

    private var primaryActions: some View {
        HStack(spacing: 12) {
            if !offline && canTalk { talkButton }
            NavigationLink {
                RecordingsView(inStack: true, initialCameraId: activeCamera.id)
            } label: {
                DeckLabel(title: "Archivio", subtitle: "Registrazioni", icon: "clock.arrow.circlepath", primary: !canTalk || offline)
            }.buttonStyle(PressableButtonStyle())
        }.padding(.horizontal, 16)
    }

    private var talkButton: some View {
        TalkHoldTile(title: talking ? "In ascolto" : (sendingTalk ? "Invio…" : "Parla"),
                     active: talking, onStart: { talkStart() }, onStop: { talkStop() })
    }

    private var floatingDeck: some View {
        VStack(spacing: 4) {
            deckTitle.padding(.horizontal, 16).padding(.vertical, 7)
                .background(LinearGradient(colors: [.black.opacity(0.82), .clear], startPoint: .top, endPoint: .bottom))
            Spacer(minLength: 0)
            if ptzMode {
                directionPad.frame(maxWidth: 300).padding(.trailing, 12).frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        if !wide {
                            Button { theatre = false; controlsVisible = true } label: { roundIcon("arrow.down.right.and.arrow.up.left") }
                                .accessibilityLabel("Torna ai controlli")
                        }
                        streamState
                        if !offline {
                            Button { toggleAudio() } label: { roundIcon(audioOn ? "speaker.wave.2.fill" : "speaker.slash", on: audioOn) }
                                .accessibilityLabel("Audio")
                            if canPtz {
                                Button { showPtzPanel = true } label: { roundIcon("arrow.up.and.down.and.arrow.left.and.right") }
                                    .accessibilityLabel("Muovi telecamera")
                            }
                            Button { if !savingPhoto { Task { await savePhoto() } } } label: { roundIcon("camera") }
                                .accessibilityLabel("Salva foto")
                        }
                        NavigationLink { RecordingsView(inStack: true, initialCameraId: activeCamera.id) } label: {
                            roundIcon("clock.arrow.circlepath")
                        }.accessibilityLabel("Archivio")
                        GlobalSirens()
                        QuickZones()
                        if canTalk && !offline { talkButton.frame(width: 152) }
                    }.padding(.horizontal, 16).padding(.vertical, 7)
                }
                .background(LinearGradient(colors: [.clear, .black.opacity(0.84)], startPoint: .top, endPoint: .bottom))
            }
        }
    }

    private var directionPad: some View {
        HStack(spacing: 18) {
            VStack(spacing: 0) {
                ptzButton("Su", symbol: "chevron.up", direction: "up")
                HStack(spacing: 0) {
                    ptzButton("Sinistra", symbol: "chevron.left", direction: "left")
                    Image(systemName: "scope").font(.title2).foregroundStyle(Theme.accentSoft).frame(width: 42, height: 42)
                    ptzButton("Destra", symbol: "chevron.right", direction: "right")
                }
                ptzButton("Giù", symbol: "chevron.down", direction: "down")
            }.padding(4).background(Theme.glass, in: Circle()).overlay(Circle().strokeBorder(Theme.line))
            VStack(spacing: 12) {
                Text("Movimento").font(.subheadline.bold())
                Button("Fine") { showPtzPanel = false }.buttonStyle(.borderedProminent).tint(Theme.accent).foregroundStyle(Theme.bgBottom)
                if !controlError.isEmpty { Text(controlError).font(.caption).foregroundStyle(.orange).lineLimit(2) }
            }
        }.padding(10).frame(maxWidth: .infinity)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 28))
            .padding(.horizontal, 12)
    }

    private func toggleAudio() {
        guard !talking else { return }
        audioOn.toggle()
        if audioOn { VisionAudio.activate() }
        player.isMuted = !audioOn
        scheduleControlsHide()
    }

    private func selectCamera(_ id: String) {
        guard id != activeId, ptzTarget == nil, !talking else { return }
        Haptics.tap()
        activeId = id
        tourCountdown = tourSeconds
    }


    private func start() {
        guard visible else { return }
        streamAttempt += 1
        guard !activeCamera.declaredOffline else {
            player.pause()
            player.replaceCurrentItem(with: nil)
            streamReady = false
            streamMessage = "Telecamera offline"
            return
        }
        var query = [URLQueryItem(name: "src", value: activeCamera.id), URLQueryItem(name: "audio", value: "1")]
        if streamMode == 1 { query.append(URLQueryItem(name: "quality", value: "sub")) }
        if streamMode == 2 { query.append(URLQueryItem(name: "mode", value: "ts")) }
        guard let url = store.endpoint("/eacnvr/hls.m3u8", query: query) else { return }
        streamReady = false
        lastProgress = -1
        stalledTicks = 0
        downTicks = 0
        streamMessage = streamMode == 1 ? "Provo il profilo ONVIF leggero…" :
                        streamMode == 2 ? "Provo il formato video alternativo…" : ""
        player.automaticallyWaitsToMinimizeStalling = true
        player.replaceCurrentItem(with: bufferedLiveItem(url, grid: false))
        if audioOn && !talking { VisionAudio.activate() }
        player.volume = 1
        player.isMuted = !audioOn || talking
        player.play()
        streamDown = false
        streamUp = true
    }

    private func ptzButton(_ title: String, symbol: String, direction: String) -> some View {
        PtzPressButton(title: title, symbol: symbol, onStart: {
            let selected = activeCamera
            ptzTarget = selected
            ptzStartTask = Task {
                do { try await store.ezvizPtz(camera: selected, direction: direction, action: "start"); controlError = "" }
                catch { controlError = error.localizedDescription }
            }
        }, onStop: {
            let selected = ptzTarget ?? activeCamera
            ptzTarget = nil
            let started = ptzStartTask
            ptzStartTask = nil
            Task {
                await started?.value
                do { try await store.ezvizPtz(camera: selected, direction: direction, action: "stop") }
                catch { controlError = error.localizedDescription }
            }
        })
    }

    private func setSiren(_ enabled: Bool) {
        let selected = activeCamera
        Task {
            do {
                try await store.ezvizSiren(camera: selected, enabled: enabled)
                guard selected.id == activeId else { return }
                quick?.sirenOn = enabled
                showMessage(enabled ? "Allarme attivato" : "Allarme spento")
                Haptics.success()
            } catch { showMessage(error.localizedDescription); Haptics.warning() }
        }
    }

    private func showMessage(_ text: String) {
        photoMessage = text
        clearPhotoMessageAfterDelay()
    }

    private func loadQuick() {
        let selected = activeCamera
        quick = nil
        Task {
            let q = await store.cameraControls(selected)
            if selected.id == activeId { quick = q }
        }
    }

    private func toggleLight() {
        guard !lightBusy else { return }
        let selected = activeCamera
        let on = !(quick?.lightOn ?? false)
        lightBusy = true
        Task {
            defer { lightBusy = false }
            do {
                try await store.setLight(camera: selected, on: on)
                guard selected.id == activeId else { return }
                var q = quick ?? CamQuick()
                q.light = true; q.lightOn = on
                quick = q
                showMessage(on ? "Faretto acceso" : "Faretto spento")
                Haptics.success()
                if let fresh = await store.cameraControls(selected), selected.id == activeId { quick = fresh }
            } catch { showMessage(error.localizedDescription); Haptics.warning() }
        }
    }

    private func talkStart() {
        guard !sendingTalk else { return }
        talkRecorder.start { ok in
            if ok {
                talking = true
                player.isMuted = true
                photoMessage = "Parla ora… rilascia per inviare"
                Haptics.tap()
            } else {
                showMessage("Per parlare consenti l'uso del microfono in Impostazioni > EAC Vision")
            }
        }
    }

    private func talkStop() {
        guard talking else { talkRecorder.cancel(); return }
        talking = false
        let recording = talkRecorder.stop()
        player.isMuted = !audioOn
        if visible && player.timeControlStatus == .paused { player.play() }
        guard let file = recording else { showMessage("Tieni premuto Parla mentre parli"); return }
        let selected = activeCamera
        sendingTalk = true
        photoMessage = "Invio il messaggio alla telecamera…"
        Task {
            do { try await store.talk(camera: selected, file: file); showMessage("Messaggio riprodotto dalla telecamera"); Haptics.success() }
            catch { showMessage(error.localizedDescription); Haptics.warning() }
            sendingTalk = false
        }
    }

    private func fetchSnapshot() async throws -> UIImage {
        guard let url = store.endpoint("/eacnvr/snapshot", query: [
            URLQueryItem(name: "cam", value: activeCamera.id),
            URLQueryItem(name: "t", value: String(Int(Date().timeIntervalSince1970)))
        ]) else { throw NvrError(message: "Registratore non collegato") }
        let (data, _) = try await URLSession.shared.data(from: url)
        guard let image = UIImage(data: data) else { throw NvrError(message: "Istantanea non disponibile") }
        return image
    }

    private func savePhoto() async {
        savingPhoto = true
        photoMessage = "Scarico la foto…"
        do {
            let image = try await fetchSnapshot()
            saveToPhotos(image)
        } catch {
            photoMessage = error.localizedDescription
            Haptics.warning()
            clearPhotoMessageAfterDelay()
        }
        savingPhoto = false
    }

    private func saveToPhotos(_ image: UIImage) {
        PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAsset(from: image)
        } completionHandler: { success, error in
            DispatchQueue.main.async {
                if success {
                    photoMessage = "Foto salvata nella Libreria foto"
                    Haptics.success()
                } else {
                    photoMessage = error?.localizedDescription ?? "Salvataggio non riuscito"
                    Haptics.warning()
                }
                clearPhotoMessageAfterDelay()
            }
        }
    }

    private func sharePhoto() async {
        photoMessage = ""
        do {
            let image = try await fetchSnapshot()
            shareItem = ShareItem(image: image)
        } catch {
            photoMessage = error.localizedDescription
            clearPhotoMessageAfterDelay()
        }
    }

    private func clearPhotoMessageAfterDelay() {
        Task {
            try? await Task.sleep(for: .seconds(3))
            photoMessage = ""
        }
    }

    private func switchCamera(_ step: Int) {
        let cameras = store.cameras
        guard !talking, ptzTarget == nil, cameras.count > 1, let index = cameras.firstIndex(where: { $0.id == activeId }) else { return }
        var next = (index + step + cameras.count) % cameras.count
        // nella ronda le telecamere staccate si saltano
        while touring && next != index && (cameras[next].declaredOffline || cameras[next].looksOffline) {
            next = (next + step + cameras.count) % cameras.count
        }
        activeId = cameras[next].id
        tourCountdown = tourSeconds
    }
}

/// Tasto "Parla": registra finché lo tieni premuto, al rilascio invia.
private struct TalkHoldTile: View {
    let title: String
    let active: Bool
    let onStart: () -> Void
    let onStop: () -> Void
    @State private var pressing = false

    var body: some View {
        DeckLabel(title: title, subtitle: active ? "Rilascia per inviare" : "Tieni premuto", icon: active ? "waveform" : "mic.fill", primary: true, active: active)
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in if !pressing { pressing = true; onStart() } }
            .onEnded { _ in if pressing { pressing = false; onStop() } })
        .onDisappear { if pressing { pressing = false; onStop() } }
        .accessibilityLabel("Parla")
        .accessibilityAddTraits(.isButton)
    }
}

private struct PtzPressButton: View {
    let title: String
    let symbol: String
    let onStart: () -> Void
    let onStop: () -> Void
    @State private var pressing = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 54, height: 48)
            .background(pressing ? Theme.accent.opacity(0.7) : Color.clear, in: Circle())
            .contentShape(RoundedRectangle(cornerRadius: 12))
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in if !pressing { pressing = true; onStart() } }
                .onEnded { _ in if pressing { pressing = false; onStop() } })
            .onDisappear { if pressing { pressing = false; onStop() } }
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onStart(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: onStop) }
    }
}

final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var videoLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    var onReady: ((Bool) -> Void)?
    private var readiness: NSKeyValueObservation?

    func watchReadiness() {
        guard readiness == nil else { return }
        readiness = videoLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] layer, _ in
            DispatchQueue.main.async { self?.onReady?(layer.isReadyForDisplay) }
        }
    }
}

struct PlayerSurface: UIViewRepresentable {
    let player: AVPlayer
    var onReady: ((Bool) -> Void)? = nil
    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.videoLayer.videoGravity = .resizeAspect
        view.onReady = onReady
        view.watchReadiness()
        return view
    }
    func updateUIView(_ view: PlayerLayerView, context: Context) {
        view.onReady = onReady
        if view.videoLayer.player !== player { view.videoLayer.player = player }
    }
}

final class ZoomPlayerView: UIView, UIScrollViewDelegate {
    let scroll = UIScrollView()
    let video = PlayerLayerView()
    var onTap: (() -> Void)?
    var onSwipe: ((Int) -> Void)?
    var onZoom: ((CGFloat) -> Void)?
    var resetVersion = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        scroll.delegate = self
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 6
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.bounces = false
        scroll.bouncesZoom = true
        scroll.backgroundColor = .black
        addSubview(scroll)
        video.videoLayer.videoGravity = .resizeAspect
        video.watchReadiness()
        scroll.addSubview(video)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(didDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        let singleTap = UITapGestureRecognizer(target: self, action: #selector(didTap))
        singleTap.require(toFail: doubleTap)
        scroll.addGestureRecognizer(doubleTap)
        scroll.addGestureRecognizer(singleTap)
        for direction in [UISwipeGestureRecognizer.Direction.left, .right] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(didSwipe(_:)))
            swipe.direction = direction
            scroll.addGestureRecognizer(swipe)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let changed = scroll.bounds.size != bounds.size
        scroll.frame = bounds
        if changed {
            scroll.setZoomScale(1, animated: false)
            video.frame = scroll.bounds
            scroll.contentSize = scroll.bounds.size
        }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { video }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        let horizontal = max(0, (scrollView.bounds.width - scrollView.contentSize.width) / 2)
        let vertical = max(0, (scrollView.bounds.height - scrollView.contentSize.height) / 2)
        scrollView.contentInset = UIEdgeInsets(top: vertical, left: horizontal, bottom: vertical, right: horizontal)
        let value = scrollView.zoomScale
        DispatchQueue.main.async { self.onZoom?(value) }
    }

    @objc private func didTap() { onTap?() }

    @objc private func didDoubleTap(_ gesture: UITapGestureRecognizer) {
        if scroll.zoomScale > 1.05 {
            scroll.setZoomScale(1, animated: true)
        } else {
            let scale: CGFloat = 2.5
            let point = gesture.location(in: video)
            let size = CGSize(width: scroll.bounds.width / scale, height: scroll.bounds.height / scale)
            scroll.zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                                   width: size.width, height: size.height), animated: true)
        }
    }

    @objc private func didSwipe(_ gesture: UISwipeGestureRecognizer) {
        guard scroll.zoomScale <= 1.05 else { return }
        onSwipe?(gesture.direction == .left ? 1 : -1)
    }
}

struct ZoomablePlayerSurface: UIViewRepresentable {
    let player: AVPlayer
    var onReady: ((Bool) -> Void)? = nil
    var onTap: (() -> Void)? = nil
    var onSwipe: ((Int) -> Void)? = nil
    var onZoom: ((CGFloat) -> Void)? = nil
    var zoomRequest = 0
    var requestedZoom: CGFloat = 1

    func makeUIView(context: Context) -> ZoomPlayerView { ZoomPlayerView() }

    func updateUIView(_ view: ZoomPlayerView, context: Context) {
        view.video.onReady = onReady
        if view.video.videoLayer.player !== player { view.video.videoLayer.player = player }
        view.onTap = onTap
        view.onSwipe = onSwipe
        view.onZoom = onZoom
        if view.resetVersion != zoomRequest {
            view.resetVersion = zoomRequest
            view.scroll.setZoomScale(min(6, max(1, requestedZoom)), animated: true)
        }
    }
}

struct CameraSnapshot: View {
    @EnvironmentObject private var store: NvrStore
    let camera: NvrCamera
    let tick: Int
    var quick = false
    var paused = false

    @State private var image: UIImage?
    @State private var failed = false
    var body: some View {
        let url = store.endpoint("/eacnvr/snapshot", query: [
            URLQueryItem(name: "cam", value: camera.id), URLQueryItem(name: "t", value: String(tick)),
            URLQueryItem(name: "quick", value: quick ? "1" : "0")
        ])
        let key = store.endpoint("/eacnvr/preview.jpg", query: [URLQueryItem(name: "cam", value: camera.id)])
        ZStack {
            if let image = image ?? CameraThumbs.image(key) {
                Image(uiImage: image).resizable().scaledToFit()
                    .overlay(alignment: .center) {
                        if failed {
                            Text("Ultima immagine").font(.caption2.bold()).padding(5).background(.black.opacity(0.72), in: Capsule())
                        }
                    }
            } else if failed {
                Label("Istantanea non disponibile", systemImage: "video.slash")
                    .font(.caption2).foregroundStyle(Theme.dim).padding(8)
            } else {
                ProgressView().tint(.white)
            }
        }
        .task(id: paused ? nil : url) {
            guard !paused, let url else { return }
            do {
                let (data, response) = try await URLSession.shared.data(from: url)
                guard !Task.isCancelled else { return }
                guard (response as? HTTPURLResponse)?.statusCode == 200,
                      let picture = await decodePreview(data) else { throw URLError(.cannotDecodeContentData) }
                try Task.checkCancellation()
                if quick {
                    CameraThumbs.remember(picture, store.endpoint("/eacnvr/preview.jpg", query: [URLQueryItem(name: "cam", value: camera.id)]))
                }
                image = picture
                failed = false
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}

struct EventsView: View {
    @EnvironmentObject private var store: NvrStore
    @State private var events: [NvrEvent] = []
    @State private var error = ""
    @State private var filterLabel = ""
    @State private var filterCamera = ""
    @State private var byDay = false
    @State private var selectedDate = Date()
    @State private var loading = false
    @State private var refreshID = UUID()

    private var selectedDay: String {
        guard byDay else { return "" }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        return format.string(from: selectedDate)
    }

    var body: some View {
        VStack(spacing: 10) {
            header
            if !error.isEmpty {
                Text(error).foregroundStyle(.orange).font(.footnote)
                    .padding(.horizontal, 14)
            }
            HStack {
                Picker("Periodo", selection: $byDay) {
                    Text("Recenti").tag(false)
                    Text("Per giorno").tag(true)
                }
                .pickerStyle(.segmented)
                if byDay {
                    DatePicker("Giorno", selection: $selectedDate, in: ...Date(), displayedComponents: .date)
                        .labelsHidden()
                }
            }
            .padding(.horizontal, 12)
            filterRow
            if loading && events.isEmpty {
                Spacer()
                ProgressView("Carico gli eventi…")
                Spacer()
            } else if filtered.isEmpty && error.isEmpty {
                Spacer()
                ContentUnavailableView(events.isEmpty ? "Nessun evento" : "Nessun risultato",
                                       systemImage: events.isEmpty ? "sparkles" : "line.3.horizontal.decrease.circle",
                                       description: Text(events.isEmpty
                                           ? "L'edizione AI mostra qui persone, veicoli e animali rilevati."
                                           : "Prova a togliere i filtri per vedere più eventi."))
                Spacer()
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 12)], spacing: 12) {
                        ForEach(filtered) { event in
                            eventCard(event)
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6)
                }
                .refreshable { await refresh() }
            }
        }
        .background { Theme.background.ignoresSafeArea() }
        .navigationTitle("Eventi AI")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .task(id: selectedDay) { await refresh() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            OceanHeading(category: "EAC Vision  /  AI", title: "Eventi", symbol: "bell.badge")
            Spacer()
            Button {
                Task { await refresh() }
            } label: {
                Image(systemName: "arrow.clockwise").font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white).frame(width: 42, height: 42)
                    .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
            }
            .buttonStyle(PressableButtonStyle())
        }
        .padding(.horizontal, 12).padding(.top, 6)
    }

    private var filtered: [NvrEvent] {
        events.filter { event in
            (filterLabel.isEmpty || event.label == filterLabel)
                && (filterCamera.isEmpty || event.cam == filterCamera)
        }
    }

    private var labelsPresent: [String] {
        var order = ["persona", "animale", "veicolo", "movimento"]
        let extra = Set(events.map(\.label)).subtracting(order)
        order.append(contentsOf: extra.sorted())
        return order.filter { label in events.contains(where: { $0.label == label }) }
    }

    private var eventCameras: [(id: String, name: String)] {
        var seen: Set<String> = []
        var list: [(id: String, name: String)] = []
        for event in events where !seen.contains(event.cam) {
            seen.insert(event.cam)
            list.append((event.cam, event.camName))
        }
        return list
    }

    private var filterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Chip(title: "Tutti", symbol: "square.grid.2x2", selected: filterLabel.isEmpty && filterCamera.isEmpty) {
                    filterLabel = ""
                    filterCamera = ""
                }
                ForEach(labelsPresent, id: \.self) { label in
                    Chip(title: label.capitalized, symbol: labelSymbol(label), selected: filterLabel == label) {
                        filterLabel = filterLabel == label ? "" : label
                    }
                }
                Menu {
                    Button("Tutte le camere", systemImage: filterCamera.isEmpty ? "checkmark" : "video") {
                        filterCamera = ""
                    }
                    ForEach(eventCameras, id: \.id) { camera in
                        Button(camera.name, systemImage: filterCamera == camera.id ? "checkmark" : "video") {
                            filterCamera = camera.id
                        }
                    }
                } label: {
                    Chip(title: filterCamera.isEmpty ? "Camere" : (eventCameras.first { $0.id == filterCamera }?.name ?? "Camere"),
                         symbol: "video.fill",
                         selected: !filterCamera.isEmpty)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 2)
        }
    }

    private func eventCard(_ event: NvrEvent) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                AsyncImage(url: store.endpoint("/eacnvr/event.jpg", query: [URLQueryItem(name: "id", value: event.id)])) { image in
                    image.resizable().scaledToFit()
                } placeholder: {
                    Rectangle().fill(.black).aspectRatio(16/9, contentMode: .fit)
                        .overlay { ProgressView().tint(Theme.accent) }
                }
                HStack(spacing: 5) {
                    Image(systemName: labelSymbol(event.label)).font(.system(size: 10, weight: .bold))
                    Text(event.label.capitalized).font(.system(size: 11, weight: .bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(eventColor(event.label).opacity(0.9), in: Capsule())
                .padding(8)
                if event.score > 0 {
                    Text("\(Int((event.score * 100).rounded()))%")
                        .font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(.black.opacity(0.55), in: Capsule())
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(8)
                }
            }
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(event.camName).font(.subheadline.bold()).lineLimit(1)
                    Text(Date(timeIntervalSince1970: event.start / 1000).formatted(date: .abbreviated, time: .standard))
                        .font(.caption).foregroundStyle(Theme.dim)
                    if let dur = eventDuration(event) {
                        Text(dur).font(.caption.monospacedDigit()).foregroundStyle(Theme.dim)
                    }
                }
                Spacer(minLength: 8)
                Button {
                    Haptics.tap()
                    if let jump = makeJump(event) {
                        store.pendingJump = jump
                        store.selectedTab = .recordings
                    }
                } label: {
                    Label("Guarda", systemImage: "play.fill")
                        .font(.system(size: 12, weight: .bold))
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(Theme.accent.opacity(0.22), in: Capsule())
                        .overlay(Capsule().stroke(Theme.accent.opacity(0.6)))
                }
                .buttonStyle(PressableButtonStyle())
            }
            .padding(12)
        }
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.line))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    /** Durata dell'evento (dall'inizio alla fine), es. "14 s" o "1 min 5 s". nil se ancora in corso. */
    private func eventDuration(_ event: NvrEvent) -> String? {
        guard let end = event.end, end > event.start else { return nil }
        let s = Int(round((end - event.start) / 1000))
        return s >= 60 ? "\(s / 60) min \(s % 60) s" : "\(s) s"
    }

    private func labelSymbol(_ label: String) -> String {
        switch label {
        case "persona": return "person.fill"
        case "animale": return "pawprint.fill"
        case "veicolo": return "car.fill"
        case "movimento": return "waveform"
        default: return "sparkles"
        }
    }

    private func eventColor(_ label: String) -> Color {
        switch label {
        case "persona": return .orange
        case "animale": return .green
        case "veicolo": return .purple
        case "movimento": return .gray
        default: return Theme.accent
        }
    }

    private func makeJump(_ event: NvrEvent) -> RecordingJump? {
        let date = Date(timeIntervalSince1970: event.start / 1000)
        let components = Calendar.current.dateComponents([.year, .month, .day], from: date)
        guard let year = components.year, let month = components.month, let dayOfMonth = components.day else { return nil }
        let day = String(format: "%04d-%02d-%02d", year, month, dayOfMonth)
        let midnight = Calendar.current.startOfDay(for: date).timeIntervalSince1970
        let at = max(0, event.start / 1000 - midnight - 5)
        return RecordingJump(cameraId: event.cam, day: day, at: at, label: event.label)
    }

    private func refresh() async {
        let request = UUID()
        let day = selectedDay
        refreshID = request
        loading = true
        events = []
        error = ""
        defer { if refreshID == request { loading = false } }
        do {
            let loaded: [NvrEvent]
            if day.isEmpty {
                loaded = try await store.events()
            } else {
                loaded = try await store.events(on: day)
            }
            guard !Task.isCancelled, refreshID == request, selectedDay == day else { return }
            events = loaded.sorted { $0.start > $1.start }
        } catch {
            guard !Task.isCancelled, refreshID == request, selectedDay == day else { return }
            self.error = "Impossibile caricare gli eventi. \(error.localizedDescription)"
        }
    }
}

struct ConnectionView: View {
    @EnvironmentObject private var store: NvrStore
    @State private var address = ""
    @State private var key = ""
    @State private var busy = false
    @State private var error = ""
    @State private var confirmDisconnect = false
    @AppStorage("eac-local-mode") private var localMode = false
    @AppStorage("eac-tour-seconds") private var tourSeconds = 10
    @AppStorage("eac-tour-start") private var startTourOnOpen = false
    @AppStorage("eac-show-camera-names") private var showCameraNames = true
    @AppStorage("eac-show-clock") private var showClock = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                brandHeader
                SectionCard(title: "SERVER EAC", symbol: "antenna.radiowaves.left.and.right") {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("IP o URL di EAC Vision NVR").font(.subheadline.bold())
                        TextField("IP, Tailscale o URL HTTPS", text: $address)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .keyboardType(.URL)
                            .padding(12).background(Theme.panel2, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
                        Text("Password per le app").font(.subheadline.bold())
                        SecureField("Password dall'NVR", text: $key)
                            .padding(12).background(Theme.panel2, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
                        connectButton
                        if !error.isEmpty { Text(error).foregroundStyle(.orange) }
                        if store.connected {
                            Label("Collegato a \(store.name)", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                            if store.baseURL?.port == 8767 {
                                NavigationLink {
                                    AISettingsView()
                                } label: {
                                    Label("Rilevamento AI", systemImage: "sparkles.rectangle.stack")
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(12).background(Theme.panel2, in: RoundedRectangle(cornerRadius: 10))
                                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
                                }
                            }
                            NavigationLink {
                                NotificationsSettingsView()
                            } label: {
                                Label("Notifiche di rilevamento", systemImage: "bell.badge")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(12).background(Theme.panel2, in: RoundedRectangle(cornerRadius: 10))
                                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
                            }
                        }
                    }
                }
                SectionCard(title: "SOLO VISIONE", symbol: "video") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Aggiungi una telecamera HLS da vedere direttamente su questo iPhone, senza registrarla. Per ONVIF o RTSP usa EAC Vision NVR.")
                            .foregroundStyle(Theme.dim)
                        Button {
                            localMode = true
                        } label: {
                            Label("Aggiungi telecamera (solo live)", systemImage: "plus.circle.fill")
                                .frame(maxWidth: .infinity)
                                .padding(12).background(Theme.panel2, in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(PressableButtonStyle())
                    }
                }
                if store.connected {
                    SectionCard(title: "VISUALIZZAZIONE", symbol: "rectangle.grid.2x2") {
                        VStack(alignment: .leading, spacing: 10) {
                            Toggle("Mostra i nomi delle telecamere nella griglia", isOn: $showCameraNames)
                            Toggle("Mostra l'orario nella schermata Live", isOn: $showClock)
                        }
                    }
                    SectionCard(title: "RONDA TELECAMERE", symbol: "play.square.stack") {
                        VStack(alignment: .leading, spacing: 10) {
                            Stepper("Cambia camera ogni \(tourSeconds) secondi", value: $tourSeconds, in: 5...120, step: 5)
                            Toggle("Avvia la ronda all'apertura", isOn: $startTourOnOpen)
                        }
                    }
                    SectionCard(title: "FUORI CASA", symbol: "globe") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("In casa puoi inserire l'IP o l'indirizzo normale di Home Assistant, anche con :8123. EAC Vision prova automaticamente la porta 8766 e la 8767.")
                            Text("Tailscale: usa l'IP 100.x.y.z del dispositivo HA e verifica da Safari che http://100.x.y.z:8766/eacnvr/info (o :8767 per AI) si apra.")
                            Text("DuckDNS: usa https://tuodominio.duckdns.org con un proxy HTTPS che inoltra /eacnvr/. L'indirizzo HA sulla porta 8123 non basta.")
                            Text("Il codice si trova in EAC Vision Home Assistant → Impostazioni → PC, TV e telefono.")
                                .foregroundStyle(Theme.dim)
                        }
                    }
                    SectionCard(title: "APP", symbol: "info.circle") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Versione")
                                Spacer()
                                Text(appVersion).foregroundStyle(Theme.dim).monospacedDigit()
                            }
                            HStack {
                                Text("Registratore")
                                Spacer()
                                Text(store.name).foregroundStyle(Theme.dim).lineLimit(1)
                            }
                            Button {
                                confirmDisconnect = true
                            } label: {
                                Label("Disconnetti", systemImage: "wifi.slash")
                                    .font(.subheadline.bold())
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(Color.red.opacity(0.16), in: RoundedRectangle(cornerRadius: 12))
                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.red.opacity(0.5)))
                            }
                            .buttonStyle(PressableButtonStyle())
                            .foregroundStyle(.red)
                        }
                    }
                }
                Text("EAC Vision · Electronic Ascione Company")
                    .font(.caption2).foregroundStyle(Theme.dim)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.bottom, 6)
            }
            .font(.subheadline)
            .padding(14)
        }
        .background { Theme.background.ignoresSafeArea() }
        .navigationTitle("Impostazioni")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { address = store.address; key = store.key }
        .confirmationDialog("Disconnettere il registratore?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("Disconnetti", role: .destructive) {
                Haptics.warning()
                store.disconnect()
            }
            Button("Annulla", role: .cancel) {}
        }
    }

    private var brandHeader: some View {
        HStack(spacing: 12) {
            OceanHeading(category: "EAC Vision", title: store.connected ? "Impostazioni" : "Collega il server", symbol: "server.rack")
            Spacer()
        }
        .padding(.top, 6)
    }

    private var connectButton: some View {
        Button {
            Haptics.tap()
            Task {
                busy = true
                do {
                    try await store.connect(address: address, key: key)
                    error = ""
                    Haptics.success()
                } catch {
                    self.error = error.localizedDescription
                    Haptics.warning()
                }
                busy = false
            }
        } label: {
            HStack(spacing: 8) {
                if busy { ProgressView().tint(.white) }
                Text(busy ? "Collegamento…" : "Collega")
            }
            .font(.subheadline.bold())
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(Theme.accent, in: Capsule())
            .foregroundStyle(Theme.bgBottom)
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(busy)
    }

    private var appVersion: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.2.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "10"
        return "\(version) (\(build))"
    }
}

struct NotificationsSettingsView: View {
    @EnvironmentObject private var store: NvrStore
    @State private var targets: [String] = []
    @State private var supportedLabels: [String] = []
    @State private var subscriptions: [String: NotifyChoice] = [:]
    @State private var zonePush = false
    @AppStorage("eac-zone-alerts") private var zoneAlerts = false
    @State private var target = ""
    @State private var enabled = false
    @State private var person = true
    @State private var animal = true
    @State private var vehicle = true
    @State private var motion = true
    @State private var busy = false
    @State private var status = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SectionCard(title: "AVVISI NELL'APP", symbol: "macwindow.badge.clock") {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Mentre EAC Vision è aperta: banner in alto con la foto del rilevamento (persona, veicolo, animale o movimento); lo tocchi e si apre il live di quella telecamera.")
                            .foregroundStyle(Theme.dim)
                        Toggle("Persone con Solo zone anche ad avvisi spenti", isOn: $zoneAlerts)
                        Toggle("Notifiche in app", isOn: Binding(
                            get: { store.inAppNotify },
                            set: { store.inAppNotify = $0 }
                        ))
                    }
                }
                SectionCard(title: "AVVISI SUL TELEFONO", symbol: "bell.badge.fill") {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("EAC Vision invia gli avvisi tramite Home Assistant Companion anche quando EAC Vision è chiusa. Seleziona questo iPhone. Per gli eventi affidati a Companion non viene mostrato anche il banner interno.")
                            .foregroundStyle(Theme.dim)
                        if targets.isEmpty {
                            Text("Nessun dispositivo Companion disponibile. Controlla che l'app Home Assistant sia collegata e abbia il permesso di mostrare notifiche.")
                                .foregroundStyle(.orange)
                        } else {
                            Picker("Dispositivo", selection: $target) {
                                ForEach(targets, id: \.self) { item in
                                    Text(item.replacingOccurrences(of: "notify.mobile_app_", with: "").replacingOccurrences(of: "_", with: " ")).tag(item)
                                }
                            }.pickerStyle(.menu)
                            Toggle("Ricevi notifiche", isOn: $enabled)
                            Toggle("Persone con Solo zone anche a notifiche spente", isOn: $zonePush)
                            if supportedLabels.contains("persona") { Toggle("Persone", isOn: $person) }
                            if supportedLabels.contains("animale") { Toggle("Animali", isOn: $animal) }
                            if supportedLabels.contains("veicolo") { Toggle("Veicoli", isOn: $vehicle) }
                            if supportedLabels.contains("movimento") { Toggle("Movimento ONVIF", isOn: $motion) }
                            Button(busy ? "Salvataggio…" : "Salva avvisi") { Task { await save() } }
                                .buttonStyle(.borderedProminent).tint(Theme.accent)
                                .disabled(busy || target.isEmpty || selectedLabels.isEmpty)
                            Button("Invia notifica di prova", systemImage: "bell") { Task { await test() } }
                                .buttonStyle(.bordered).tint(Theme.accentSoft).disabled(busy || target.isEmpty)
                        }
                        if !status.isEmpty {
                            Text(status).font(.footnote).foregroundStyle(status.hasPrefix("Errore") ? Color.orange : Color.green)
                        }
                    }
                }
            }
            .font(.subheadline)
            .padding(14)
        }
        .background { Theme.background.ignoresSafeArea() }
        .navigationTitle("Notifiche")
        .task { await load() }
        .onChange(of: target) { _, value in
            let choice = subscriptions[value]
            zonePush = choice?.zone_alerts ?? false
            enabled = choice?.enabled ?? false
            person = choice?.labels.contains("persona") ?? true
            animal = choice?.labels.contains("animale") ?? true
            vehicle = choice?.labels.contains("veicolo") ?? true
            motion = choice?.labels.contains("movimento") ?? true
        }
    }

    private func load() async {
        do {
            let settings = try await store.notifySettings()
            targets = settings.targets
            supportedLabels = settings.labels ?? (store.baseURL?.port == 8766 ? ["movimento"] : ["persona", "animale", "veicolo"])
            subscriptions = settings.subscriptions
            let saved = UserDefaults.standard.string(forKey: "notify-device") ?? ""
            target = targets.contains(saved) ? saved : (targets.first ?? "")
            status = ""
        } catch { status = "Errore: \(error.localizedDescription)" }
    }

    private func save() async {
        busy = true
        do {
            let updated = try await store.saveNotify(target: target, enabled: enabled, zoneAlerts: zonePush, labels: selectedLabels)
            subscriptions = updated.subscriptions
            UserDefaults.standard.set(target, forKey: "notify-device")
            status = "Impostazioni salvate"
        } catch { status = "Errore: \(error.localizedDescription)" }
        busy = false
    }

    private var selectedLabels: [String] {
        [(person, "persona"), (animal, "animale"), (vehicle, "veicolo"), (motion, "movimento")]
            .compactMap { $0.0 && supportedLabels.contains($0.1) ? $0.1 : nil }
    }

    private func test() async {
        busy = true
        do { try await store.testNotify(target: target); status = "Notifica di prova inviata a Home Assistant Companion" }
        catch { status = "Errore: \(error.localizedDescription)" }
        busy = false
    }
}

/// Leave room for variable-bitrate frames during pans. Let AVPlayer start and rebuffer safely.
func bufferedLiveItem(_ url: URL, grid: Bool) -> AVPlayerItem {
    let item = AVPlayerItem(url: url)
    item.preferredForwardBufferDuration = grid ? 3.0 : 6.0
    item.automaticallyPreservesTimeOffsetFromLive = false
    return item
}
