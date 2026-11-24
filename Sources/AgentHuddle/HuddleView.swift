import SwiftUI
import HuddleCore

/// All view state (no @State: its macro plugin is missing without Xcode).
@MainActor
final class UIState: ObservableObject {
    @Published var showCodex = HuddleServer.envDebug && ProcessInfo.processInfo.environment["HUDDLE_START_CODEX"] == "1"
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
    @EnvironmentObject var codex: CodexScanner
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let width: CGFloat = 320
    static let shadowPad: CGFloat = 12
    private var maxList: CGFloat { (NSScreen.main?.visibleFrame.height ?? 800) * 0.7 - 70 }

    var body: some View {
        VStack(spacing: 0) {
            header
            if let e = ui.error {
                Text(e).font(Theme.body).foregroundColor(.red).padding(.horizontal, 14).padding(.bottom, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !ui.collapsed {
                VStack(spacing: 10) {
                    providerSwitch
                    if ui.showCodex {
                        codexRows
                    } else if store.visibleSessions.isEmpty {
                        emptyState("No agents running", symbol: "tray")
                    } else {
                        ViewThatFits(in: .vertical) {
                            rows
                            ScrollView { rows }
                        }
                        .frame(maxHeight: maxList)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
                if ui.djEnabled { DJRobotRow() }
            }
        }
        .frame(width: Self.width)
        .glassCard(codex: ui.showCodex)
        .environment(\.colorScheme, .dark)
        .padding(Self.shadowPad)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: ui.collapsed)
        .onReceive(store.$sessions) { all in ui.prune(live: Set(all.compactMap { $0.pending?.id })) }
    }

    private var providerSwitch: some View {
        Picker("Agent provider", selection: $ui.showCodex) {
            Text("Claude").tag(false)
            Text("Codex").tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.large)
        .frame(maxWidth: .infinity)
    }

    private var codexRows: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Label("Watching only", systemImage: "eye")
                if !codex.limits.isEmpty { Text(codex.limits) }
            }
            .font(Theme.caption)
            .foregroundStyle(Theme.dim)
            .padding(.horizontal, 4)
            if codex.sessions.isEmpty {
                emptyState("No recent Codex chats", symbol: "tray")
            } else {
                ViewThatFits(in: .vertical) {
                    codexSessionList
                    ScrollView { codexSessionList }
                }
                .frame(maxHeight: maxList)
            }
        }
    }

    private var codexSessionList: some View {
        VStack(spacing: 6) {
            ForEach(codex.sessions) { session in
                HStack(spacing: 10) {
                    RobotAvatar(id: "codex:" + session.id, status: session.status,
                                tint: Theme.avatars[session.colorIndex % Theme.avatars.count],
                                unknown: session.activity == "state unknown") {
                        ui.hopAt["codex:" + session.id] = Date()
                    }
                    .overlay(alignment: .bottomTrailing) {
                        Circle().fill(session.activity == "state unknown" ? Theme.dim : Theme.statusColor(session.status))
                            .frame(width: 9, height: 9)
                            .overlay(Circle().strokeBorder(Theme.card, lineWidth: 1.5))
                            .offset(x: 3, y: 3).allowsHitTesting(false)
                    }
                    .padding(.trailing, 2)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(session.title).font(Theme.title).foregroundStyle(.white).lineLimit(1)
                        Text(session.activity).font(Theme.caption).foregroundStyle(Theme.dim)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .rowSurface(hovered: ui.hovered == "codex:" + session.id)
                .onHover { inside in
                    let id = "codex:" + session.id
                    if inside { ui.hovered = id } else if ui.hovered == id { ui.hovered = nil }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func emptyState(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(Theme.body)
            .foregroundStyle(Theme.dim)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
    }

    private var rows: some View {
        VStack(spacing: 6) { ForEach(store.visibleSessions) { SessionRow(session: $0) } }
    }

    /// "2 working · 1 needs you", or "All quiet".
    private var summary: (text: String, needsYou: Bool) {
        let live = store.visibleSessions
        let working = ui.showCodex ? codex.sessions.filter { $0.activity == "working" }.count : live.filter { $0.status == .working && $0.pending == nil }.count
        let needs = live.filter { $0.pending != nil }.count
        var parts: [String] = []
        if working > 0 { parts.append("\(working) working") }
        if needs > 0 { parts.append("\(needs) \(ui.showCodex ? "Claude " : "")\(needs == 1 ? "needs" : "need") you") }
        return (parts.isEmpty ? "All quiet" : parts.joined(separator: " · "), needs > 0)
    }

    private var header: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text("Agent Huddle").font(Theme.heading).foregroundColor(.white)
                        .accessibilityAddTraits(.isHeader)
                    if HuddleServer.envDebug {
                        Text("TEST").font(.system(size: 9, weight: .heavy)).foregroundColor(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(Color(red: 0.65, green: 0.16, blue: 0.20)))
                            .accessibilityLabel("Test copy, not the real panel")
                    }
                }
                Text(summary.text).font(Theme.caption).foregroundColor(summary.needsYou ? Theme.attention : Theme.dim).lineLimit(1)
            }
            Spacer()
            HStack(spacing: 0) {
                IconButton(symbol: ui.soundEnabled ? "speaker.wave.2" : "speaker.slash",
                           label: ui.soundEnabled ? "Turn off sound" : "Turn on sound") { ui.soundEnabled.toggle() }
                IconButton(symbol: ui.collapsed ? "chevron.down" : "chevron.up", label: ui.collapsed ? "Expand panel" : "Collapse panel") { ui.collapsed.toggle() }
                IconButton(symbol: "power", label: "Quit Agent Huddle") { NSApp.terminate(nil) }
            }
            .padding(2)
            .background(Theme.raised, in: Capsule())
        }
        .padding(.leading, 15).padding(.trailing, 12).padding(.vertical, 11)
    }
}
