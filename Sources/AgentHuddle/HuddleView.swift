import SwiftUI
import HuddleCore

/// All view state (no @State: its macro plugin is missing without Xcode).
@MainActor
final class UIState: ObservableObject {
    @Published var error: String?          // server bind error, shown under the header
    @Published var collapsed = HuddleServer.envDebug && ProcessInfo.processInfo.environment["HUDDLE_START_COLLAPSED"] == "1"
    @Published var listHeight: CGFloat = 0
    @Published var expanded = Set<String>()                 // session ids
    @Published var chosen: [String: [Int: Int]] = [:]       // pending id -> question index -> option index
    @Published var armed = Set<String>()                    // pending ids whose 500 ms click guard has elapsed
    @Published var hovered: String?                         // session id whose row the pointer is over
    @Published var hopAt: [String: Date] = [:]              // session id -> last avatar click
    @Published var panelVisible = true
    @Published var soundEnabled: Bool = (UserDefaults.standard.object(forKey: "soundEnabled") as? Bool) ?? true {
        didSet { UserDefaults.standard.set(soundEnabled, forKey: "soundEnabled") }
    }
    @Published var djEnabled: Bool = (UserDefaults.standard.object(forKey: "djEnabled") as? Bool) ?? true {
        didSet { UserDefaults.standard.set(djEnabled, forKey: "djEnabled") }
    }
    @Published var idleMode: IdleMode = {
        // debug copies take the mode from the environment so tests never touch the real preference
        if HuddleServer.envDebug, let m = ProcessInfo.processInfo.environment["HUDDLE_IDLE_MODE"].flatMap(IdleMode.init(rawValue:)) { return m }
        return (UserDefaults.standard.string(forKey: "idleMode")).flatMap(IdleMode.init(rawValue:)) ?? .dim
    }() {
        didSet { UserDefaults.standard.set(idleMode.rawValue, forKey: "idleMode") }
    }
    weak var window: NSWindow?                            // the panel, for pointer -> avatar coordinates

    /// Drops per-pending state whose pending item is gone.
    func prune(live: Set<String>) {
        if !chosen.keys.allSatisfy(live.contains) { chosen = chosen.filter { live.contains($0.key) } }
        if !armed.isSubset(of: live) { armed.formIntersection(live) }
    }

    /// Enables the Allow/Deny/Send buttons 500 ms after the pending item appeared.
    func arm(id: String, since: Date?) {
        let wait = 0.5 - Date().timeIntervalSince(since ?? Date())
        if wait <= 0 { armed.insert(id); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.armed.insert(id) }
    }
}

private struct HeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

struct HuddleView: View {
    @EnvironmentObject var store: SessionStore
    @EnvironmentObject var ui: UIState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let width: CGFloat = 320
    static let shadowPad: CGFloat = 12
    private var maxList: CGFloat { (NSScreen.main?.visibleFrame.height ?? 800) * 0.7 - 50 }

    var body: some View {
        VStack(spacing: 0) {
            header
            if let e = ui.error {
                Text(e).font(Theme.body).foregroundColor(.red).padding(.horizontal, 12).padding(.bottom, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !ui.collapsed {
                if store.visibleSessions.isEmpty {
                    Text("No agents running").font(Theme.body).foregroundColor(Theme.dim).padding(.vertical, 16)
                } else {
                    ViewThatFits(in: .vertical) {
                        rows
                        ScrollView { rows }
                    }
                    .frame(maxHeight: maxList)
                }
                if ui.djEnabled { DJRobotRow() }
            }
        }
        .frame(width: Self.width)
        .glassCard()
        .padding(Self.shadowPad)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: ui.collapsed)
        .onReceive(store.$sessions) { all in ui.prune(live: Set(all.compactMap { $0.pending?.id })) }
    }

    private var rows: some View {
        VStack(spacing: 8) { ForEach(store.visibleSessions) { SessionRow(session: $0) } }
            .padding([.horizontal, .bottom], 10)
    }

    /// "2 working · 1 needs you", or "All quiet".
    private var summary: (text: String, needsYou: Bool) {
        let live = store.visibleSessions
        let working = live.filter { $0.status == .working && $0.pending == nil }.count
        let needs = live.filter { $0.pending != nil }.count
        var parts: [String] = []
        if working > 0 { parts.append("\(working) working") }
        if needs > 0 { parts.append("\(needs) \(needs == 1 ? "needs" : "need") you") }
        return (parts.isEmpty ? "All quiet" : parts.joined(separator: " · "), needs > 0)
    }

    private var header: some View {
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text("Agent Huddle").font(Theme.title).foregroundColor(.white)
                    if HuddleServer.envDebug {
                        Text("TEST").font(.system(size: 9, weight: .heavy)).foregroundColor(.white)
                            .padding(.horizontal, 5).padding(.vertical, 1).background(Capsule().fill(Color.red))
                            .accessibilityLabel("Test copy, not the real panel")
                    }
                }
                Text(summary.text).font(Theme.caption).foregroundColor(summary.needsYou ? Theme.attention : Theme.dim).lineLimit(1)
            }
            Spacer()
            IconButton(symbol: ui.soundEnabled ? "speaker.wave.2" : "speaker.slash",
                       label: ui.soundEnabled ? "Turn off sound" : "Turn on sound") { ui.soundEnabled.toggle() }
            IconButton(symbol: ui.collapsed ? "chevron.down" : "chevron.up", label: ui.collapsed ? "Expand panel" : "Collapse panel") { ui.collapsed.toggle() }
            IconButton(symbol: "power", label: "Quit Agent Huddle") { NSApp.terminate(nil) }
        }
        .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 8)
    }
}
