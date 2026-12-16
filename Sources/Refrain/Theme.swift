import SwiftUI

/// Charte Robōtariis : noir, blanc, un seul accent orange, Menlo partout.
enum Theme {
    static let bg = Color(hex: 0x0A0A0A)
    static let ink = Color(hex: 0xF2F2F2)
    static let accent = Color(hex: 0xF97316)
    static let line = Color(hex: 0x2E2E2E)
    static let panel = Color(hex: 0x111111)
    static let muted = Color(hex: 0xF2F2F2).opacity(0.6)

    static func mono(_ size: CGFloat = 12, _ weight: Font.Weight = .regular) -> Font {
        .custom("Menlo", size: size).weight(weight)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

struct Rule: View {
    var body: some View { Rectangle().fill(Theme.line).frame(height: 1) }
}

struct FlatButton: ButtonStyle {
    var active = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.mono(11, .bold))
            .padding(.horizontal, 10).padding(.vertical, 6)
            .foregroundColor(active ? Theme.bg : Theme.ink)
            .background(active ? Theme.accent : (configuration.isPressed ? Theme.line : Theme.panel))
            .overlay(Rectangle().stroke(active ? Theme.accent : Theme.line, lineWidth: 1))
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.4)
    }
}
