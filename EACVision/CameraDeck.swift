import SwiftUI
import UIKit

/// Only reuse the images already downloaded for the home screen and the video transition.
@MainActor
enum CameraThumbs {
    private final class Entry {
        let photo: UIImage
        let date = Date()
        init(_ photo: UIImage) { self.photo = photo }
    }
    private static let memory: NSCache<NSURL, Entry> = {
        let c = NSCache<NSURL, Entry>()
        c.countLimit = 12
        c.totalCostLimit = 14 * 1024 * 1024
        return c
    }()
    static func remember(_ photo: UIImage, _ url: URL?) {
        guard let url, let cg = photo.cgImage, cg.width <= 1024 else { return }
        memory.setObject(Entry(photo), forKey: url as NSURL, cost: cg.height * cg.bytesPerRow)
    }
    static func image(_ url: URL?, maxAge: Double = 60) -> UIImage? {
        guard let url, let item = memory.object(forKey: url as NSURL),
              Date().timeIntervalSince(item.date) < maxAge else { return nil }
        return item.photo
    }
}

struct CameraRibbon: View {
    @EnvironmentObject private var store: NvrStore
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
                if let image = CameraThumbs.image(url), !cam.declaredOffline {
                    Image(uiImage: image).resizable().scaledToFit()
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
                Image(systemName: icon).font(.system(size: 20, weight: .medium))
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
