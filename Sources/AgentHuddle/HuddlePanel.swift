import SwiftUI
import AppKit
import HuddleCore

/// Borderless, non-activating, floating; can become key so buttons work on first click.
final class HuddlePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false   // the SwiftUI card draws its own
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
    }
}

/// Reports intrinsic-size changes so the panel can re-pin its top-right corner.
private final class FittingHostingView<Content: View>: NSHostingView<Content> {
    var onResize: (() -> Void)?
    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        DispatchQueue.main.async { [weak self] in self?.onResize?() }
    }
}

@MainActor
final class PanelController {
    let panel = HuddlePanel()
    private var userMoved = false

    init(store: SessionStore, state: UIState, dj: DJModel) {
        let host = FittingHostingView(rootView: AnyView(HuddleView().environmentObject(store).environmentObject(state).environmentObject(dj)))
        host.sizingOptions = [.intrinsicContentSize]
        host.onResize = { [weak self] in self?.fit() }
        panel.contentView = host
        NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.noteMove() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                // A vanished display leaves the panel on no screen: re-pin on the main one.
                self.fit(forcePin: !NSScreen.screens.contains { $0.frame.intersects(self.panel.frame) })
            }
        }
        fit(forcePin: true)
        panel.orderFrontRegardless()
    }

    /// The screen the panel is on (most overlap), else the main screen.
    private var screen: NSScreen? {
        NSScreen.screens.max { $0.frame.intersection(panel.frame).width * $0.frame.intersection(panel.frame).height
                             < $1.frame.intersection(panel.frame).width * $1.frame.intersection(panel.frame).height }
            .flatMap { $0.frame.intersects(panel.frame) ? $0 : nil } ?? NSScreen.main ?? NSScreen.screens.first
    }

    private var pinning = false
    private func noteMove() { if !pinning { userMoved = true } }

    /// Resize to content; keep the top-right corner fixed (at the 16 pt margin until the user drags it).
    /// HUDDLE_DEBUG test copies pin to the top-LEFT instead, so they never cover the real panel.
    private func fit(forcePin: Bool = false) {
        guard let host = panel.contentView else { return }
        let size = host.fittingSize
        guard size.width > 0, size.height > 0 else { return }
        let pad = HuddleView.shadowPad
        let left = HuddleServer.envDebug
        var corner = NSPoint(x: left ? panel.frame.minX : panel.frame.maxX, y: panel.frame.maxY)
        let vf = screen?.visibleFrame
        if forcePin || !userMoved, let vf {
            corner = NSPoint(x: left ? vf.minX + 16 - pad : vf.maxX - 16 + pad, y: vf.maxY - 16 + pad)
        }
        var frame = NSRect(x: left ? corner.x : corner.x - size.width, y: corner.y - size.height, width: size.width, height: size.height)
        if let vf {   // keep the whole panel inside the visible area (top-left wins when it is too big)
            frame.origin.x = max(vf.minX, min(frame.origin.x, vf.maxX - frame.width))
            frame.origin.y = max(vf.minY, min(frame.origin.y, vf.maxY - frame.height))
            if frame.height > vf.height { frame.origin.y = vf.maxY - frame.height }
        }
        pinning = true
        panel.setFrame(frame, display: true)
        pinning = false
    }
}
