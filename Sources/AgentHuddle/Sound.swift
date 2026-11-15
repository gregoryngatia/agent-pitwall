import AppKit
import Combine
import HuddleCore

/// Plays one short system sound when a session gains a pending permission/question (once per pending id).
@MainActor
final class SoundNotifier {
    private var seen = Set<String>()
    private var bag: AnyCancellable?

    init(store: SessionStore, ui: UIState) {
        bag = store.$sessions.sink { [weak self] all in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = Set(all.compactMap { $0.pending?.id })
                let fresh = now.subtracting(self.seen)
                self.seen = now
                if !fresh.isEmpty && ui.soundEnabled { Self.play() }
            }
        }
    }

    static func play() {
        if let s = NSSound(named: "Glass") { s.play() } else { NSSound.beep() }
    }
}
