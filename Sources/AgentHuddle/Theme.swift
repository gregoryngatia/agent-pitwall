import SwiftUI

enum Theme {
    static let avatars: [Color] = [
        Color(red: 0.36, green: 0.55, blue: 0.98), Color(red: 0.30, green: 0.78, blue: 0.55),
        Color(red: 0.93, green: 0.45, blue: 0.40), Color(red: 0.70, green: 0.50, blue: 0.95),
        Color(red: 0.25, green: 0.75, blue: 0.85), Color(red: 0.95, green: 0.60, blue: 0.30),
    ]
    static let accent = Color(red: 1.0, green: 0.80, blue: 0.20)
    static let dim = Color.white.opacity(0.72)   // >= 4.5:1 on card and raised backgrounds
    static let card = Color(white: 0.11)
    static let raised = Color(white: 1, opacity: 0.07)
    static let title = Font.system(size: 13, weight: .semibold)
    static let body = Font.system(size: 11)
    static let mono = Font.system(size: 11, design: .monospaced)
}

/// Small text button used by the cards.
struct PillButton: View {
    let label: String
    var prominent = false
    let help: String
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    var body: some View {
        Button(action: action) {
            Text(label).font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 10).padding(.vertical, 4)
                .foregroundColor(prominent ? .black : .white)
                .background(RoundedRectangle(cornerRadius: 6).fill(prominent ? Theme.accent : Theme.raised))
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
        .accessibilityLabel(help)
        .help(help)
    }
}

struct IconButton: View {
    let symbol: String
    let label: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                .foregroundColor(Theme.dim).frame(width: 20, height: 20).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
    }
}
