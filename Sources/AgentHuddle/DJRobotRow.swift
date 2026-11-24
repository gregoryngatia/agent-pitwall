import SwiftUI
import AppKit
import Combine
import HuddleCore

let spotifyGreen = Color(red: 0.12, green: 0.84, blue: 0.38)

/// All DJ row state (no @State available on this machine).
@MainActor
final class DJModel: ObservableObject {
    enum Mode { case closed, setup, search }

    let auth: SpotifyAuth
    let api: SpotifyAPI
    @Published var mode = Mode.closed
    @Published var query = ""
    @Published var clientIDText = ""
    @Published var results: [Track] = []
    @Published var busy = false
    @Published var searched = false
    @Published private(set) var line = DJLines.generic[0]
    @Published private(set) var transient: String?
    var context: () -> DJContext = { DJContext() }
    private var lastQueuedAt: Date?
    private var transientToken = 0
    private var timer: Timer?
    private var bag: AnyCancellable?
    private var searchTask: Task<Void, Never>?

    init(auth: SpotifyAuth) {
        self.auth = auth
        api = SpotifyAPI(auth: auth)
        clientIDText = auth.clientID
        auth.onLoginResult = { [weak self] m in self?.say(m) }
        bag = auth.objectWillChange.sink { [weak self] _ in DispatchQueue.main.async { self?.objectWillChange.send() } }
    }

    /// Text shown in the bubble.
    var bubble: String {
        if let t = transient { return t }
        if auth.checking { return line }
        if !auth.connected && auth.keychainUnreadable { return auth.loginMessage ?? "Couldn't read the Spotify login from your Keychain — tap to reconnect" }
        if !auth.connected { return auth.loginMessage ?? "Tap me to connect Spotify, then I can queue your songs 🔌" }
        return line
    }

    func newLine() {
        var c = context()
        c.justQueued = lastQueuedAt.map { Date().timeIntervalSince($0) < 60 } ?? false
        line = DJLines.pick(c, previous: line)
    }

    /// Rotates the line every 25 s while `isLive()`; the view calls this on appear.
    func startRotation(isLive: @escaping () -> Bool) {
        newLine()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if isLive(), self?.transient == nil, self?.mode == .closed { self?.newLine() } }
        }
    }
    func stopRotation() { timer?.invalidate(); timer = nil }

    func say(_ text: String, seconds: Double = 8) {
        transient = text
        transientToken += 1
        let t = transientToken
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            if self?.transientToken == t { self?.transient = nil }
        }
    }

    func toggle() {
        transient = nil
        if mode != .closed { close(); return }
        if auth.checking { say("Checking your Spotify login…", seconds: 4); return }
        mode = auth.connected ? .search : .setup
        if mode == .search { results = []; searched = false }
    }

    /// Closes the card, stops any search, and hands keyboard focus back to the app the user was in.
    func close() {
        mode = .closed
        searchTask?.cancel(); searchTask = nil
        busy = false
        guard let w = NSApp.windows.first(where: { $0 is HuddlePanel }), w.isKeyWindow else { return }
        w.makeFirstResponder(nil)
        w.orderOut(nil)               // a key window that leaves the screen gives key status up
        w.orderFrontRegardless()      // and comes straight back, visible but not key
    }

    func connect() {
        auth.clientID = clientIDText
        auth.startLogin()
    }

    func disconnect() {
        auth.disconnect()
        close()
        results = []
    }

    func search() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !busy else { return }
        if let cmd = DJCommand.parse(q) { run(cmd); return }
        busy = true
        searchTask = Task {
            defer { if !Task.isCancelled { busy = false } }   // a cancelled search was already reset by close()
            do {
                let r = try await api.search(q)
                guard !Task.isCancelled, query.trimmingCharacters(in: .whitespacesAndNewlines) == q else { return }   // stale
                results = r; searched = true
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                say((error as? SpotifyError)?.errorDescription ?? "Search failed 😕"); results = []
            }
        }
    }

    /// Plain-text commands from the song box. Closes the card like queueing a song does; the bubble reports the result.
    func run(_ c: DJCommand) {
        close()
        query = ""
        results = []
        Task {
            do {
                switch c {
                case .pause: try await api.control("PUT", "pause"); say("paused ⏸️")
                case .resume: try await api.control("PUT", "play"); say("playing ▶️")
                case .next: try await api.control("POST", "next"); say("skipped ⏭️")
                case .previous: try await api.control("POST", "previous"); say("back one ⏮️")
                case .volume(let v): try await api.setVolume(v); say(v == 0 ? "muted 🔇" : "volume \(v)% 🔊")
                case .louder, .quieter:
                    let now = try await api.volume() ?? 50
                    let v = min(max(now + (c == .louder ? 15 : -15), 0), 100)
                    try await api.setVolume(v)
                    say("volume \(v)% " + (c == .louder ? "🔊" : "🔉"))
                case .queue(let q), .playNow(let q):
                    guard let t = try await api.search(q).first else { say("couldn't find \"\(q)\" 🤷"); return }
                    if case .playNow = c { try await api.play(uri: t.uri); say("playing: \(t.name) — \(t.artists) ▶️", seconds: 10) }
                    else { try await api.queue(uri: t.uri); say(DJLines.queued(track: t.name, artist: t.artists), seconds: 10) }
                    lastQueuedAt = Date()
                }
            } catch is CancellationError {
            } catch { say((error as? SpotifyError)?.errorDescription ?? "Couldn't do that 😕") }
        }
    }

    func queue(_ t: Track) {
        close()
        query = ""
        results = []
        Task {
            do {
                try await api.queue(uri: t.uri)
                lastQueuedAt = Date()
                say(DJLines.queued(track: t.name, artist: t.artists), seconds: 10)
            } catch is CancellationError {
            } catch { say((error as? SpotifyError)?.errorDescription ?? "Couldn't queue that 😕") }
        }
    }
}

