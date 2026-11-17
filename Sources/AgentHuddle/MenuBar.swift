import AppKit
import Combine
import ServiceManagement
import HuddleCore

/// Menu bar item: robot glyph, pending count, and a small menu (show/hide, sound, launch at login, quit).
@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let ui: UIState
    private let panel: NSPanel
    private let presence: PresenceController
    private let fadeItem = NSMenuItem(title: "Fade when idle", action: nil, keyEquivalent: "")
    private var bag: AnyCancellable?
    private var loginFailed = false
    private let toggleItem = NSMenuItem(title: "", action: #selector(togglePanel), keyEquivalent: "")
    private let soundItem = NSMenuItem(title: "Sound", action: #selector(toggleSound), keyEquivalent: "")
    private let djItem = NSMenuItem(title: "", action: #selector(toggleDJ), keyEquivalent: "")
    private let loginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
    private var isBundled: Bool { Bundle.main.bundleIdentifier != nil }

    init(store: SessionStore, ui: UIState, panel: NSPanel, presence: PresenceController) {
        self.ui = ui
        self.presence = presence
        self.panel = panel
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        for i in [toggleItem, soundItem, djItem, loginItem] { i.target = self; menu.addItem(i) }
        let fade = NSMenu()
        for (i, m) in IdleMode.allCases.enumerated() {
            let it = NSMenuItem(title: m.rawValue.capitalized, action: #selector(setIdleMode(_:)), keyEquivalent: "")
            it.target = self; it.tag = i
            fade.addItem(it)
        }
        fadeItem.submenu = fade
        menu.addItem(fadeItem)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Agent Huddle", action: #selector(quit), keyEquivalent: "")
        quit.target = self
        menu.addItem(quit)
        item.menu = menu
        if let b = item.button {
            b.image = Self.glyph()
            b.imagePosition = .imageLeft
            b.setAccessibilityLabel("Agent Huddle")
        }
        bag = store.$sessions.sink { [weak self] all in
            MainActor.assumeIsolated {
                let n = all.filter { !$0.dismissed && $0.pending != nil }.count
                self?.item.button?.title = n > 0 ? " \(n)" : ""
                self?.item.button?.setAccessibilityLabel(n > 0 ? "Agent Huddle, \(n) waiting" : "Agent Huddle")
            }
        }
        ui.panelVisible = panel.isVisible
        print("menu bar item installed")
    }

    /// Template robot head drawn in code: head with eye holes (even-odd) and an antenna.
    private static func glyph() -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            let p = NSBezierPath(roundedRect: NSRect(x: 3, y: 2, width: 12, height: 10), xRadius: 3, yRadius: 3)
            p.append(NSBezierPath(ovalIn: NSRect(x: 5.4, y: 6, width: 2.4, height: 2.8)))
            p.append(NSBezierPath(ovalIn: NSRect(x: 10.2, y: 6, width: 2.4, height: 2.8)))
            p.windingRule = .evenOdd
            NSColor.black.setFill()
            p.fill()
            NSBezierPath(rect: NSRect(x: 8.4, y: 12, width: 1.2, height: 3)).fill()
            NSBezierPath(ovalIn: NSRect(x: 7.4, y: 14.4, width: 3.2, height: 3.2)).fill()
            return true
        }
        img.isTemplate = true
        return img
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        toggleItem.title = presence.hotkeyOK ? (presence.willHide ? "Hide Agent Huddle  ⌃⌥H" : "Show Agent Huddle  ⌃⌥H")
                                             : "Show/Hide Agent Huddle (shortcut unavailable)"
        for it in fadeItem.submenu?.items ?? [] { it.state = IdleMode.allCases[it.tag] == ui.idleMode ? .on : .off }
        soundItem.state = ui.soundEnabled ? .on : .off
        djItem.title = ui.djEnabled ? "Hide DJ Robot" : "Show DJ Robot"
        if !isBundled {
            loginItem.title = "Launch at Login (run the .app to enable)"
            loginItem.isEnabled = false
            loginItem.state = .off
        } else {
            let st = SMAppService.mainApp.status
            loginItem.title = loginFailed ? "Launch at Login — failed, see Console"
                : st == .requiresApproval ? "Launch at Login — approve in System Settings › Login Items" : "Launch at Login"
            loginItem.isEnabled = true
            loginItem.state = st == .enabled ? .on : .off
        }
    }

    @objc private func togglePanel() { presence.toggle() }

    @objc private func setIdleMode(_ sender: NSMenuItem) { ui.idleMode = IdleMode.allCases[sender.tag] }

    @objc private func toggleDJ() { ui.djEnabled.toggle() }

    @objc private func toggleSound() { ui.soundEnabled.toggle() }

    @objc private func toggleLogin() {
        let svc = SMAppService.mainApp
        if svc.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems(); return }
        do {
            if svc.status == .enabled { try svc.unregister() } else { try svc.register() }
            loginFailed = false
        } catch {
            NSLog("Agent Huddle: launch at login failed: \(error)")
            loginFailed = true
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }
}
