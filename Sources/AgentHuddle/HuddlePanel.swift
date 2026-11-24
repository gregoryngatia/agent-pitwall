import SwiftUI
import AppKit
import HuddleCore

/// Borderless, non-activating, floating; can become key so buttons work on first click.
final class HuddlePanel: NSPanel {
    var onMouseDown: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown { onMouseDown?() }
        super.sendEvent(event)
    }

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
    private var homeDisplay: NSNumber?
    private var detached = false
    private var grabAnchor: NSPoint?
    private var returnAt: TimeInterval?
    private var returnFrom: NSPoint?
    private var movementTimer: Timer?
    private var applyingFrame = false
    private let returnDelay: TimeInterval = 1
    private let returnDuration: TimeInterval = 0.33
    private let pinsLeft = HuddleServer.envDebug && ProcessInfo.processInfo.environment["HUDDLE_TEST_EDGE"] != "right"

    init(store: SessionStore, state: UIState, dj: DJModel, codex: CodexScanner) {
        let host = FittingHostingView(rootView: AnyView(HuddleView().environmentObject(store).environmentObject(state).environmentObject(dj).environmentObject(codex)))
        host.sizingOptions = [.intrinsicContentSize]
        host.onResize = { [weak self] in self?.fit() }
        panel.contentView = host
        panel.onMouseDown = { [weak self] in self?.beginGrab() }
        NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.noteWindowMove() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.handleDisplayChange()
            }
        }
        fit()
        panel.orderFrontRegardless()
    }

    /// The screen the panel is on (most overlap), else the main screen.
    private var screen: NSScreen? {
        NSScreen.screens.max { $0.frame.intersection(panel.frame).width * $0.frame.intersection(panel.frame).height
                             < $1.frame.intersection(panel.frame).width * $1.frame.intersection(panel.frame).height }
            .flatMap { $0.frame.intersects(panel.frame) ? $0 : nil } ?? NSScreen.main ?? NSScreen.screens.first
    }

    private var homeScreen: NSScreen? {
        NSScreen.screens.first { displayID($0) == homeDisplay } ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func displayID(_ screen: NSScreen) -> NSNumber? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
    }

    private var panelAnchor: NSPoint { anchor(of: panel.frame) }

    private func beginGrab() {
        grabAnchor = panelAnchor
        returnAt = nil
        returnFrom = nil
        startMovementTimer()
    }

    private func noteWindowMove() {
        guard !applyingFrame, NSEvent.pressedMouseButtons & 1 != 0 else { return }
        detached = true
        if grabAnchor == nil { beginGrab() }
    }

    private func startMovementTimer() {
        guard movementTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                self.updateMovement()
            }
        }
        movementTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func stopMovementTimer() {
        movementTimer?.invalidate()
        movementTimer = nil
    }

    private func updateMovement() {
        let now = ProcessInfo.processInfo.systemUptime
        if let grabAnchor {
            if panelAnchor != grabAnchor { detached = true }
            guard NSEvent.pressedMouseButtons & 1 == 0 else { return }
            self.grabAnchor = nil
            guard detached else { stopMovementTimer(); return }
            returnAt = now + returnDelay
            return
        }

        guard let returnAt, now >= returnAt else { return }
        guard let homeScreen else { finishReturn(); return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            finishReturn()
            return
        }

        // Capture the actual frame at animation start, after any intrinsic resize during the delay.
        let from = returnFrom ?? panelAnchor
        returnFrom = from
        let progress = min(1, (now - returnAt) / returnDuration)
        guard progress < 1 else { finishReturn(); return }
        let eased = CGFloat(1 - pow(1 - progress, 3))
        let target = anchor(of: homeFrame(size: panel.frame.size, on: homeScreen))
        let current = NSPoint(x: from.x + (target.x - from.x) * eased,
                              y: from.y + (target.y - from.y) * eased)
        // A cross-display return must be able to cross the seam without being clamped to either screen.
        apply(frame(anchoredAt: current, size: panel.frame.size))
    }

    private func finishReturn() {
        detached = false
        returnAt = nil
        returnFrom = nil
        stopMovementTimer()
        fit()
    }

    private func handleDisplayChange() {
        if !NSScreen.screens.contains(where: { displayID($0) == homeDisplay }) {
            homeDisplay = nil
            if grabAnchor == nil { finishReturn(); return }
        }
        if grabAnchor == nil, screen?.frame.intersects(panel.frame) != true {
            finishReturn()
        } else {
            fit()
        }
    }

    private func anchor(of frame: NSRect) -> NSPoint {
        NSPoint(x: pinsLeft ? frame.minX : frame.maxX, y: frame.maxY)
    }

    private func frame(anchoredAt corner: NSPoint, size: NSSize) -> NSRect {
        NSRect(x: pinsLeft ? corner.x : corner.x - size.width, y: corner.y - size.height,
               width: size.width, height: size.height)
    }

    private func homeFrame(size: NSSize, on screen: NSScreen) -> NSRect {
        let visible = screen.visibleFrame
        let margin = 16 - HuddleView.shadowPad
        let corner = NSPoint(x: pinsLeft ? visible.minX + margin : visible.maxX - margin,
                             y: visible.maxY - margin)
        return clamped(frame(anchoredAt: corner, size: size), to: visible)
    }

    private func clamped(_ proposed: NSRect, to visible: NSRect) -> NSRect {
        var frame = proposed
        frame.origin.x = max(visible.minX, min(frame.origin.x, visible.maxX - frame.width))
        frame.origin.y = max(visible.minY, min(frame.origin.y, visible.maxY - frame.height))
        if frame.height > visible.height { frame.origin.y = visible.maxY - frame.height }
        return frame
    }

    private func apply(_ frame: NSRect) {
        guard panel.frame != frame else { return }
        applyingFrame = true
        panel.setFrame(frame, display: true, animate: false)
        applyingFrame = false
    }

    /// Resize from the current top corner during a drag or return, otherwise use the home corner.
    private func fit() {
        guard let host = panel.contentView else { return }
        let size = host.fittingSize
        guard size.width > 0, size.height > 0 else { return }
        if !detached, grabAnchor == nil, let homeScreen {
            homeDisplay = displayID(homeScreen)
            apply(homeFrame(size: size, on: homeScreen))
            return
        }
        guard size != panel.frame.size else { return }
        let resized = frame(anchoredAt: panelAnchor, size: size)
        if grabAnchor == nil, returnFrom == nil, let screen {
            apply(clamped(resized, to: screen.visibleFrame))
        } else {
            apply(resized)
        }
    }
}
