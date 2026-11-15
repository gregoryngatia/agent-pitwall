import Foundation

/// What the DJ robot knows when it picks a speech-bubble line.
public struct DJContext: Equatable {
    public var waiting = 0          // agents waiting on the user (permission / question)
    public var working = 0
    public var live = 0             // sessions that are not ended
    public var allIdle = false      // live > 0 and every live session idle
    public var hour = 12            // 0...23
    public var justQueued = false   // a track was queued in the last minute
    public init(waiting: Int = 0, working: Int = 0, live: Int = 0, allIdle: Bool = false, hour: Int = 12, justQueued: Bool = false) {
        self.waiting = waiting; self.working = working; self.live = live; self.allIdle = allIdle; self.hour = hour; self.justQueued = justQueued
    }
}

public enum DJLines {
    public static let generic: [String] = [
        "watchu tryna listen to mahn? 🎧", "aux cord's yours, what we playing? 🎶", "agents are cooking, drop a banger 🔥",
        "name the tune, I got you 🫡", "who's on the decks? you are 🎛️", "say less, what's the vibe? 😎",
        "I got the queue, you got the taste 🎵", "drop a song, any song 🎤", "bass is on standby 🔊",
        "what we feeling today? 🎶", "request line is open 📞", "I don't judge, I just queue 😌",
        "need a soundtrack for all that code? 💻", "pick a track, I'll handle the rest 🤝", "your playlist called, it misses you 🥹",
        "type an artist, any artist 🎸", "let's get it, one song at a time 🚀", "the speakers are warmed up 🔥",
        "tap me and tell me what to play 👆", "headphones on, ears open 🎧", "no skips, only bangers 🙅",
        "what's the main character song today? 🌟", "got a song stuck in your head? 🧠", "feed me a track name 🍽️",
        "DJ bot on duty, clock in 🕺", "queue something, the agents won't mind 😄", "chill, hype, or sad boy hours? 🤔",
        "I'll cue it up, promise 🤞", "throwback or brand new? 📼", "turn it up a notch 🔈", "let's find your next favorite 🔍",
        "vibes don't queue themselves 💅",
    ]
    public static let waiting: [String] = [
        "handle that permission first, then we vibe ✋", "an agent is waiting on you, quick one then music 👀",
        "someone needs a yes or no, then it's DJ time ⏳",
    ]
    public static let working: [String] = [   // "%d" = number of agents
        "%d agents grinding, they need a soundtrack 🏗️", "%d agents on the clock, pick something to keep them going 🛠️",
    ]
    public static let idle: [String] = ["quiet in here… too quiet 👀", "all agents idle, perfect time for a playlist 🛋️", "nobody's busy, so what are we playing? 🎶"]
    public static let night: [String] = ["still up? something calm maybe 🌙", "late shift, late night playlist 🦉", "night owl hours, pick a slow one 🌌"]
    public static let morning: [String] = ["early start, coffee and a playlist ☕", "morning! something to wake up to? 🌅"]
    public static let afterQueue: [String] = ["good taste, not gonna lie 😮‍💨", "that one's a vibe, want another? 🔥", "next up locked in, what else? 🎯"]

    public static var all: [String] { generic + waiting + working + idle + night + morning + afterQueue }

    public static func queued(track: String, artist: String) -> String { "queued: \(track) — \(artist) ✅" }

    /// Picks a line that differs from `previous`. Context lines are preferred about two thirds of the time.
    public static func pick(_ c: DJContext, previous: String?, using rng: inout some RandomNumberGenerator) -> String {
        var special: [String] = []
        if c.waiting > 0 { special += waiting }
        else if c.working >= 3 { special += working.map { String(format: $0, c.working) } }
        else if c.allIdle { special += idle }
        if c.justQueued { special += afterQueue }
        if (0..<5).contains(c.hour) { special += night } else if (5..<9).contains(c.hour) { special += morning }
        let useSpecial = !special.isEmpty && (c.waiting > 0 || c.justQueued || Int.random(in: 0..<3, using: &rng) != 0)
        var pool = (useSpecial ? special : generic).filter { $0 != previous }
        if pool.isEmpty { pool = generic.filter { $0 != previous } }
        return pool.randomElement(using: &rng) ?? generic[0]
    }

    public static func pick(_ c: DJContext, previous: String?) -> String {
        var g = SystemRandomNumberGenerator()
        return pick(c, previous: previous, using: &g)
    }
}
