import AVKit
import Combine
import SwiftUI

struct RecordingsView: View {
    let inStack: Bool
    let initialCameraId: String?

    init(inStack: Bool = false, initialCameraId: String? = nil) {
        self.inStack = inStack
        self.initialCameraId = initialCameraId
    }

    @EnvironmentObject private var store: NvrStore
    @State private var cameraId = ""
    @State private var day = ""
    @State private var dayProtected = false
    @State private var protectionMessage = ""
    @State private var days: [NvrDay] = []
    @State private var segments: [NvrSegment] = []
    @State private var recordingEvents: [NvrEvent] = []
    @State private var noiseBins: [Int: Double] = [:]
    @State private var player = AVQueuePlayer()
    @StateObject private var preview = RecordingPreview()
    @State private var activeName = ""
    @State private var seconds = 0.0
    @State private var dragging = false
    @State private var previewUnavailable = false
    @State private var fullscreen = false
    @State private var seekingPlayback = false
    @State private var playRequest = UUID()
    @State private var error = ""
    @State private var hasSegmentAudio: Bool?
    @State private var audioOn = true
    @State private var zoom = 1.0
    @State private var zoomRequest = 0
    @State private var speed = 1.0
    @State private var playing = false
    @State private var armedJump: RecordingJump?
    @State private var eventRetryTask: Task<Void, Never>?
    @State private var eventRetryUntil = Date.distantPast
    @State private var eventKind = ""
    @State private var visibleEvents: [NvrEvent] = []
    @State private var selectedEvent: Int?
    @State private var unavailableEvent = false
    @State private var loadingSegments = false
    @State private var loadRequest = UUID()

