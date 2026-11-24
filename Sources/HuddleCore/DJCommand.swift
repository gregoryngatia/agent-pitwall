import Foundation

/// A plain-text DJ command typed into the song box ("skip", "volume 40", "play daft punk now").
/// Rule-based on purpose: no AI call, no cost, nothing leaves the machine except the Spotify request.
/// shortcut: a bare one-word command wins over a song of the same name; type "play stop" to search for it.
public enum DJCommand: Equatable {
    case pause, resume, next, previous
    case volume(Int)       // 0...100
    case louder, quieter
    case queue(String)     // search, add the top hit to the queue
    case playNow(String)   // search, play the top hit right away

    static let pauseWords: Set<String> = ["pause", "stop", "pause the music", "stop the music", "pause music", "stop music"]
    static let resumeWords: Set<String> = ["play", "resume", "unpause", "continue", "play music", "resume music", "keep going"]
    static let nextWords: Set<String> = ["next", "skip", "next song", "next track", "skip song", "skip this", "skip it", "skip this song"]
    static let previousWords: Set<String> = ["previous", "prev", "back", "previous song", "previous track", "last song", "go back"]
    static let louderWords: Set<String> = ["louder", "turn it up", "turn up", "volume up", "turn it up a notch"]
    static let quieterWords: Set<String> = ["quieter", "softer", "turn it down", "turn down", "volume down", "lower the volume"]

    /// nil means "not a command, treat it as a song search".
    public static func parse(_ text: String) -> DJCommand? {
        var t = text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".!?, ").union(.whitespacesAndNewlines))
        t = t.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        for p in ["hey dj ", "dj ", "please "] where t.hasPrefix(p) { t.removeFirst(p.count) }
        if t.hasSuffix(" please") { t.removeLast(" please".count) }
        if t.isEmpty { return nil }

        if pauseWords.contains(t) { return .pause }
        if resumeWords.contains(t) { return .resume }
        if nextWords.contains(t) { return .next }
        if previousWords.contains(t) { return .previous }
        if louderWords.contains(t) { return .louder }
        if quieterWords.contains(t) { return .quieter }
        if t == "mute" { return .volume(0) }

        if let r = t.range(of: #"^(?:set )?(?:the )?(?:volume|vol)(?: to)? (\d{1,3})%?$"#, options: .regularExpression),
           let n = Int(t[r].filter(\.isNumber)) { return .volume(min(n, 100)) }

        // "play X" plays it now; "queue X" / "add X" only queue it. A trailing or leading "now" makes any of them play now.
        for (p, playsNow) in [("play ", true), ("put on ", true), ("queue ", false), ("add ", false)] where t.hasPrefix(p) {
            var rest = String(t.dropFirst(p.count))
            var now = playsNow
            if rest.hasSuffix(" now") { rest.removeLast(" now".count); now = true }
            else if rest.hasPrefix("now ") { rest.removeFirst("now ".count); now = true }
            rest = rest.trimmingCharacters(in: .whitespaces)
            if rest.isEmpty { return nil }
            return now ? .playNow(rest) : .queue(rest)
        }
        return nil
    }
}
