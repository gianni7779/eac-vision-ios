import SwiftUI
import UIKit

import ImageIO

// Decode off the main actor. Full resolution photos are kept only for saving and sharing.
func decodePreview(_ data: Data, width: Int = 640) async -> UIImage? {
    guard !Task.isCancelled, data.count < 8 * 1024 * 1024,
          let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceThumbnailMaxPixelSize: width]
    guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) else { return nil }
    return UIImage(cgImage: cg)
}

// Limit memory by number of small images. A failed refresh never erases a valid thumbnail.
@MainActor
enum CameraThumbs {
    private static var frames: [URL: (UIImage, Date)] = [:]
    static func remember(_ photo: UIImage, _ url: URL?) {
        guard let url else { return }
        frames[url] = (photo, Date())
        if frames.count > 16, let oldest = frames.min(by: { $0.value.1 < $1.value.1 })?.key {
            frames.removeValue(forKey: oldest)
        }
    }
    static func image(_ url: URL?, maxAge: Double = .infinity) -> UIImage? {
        guard let url, let entry = frames[url], Date().timeIntervalSince(entry.1) < maxAge else { return nil }
        return entry.0
    }

    static let beacon: UIImage = {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 26, height: 26))
        let image = renderer.image { context in
            let pen = context.cgContext
            pen.setStrokeColor(UIColor.black.cgColor)
            pen.setLineWidth(2.1)
            pen.setLineCap(.round)
            pen.setLineJoin(.round)
            pen.move(to: CGPoint(x: 6, y: 19))
            pen.addLine(to: CGPoint(x: 6.7, y: 13))
            pen.addCurve(to: CGPoint(x: 19.3, y: 13), control1: CGPoint(x: 7.3, y: 5.2), control2: CGPoint(x: 18.7, y: 5.2))
            pen.addLine(to: CGPoint(x: 20, y: 19))
            pen.strokePath()
            for (a,b,c,d) in [(13,1,13,4),(3,5,5,7),(23,5,21,7),(1,13,3,13),(23,13,25,13),(10,15,11,12)] {
                pen.move(to: CGPoint(x: a, y: b)); pen.addLine(to: CGPoint(x: c, y: d))
            }
            pen.strokePath()
            pen.addPath(UIBezierPath(roundedRect: CGRect(x: 4, y: 19, width: 18, height: 4), cornerRadius: 2).cgPath)
            pen.strokePath()
        }
        return image.withRenderingMode(.alwaysTemplate)
    }()
}

