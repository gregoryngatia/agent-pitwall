import SwiftUI
import AppKit
import HuddleCore

struct SessionRow: View {
    @EnvironmentObject var store: SessionStore
    @EnvironmentObject var ui: UIState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let session: Session
    private var expanded: Bool { ui.expanded.contains(session.id) }

    private var tag: String {
        switch session.entrypoint { case .cli: "CLI"; case .vscode: "VS Code"; case .desktop: "Desktop"; case .unknown: "" }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if let p = session.progress, p.total > 0 {
                HStack(spacing: 6) {
                    SlimProgress(value: Double(p.done) / Double(p.total))
                    Text("\(p.done)/\(p.total)").font(Theme.caption).foregroundColor(Theme.dim)
                        .accessibilityLabel("\(p.done) of \(p.total) steps done")
                }
            }
            if expanded {
                if let p = session.prompt { Text(p).font(Theme.caption).foregroundColor(Theme.dim).lineLimit(3) }
                steps
            }
            switch session.pending {
            case .permission(let id, let tool, _, let detail):
                PermissionCard(id: id, toolName: tool, detail: detail, title: session.title, since: session.pendingSince)
            case .question(let id, let qs): QuestionCard(id: id, questions: qs, title: session.title, since: session.pendingSince)
            case nil: EmptyView()
            }
        }
        .padding(10)
        .rowSurface(hovered: ui.hovered == session.id, attention: session.pending != nil)
        .opacity(session.status == .ended ? 0.5 : 1)
        .onHover { inside in
            if inside { ui.hovered = session.id } else if ui.hovered == session.id { ui.hovered = nil }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: expanded)
    }

    private var header: some View {
        HStack(spacing: 6) {
            RobotAvatar(session: session, tint: Theme.avatars[session.colorIndex % 6]) {
                ui.hopAt[session.id] = Date()
                toggle()
            }
            .overlay(alignment: .bottomTrailing) {
                Circle().fill(Theme.statusColor(session.status)).frame(width: 9, height: 9)
                    .overlay(Circle().strokeBorder(Theme.card, lineWidth: 1.5))
                    .offset(x: 3, y: 3).allowsHitTesting(false)
            }
            .padding(.trailing, 2)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(session.title).font(Theme.title).foregroundColor(.white).lineLimit(1)
                    if !tag.isEmpty { Text(tag).font(Theme.caption).padding(.horizontal, 5).background(Capsule().fill(Theme.raised)).foregroundColor(Theme.dim) }
                }
                activity
            }
            Spacer(minLength: 4)
            if session.subagents > 0 {
                Text("\(session.subagents)").font(.system(size: 10, weight: .bold)).padding(.horizontal, 5)
                    .background(Capsule().fill(Theme.raised)).foregroundColor(.white)
                    .accessibilityLabel("\(session.subagents) subagents running").help("\(session.subagents) subagents running")
            }
            IconButton(symbol: "arrow.up.right", label: "Jump to \(session.title)") { jump() }
            IconButton(symbol: "xmark", label: "Dismiss \(session.title)") { store.dismiss(sessionID: session.id) }
        }
        .contentShape(Rectangle())
        .onTapGesture { toggle() }
        .accessibilityElement(children: .contain)
        .accessibilityValue(expanded ? "expanded" : "collapsed")
        .accessibilityAction(named: expanded ? "Collapse \(session.title)" : "Expand \(session.title)") { toggle() }
    }

    private func toggle() { if expanded { ui.expanded.remove(session.id) } else { ui.expanded.insert(session.id) } }

    @ViewBuilder private var activity: some View {
        switch session.pending {
        case .permission: Text("needs permission").font(Theme.body).foregroundColor(Theme.attention)
        case .question: Text("asks a question").font(Theme.body).foregroundColor(Theme.attention)
        case nil: Text(session.activity.isEmpty ? session.status.rawValue : session.activity)
                .font(Theme.body).foregroundColor(Theme.dim).lineLimit(1)
        }
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(session.steps.enumerated()), id: \.offset) { _, s in
                Text("\(s.ok ? "✓" : "✗") \(s.summary)").font(Theme.mono).foregroundColor(.white.opacity(0.7)).lineLimit(1)
            }
            if session.status == .working, !session.activity.isEmpty {
                Text("… \(session.activity)").font(Theme.mono).foregroundColor(Theme.accent).lineLimit(1)
            }
            if session.steps.isEmpty && session.status != .working { Text("No steps yet").font(Theme.body).foregroundColor(Theme.dim) }
        }
    }

    private func jump() {
        let ws = NSWorkspace.shared
        switch session.entrypoint {
        case .vscode:
            var c = URLComponents()
            c.scheme = "vscode"; c.host = "anthropic.claude-code"; c.path = "/open"
            c.queryItems = [URLQueryItem(name: "session", value: session.id)]
            if let u = c.url { ws.open(u); return }
        case .desktop:
            // Open the exact chat through the desktop app's own link; the lookup reads a few JSON files, so off the main thread.
            let id = session.id, cwd = session.cwd
            DispatchQueue.global(qos: .userInitiated).async {
                let chat = DesktopLink.url(cliSessionId: id, cwd: cwd)
                DispatchQueue.main.async {
                    if let chat, ws.open(chat) { return }
                    openDesktopApp()
                }
            }
            return
        default: break
        }
        revealFolder()
    }

    /// Fallback when the exact chat is unknown: just bring the Claude app forward (the folder if it is not installed).
    private func openDesktopApp() {
        let ws = NSWorkspace.shared
        guard let u = ws.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop") else { revealFolder(); return }
        ws.openApplication(at: u, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if error != nil { DispatchQueue.main.async { revealFolder() } }
        }
    }

    /// Opens cwd in Finder only if it is an existing directory that is not an app bundle.
    private func revealFolder() {
        var isDir: ObjCBool = false
        let cwd = session.cwd
        guard !cwd.isEmpty, !cwd.lowercased().hasSuffix(".app"),
              FileManager.default.fileExists(atPath: cwd, isDirectory: &isDir), isDir.boolValue else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: cwd, isDirectory: true))
    }
}
