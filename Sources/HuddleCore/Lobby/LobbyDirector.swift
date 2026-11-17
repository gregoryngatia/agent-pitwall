import CoreGraphics
import Foundation

public struct LobbyShow: Equatable {
    public var character: String
    public var state: String
    public init(_ character: String, _ state: String) { self.character = character; self.state = state }
}

public struct LobbyDirection: Equatable {
    /// Slot id -> what it shows. A slot that is absent is empty.
    public var shows: [String: LobbyShow] = [:]
    /// Live sessions that have no desk (more sessions than desks). Shown in an overflow chip, never dropped.
    public var overflow: [String] = []
    /// Session id -> desk slot id, for the overlay chips.
    public var deskOf: [String: String] = [:]
}

/// Sessions + music state -> which character/state each slot shows. Holds the desk assignment, so it is a value you keep and mutate.
public struct LobbyDirector {
    public var idleToDoze: TimeInterval = 600
    /// How long a leaving robot keeps its desk, so the `exit` clip can play (a loop boundary wait plus the clip itself).
    public var exitHold: TimeInterval = 10
    public var deskCharacter = "claude"

    private let desks: [String]
    private let booth: String?
    private let sofas: [String]
    private var deskOf: [String: String] = [:]      // session id -> desk
    private var leaving: [String: Date] = [:]       // desk -> when its robot started leaving
    private var queueCount = 0
    private var wasQueued = false

    public init(slots: [LobbySlot]) {
        desks = slots.filter { $0.kind == "desk" }.map(\.id)
        booth = slots.first { $0.kind == "booth" }?.id
        sofas = slots.filter { $0.kind == "sofa" }.map(\.id)
    }

    public static func state(for s: Session, now: Date, idleToDoze: TimeInterval = 600) -> String {
        switch s.status {
        case .working: return "typing"
        case .needsPermission, .asking: return "wave"
        case .idle: return now.timeIntervalSince(s.lastEventAt) >= idleToDoze ? "doze" : "idle"
        case .ended: return "exit"
        }
    }

    /// `sessions` are the non-dismissed ones, in a stable order. `justQueued` is true for a short window after a song was queued.
    public mutating func direct(sessions: [Session], musicPlaying: Bool, justQueued: Bool, now: Date) -> LobbyDirection {
        let live = sessions.filter { $0.status != .ended }
        let liveIDs = Set(live.map(\.id))

        for (sid, desk) in deskOf where !liveIDs.contains(sid) {
            deskOf[sid] = nil
            leaving[desk] = leaving[desk] ?? now
        }
        for (desk, since) in leaving where now.timeIntervalSince(since) >= exitHold { leaving[desk] = nil }

        var out = LobbyDirection()
        let taken = Set(deskOf.values).union(leaving.keys)
        var free = desks.filter { !taken.contains($0) }
        for s in live where deskOf[s.id] == nil {
            if free.isEmpty { out.overflow.append(s.id) } else { deskOf[s.id] = free.removeFirst() }
        }
        out.deskOf = deskOf

        for s in live { if let d = deskOf[s.id] { out.shows[d] = LobbyShow(deskCharacter, Self.state(for: s, now: now, idleToDoze: idleToDoze)) } }
        for desk in leaving.keys { out.shows[desk] = LobbyShow(deskCharacter, "exit") }

        if justQueued && !wasQueued { queueCount += 1 }
        wasQueued = justQueued
        if let b = booth {
            let s = justQueued ? (queueCount % 2 == 1 ? "point" : "hype") : (musicPlaying ? "nod" : "idle")
            out.shows[b] = LobbyShow("dj", s)
        }
        for sofa in sofas { out.shows[sofa] = LobbyShow("sofa", musicPlaying ? "bob" : "idle") }
        return out
    }
}