    private var camera: NvrCamera? { store.allCameras.first { $0.id == cameraId } }
    private var dayStart: Double {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.date(from: day)?.timeIntervalSince1970 ?? 0
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !inStack { header }
                if !error.isEmpty { errorBanner }
                cameraPicker
                if hasSegmentAudio == false {
                    Label("Questo tratto della registrazione è senza traccia audio.", systemImage: "speaker.slash")
                        .font(.caption).foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                dayPicker
                VStack(spacing: 8) {
                    recordingStage
                    if !recordingEvents.isEmpty { eventsCard }
                }
                timelineCard
                playbackControls
            }
            .padding(.horizontal, 14)
            .padding(.top, inStack ? 10 : 18)
            .padding(.bottom, 30)
        }
        .refreshable { await store.refreshCameras(); await loadDays() }
        .background { Theme.background.ignoresSafeArea() }
        .navigationTitle("Registrazioni")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(inStack ? .visible : .hidden, for: .navigationBar)
        .fullScreenCover(isPresented: $fullscreen) { fullscreenPlayer }
        .task(id: store.allCameras) {
            if cameraId.isEmpty {
                if let initialCameraId, store.allCameras.contains(where: { $0.id == initialCameraId }) {
                    cameraId = initialCameraId
                } else if let first = store.allCameras.first {
                    cameraId = first.id
                }
            }
        }
        .onChange(of: cameraId) { _, _ in Task { await loadDays() } }
        .onChange(of: day) { _, value in
            protectionMessage = ""
            guard let camera, !value.isEmpty else { dayProtected = false; return }
            Task { dayProtected = (try? await store.dayProtected(for: camera, day: value)) ?? false }
        }
        .onAppear { applyPendingJump(); if armedJump != nil { scheduleEventRetry() } }
        .onChange(of: store.pendingJump) { _, _ in applyPendingJump() }
        .onReceive(Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()) { _ in
            guard !dragging, !seekingPlayback, let segment = segments.first(where: { $0.name == activeName }),
                  player.currentItem != nil, player.currentTime().seconds.isFinite else { return }
            seconds = max(0, min(86399, segment.start - dayStart + player.currentTime().seconds))
        }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)) { notice in
            guard let ended = notice.object as? AVPlayerItem,
                  let index = segments.firstIndex(where: { $0.name == activeName }),
                  index + 1 < segments.count else { return }
            let next = segments[index + 1]
            // La notifica arriva spesso PRIMA che AVQueuePlayer passi al pezzo in coda: se il pezzo dopo è già
            // in coda non si tocca il player (ricaricarlo azzerava il video: lampo nero ogni 30 s). Si mette in
            // coda quello ancora dopo, così ce n'è sempre uno pronto.
            let queued = player.items().contains { $0 !== ended }
            if queued {
                activeName = next.name
                seconds = max(0, next.start - dayStart)
                seekingPlayback = false
                enqueue(from: index + 2, after: player.items().last)
                DispatchQueue.main.async {
                    if player.rate == 0 && playing { player.playImmediately(atRate: Float(speed)) }
                    playing = player.rate > 0 || playing
                }
            } else { playSegment(next, offset: 0) }
        }
        .onDisappear {
            if !fullscreen {
                playRequest = UUID()
                player.pause(); playing = false; seekingPlayback = false
                preview.clear()
                dragging = false; previewUnavailable = false
                eventRetryTask?.cancel()
            }
        }
        .onAppear { if audioOn { VisionAudio.activate() } }
        .onReceive(VisionAudio.resumed) {
            guard playing, audioOn else { return }
            VisionAudio.activate()
            player.isMuted = false
            player.playImmediately(atRate: Float(speed))
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            OceanHeading(category: "EAC Vision  /  Archivio", title: "Registrazioni", symbol: "clock.arrow.circlepath")
            Spacer()
            Button { Task { await store.refreshCameras(); await loadDays() } } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.accentSoft)
                    .frame(width: 40, height: 40).background(Theme.panel2, in: Circle())
            }
            .accessibilityLabel("Aggiorna registrazioni")
        }
    }

    private var errorBanner: some View {
        Label(error, systemImage: "exclamationmark.triangle.fill")
            .font(.footnote).foregroundStyle(.orange)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
    }

    private var cameraPicker: some View {
        VStack(alignment: .leading, spacing: 9) {
            sectionLabel("TELECAMERA", symbol: "video.fill")
            Menu {
                ForEach(store.allCameras) { item in
                    Button(item.name, systemImage: item.id == cameraId ? "checkmark.circle.fill" : "video") {
                        Haptics.tap()
                        cameraId = item.id
                    }
                }
            } label: {
                HStack(spacing: 11) {
                    Image(systemName: "video.fill").foregroundStyle(Theme.accentSoft)
                        .frame(width: 36, height: 36).background(Theme.accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(camera?.name ?? "Scegli una telecamera").font(.subheadline.bold()).lineLimit(1)
                        Text(camera?.recording == true ? "Registrazione continua" : "Video disponibili")
                            .font(.caption2).foregroundStyle(Theme.dim)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.up.chevron.down").font(.caption.bold()).foregroundStyle(Theme.dim)
                }
                .padding(11)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.line))
            }
            .disabled(store.allCameras.isEmpty)
        }
    }

    private var dayPicker: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                sectionLabel("GIORNO", symbol: "calendar")
                Spacer()
                Text("\(days.count) \(days.count == 1 ? "giorno" : "giorni")")
                    .font(.caption).foregroundStyle(Theme.dim)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(days, id: \.day) { item in
                        Button { selectDay(item.day) } label: {
                            Text(dayTitle(item.day))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(item.day == day ? .white : Theme.dim)
                                .padding(.horizontal, 14).padding(.vertical, 10)
                                .background(item.day == day ? Theme.accent.opacity(0.35) : Theme.panel,
                                            in: Capsule())
                                .overlay(Capsule().stroke(item.day == day ? Theme.accent : Theme.line))
                        }
                        .buttonStyle(PressableButtonStyle())
                    }
                    if days.isEmpty {
                        Text("Nessun giorno disponibile").font(.caption).foregroundStyle(Theme.dim)
                            .padding(.vertical, 10)
                    }
                }
            }
            HStack(spacing: 10) {
                Button {
                    guard let camera, !day.isEmpty else { return }
                    Task {
                        do {
                            dayProtected = try await store.setDayProtected(for: camera, day: day, protected: !dayProtected)
                            protectionMessage = ""
                            Haptics.tap()
                        } catch { protectionMessage = error.localizedDescription }
                    }
                } label: {
                    Label(dayProtected ? "Sblocca giorno" : "Proteggi giorno", systemImage: dayProtected ? "lock.open.fill" : "lock.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(dayProtected ? .orange : Theme.accent)
                Text(protectionMessage.isEmpty ? (dayProtected ? "Non verrà cancellato automaticamente" : "Conservazione automatica attiva") : protectionMessage)
                    .font(.caption).foregroundStyle(protectionMessage.isEmpty ? Theme.dim : .orange)
            }
        }
    }

    private var recordingVideo: some View {
        ZStack {
            Color.black
            ZoomablePlayerSurface(player: player, onTap: { togglePlayback() }, onZoom: { zoom = Double($0) },
                                  zoomRequest: zoomRequest, requestedZoom: CGFloat(zoom))
                .opacity(dragging ? 0 : 1)
                .allowsHitTesting(!dragging)
            PlayerSurface(player: preview.player)
                .opacity(dragging ? 1 : 0)
                .allowsHitTesting(false)
            if segments.isEmpty && !loadingSegments {
                VStack(spacing: 9) {
                    Image(systemName: "video.slash").font(.title2).foregroundStyle(Theme.dim)
                    Text("Nessuna registrazione per questo giorno")
                        .font(.subheadline).foregroundStyle(Theme.dim)
                }
                .padding()
            }
            if dragging && previewUnavailable {
                Label("Nessun video a quest'ora", systemImage: "video.slash")
                    .font(.subheadline.bold()).foregroundStyle(.white)
                    .padding(11).background(.black.opacity(0.75), in: Capsule())
            }
            if loadingSegments { ProgressView().tint(Theme.accentSoft).scaleEffect(1.3) }
            if !playing && !dragging && !segments.isEmpty && !loadingSegments {
                Image(systemName: "play.fill")
                    .font(.system(size: 23, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 58, height: 58).background(.black.opacity(0.65), in: Circle())
                    .allowsHitTesting(false)
            }
            VStack {
                HStack {
                    Label(dragging ? "ANTEPRIMA" : "REGISTRAZIONE", systemImage: dragging ? "hand.draw" : "record.circle")
                        .font(.system(size: 10, weight: .bold)).tracking(1)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.black.opacity(0.68), in: Capsule())
                    Spacer()
                    if zoom > 1.05 && !dragging {
                        Text("\(zoom.formatted(.number.precision(.fractionLength(1))))×")
                            .font(.caption.bold()).padding(.horizontal, 9).padding(.vertical, 6)
                            .background(.black.opacity(0.68), in: Capsule())
                    }
                }
                Spacer()
                HStack {
                    Text(clock(seconds)).font(.system(size: 18, weight: .bold, design: .monospaced))
                    Spacer()
                    Text(dragging ? "Trascina per cercare" : "\(dayTitle(day))")
                        .font(.caption.bold())
                }
                .padding(10)
                .background(.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 12))
            }
            .padding(10)
            .allowsHitTesting(false)
        }
    }

    private var recordingStage: some View {
        recordingVideo
        .aspectRatio(16/9, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Theme.line))
        .overlay(alignment: .topTrailing) {
            Button { fullscreen = true; Haptics.tap() } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(.black.opacity(0.72), in: Circle())
            }
            .accessibilityLabel("Registrazione a schermo intero")
            .padding(12)
        }
    }

    private var fullscreenPlayer: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.ignoresSafeArea()
                recordingVideo
                    .frame(width: geometry.size.width, height: geometry.size.height)
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        Button { fullscreen = false } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 17, weight: .bold))
                                .frame(width: 42, height: 42)
                                .background(.black.opacity(0.75), in: Circle())
                        }
                        .accessibilityLabel("Chiudi schermo intero")
                        Text(camera?.name ?? "Registrazioni")
                            .font(.subheadline.bold()).lineLimit(1)
                        Spacer(minLength: 0)
                        Button { toggleRecordingAudio() } label: {
                            Image(systemName: audioOn ? "speaker.wave.2.fill" : "speaker.slash.fill")
                                .frame(width: 42, height: 42)
                                .background(.black.opacity(0.75), in: Circle())
                        }
                        .accessibilityLabel(audioOn ? "Disattiva audio" : "Attiva audio")
                    }
                    .padding(12)
                    .background(.black.opacity(0.45))
                    Spacer(minLength: 0)
                    VStack(spacing: 10) {
                        HStack {
                            Text(clock(seconds)).font(.caption.monospacedDigit().bold())
                            Spacer()
                            Menu {
                                ForEach([0.5, 1.0, 2.0, 4.0, 8.0, 16.0], id: \.self) { value in
                                    Button("\(value.formatted())×") {
                                        speed = value
                                        if player.rate > 0 { player.defaultRate = Float(value); player.rate = Float(value) }
                                    }
                                }
                            } label: {
                                Label("\(speed.formatted())×", systemImage: "speedometer")
                                    .font(.caption.bold())
                            }
                        }
                        timelineTrack
                        HStack(spacing: 12) {
                            Spacer(minLength: 0)
                            if !visibleEvents.isEmpty { stepButton(-1) }
                            Button { play(at: max(0, seconds - 10)) } label: {
                                Image(systemName: "gobackward.10").font(.title2)
                            }
                            Button { togglePlayback() } label: {
                                Image(systemName: playing ? "pause.fill" : "play.fill")
                                    .font(.title2.bold()).frame(width: 48, height: 48)
                                    .background(Theme.accent, in: Circle())
                            }
                            Button { play(at: min(86399, seconds + 10)) } label: {
                                Image(systemName: "goforward.10").font(.title2)
                            }
                            if !visibleEvents.isEmpty { stepButton(1) }
                            Spacer(minLength: 0)
                        }
                        .disabled(segments.isEmpty)
                    }
                    .padding(14)
                    .background(.black.opacity(0.78))
                }
                .foregroundStyle(.white)
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(true)
    }

    private var playbackControls: some View {
        VStack(spacing: 13) {
            HStack(spacing: 19) {
                Spacer(minLength: 0)
                transportButton("Indietro 10 secondi", symbol: "gobackward.10") { play(at: max(0, seconds - 10)) }
                Button { togglePlayback() } label: {
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 58, height: 58)
                        .background(Theme.accent, in: Circle())
                        .shadow(color: Theme.accent.opacity(0.35), radius: 12)
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityLabel(playing ? "Pausa" : "Riprendi")
                .disabled(segments.isEmpty)
                transportButton("Avanti 10 secondi", symbol: "goforward.10") { play(at: min(86399, seconds + 10)) }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                Button {
                    toggleRecordingAudio()
                } label: {
                    Label(audioOn ? "Audio attivo" : "Audio spento",
                          systemImage: audioOn ? "speaker.wave.2.fill" : "speaker.slash.fill")
                }
                .accessibilityLabel(audioOn ? "Disattiva audio" : "Attiva audio")
                Spacer()
                Menu {
                    ForEach([0.5, 1.0, 2.0, 4.0, 8.0, 16.0], id: \.self) { value in
                        Button("\(value.formatted())×", systemImage: speed == value ? "checkmark" : "speedometer") {
                            speed = value
                            if player.rate > 0 { player.defaultRate = Float(value); player.rate = Float(value) }
                        }
                    }
                } label: {
                    Label("\(speed.formatted())×", systemImage: "speedometer")
                }
            }
            .font(.caption.bold())
            .buttonStyle(.bordered)
            .tint(Theme.accentSoft)
            HStack(spacing: 8) {
                Text("ZOOM").font(.system(size: 10, weight: .bold)).tracking(1).foregroundStyle(Theme.dim)
                Spacer()
                Button { setZoom(max(1, zoom - 0.5)) } label: { Image(systemName: "minus.magnifyingglass") }
                    .accessibilityLabel("Riduci zoom")
                Text("\(zoom.formatted(.number.precision(.fractionLength(1))))×")
                    .font(.caption.monospacedDigit()).foregroundStyle(Theme.dim).frame(minWidth: 34)
                Button { setZoom(min(6, zoom + 0.5)) } label: { Image(systemName: "plus.magnifyingglass") }
                    .accessibilityLabel("Aumenta zoom")
                Button("Adatta") { setZoom(1) }
            }
            .font(.caption.bold())
            .buttonStyle(.bordered)
            .tint(Theme.accentSoft)
        }
        .padding(14)
        .background(Theme.glass, in: RoundedRectangle(cornerRadius: 18))
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Theme.line))
    }

    private func transportButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Image(systemName: symbol).font(.system(size: 21, weight: .medium))
                .foregroundStyle(.white).frame(width: 48, height: 48)
                .background(Theme.panel2, in: Circle())
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel(title)
        .disabled(segments.isEmpty)
    }

    private func togglePlayback() {
        guard !segments.isEmpty else { return }
        Haptics.tap()
        if seekingPlayback {
            playRequest = UUID()
            player.pause()
            seekingPlayback = false
            playing = false
            return
        }
        if playing { player.pause(); playing = false }
        else { player.play(); player.defaultRate = Float(speed); player.rate = Float(speed); playing = true }
    }

    private func toggleRecordingAudio() {
        audioOn.toggle()
        if audioOn { VisionAudio.activate() }
        player.volume = 1
        player.isMuted = !audioOn
        Haptics.tap()
    }

    private var timelineCard: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                sectionLabel("LINEA DEL TEMPO", symbol: "clock")
                Spacer()
                Menu {
                    ForEach(0..<24, id: \.self) { hour in
                        Button(String(format: "%02d:00", hour)) { play(at: Double(hour * 3600)) }
                    }
                } label: {
                    Label("Vai a ora", systemImage: "clock.arrow.circlepath")
                        .font(.caption.bold()).foregroundStyle(Theme.accentSoft)
                }
                .disabled(segments.isEmpty)
            }
            HStack(alignment: .firstTextBaseline) {
                Text(clock(seconds)).font(.system(size: 29, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white).contentTransition(.numericText())
                Spacer()
                Button("Ultima") {
                    guard let last = segments.last else { return }
                    play(at: max(0, min(86399, last.start + last.dur - dayStart - 5)))
                }
                .font(.caption.bold()).foregroundStyle(Theme.accentSoft)
                .disabled(segments.isEmpty)
            }
            timelineTrack
            HStack {
                Text("00"); Spacer(); Text("06"); Spacer(); Text("12"); Spacer(); Text("18"); Spacer(); Text("24")
            }
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .foregroundStyle(Theme.dim)
            Text("Trascina sulla linea: il video mostra subito l'anteprima dell'ora scelta.")
                .font(.caption2).foregroundStyle(Theme.dim)
            if !recordingEvents.isEmpty {
                HStack(spacing: 12) {
                    legendDot("Persone", color: .orange)
                    legendDot("Animali", color: .green)
                    legendDot("Veicoli", color: .purple)
                }
                .font(.system(size: 10)).foregroundStyle(Theme.dim)
            }
            if !noiseBins.isEmpty {
                legendDot("Picchi audio", color: .yellow)
                    .font(.system(size: 10)).foregroundStyle(Theme.dim)
            }
        }
        .padding(15)
        .background(Theme.glass, in: RoundedRectangle(cornerRadius: 18))
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Theme.line))
    }

    private var timelineTrack: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            Canvas { context, size in
                let start = dayStart
                let track = CGRect(x: 0, y: 15, width: size.width, height: 10)
                context.fill(Path(roundedRect: track, cornerRadius: 5), with: .color(.white.opacity(0.15)))
                var recorded = Path()
                for segment in segments {
                    let left = max(0, min(1, (segment.start - start) / 86400))
                    let right = max(left, min(1, (segment.start + segment.dur - start) / 86400))
                    let rect = CGRect(x: size.width * CGFloat(left), y: 15,
                                      width: max(0, size.width * CGFloat(right - left)), height: 10)
                    recorded.addRect(rect)
                }
                context.fill(recorded, with: .color(Theme.accent))
                for (bin, peak) in noiseBins {
                    let level = max(0, min(1, (peak + 55) / 45))
                    guard level > 0 else { continue }
                    let height = CGFloat(5 + level * 24)
                    let rect = CGRect(x: size.width * CGFloat(bin) / 288, y: 35 - height,
                                      width: max(2, size.width / 288), height: height)
                    context.fill(Path(rect), with: .color(.yellow.opacity(0.35 + level * 0.65)))
                }
                for event in recordingEvents {
                    let position = (event.start / 1000 - start) / 86400
                    guard position >= 0 && position < 1 else { continue }
                    let rect = CGRect(x: max(0, size.width * CGFloat(position) - 2), y: 10, width: 4, height: 20)
                    context.fill(Path(rect), with: .color(eventColor(event.label)))
                }
            }
            .frame(width: width, height: 40)
            .overlay(alignment: .leading) {
                let marker = max(0, min(width - 14, width * CGFloat(seconds / 86400) - 6))
                ZStack {
                    Rectangle().fill(.white).frame(width: 2, height: 29)
                    Circle().fill(.white).frame(width: 14, height: 14)
                }
                .frame(width: 14, height: 40)
                .offset(x: marker)
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard !segments.isEmpty else { return }
                    if !dragging {
                        dragging = true
                        playRequest = UUID()
                        seekingPlayback = false
                        player.pause()
                        playing = false
                    }
                    seconds = max(0, min(86399, Double(value.location.x / width) * 86400))
                    showPreview(seconds)
                }
                .onEnded { _ in
                    guard dragging else { return }
                    dragging = false
                    previewUnavailable = false
                    preview.clear()
                    play(at: seconds)
                })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Linea delle registrazioni")
            .accessibilityValue(clock(seconds))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: play(at: min(86399, seconds + 300))
                case .decrement: play(at: max(0, seconds - 300))
                @unknown default: break
                }
            }
        }
        .frame(height: 40)
    }

    // La fila mantiene la propria posizione mentre il video avanza. Si sposta
    // solo su richiesta, così si può cercare un altro evento durante il replay.
    private func filterEvents(_ kind: String) {
        eventKind = kind
        visibleEvents = kind.isEmpty ? recordingEvents : recordingEvents.filter { $0.label == kind }
        selectedEvent = nil
    }

    private func playEvent(_ index: Int) {
        guard visibleEvents.indices.contains(index) else { return }
        let event = visibleEvents[index]
        let at = event.start / 1000
        guard let segment = segments.first(where: { $0.start <= at && at < $0.start + $0.dur }) else {
            selectedEvent = index
            unavailableEvent = true
            return
        }
        let from = at - 5
        let hasLead = segments.contains { $0.start <= from && from < $0.start + $0.dur }
        armedJump = nil
        eventRetryTask?.cancel()
        Haptics.tap()
        play(at: max(0, (hasLead ? from : segment.start) - dayStart))
        selectedEvent = index
    }

    private func stepEvent(_ direction: Int) {
        guard !visibleEvents.isEmpty else { return }
        if let index = selectedEvent {
            playEvent(index + direction)
        } else {
            let time = (dayStart + seconds) * 1000
            let candidate = direction < 0
                ? visibleEvents.lastIndex { $0.start <= time } ?? 0
                : visibleEvents.firstIndex { $0.start >= time } ?? visibleEvents.count - 1
            playEvent(candidate)
        }
    }

    private func stepButton(_ direction: Int) -> some View {
        let enabled = !visibleEvents.isEmpty && !segments.isEmpty &&
            (selectedEvent.map { visibleEvents.indices.contains($0 + direction) } ?? true)
        return Button { stepEvent(direction) } label: {
            Image(systemName: direction < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Theme.accentSoft)
                .frame(width: 44, height: 42)
                .background(Theme.accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 12))
        }
        .accessibilityLabel(direction < 0 ? "Rilevamento precedente" : "Rilevamento successivo")
        .disabled(!enabled).opacity(enabled ? 1 : 0.35)
    }

    private var detectionMenu: some View {
        Menu {
            ForEach(["", "persona", "veicolo", "animale"], id: \.self) { kind in
                Button {
                    filterEvents(kind)
                } label: {
                    Label(kind.isEmpty ? "Tutti" : kind.capitalized,
                          systemImage: kind == eventKind ? "checkmark" : (kind.isEmpty ? "square.grid.2x2" : eventSymbol(kind)))
                }
            }
            Divider()
            Button("Primo evento") { playEvent(0) }.disabled(visibleEvents.isEmpty)
            Button("Ultimo evento") { playEvent(visibleEvents.count - 1) }.disabled(visibleEvents.isEmpty)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "line.3.horizontal.decrease.circle")
                Text(eventKind.isEmpty ? "Rilevamenti" : eventKind.capitalized)
            }
            .font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.76)
            .foregroundStyle(Theme.accentSoft).frame(minHeight: 40)
        }
        .accessibilityLabel("Filtra rilevamenti, " + (eventKind.isEmpty ? "tutti" : eventKind))
    }

    private func detectionTile(_ index: Int, _ event: NvrEvent, _ start: Double) -> some View {
        let selected = selectedEvent == index
        let color = eventColor(event.label)
        let time = clock(event.start / 1000 - start)
        let score = event.score > 0 ? "\(Int((event.score * 100).rounded()))%" : ""
        let duration = Int(max(0, ((event.end ?? event.start) - event.start) / 1000).rounded())
        let length = duration > 0 ? (duration < 60 ? "\(duration) s" : "\(duration / 60)m \(duration % 60)s") : ""
        return Button { playEvent(index) } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Image(systemName: eventSymbol(event.label)).foregroundStyle(color)
                    Text(event.label.capitalized).foregroundStyle(.white)
                    Spacer(minLength: 0)
                    Image(systemName: selected ? "checkmark.circle.fill" : "play.fill")
                        .foregroundStyle(selected ? Theme.accentSoft : Theme.dim)
                }.font(.system(size: 12, weight: .semibold))
                Text(time).font(.system(size: 17, weight: .bold, design: .monospaced))
                    .foregroundStyle(selected ? Theme.accentSoft : .white)
                HStack { Text(length); Spacer(minLength: 1); Text(score) }
                    .font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.dim)
            }
            .lineLimit(1).minimumScaleFactor(0.85)
            .padding(.horizontal, 10).frame(width: 132, height: 78)
            .background(selected ? Theme.accent.opacity(0.14) : Theme.panel2, in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).stroke(selected ? Theme.accentSoft : Theme.line))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(event.label) alle \(time), \(length) \(score)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var eventsCard: some View {
        let start = dayStart
        let items = visibleEvents
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                detectionMenu
                Text(selectedEvent.map { "\($0 + 1)/\(visibleEvents.count)" } ?? "\(visibleEvents.count)")
                    .font(.caption.monospacedDigit().bold()).foregroundStyle(Theme.dim)
                    .minimumScaleFactor(0.7).lineLimit(1)
                Spacer(minLength: 0)
                stepButton(-1)
                stepButton(1)
            }
            if visibleEvents.isEmpty {
                Text(eventKind.isEmpty ? "Nessun rilevamento in questa giornata." : "Nessun evento per questo filtro.")
                    .font(.caption).foregroundStyle(Theme.dim)
            } else {
                ScrollViewReader { reader in
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 9) {
                            ForEach(items.indices, id: \.self) { index in
                                detectionTile(index, items[index], start).id(index)
                            }
                        }.padding(.horizontal, 1)
                    }
                    .defaultScrollAnchor(.trailing)
                    .frame(height: 82)
                    .onChange(of: selectedEvent) { _, value in
                        if let value {
                            withAnimation(.easeOut(duration: 0.18)) { reader.scrollTo(value, anchor: .center) }
                        }
                    }
                }
                .id(eventKind)
            }
        }
        .alert("Video non disponibile a quest’ora", isPresented: $unavailableEvent) {
            Button("OK", role: .cancel) {}
        }
    }

    private func sectionLabel(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(.system(size: 10, weight: .bold)).tracking(1.2)
            .foregroundStyle(Theme.accentSoft)
    }

    private func legendDot(_ title: String, color: Color) -> some View {
        HStack(spacing: 4) { Circle().fill(color).frame(width: 7, height: 7); Text(title) }
    }

    private func eventColor(_ label: String) -> Color {
        switch label {
        case "persona": return .orange
        case "animale": return .green
        case "veicolo": return .purple
        default: return .gray
        }
    }

    private func eventSymbol(_ label: String) -> String {
        switch label {
        case "persona": return "person.fill"
        case "animale": return "pawprint.fill"
        case "veicolo": return "car.fill"
        default: return "waveform"
        }
    }

    private func dayTitle(_ value: String) -> String {
        guard !value.isEmpty else { return "Giorno" }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        guard let date = formatter.date(from: value) else { return value }
        if Calendar.current.isDateInToday(date) { return "Oggi" }
        if Calendar.current.isDateInYesterday(date) { return "Ieri" }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }

    private func clock(_ value: Double) -> String {
        let s = max(0, min(86399, Int(value.isFinite ? value : 0)))
        return String(format: "%02d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
    }

    private func setZoom(_ value: Double) {
        zoom = value
        zoomRequest += 1
    }

    private func selectDay(_ value: String) {
        guard value != day else { return }
        Haptics.tap()
        day = value
        Task { await loadSegments() }
    }

    private func applyPendingJump() {
        guard let jump = store.pendingJump else { return }
        store.pendingJump = nil
        guard store.allCameras.contains(where: { $0.id == jump.cameraId }) else { return }
        armedJump = jump
        eventRetryUntil = Date().addingTimeInterval(90)
        if cameraId != jump.cameraId {
            cameraId = jump.cameraId
            if day != jump.day { day = jump.day }
        } else if day != jump.day {
            day = jump.day
            Task { await loadSegments() }
        } else if !segments.isEmpty {
            seekToArmedJump()
        }
    }

    private func seekToArmedJump() {
        guard let jump = armedJump else { return }
        let target = dayStart + jump.at
        guard let segment = segments.first(where: {
            $0.start <= target + 5 && target + 5 < $0.start + $0.dur
        }) else {
            error = "Il video dell’evento è in preparazione…"
            scheduleEventRetry()
            return
        }
        armedJump = nil
        eventRetryTask?.cancel()
        error = ""
        play(at: max(0, min(86399, max(target, segment.start) - dayStart)))
    }

    private func scheduleEventRetry() {
        eventRetryTask?.cancel()
        guard armedJump != nil else { return }
        guard Date() < eventRetryUntil else {
            armedJump = nil
            error = "La registrazione dell’evento non è ancora disponibile. Riprova tra poco."
            return
        }
        eventRetryTask = Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled, armedJump != nil else { return }
            if day.isEmpty { await loadDays() }
            else { await loadSegments() }
        }
    }

    private func segment(at value: Double) -> NvrSegment? {
        let target = dayStart + value
        return segments.first { $0.start <= target && target < $0.start + $0.dur }
            ?? segments.first { $0.start > target } ?? segments.last
    }

    private func play(at value: Double) {
        guard let segment = segment(at: value) else { return }
        selectedEvent = nil
        let offset = max(0, min(segment.dur - 0.1, dayStart + value - segment.start))
        seconds = max(0, min(86399, segment.start - dayStart + offset))
        playSegment(segment, offset: offset)
    }

    private func playSegment(_ segment: NvrSegment, offset: Double) {
        guard let url = store.endpoint(segment.url) else { return }
        let request = UUID()
        playRequest = request
        player.pause()
        player.currentItem?.cancelPendingSeeks()
        if activeName != segment.name || player.currentItem == nil {
            activeName = segment.name
            let item = AVPlayerItem(url: url)
            item.preferredForwardBufferDuration = 2
            hasSegmentAudio = nil
            player.removeAllItems()
            player.insert(item, after: nil)
            // Precarica il clip seguente nello stesso AVQueuePlayer: il passaggio
            // automatico mantiene il fotogramma invece di azzerare il layer video.
            if let index = segments.firstIndex(where: { $0.name == segment.name }) {
                enqueue(from: index + 1, after: item)
            }
            Task { @MainActor in
                guard let tracks = try? await item.asset.loadTracks(withMediaType: .audio) else { return }
                var present = false
                for track in tracks {
                    guard let range = try? await track.load(.timeRange) else { return }
                    if range.duration.seconds > 0 { present = true; break }
                }
                if player.currentItem === item { hasSegmentAudio = present }
            }
        }
        if audioOn { VisionAudio.activate() }
        player.volume = 1
        player.isMuted = !audioOn
        playing = false
        seekingPlayback = true
        let tolerance = CMTime(seconds: 0.25, preferredTimescale: 600)
        player.seek(to: CMTime(seconds: offset, preferredTimescale: 600),
                    toleranceBefore: tolerance, toleranceAfter: tolerance) { finished in
            DispatchQueue.main.async {
                guard playRequest == request else { return }
                seekingPlayback = false
                guard finished else { return }
                player.defaultRate = Float(speed)   // la velocità resta anche al passaggio al pezzo successivo
                player.playImmediately(atRate: Float(speed))
                playing = true
            }
        }
    }

    /// Mette in coda il pezzo [from] (se c'è e non è già in coda) dopo [after].
    private func enqueue(from index: Int, after: AVPlayerItem?) {
        guard index < segments.count, let url = store.endpoint(segments[index].url) else { return }
        if player.items().contains(where: { ($0.asset as? AVURLAsset)?.url == url }) { return }
        let item = AVPlayerItem(url: url)
        item.preferredForwardBufferDuration = 2
        if player.canInsert(item, after: after) { player.insert(item, after: after) }
    }

    private func showPreview(_ value: Double) {
        let target = dayStart + value
        guard let segment = segments.first(where: { $0.start <= target && target < $0.start + $0.dur }) else {
            previewUnavailable = true
            if preview.player.currentItem != nil { preview.clear() }
            return
        }
        previewUnavailable = false
        guard let url = store.endpoint(segment.url) else { return }
        let offset = max(0, min(segment.dur - 0.1, dayStart + value - segment.start))
        preview.request(name: segment.name, url: url, offset: offset)
    }

    private func loadDays() async {
        guard let camera else { return }
        player.removeAllItems()
        let selectedCamera = camera.id
        let requestID = UUID()
        loadRequest = requestID
        loadingSegments = true
        hasSegmentAudio = nil
        segments = []
        recordingEvents = []
        filterEvents("")
        unavailableEvent = false
        noiseBins = [:]
        playRequest = UUID()
        player.pause()
        preview.clear()
        playing = false
        seekingPlayback = false
        do {
            let loaded = try await store.days(for: camera)
            guard cameraId == selectedCamera && loadRequest == requestID else { return }
            days = loaded
            let waitingForDay = armedJump.map { jump in !days.contains(where: { $0.day == jump.day }) } ?? false
            if waitingForDay {
                error = "Il video dell’evento è in preparazione…"
                loadingSegments = false
                scheduleEventRetry()
                return
            }
            if !days.contains(where: { $0.day == day }) { day = days.first?.day ?? "" }
            if day.isEmpty {
                segments = []
                recordingEvents = []
                player.pause()
                player.removeAllItems()
                error = ""
                loadingSegments = false
                return
            }
            await loadSegments()
        } catch {
            guard loadRequest == requestID else { return }
            self.error = error.localizedDescription
            loadingSegments = false
        }
    }

    private func loadSegments() async {
        guard let camera, !day.isEmpty else { return }
        let selectedCamera = camera.id, selectedDay = day
        let requestID = UUID()
        loadRequest = requestID
        loadingSegments = true
        hasSegmentAudio = nil
        playRequest = UUID()
        player.pause()
        preview.clear()
        playing = false
        seekingPlayback = false
        previewUnavailable = false
        segments = []
        recordingEvents = []
        filterEvents("")
        unavailableEvent = false
        noiseBins = [:]
        setZoom(1)
        player.removeAllItems()
        do {
            let loaded = try await store.segments(for: camera, day: selectedDay)
            guard loadRequest == requestID, cameraId == selectedCamera && day == selectedDay else { return }
            segments = loaded.filter { $0.live != true && $0.dur > 0 }.sorted { $0.start < $1.start }
            activeName = ""
            if armedJump != nil { seekToArmedJump() }
            else if let first = segments.first { play(at: max(0, first.start - dayStart)) }
            else { seconds = 0 }
            if armedJump == nil { error = "" }
            loadingSegments = false
            let dayStartMs = dayStart * 1000
            let loadedEvents = ((try? await store.events(for: camera, day: selectedDay)) ?? [])
                .filter { $0.cam == camera.id && $0.start >= dayStartMs && $0.start < dayStartMs + 86400000 }
                .sorted { $0.start == $1.start ? $0.id < $1.id : $0.start < $1.start }
            guard loadRequest == requestID, cameraId == selectedCamera && day == selectedDay else { return }
            recordingEvents = loadedEvents
            filterEvents("")
            Task {
                let levels = (try? await store.noise(for: camera, day: selectedDay)) ?? []
                guard loadRequest == requestID, cameraId == selectedCamera && day == selectedDay else { return }
                var bins: [Int: Double] = [:]
                for level in levels {
                    let bin = Int(max(0, min(86399, level.start - dayStart)) / 300)
                    bins[bin] = max(bins[bin] ?? -100, level.peakDB)
                }
                noiseBins = bins
            }
        } catch {
            guard loadRequest == requestID else { return }
            self.error = error.localizedDescription
            loadingSegments = false
        }
    }
}