// MARK: view

struct DJRobotRow: View {
    @EnvironmentObject var store: SessionStore
    @EnvironmentObject var ui: UIState
    @EnvironmentObject var dj: DJModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func context() -> DJContext {
        let live = store.visibleSessions.filter { $0.status != .ended }
        return DJContext(waiting: live.filter { $0.pending != nil }.count, working: live.filter { $0.status == .working }.count,
                         live: live.count, allIdle: !live.isEmpty && live.allSatisfy { $0.status == .idle },
                         hour: Calendar.current.component(.hour, from: Date()))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                DJRobotView(live: ui.panelVisible && !ui.collapsed && !reduceMotion)
                    .onTapGesture { dj.toggle() }
                Button { dj.toggle() } label: {
                    Text(dj.bubble).font(Theme.body).foregroundColor(.primary)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(BubbleShape().fill(spotifyGreen.opacity(0.12)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(dj.bubble)
                .accessibilityHint(dj.mode == .closed ? (dj.auth.connected ? "Opens song search" : "Opens Spotify setup") : "Closes the card")
            }
            switch dj.mode {
            case .setup: setupCard
            case .search: searchCard
            case .closed: EmptyView()
            }
        }
        .padding(10)
        .rowSurface()
        .padding([.horizontal, .bottom], 10)
        .onAppear {
            dj.context = { context() }
            dj.startRotation(isLive: { ui.panelVisible && !ui.collapsed })
        }
        .onDisappear { dj.stopRotation() }
        .onReceive(ui.$panelVisible.dropFirst()) { if $0 { dj.newLine() } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("DJ robot")
    }

    private var setupCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Connect Spotify").font(Theme.title).foregroundColor(.primary)
            step("1", "Create an app at developer.spotify.com/dashboard")
            step("2", "Add this exact Redirect URI:")
            HStack(spacing: 6) {
                Text(dj.auth.redirectURI).font(.system(size: 10, design: .monospaced)).foregroundColor(.primary)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                PillButton(label: "Copy", help: "Copy the redirect URI") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(dj.auth.redirectURI, forType: .string)
                    dj.say("Redirect URI copied 📋", seconds: 4)
                }
            }
            .padding(.leading, 16)
            step("3", "Tick \"Web API\", save, then paste the Client ID:")
            FieldView(placeholder: "Client ID", label: "Spotify Client ID", text: Binding(get: { dj.clientIDText }, set: { dj.clientIDText = $0 }),
                      onSubmit: { dj.connect() }, onCancel: { dj.close() })
                .frame(height: 22).padding(.horizontal, 6)
                .background(RoundedRectangle(cornerRadius: Theme.insetRadius, style: .continuous).fill(Theme.inset))
            HStack {
                PillButton(label: "Connect Spotify", prominent: true, help: "Connect Spotify in your browser") { dj.connect() }
                Spacer()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func step(_ n: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 4) {
            Text(n + ".").font(Theme.body).foregroundColor(spotifyGreen).frame(width: 12, alignment: .leading)
            Text(text).font(Theme.body).foregroundColor(Theme.dim).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var searchCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            FieldView(placeholder: "song, artist, skip, pause, volume 40…", label: "Search Spotify for a song or artist", text: Binding(get: { dj.query }, set: { dj.query = $0 }),
                      onSubmit: { dj.search() }, onCancel: { dj.close() })
                .frame(height: 22).padding(.horizontal, 6)
                .background(RoundedRectangle(cornerRadius: Theme.insetRadius, style: .continuous).fill(Theme.inset))
            if dj.busy { Text("Searching…").font(Theme.body).foregroundColor(Theme.dim) }
            else if dj.searched && dj.results.isEmpty { Text("Nothing found").font(Theme.body).foregroundColor(Theme.dim) }
            ForEach(dj.results) { t in
                Button { dj.queue(t) } label: {
                    HStack(spacing: 6) {
                        Text("\(t.name) — \(t.artists)").font(Theme.body).foregroundColor(.primary).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(t.duration).font(Theme.body).foregroundColor(Theme.dim)
                    }
                    .padding(.horizontal, 6).padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Theme.raised))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Queue \(t.name) by \(t.artists), \(t.duration)")
                .help("Add to queue")
            }
            Button { dj.disconnect() } label: {
                Text("Disconnect").font(.system(size: 10)).underline().foregroundColor(Theme.dim)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Disconnect Spotify and delete the saved login")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Rounded bubble with a small tail on the left, pointing at the robot.
struct BubbleShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path(roundedRect: CGRect(x: r.minX + 5, y: r.minY, width: r.width - 5, height: r.height), cornerRadius: 10)
        p.move(to: CGPoint(x: r.minX + 6, y: r.midY - 4))
        p.addLine(to: CGPoint(x: r.minX, y: r.midY))
        p.addLine(to: CGPoint(x: r.minX + 6, y: r.midY + 4))
        p.closeSubpath()
        return p
    }
}

// MARK: robot

struct DJRobotView: View {
    let live: Bool
    var body: some View {
        Group {
            if live {
                TimelineView(.animation(minimumInterval: 1.0 / 20)) { ctx in canvas(ctx.date.timeIntervalSinceReferenceDate) }
            } else {
                canvas(nil)
            }
        }
        .frame(width: 40, height: 40)
        .contentShape(Rectangle())
        .accessibilityHidden(true)   // the bubble button carries the label
    }

    private func canvas(_ t: Double?) -> some View {
        Canvas { gc, size in Self.draw(&gc, size: size, t: t) }
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(red: 0.88, green: 0.83, blue: 0.70)))
    }

