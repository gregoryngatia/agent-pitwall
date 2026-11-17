import Foundation

/// How the floating panel behaves when unused.
public enum IdleMode: String, CaseIterable, Sendable {
    case off, dim, hidden
    public var fadedAlpha: Double { self == .dim ? 0.18 : 0 }
}

/// What GET /state reports under "presence".
public struct PresenceSnapshot: Codable, Equatable, Sendable {
    public var mode: String, awake: Bool, visible: Bool, alpha: Double, clickThrough: Bool, userHidden: Bool
    public init(mode: String, awake: Bool, visible: Bool, alpha: Double, clickThrough: Bool, userHidden: Bool) {
        self.mode = mode; self.awake = awake; self.visible = visible; self.alpha = alpha
        self.clickThrough = clickThrough; self.userHidden = userHidden
    }
}

/// Pure presence rules: awake on pending / key window / 0.4 s of hover / 4 s grace; nothing else wakes the panel.
public struct PresenceModel: Sendable {
    public struct Input: Sendable {
        public var mode: IdleMode, pending: Bool, keyWindow: Bool, pointerInside: Bool
        public init(mode: IdleMode, pending: Bool = false, keyWindow: Bool = false, pointerInside: Bool = false) {
            self.mode = mode; self.pending = pending; self.keyWindow = keyWindow; self.pointerInside = pointerInside
        }
    }
    public struct Output: Equatable, Sendable {
        public var visible: Bool, awake: Bool, alpha: Double, clickThrough: Bool
    }

    public static let hoverDelay = 0.4, grace = 4.0, rehide = 3.0

    public private(set) var userHidden = false
    public private(set) var last = Output(visible: true, awake: true, alpha: 1, clickThrough: false)
    private var lastAwake: Date
    private var lastPending: Date?
    private var hoverSince: Date?

    public init(now: Date) { lastAwake = now }

    public mutating func step(_ i: Input, now: Date) -> Output {
        hoverSince = i.pointerInside ? (hoverSince ?? now) : nil
        if i.pending { lastPending = now }
        let hovering = hoverSince.map { now.timeIntervalSince($0) >= Self.hoverDelay } ?? false
        if i.mode == .off || i.pending || i.keyWindow || hovering { lastAwake = now }
        // A user-hidden panel is shown only while a request is pending and for `rehide` seconds after.
        let shown = !userHidden || i.pending || (lastPending.map { now.timeIntervalSince($0) < Self.rehide } ?? false)
        let awake = shown && now.timeIntervalSince(lastAwake) < Self.grace
        last = Output(visible: shown, awake: awake, alpha: awake ? 1 : i.mode.fadedAlpha, clickThrough: !awake)
        return last
    }

    /// Hotkey and menu item: faded -> wake; awake -> user-hide; user-hidden -> show awake.
    public mutating func toggle(now: Date) {
        if userHidden { userHidden = false; lastAwake = now }
        else if !last.awake { lastAwake = now }
        else { userHidden = true; lastPending = nil }
    }
}
