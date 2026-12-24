import AVKit
import Combine
import Photos
import SwiftUI
import UIKit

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
                    Label(store.changingZones ? "Attendi…" : (active ? "Disattiva Solo zone" : "Attiva Solo zone"),
                          systemImage: active ? "checkmark.shield.fill" : "shield")
                        .font(.caption.bold()).lineLimit(1).fixedSize()
                        .padding(.horizontal, 12).frame(height: 40)
                        .foregroundStyle(active ? Color.black : Color.white)
                        .background(active ? Color.orange : Theme.panel2, in: Capsule())
                }
                .buttonStyle(PressableButtonStyle())
                .disabled(store.changingZones)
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

    /// La vista Live mantiene tutte le telecamere dal vivo; la foto resta solo
    /// come anteprima durante il collegamento del singolo player.
    private func isLive(_ camera: NvrCamera) -> Bool {
        true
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
            CameraTile(camera: camera, live: isLive(camera), showName: showCameraNames)
                .overlay(RoundedRectangle(cornerRadius: 14)
                    .stroke(moveSource == camera.id ? Theme.accent : .clear, lineWidth: 3))
        }
        .buttonStyle(PressableButtonStyle())
        .highPriorityGesture(LongPressGesture(minimumDuration: 0.55).onEnded { _ in
            if !reordering { store.toggleGridAudio(camera.id); Haptics.success() }
        })
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image("EACLogo").resizable().scaledToFit().frame(width: 42, height: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text("EAC Vision").font(.system(size: 20, weight: .bold, design: .rounded)).foregroundStyle(.white)
                    Text("Electronic Ascione Company").font(.system(size: 10)).foregroundStyle(Theme.dim)
                }
                Spacer(minLength: 4)
                if showClock {
                    Text(Date.now, style: .time)
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Theme.dim)
                        .accessibilityLabel("Ora attuale")
                }
                headerButton("clock.arrow.circlepath") { store.selectedTab = .recordings }
                headerButton("arrow.clockwise") { Task { await store.refreshCameras() } }
                Menu {
                    Button("Registrazioni", systemImage: "clock.arrow.circlepath") { store.selectedTab = .recordings }
                    Button("Eventi AI", systemImage: "sparkles") { store.selectedTab = .events }
                    Button("Impostazioni", systemImage: "gearshape") { store.selectedTab = .settings }
                } label: { headerIcon("line.3.horizontal") }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    QuickZones()
                    Menu {
                        ForEach(store.availableViews) { view in
                            Button(view.name, systemImage: view.id == store.selectedViewId ? "checkmark" : "square.grid.2x2") {
                                store.chooseView(view.id)
                            }
                        }
                    } label: {
                        Chip(title: store.viewName, symbol: "square.grid.2x2")
                    }
                    if store.layoutName != "1+7" {
                        Menu {
                            ForEach(1...3, id: \.self) { cols in
                                Button(cols == 1 ? "Una camera grande" : "\(cols) colonne",
                                       systemImage: cols == 1 ? "rectangle" : (cols == 2 ? "square.grid.2x2" : "square.grid.3x3")) {
                                    gridCols = cols
                                }
                            }
                        } label: {
                            Chip(title: "Griglia \(gridCols)", symbol: "slider.horizontal.3")
                        }
                    }
                    Button {
                        reordering.toggle()
                        moveSource = nil
                    } label: {
                        Chip(title: reordering ? "Fine" : "Sposta", symbol: "arrow.left.arrow.right")
                    }
                    Chip(title: store.layoutName, symbol: "rectangle.grid.2x2")
                }
                .padding(.vertical, 2)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func headerButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { headerIcon(symbol) }.buttonStyle(.plain)
    }

    private func headerIcon(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 17, weight: .medium))
            .foregroundStyle(.white).frame(width: 36, height: 34)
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
                    .foregroundStyle(.white)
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
    @State private var player = AVPlayer()
    @State private var snapshotTick = 0
    @State private var streamReady = false
    @State private var streamMode = 0
    @State private var lastProgress = -1.0
    @State private var stalledTicks = 0
    @State private var streamAttempt = 0
    @State private var streamDown = false
    @State private var streamUp = false
    @State private var downTicks = 0
    /// Staccata: lo dice il registratore, oppure il suo live non arriva. L'indizio dei registratori che non lo
    /// dicono vale finché il live non dimostra il contrario.
    private var offline: Bool { camera.declaredOffline || streamDown || (camera.looksOffline && !streamUp) }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color.black
            if !offline { CameraSnapshot(camera: camera, tick: snapshotTick).allowsHitTesting(false) }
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
        .onAppear { if checkWanted { startStream() } }
        .onChange(of: live) { _, enabled in
            if enabled && !camera.declaredOffline { startStream() }
            else { player.pause(); player.replaceCurrentItem(with: nil); streamReady = false }
        }
        .onChange(of: offline) { _, isOffline in
            if isOffline { player.pause(); player.replaceCurrentItem(with: nil); streamReady = false }
            else if live && !streamUp { startStream() }
        }
        .onDisappear { player.pause(); player.replaceCurrentItem(with: nil) }
        .onChange(of: store.gridAudioCameraId) { _, id in player.isMuted = id != camera.id }
        .onReceive(Timer.publish(every: 3, on: .main, in: .common).autoconnect()) { _ in
            guard UIApplication.shared.applicationState == .active else { return }
            if !streamReady { snapshotTick += 1 }
            if offline && !camera.declaredOffline {
                // ogni 30 secondi si ricontrolla se la telecamera è tornata
                downTicks += 1
                if downTicks >= 1 { downTicks = 0; startStream() }
                return
            }
            guard live else { return }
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
            if streamReady && player.rate == 0 { player.playImmediately(atRate: 1) }
            stalledTicks += 1
            // in avvio si aspetta il primo fotogramma fino a 15 s (la camera manda un'immagine completa ogni 4 s):
            // ripartire prima ricomincia da zero e il live non arriva mai; una volta partito, 6 s di blocco bastano
            if stalledTicks >= (streamReady ? (streamMode == 2 ? 4 : 2) : 5) {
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
            Text(offline ? "OFFLINE" : (recordingBadge ? "REC" : (live && streamReady ? "LIVE" : "SNAP")))
        }
        .font(.system(size: 9, weight: .bold))
        .foregroundStyle(.white)
        .padding(.horizontal, 7).padding(.vertical, 4)
        .background(recordingBadge ? Color.red.opacity(0.85) : Theme.accent.opacity(0.75), in: Capsule())
    }

    /// Il live si controlla per i riquadri dal vivo e per quelli che il registratore dà per staccati senza dirlo.
    private var checkWanted: Bool { !camera.declaredOffline && (live || camera.looksOffline) }

    private func startStream() {
        guard !camera.declaredOffline else { return }
        var query = [URLQueryItem(name: "src", value: camera.id)]
        if streamMode == 1 { query.append(URLQueryItem(name: "quality", value: "sub")) }
        if streamMode == 2 { query.append(URLQueryItem(name: "mode", value: "ts")) }
        guard let url = store.endpoint("/eacnvr/hls.m3u8", query: query) else { return }
        streamReady = false
        lastProgress = -1
        stalledTicks = 0
        downTicks = 0
        streamAttempt += 1
        let attempt = streamAttempt
        // il video parte subito; il controllo sulla telecamera gira in parallelo (prima si aspettava il controllo)
        if live {
            player.isMuted = store.gridAudioCameraId != camera.id
            player.replaceCurrentItem(with: fastLiveItem(url))
            player.playImmediately(atRate: 1)
        }
        streamDown = false
        if live {
            streamUp = true
            return
        }
        Task {
            let available = await store.liveAvailable(url)
            guard attempt == streamAttempt else { return }
            streamDown = available == false
            streamUp = !streamDown
        }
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
    @State private var audioOn = false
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
        guard controlsVisible, !showPtzPanel else { return }
        controlsHideTask = Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if !Task.isCancelled { withAnimation { controlsVisible = false } }
        }
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if !offline {
                CameraSnapshot(camera: activeCamera, tick: snapshotTick)
                    .aspectRatio(16/9, contentMode: .fit)
            }
            if offline {
                Text("Telecamera offline").font(.headline).foregroundStyle(.white.opacity(0.8))
                Color.clear.contentShape(Rectangle()).onTapGesture {
                    withAnimation { controlsVisible.toggle() }
                    scheduleControlsHide()
                }
            }
            if !offline { ZoomablePlayerSurface(player: player, onReady: { ready in
                streamReady = ready
                if ready { streamMessage = "" }
            }, onTap: {
                withAnimation { controlsVisible.toggle() }
                scheduleControlsHide()
            },
               onSwipe: { step in switchCamera(step) },
               onZoom: { value in zoom = Double(value) },
               zoomRequest: zoomRequest, requestedZoom: CGFloat(zoom))
                .aspectRatio(16/9, contentMode: .fit)
                .opacity(streamReady ? 1 : 0.01)
            }
            if controlsVisible {
                VStack {
                    topBar.modifier(QuickZonesRefresh())
                    if !streamReady && !offline {
                        Text(streamMessage.isEmpty ? "Collegamento al live… Anteprima disponibile." : streamMessage)
                            .font(.caption).foregroundStyle(.white)
                            .padding(10).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
                            .padding(.top, 8)
                    } else if streamMode > 0 {
                        Text(streamMode == 1 ? "Profilo ONVIF leggero attivo" : "Formato video alternativo attivo")
                            .font(.caption).foregroundStyle(.white)
                            .padding(10).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
                            .padding(.top, 8)
                    }
                    if !photoMessage.isEmpty {
                        Text(photoMessage).font(.caption).foregroundStyle(.white)
                            .padding(10).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
                            .padding(.top, 8)
                    }
                    Spacer()
                    controlsPanel
                }
                .padding(10)
            }
        }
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
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            tourCountdown = tourSeconds
            if touring { controlsVisible = false }
            start()
            loadQuick()
            scheduleControlsHide()
        }
        .onDisappear { touring = false; controlsHideTask?.cancel(); player.pause(); player.replaceCurrentItem(with: nil) }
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
        // il registratore ha cambiato idea sulla telecamera: si riparte da lì
        .onChange(of: activeCamera.online) { _, _ in streamDown = false; start() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            // Dopo sospensione dell'app, cambio rete o riavvio dell'NVR il vecchio
            // HLS non va riutilizzato: si crea subito un collegamento nuovo.
            guard !activeCamera.declaredOffline else { return }
            streamMode = 0
            start()
        }
        .onChange(of: showPtzPanel) { _, _ in scheduleControlsHide() }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            guard touring, !controlsVisible, zoom <= 1, store.cameras.count > 1 else { return }
            tourCountdown -= 1
            if tourCountdown <= 0 { switchCamera(1) }
        }
        .onReceive(Timer.publish(every: 3, on: .main, in: .common).autoconnect()) { _ in
            guard UIApplication.shared.applicationState == .active else { return }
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
            if streamReady && player.rate == 0 { player.playImmediately(atRate: 1) }
            stalledTicks += 1
            // in avvio si aspetta il primo fotogramma fino a 15 s (la camera manda un'immagine completa ogni 4 s):
            // ripartire prima ricomincia da zero e il live non arriva mai; una volta partito, 6 s di blocco bastano
            if stalledTicks >= (streamReady ? (streamMode == 2 ? 4 : 2) : 5) {
                streamMode = streamMode == 2 ? 0 : (store.baseURL?.port == 8766 ? 2 : streamMode + 1)
                start()
            }
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left").font(.headline.bold())
                    .frame(width: 38, height: 38).background(.ultraThinMaterial, in: Circle())
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel("Torna alla griglia")
            VStack(alignment: .leading, spacing: 3) {
                Text(activeCamera.name).font(.subheadline.bold()).lineLimit(1)
                Text(touring ? "Ronda · ogni \(tourSeconds) secondi" : "Telecamera in diretta")
                    .font(.caption2).foregroundStyle(Theme.dim)
            }
            Spacer(minLength: 4)
            Text(touring ? "RONDA" : (offline ? "OFFLINE" : (activeCamera.recording == true ? "REC" : "LIVE")))
                .font(.caption2.bold()).foregroundStyle(.white)
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(touring ? Color.green.opacity(0.65) : (offline ? Color.gray.opacity(0.6) : (activeCamera.recording == true ? Color.red.opacity(0.8) : Theme.accent.opacity(0.8))), in: Capsule())
        }
        .padding(10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.line))
    }

    private var controlsPanel: some View {
        VStack(spacing: 9) {
            QuickZones()
            if ptzMode {
                // modalità PTZ: sul video restano solo il pad e il pulsante per chiuderlo, trasparenti
                VStack(spacing: 6) {
                    Text("Muovi la telecamera").font(.caption.bold()).foregroundStyle(Theme.dim)
                    ptzButton("Su", symbol: "arrow.up", direction: "up")
                    HStack(spacing: 30) {
                        ptzButton("Sinistra", symbol: "arrow.left", direction: "left")
                        ptzButton("Giù", symbol: "arrow.down", direction: "down")
                        ptzButton("Destra", symbol: "arrow.right", direction: "right")
                    }
                    if !controlError.isEmpty { Text(controlError).font(.caption).foregroundStyle(.orange) }
                }.frame(maxWidth: .infinity).padding(9)
                    .background(Color.black.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                viewerTile("Fine PTZ", symbol: "checkmark") { showPtzPanel = false }
                    .frame(maxWidth: 180)
                    .frame(maxWidth: .infinity)
            } else {
                if zoom > 1.05 {
                    Text("Zoom \(zoom.formatted(.number.precision(.fractionLength(1))))× · trascina per esplorare · doppio tocco per adattare")
                        .font(.caption2).foregroundStyle(Theme.dim).frame(maxWidth: .infinity)
                }
                // a una telecamera staccata restano registrazioni, ronda e cambio telecamera
                if !offline && (canSiren || canLight || canTalk || canSettings) {
                    HStack(spacing: 8) {
                        if canSiren {
                            viewerTile(quick?.sirenOn == true ? "Allarme attivo" : "Allarme", symbol: "alarm.fill",
                                       active: quick?.sirenOn == true, activeColor: .red) { showSiren = true }
                        }
                        if canLight {
                            viewerTile(lightBusy ? "Faretto…" : (quick?.lightOn == true ? "Faretto acceso" : "Faretto"),
                                       symbol: quick?.lightOn == true ? "flashlight.on.fill" : "flashlight.off.fill",
                                       active: quick?.lightOn == true, activeColor: .orange) { toggleLight() }
                        }
                        if canTalk {
                            TalkHoldTile(title: talking ? "Rilascia per inviare" : (sendingTalk ? "Invio…" : "Parla (tieni premuto)"),
                                         active: talking, onStart: { talkStart() }, onStop: { talkStop() })
                        }
                        if canSettings {
                            viewerTile("Impostazioni", symbol: "slider.horizontal.3") { showCamSettings = true }
                        }
                    }
                }
                HStack(spacing: 8) {
                    if !offline {
                        viewerTile(audioOn ? "Audio acceso" : "Audio", symbol: audioOn ? "speaker.wave.2.fill" : "speaker.slash") {
                            audioOn.toggle(); player.isMuted = !audioOn
                        }
                        viewerTile(savingPhoto ? "Foto…" : "Foto", symbol: "camera.fill") {
                            guard !savingPhoto else { return }
                            Task { await savePhoto() }
                        }
                    }
                    NavigationLink {
                        RecordingsView(inStack: true, initialCameraId: activeCamera.id)
                    } label: {
                        viewerTileLabel("Registrazioni", symbol: "clock.arrow.circlepath")
                    }.buttonStyle(.plain)
                    if store.cameras.count > 1 {
                        viewerTile(touring ? "Ferma ronda" : "Ronda", symbol: touring ? "stop.fill" : "play.square.stack.fill", active: touring) {
                            touring.toggle(); tourCountdown = tourSeconds
                            if touring { controlsVisible = false; audioOn = false; player.isMuted = true }
                        }
                    }
                }
                HStack(spacing: 8) {
                    if store.cameras.count > 1 {
                        viewerTile("Precedente", symbol: "chevron.left") { switchCamera(-1) }
                        viewerTile("Successiva", symbol: "chevron.right") { switchCamera(1) }
                    }
                    if !offline && canPtz {
                        viewerTile("PTZ", symbol: "arrow.up.left.and.arrow.down.right", active: showPtzPanel) {
                            showPtzPanel.toggle()
                        }
                    }
                    Menu {
                        Button("Salva foto in Libreria", systemImage: "square.and.arrow.down") {
                            guard !savingPhoto else { return }
                            Task { await savePhoto() }
                        }
                        Button("Condividi la foto", systemImage: "square.and.arrow.up") {
                            Task { await sharePhoto() }
                        }
                        Button("Ricollega il video", systemImage: "arrow.clockwise") { streamMode = 0; start() }
                        Button("Adatta il video", systemImage: "arrow.down.right.and.arrow.up.left") { zoom = 1; zoomRequest += 1 }
                        if canSettings {
                            Button("Impostazioni della telecamera", systemImage: "slider.horizontal.3") { showCamSettings = true }
                        }
                    } label: { viewerTileLabel("Altro", symbol: "ellipsis.circle") }
                }
            }
        }
        .padding(10)
        .background(Color.black.opacity(0.20), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Theme.line))
    }

    private func start() {
        streamAttempt += 1
        guard !activeCamera.declaredOffline else {
            player.pause()
            player.replaceCurrentItem(with: nil)
            streamReady = false
            streamMessage = "Telecamera offline"
            return
        }
        var query = [URLQueryItem(name: "src", value: activeCamera.id)]
        if streamMode == 1 { query.append(URLQueryItem(name: "quality", value: "sub")) }
        if streamMode == 2 { query.append(URLQueryItem(name: "mode", value: "ts")) }
        guard let url = store.endpoint("/eacnvr/hls.m3u8", query: query) else { return }
        streamReady = false
        lastProgress = -1
        stalledTicks = 0
        downTicks = 0
        streamMessage = streamMode == 1 ? "Provo il profilo ONVIF leggero…" :
                        streamMode == 2 ? "Provo il formato video alternativo…" : ""
        player.replaceCurrentItem(with: fastLiveItem(url))
        player.isMuted = !audioOn
        player.playImmediately(atRate: 1)
        streamDown = false
        streamUp = true
    }

    private func viewerTileLabel(_ title: String, symbol: String, active: Bool = false, activeColor: Color = Theme.accent) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 20, weight: .semibold))
            Text(title).font(.system(size: title == "Registrazioni" ? 10 : 11, weight: .semibold))
                .lineLimit(2).minimumScaleFactor(0.8)
        }
        .foregroundStyle(active ? .white : Theme.dim)
        .frame(maxWidth: .infinity, minHeight: 54)
        .background(active ? activeColor.opacity(0.28) : Color.black.opacity(0.30), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(active ? activeColor : Theme.line))
        .contentShape(RoundedRectangle(cornerRadius: 12))
    }

    private func viewerTile(_ title: String, symbol: String, active: Bool = false, activeColor: Color = Theme.accent,
                            action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: { viewerTileLabel(title, symbol: symbol, active: active, activeColor: activeColor) }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel(title)
    }

    private func ptzButton(_ title: String, symbol: String, direction: String) -> some View {
        PtzPressButton(title: title, symbol: symbol, onStart: {
            let selected = activeCamera
            ptzStartTask = Task {
                do { try await store.ezvizPtz(camera: selected, direction: direction, action: "start"); controlError = "" }
                catch { controlError = error.localizedDescription }
            }
        }, onStop: {
            let selected = activeCamera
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
            do {
                try await store.setLight(camera: selected, on: on)
                var q = quick ?? CamQuick()
                q.light = true; q.lightOn = on
                quick = q
                showMessage(on ? "Faretto acceso" : "Faretto spento")
                Haptics.success()
                if let fresh = await store.cameraControls(selected), selected.id == activeId { quick = fresh }
            } catch { showMessage(error.localizedDescription); Haptics.warning() }
            lightBusy = false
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
        player.isMuted = !audioOn
        guard let file = talkRecorder.stop() else { showMessage("Tieni premuto Parla mentre parli"); return }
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
        guard cameras.count > 1, let index = cameras.firstIndex(where: { $0.id == activeId }) else { return }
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
        VStack(spacing: 6) {
            Image(systemName: "mic.fill").font(.system(size: 20, weight: .semibold))
            Text(title).font(.system(size: 10, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.8)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(active ? .white : Theme.dim)
        .frame(maxWidth: .infinity, minHeight: 54)
        .background(active ? Color.green.opacity(0.35) : Theme.panel2, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(active ? Color.green : Theme.line))
        .contentShape(RoundedRectangle(cornerRadius: 12))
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
            .background(pressing ? Theme.accent.opacity(0.7) : Color.black.opacity(0.34), in: RoundedRectangle(cornerRadius: 12))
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

private struct CameraSnapshot: View {
    @EnvironmentObject private var store: NvrStore
    let camera: NvrCamera
    let tick: Int

    var body: some View {
        AsyncImage(url: store.endpoint("/eacnvr/snapshot", query: [
            URLQueryItem(name: "cam", value: camera.id), URLQueryItem(name: "t", value: String(tick))
        ])) { phase in
            switch phase {
            case .success(let image): image.resizable().scaledToFit()
            case .failure: Theme.panel2.overlay {
                Label("Istantanea non disponibile", systemImage: "video.slash")
                    .font(.caption2).foregroundStyle(Theme.dim).padding(8)
            }
            default: Theme.panel2.overlay {
                VStack(spacing: 6) {
                    ProgressView().tint(Theme.accent)
                    Text("Collegamento live…")
                        .font(.caption2).foregroundStyle(Theme.dim)
                }
            }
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
    @State private var zoneHistory = false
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
            Picker("Archivio", selection: $zoneHistory) {
                Text("Tutti").tag(false)
                Text("Rilevamenti Solo zone").tag(true)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 12)
            .onChange(of: zoneHistory) { _, _ in filterLabel = ""; filterCamera = "" }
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
                                           ? (zoneHistory ? "Qui trovi le persone rilevate con Solo zone attivo." : "L'edizione AI mostra qui persone, veicoli e animali rilevati.")
                                           : "Prova a togliere i filtri per vedere più eventi."))
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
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
        .task(id: selectedDay + (zoneHistory ? "-zones" : "-all")) { await refresh() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image("EACLogo").resizable().scaledToFit().frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text("EAC VISION AI").font(.system(size: 10, weight: .bold)).tracking(1.5).foregroundStyle(Theme.accent)
                Text("Eventi").font(.title2.bold())
            }
            Spacer()
            Button {
                Task { await refresh() }
            } label: {
                Image(systemName: "arrow.clockwise").font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white).frame(width: 36, height: 34)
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
        let zones = zoneHistory
        refreshID = request
        loading = true
        events = []
        error = ""
        defer { if refreshID == request { loading = false } }
        do {
            let loaded: [NvrEvent]
            if zones {
                loaded = try await store.zoneEvents(day: day)
            } else if day.isEmpty {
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
                SectionCard(title: "COLLEGA IL REGISTRATORE", symbol: "antenna.radiowaves.left.and.right") {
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
            Image("EACLogo").resizable().scaledToFit().frame(width: 46, height: 46)
            VStack(alignment: .leading, spacing: 3) {
                Text("EAC Vision").font(.title2.bold())
                Text("Impostazioni e collegamento").font(.caption).foregroundStyle(Theme.dim)
            }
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
            .background(Theme.accent, in: RoundedRectangle(cornerRadius: 12))
            .foregroundStyle(.white)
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

/// Live che parte appena c'è il primo pezzo: poco buffer davanti (si resta vicini al momento attuale).
func fastLiveItem(_ url: URL) -> AVPlayerItem {
    let item = AVPlayerItem(url: url)
    item.preferredForwardBufferDuration = 1
    item.automaticallyPreservesTimeOffsetFromLive = true
    return item
}
