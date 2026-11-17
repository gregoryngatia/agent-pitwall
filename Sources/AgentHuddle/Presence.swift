import AppKit
import Carbon.HIToolbox
import Combine
import HuddleCore

/// Applies PresenceModel to the panel: polls the pointer, fades, click-through, hotkey, user-hide.
@MainActor
final class PresenceController {
    private let panel: NSPanel
    private let ui: UIState
    private var model = PresenceModel(now: Date())
    private var pending = false
    private var pointerOverride: Bool?   // debug only
    private var applied: PresenceModel.Output?
    private var timer: Timer?
    private var bag = Set<AnyCancellable>()
    private var hotkey: Hotkey?
    private(set) var hotkeyOK = false

    /// True when the toggle would hide the panel (it is awake and visible).
    var willHide: Bool { applied.map { $0.visible && $0.awake } ?? true }

    init(store: SessionStore, ui: UIState, panel: NSPanel, server: HuddleServer) {
        self.panel = panel
        self.ui = ui
        store.$sessions.sink { [weak self] all in   // new value: @Published fires before the property changes
            MainActor.assumeIsolated { self?.pending = all.contains { !$0.dismissed && $0.pending != nil }; self?.tick() }
        }.store(in: &bag)
        for n in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.publisher(for: n, object: panel).sink { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }.store(in: &bag)
        }
        hotkey = Hotkey(keyCode: kVK_ANSI_H, modifiers: controlKey | optionKey) { [weak self] in
            MainActor.assumeIsolated { self?.toggle() }
        }
        hotkeyOK = hotkey != nil
        if !hotkeyOK { NSLog("Agent Huddle: could not register Control+Option+H") }
        server.presenceProvider = { [weak self] in self?.snapshot() ?? PresenceSnapshot(mode: "dim", awake: true, visible: true, alpha: 1, clickThrough: false, userHidden: false) }
        server.debugPostHandlers["/debug/presence"] = { [weak self] body in
            guard let self, let o = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else { return (400, Data()) }
            if o.keys.contains("pointerInside") { self.pointerOverride = o["pointerInside"] as? Bool }   // null -> real pointer
            if o["action"] as? String == "hotkey" { self.toggle() }
            let enc = JSONEncoder()
            enc.outputFormatting = [.sortedKeys]
            return (200, (try? enc.encode(self.snapshot())) ?? Data())
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        tick()
    }

    func toggle() {
        model.toggle(now: Date())
        tick(force: true)
    }

    private func snapshot() -> PresenceSnapshot {
        let o = applied ?? model.last
        return PresenceSnapshot(mode: ui.idleMode.rawValue, awake: o.awake, visible: o.visible, alpha: o.alpha,
                                clickThrough: o.clickThrough, userHidden: model.userHidden)
    }

    private func tick(force: Bool = false) {
        if !force && applied?.visible == false && !pending { return }   // user-hidden and nothing to show: nothing to poll
        let inside = pointerOverride ?? panel.frame.insetBy(dx: HuddleView.shadowPad, dy: HuddleView.shadowPad).contains(NSEvent.mouseLocation)
        let out = model.step(.init(mode: ui.idleMode, pending: pending, keyWindow: panel.isKeyWindow && panel.firstResponder is NSText,   // the panel is also key without typing (e.g. after launch)
                                            pointerInside: inside), now: Date())
        apply(out)
    }

    private func apply(_ out: PresenceModel.Output) {
        guard out != applied else { return }
        let prev = applied
        applied = out
        ui.panelVisible = out.visible
        if !out.visible { panel.orderOut(nil); return }
        let instant = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if prev?.visible != true {   // coming back from user-hidden: show straight at the target
            panel.alphaValue = out.alpha
            panel.ignoresMouseEvents = out.clickThrough
            panel.orderFrontRegardless()
            return
        }
        panel.ignoresMouseEvents = out.clickThrough   // cleared at the start of a wake, set at the start of a fade-out
        if instant { panel.alphaValue = out.alpha; return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = out.alpha > panel.alphaValue ? 0.2 : 0.5
            panel.animator().alphaValue = out.alpha
        }
    }
}
