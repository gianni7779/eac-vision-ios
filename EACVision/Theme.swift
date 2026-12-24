import SwiftUI
import UIKit

// Sistema di grafica condiviso da tutte le schermate EAC Vision.

enum Theme {
    static let accent = Color(red: 0.06, green: 0.816, blue: 0.91)
    static let accentSoft = Color(red: 0.52, green: 0.93, blue: 0.98)
    static let bgTop = Color(red: 0.02, green: 0.18, blue: 0.25)
    static let bgBottom = Color(red: 0.027, green: 0.098, blue: 0.173)
    static let panel = Color(red: 0.05, green: 0.13, blue: 0.205).opacity(0.86)
    static let panel2 = Color(red: 0.145, green: 0.235, blue: 0.33).opacity(0.78)
    static let dim = Color(red: 0.745, green: 0.827, blue: 0.898)
    static let line = Color.white.opacity(0.19)
    static let glass = LinearGradient(colors: [.white.opacity(0.15), .white.opacity(0.045)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing)
    static var background: some View {
        ZStack {
            LinearGradient(colors: [bgTop, bgBottom, bgTop], startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [Color(red: 0.15, green: 0.54, blue: 0.62), .clear],
                           center: .topLeading, startRadius: 0, endRadius: 340)
            RadialGradient(colors: [Color(red: 0.16, green: 0.36, blue: 0.60).opacity(0.86), .clear],
                           center: UnitPoint(x: 1.05, y: 0.34), startRadius: 0, endRadius: 300)
            RadialGradient(colors: [Color(red: 0.02, green: 0.46, blue: 0.49), .clear],
                           center: .bottomTrailing, startRadius: 0, endRadius: 350)
        }.allowsHitTesting(false)
    }
}

struct OceanHeading: View {
    let category: String
    let title: String
    let symbol: String
    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: symbol).font(.system(size: 19, weight: .semibold))
                .foregroundStyle(Theme.accentSoft).frame(width: 42, height: 42)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.line))
            VStack(alignment: .leading, spacing: 2) {
                Text(category.uppercased()).font(.system(size: 10, weight: .bold)).tracking(1.6)
                    .foregroundStyle(Theme.accentSoft).lineLimit(1)
                Text(title).font(.system(size: 23, weight: .bold)).lineLimit(1).minimumScaleFactor(0.72)
            }
        }.accessibilityElement(children: .combine)
    }
}

enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
}

struct PressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct Chip: View {
    let title: String
    let symbol: String
    var selected = false
    var action: (() -> Void)?

    var body: some View {
        if let action {
            Button { Haptics.tap(); action() } label: { label }
                .buttonStyle(.plain)
        } else {
            label
        }
    }

    private var label: some View {
        Label(title, systemImage: symbol)
            .font(.system(size: 13, weight: .semibold)).lineLimit(1)
            .foregroundStyle(selected ? Theme.bgBottom : Color.white)
            .padding(.horizontal, 13).frame(minHeight: 42)
            .background(selected ? Theme.accent : Theme.panel, in: Capsule())
            .overlay(Capsule().stroke(selected ? Theme.accentSoft : Theme.line))
    }
}

struct SectionCard<Content: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: symbol)
                .font(.system(size: 12, weight: .bold)).tracking(0.7)
                .foregroundStyle(Theme.accentSoft)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14).padding(.vertical, 12)
                .background(Theme.glass)
                .padding(.horizontal, -14).padding(.top, -14)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18))
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Theme.line))
    }
}

struct ShareItem: Identifiable {
    let id = UUID()
    let image: UIImage
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