struct CameraRibbon: View {
    @EnvironmentObject private var store: NvrStore
    @Environment(\.scenePhase) private var phase
    @State private var displayed: [URL: UIImage] = [:]
    @State private var stale: Set<URL> = []
    let playing: Bool
    let current: String
    let choose: (String) -> Void
    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Array(store.cameras.enumerated()), id: \.element.id) { index, cam in
                        Button { choose(cam.id) } label: { card(cam, index + 1) }
                            .buttonStyle(PressableButtonStyle())
                            .accessibilityLabel(cam.name)
                            .accessibilityAddTraits(cam.id == current ? .isSelected : [])
                            .id(cam.id)
                    }
                }.padding(.horizontal, 16).padding(.vertical, 3)
            }
            .onAppear { reader.scrollTo(current, anchor: .center) }
            .task(id: phase == .active && playing ? current : nil) {
                guard phase == .active && playing else { return }
                // One request at a time, only while the strip is visible and HD is running.
                while !Task.isCancelled {
                    for cam in store.cameras.prefix(16) {
                        guard !Task.isCancelled else { return }
                        let query = [URLQueryItem(name: "cam", value: cam.id)]
                        guard !cam.declaredOffline, let key = store.endpoint("/eacnvr/preview.jpg", query: query) else { continue }
                        if let recent = CameraThumbs.image(key, maxAge: 15) {
                            if displayed[key] !== recent { displayed[key] = recent }
                            stale.remove(key)
                            continue
                        }
                        let normal = store.endpoint("/eacnvr/snapshot", query: query + [URLQueryItem(name: "quick", value: "1")])
                        let endpoints: [URL?] = store.baseURL?.port == 8766 ? [normal] : [key, normal]
                        var loaded = false
                        for case let url? in endpoints {
                            do {
                                try Task.checkCancellation()
                                var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 2.5)
                                req.networkServiceType = .background
                                let (data, response) = try await URLSession.shared.data(for: req)
                                if (response as? HTTPURLResponse)?.statusCode == 200,
                                   let picture = await decodePreview(data, width: 320) {
                                    try Task.checkCancellation()
                                    CameraThumbs.remember(picture, key)
                                    displayed[key] = picture
                                    stale.remove(key)
                                    loaded = true
                                    break
                                }
                            } catch { if Task.isCancelled { return } }
                        }
                        if !loaded { stale.insert(key) }
                        do { try await Task.sleep(nanoseconds: 360_000_000) } catch { return }
                    }
                    do { try await Task.sleep(nanoseconds: 16_000_000_000) } catch { return }
                }
            }
            .onChange(of: current) { _, value in
                withAnimation(.easeOut(duration: 0.21)) { reader.scrollTo(value, anchor: .center) }
            }
        }
    }

    private func card(_ cam: NvrCamera, _ n: Int) -> some View {
        let active = cam.id == current
        let url = store.endpoint("/eacnvr/preview.jpg", query: [URLQueryItem(name: "cam", value: cam.id)])
        return VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                Theme.panel2
                if let url, let image = displayed[url] ?? CameraThumbs.image(url) {
                    Image(uiImage: image).resizable().scaledToFit()
                        .overlay(alignment: .bottomTrailing) {
                            if cam.declaredOffline || stale.contains(url) {
                                Image(systemName: cam.declaredOffline ? "video.slash.fill" : "clock.arrow.circlepath")
                                    .font(.caption2).padding(5).background(.black.opacity(0.7), in: Circle()).padding(4)
                                    .accessibilityLabel("Ultima immagine disponibile")
                            }
                        }
                } else {
                    Image(systemName: cam.declaredOffline ? "video.slash" : "video")
                        .foregroundStyle(Theme.dim).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                Text(String(format: "%02d", n)).font(.system(size: 10, weight: .bold, design: .rounded))
                    .monospacedDigit().foregroundStyle(active ? Theme.bgBottom : Color.white)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(active ? Theme.accentSoft : Color.black.opacity(0.65), in: Capsule())
                    .padding(5)
            }
            .frame(width: 112, height: 63).clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(active ? Theme.accentSoft : Theme.line, lineWidth: active ? 2 : 1))
            Text(cam.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                .foregroundStyle(active ? Theme.accentSoft : Theme.dim)
                .frame(width: 112, alignment: .leading)
        }
    }
}

struct LiveTool: View {
    let name: String
    let icon: String
    var active = false
    var tint = Theme.accentSoft
    let action: () -> Void
    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            VStack(spacing: 7) {
                Group {
                    if icon == "eac.siren" { Image(uiImage: CameraThumbs.beacon).renderingMode(.template) }
                    else { Image(systemName: icon) }
                }.font(.system(size: 20, weight: .medium))
                    .foregroundStyle(active ? Theme.bgBottom : Color.white)
                    .frame(width: 50, height: 50)
                    .background(active ? tint : Color.white.opacity(0.09), in: Circle())
                    .overlay(Circle().strokeBorder(active ? tint : Theme.line))
                Text(name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    .minimumScaleFactor(0.75).foregroundStyle(active ? tint : Theme.dim)
            }.frame(maxWidth: .infinity).contentShape(Rectangle())
        }.buttonStyle(PressableButtonStyle())
    }
}

struct DeckLabel: View {
    let title: String
    let subtitle: String
    let icon: String
    var primary = false
    var active = false
    var body: some View {
        let fill = active ? [Color.mint, Color.green] : [Theme.accentSoft, Theme.accent]
        HStack(spacing: 9) {
            Image(systemName: icon).font(.system(size: 21, weight: .semibold))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 16, weight: .bold)).lineLimit(1).minimumScaleFactor(0.75)
                Text(subtitle).font(.system(size: 11, weight: .medium)).lineLimit(1)
                    .minimumScaleFactor(0.7).opacity(0.84)
            }
        }
        .frame(maxWidth: .infinity).padding(.horizontal, 7).frame(height: 72)
        .foregroundStyle(primary ? Theme.bgBottom : Color.white)
        .background {
            if primary { LinearGradient(colors: fill, startPoint: .topLeading, endPoint: .bottomTrailing) }
            else { Theme.glass }
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.line))
        .contentShape(RoundedRectangle(cornerRadius: 20))
    }
}
