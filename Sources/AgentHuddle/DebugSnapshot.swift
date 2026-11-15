import AppKit
import Foundation

private var snapshotSource: DispatchSourceSignal?

/// HUDDLE_DEBUG=1 only: SIGUSR1 renders the panel content to a PNG so the UI can be inspected without screen recording.
@MainActor
func installDebugSnapshot(_ panel: NSPanel) {
    guard ProcessInfo.processInfo.environment["HUDDLE_DEBUG"] == "1" else { return }
    signal(SIGUSR1, SIG_IGN)
    let src = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
    src.setEventHandler {
        guard let view = panel.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        let path = NSTemporaryDirectory() + "agent-huddle-snapshot.png"
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        print("snapshot: \(path) \(rep.pixelsWide)x\(rep.pixelsHigh) panelFrame=\(panel.frame) screenVisibleFrame=\(NSScreen.main?.visibleFrame ?? .zero)")
    }
    src.resume()
    snapshotSource = src
}
