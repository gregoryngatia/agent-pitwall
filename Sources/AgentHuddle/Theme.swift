import SwiftUI
import HuddleCore

enum Theme {
    static let avatars: [Color] = [
        Color(red: 0.36, green: 0.55, blue: 0.98), Color(red: 0.30, green: 0.78, blue: 0.55),
        Color(red: 0.93, green: 0.45, blue: 0.40), Color(red: 0.70, green: 0.50, blue: 0.95),
        Color(red: 0.25, green: 0.75, blue: 0.85), Color(red: 0.95, green: 0.60, blue: 0.30),
    ]
    static let accent = Color(red: 1.0, green: 0.80, blue: 0.20)
    static let attention = Color(red: 1.0, green: 0.72, blue: 0.22)   // amber: things that need the user
    static let working = Color(red: 0.36, green: 0.78, blue: 0.98)
    static let idleDot = Color(white: 0.6)
    static let dim = Color.white.opacity(0.72)   // >= 4.5:1 on card and raised backgrounds
    static let card = Color(white: 0.11)
    static let raised = Color(white: 1, opacity: 0.07)
    static let rowFill = Color.white.opacity(0.06)
    static let rowFillHover = Color.white.opacity(0.10)
    static let hairline = Color.white.opacity(0.12)
    static let inset = Color.black.opacity(0.35)
    static let title = Font.system(size: 13, weight: .semibold)
    static let body = Font.system(size: 11)
    static let caption = Font.system(size: 10)
    static let mono = Font.system(size: 11, design: .monospaced)

    static let cardRadius: CGFloat = 18
    static let rowRadius: CGFloat = 12
    static let insetRadius: CGFloat = 8

    static func statusColor(_ s: Status) -> Color {
        switch s {
        case .working: working
        case .needsPermission, .asking: attention
        case .idle: idleDot
        case .ended: Color(white: 0.35)
        }
    }
}

/// The card backdrop: a dark base tint (legible on any wallpaper) under glass on macOS 26+, or a material before that.
struct GlassCard: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
        content
            .background { backdrop(shape) }
            .overlay(shape.strokeBorder(Theme.hairline, lineWidth: 0.5))
            .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
    }

    @ViewBuilder private func backdrop(_ shape: RoundedRectangle) -> some View {
        if reduceTransparency {
            shape.fill(Theme.card)
        } else if #available(macOS 26.0, *) {
            shape.fill(Theme.card.opacity(0.55)).glassEffect(.regular, in: shape)
        } else {
            shape.fill(.ultraThinMaterial).overlay(shape.fill(Theme.card.opacity(0.55)))
        }
    }
}

/// Row-style surface: 12 pt radius, soft fill, optional amber tint and border (gently pulsing unless Reduce Motion).
struct RowSurface: ViewModifier {
    var hovered = false
    var attention = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content.background { if attention && !reduceMotion {
            TimelineView(.animation(minimumInterval: 1.0 / 20)) { ctx in
                surface(pulse: 0.5 + 0.5 * sin(ctx.date.timeIntervalSinceReferenceDate * 2 * .pi / 2.4))
            }
        } else { surface(pulse: 0.5) } }
    }
    private func surface(pulse: Double) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous)
        return shape.fill(attention ? Theme.attention.opacity(0.10 + 0.05 * pulse) : (hovered ? Theme.rowFillHover : Theme.rowFill))
            .overlay(shape.strokeBorder(attention ? Theme.attention.opacity(0.30 + 0.25 * pulse) : Color.clear, lineWidth: 1))
    }
}

/// Thin rounded progress bar.
struct SlimProgress: View {
    let value: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12))
                Capsule().fill(Theme.accent).frame(width: g.size.width * min(1, max(0, value)))
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

extension View {
    func glassCard() -> some View { modifier(GlassCard()) }
    func rowSurface(hovered: Bool = false, attention: Bool = false) -> some View { modifier(RowSurface(hovered: hovered, attention: attention)) }
}

/// Text button used by the cards: prominent = filled accent, plain = neutral bordered, quiet = text only.
struct PillButton: View {
    enum Kind { case prominent, plain, quiet }
    let label: String
    var prominent = false
    var quiet = false
    let help: String
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    private var kind: Kind { prominent ? .prominent : (quiet ? .quiet : .plain) }
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Button(action: action) {
            Text(label).font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 12).padding(.vertical, 5)
                .foregroundColor(kind == .prominent ? .black : (kind == .quiet ? Theme.dim : .white))
                .background(shape.fill(kind == .prominent ? Theme.accent : Color.clear))
                .overlay(shape.strokeBorder(kind == .plain ? Color.white.opacity(0.28) : Color.clear, lineWidth: 1))
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
        .accessibilityLabel(help)
        .help(help)
    }
}

/// Per-button hover state (no @State here).
final class HoverFlag: ObservableObject { @Published var on = false }

/// Icon button with a 28 pt hit area and a subtle hover highlight.
struct IconButton: View {
    let symbol: String
    let label: String
    let action: () -> Void
    @StateObject private var hover = HoverFlag()
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                .foregroundColor(hover.on ? .white : Theme.dim).frame(width: 28, height: 28)
                .background(Circle().fill(hover.on ? Color.white.opacity(0.12) : Color.clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.on = $0 }
        .accessibilityLabel(label)
        .help(label)
    }
}