    /// Same drawing language as RobotAvatar (28-unit grid, white head, dark ink face), plus headphones.
    private static func draw(_ gc: inout GraphicsContext, size: CGSize, t: Double?) {
        gc.scaleBy(x: size.width / 28, y: size.height / 28)
        let ink = Color(red: 0.19, green: 0.18, blue: 0.17), head = Color(red: 0.96, green: 0.94, blue: 0.88)
        let amber = Color(red: 0.87, green: 0.52, blue: 0.18)
        // ~120 bpm: one beat every 0.5 s
        let beat = t.map { sin($0 * 2 * .pi / 0.5) } ?? 0
        var g = gc
        g.translateBy(x: 0, y: CGFloat(abs(beat)) * -1.2 + 0.6)
        g.translateBy(x: 14, y: 17.5); g.rotate(by: .radians(beat * 0.05)); g.translateBy(x: -14, y: -17.5)
        // A broad chassis and side details keep the DJ distinct at widget scale.
        g.fill(Path(roundedRect: CGRect(x: 8, y: 21, width: 12, height: 4), cornerRadius: 1.5), with: .color(ink.opacity(0.72)))
        g.fill(Path(roundedRect: CGRect(x: 6, y: 11, width: 16, height: 13), cornerRadius: 4), with: .color(head))
        g.stroke(Path(roundedRect: CGRect(x: 6, y: 11, width: 16, height: 13), cornerRadius: 4), with: .color(ink.opacity(0.32)), lineWidth: 0.8)
        // headband
        var band = Path()
        band.move(to: CGPoint(x: 4.2, y: 17))
        band.addCurve(to: CGPoint(x: 23.8, y: 17), control1: CGPoint(x: 4.2, y: 2.5), control2: CGPoint(x: 23.8, y: 2.5))
        g.stroke(band, with: .color(ink), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
        // ear cups
        let pulse = 1 + 0.12 * CGFloat(max(0, beat))
        for x in [2.6, 21.6] {
            let w = 3.8 * pulse
            let cup = CGRect(x: x + (x < 10 ? 3.8 - w : 0), y: 14.5, width: w, height: 7.5)
            g.fill(Path(roundedRect: cup, cornerRadius: 1.8), with: .color(ink))
            g.fill(Path(roundedRect: cup.insetBy(dx: 0.8, dy: 1), cornerRadius: 1), with: .color(amber))
        }
        // eyes: blink about every 3 s
        let blink = t.map { 1 - (fmod($0, 3) < 0.12 ? 0.9 : 0) } ?? 1
        for cx in [10.5, 17.5] {
            let h = 4.2 * blink
            g.fill(Path(ellipseIn: CGRect(x: cx - 1.9, y: 16.5 - h / 2, width: 3.8, height: h)), with: .color(ink))
        }
        // smile widens on the beat
        var m = Path()
        m.move(to: CGPoint(x: 11, y: 20.8))
        m.addQuadCurve(to: CGPoint(x: 17, y: 20.8), control: CGPoint(x: 14, y: 20.8 + 2.2 + 1.0 * max(0, beat)))
        g.stroke(m, with: .color(ink), style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
    }
}

// MARK: text field that can take keys in the non-activating panel

private final class FocusField: NSTextField {
    /// The app has no Edit menu, so Cmd+V/C/X/A/Z would go nowhere: handle them here.
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        guard e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, let ed = currentEditor() as? NSTextView,
              let c = e.charactersIgnoringModifiers else { return super.performKeyEquivalent(with: e) }
        switch c {
        case "v": ed.paste(nil)
        case "c": ed.copy(nil)
        case "x": ed.cut(nil)
        case "a": ed.selectAll(nil)
        case "z": ed.undoManager?.undo()
        default: return super.performKeyEquivalent(with: e)
        }
        return true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        DispatchQueue.main.async { [weak self] in   // the panel can become key without activating the app
            guard let self, let w = self.window else { return }
            w.makeKey()
            w.makeFirstResponder(self)
        }
    }
}

struct FieldView: NSViewRepresentable {
    let placeholder: String
    let label: String
    @Binding var text: String
    let onSubmit: () -> Void
    let onCancel: () -> Void

    func makeNSView(context: Context) -> NSTextField {
        let f = FocusField()
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.textColor = .labelColor
        f.font = .systemFont(ofSize: 11)
        f.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [.foregroundColor: NSColor.secondaryLabelColor, .font: NSFont.systemFont(ofSize: 11)])
        f.setAccessibilityLabel(label)
        f.delegate = context.coordinator
        f.cell?.isScrollable = true
        f.cell?.usesSingleLineMode = true
        return f
    }

    func updateNSView(_ f: NSTextField, context: Context) {
        context.coordinator.parent = self
        if f.stringValue != text { f.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: FieldView
        init(_ p: FieldView) { parent = p }
        func controlTextDidChange(_ n: Notification) {
            if let f = n.object as? NSTextField { parent.text = f.stringValue }
        }
        func control(_ c: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
            if sel == #selector(NSResponder.insertNewline(_:)) { parent.onSubmit(); return true }
            if sel == #selector(NSResponder.cancelOperation(_:)) { parent.onCancel(); return true }
            return false
        }
    }
}
