import SwiftUI
import UIKit

// Sistema di grafica condiviso da tutte le schermate EAC Vision.

enum Theme {
    // Colori del sito EAC (eactechnologies.it).
    static let accent = Color(red: 26/255, green: 166/255, blue: 215/255)       // #1AA6D7
    static let accentSoft = Color(red: 45/255, green: 212/255, blue: 255/255)   // #2DD4FF
    static let bgTop = Color(red: 5/255, green: 11/255, blue: 20/255)           // #050B14
    static let bgBottom = Color(red: 11/255, green: 24/255, blue: 40/255)       // #0B1828
    static let panel = Color(red: 11/255, green: 24/255, blue: 40/255)          // #0B1828
    static let panel2 = Color(red: 16/255, green: 34/255, blue: 58/255)         // #10223A
    static let dim = Color(red: 138/255, green: 163/255, blue: 186/255)         // #8AA3BA
    static let line = Color(red: 42/255, green: 74/255, blue: 106/255).opacity(0.6) // #2A4A6A

    static var background: LinearGradient {
        LinearGradient(colors: [bgTop, bgBottom], startPoint: .top, endPoint: .bottom)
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
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(selected ? Color.white : Theme.dim)
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(selected ? Theme.accent.opacity(0.3) : Theme.panel2,
                        in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).stroke(selected ? Theme.accent : Theme.line))
    }
}

struct SectionCard<Content: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: symbol)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Theme.accent)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18))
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
