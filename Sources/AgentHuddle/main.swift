import AppKit
import Foundation
import HuddleCore
import ServiceManagement

/// The lobby page folder: swift build puts it in a resource bundle next to the binary; the .app keeps it in Resources.
/// (Not Bundle.module: that crashes when the bundle is missing.) HUDDLE_LOBBY_WEB overrides, for page development.
func lobbyWebFolder() -> URL? {
    var c: [URL] = []
    if let w = ProcessInfo.processInfo.environment["HUDDLE_LOBBY_WEB"], !w.isEmpty { c.append(URL(fileURLWithPath: w, isDirectory: true)) }
    if let exe = Bundle.main.executableURL?.deletingLastPathComponent() { c.append(exe.appendingPathComponent("AgentHuddle_AgentHuddle.bundle/Contents/Resources/LobbyWeb")) }
    if let res = Bundle.main.resourceURL { c += [res.appendingPathComponent("AgentHuddle_AgentHuddle.bundle/Contents/Resources/LobbyWeb"), res.appendingPathComponent("AgentHuddle_AgentHuddle.bundle/LobbyWeb"), res.appendingPathComponent("LobbyWeb")] }
    return c.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("index.html").path) }
}

func runHeadless() -> Never {
    MainActor.assumeIsolated { runHeadlessOnMain() }
    fatalError("unreachable")
}

@MainActor
func runHeadlessOnMain() {
    setvbuf(stdout, nil, _IOLBF, 0)
    let store = SessionStore()
    let scanner = LiveSessionScanner(store: store)
    scanner.start()
    let codex = CodexScanner()
    codex.start()
    let port = HuddleServer.envPort
    let server = HuddleServer(store: store, port: port)
    server.codexProvider = { codex.sessions }
    if HuddleServer.envDebug {
        server.getHandlers["/debug/codex"] = { _ in
            MainActor.assumeIsolated {
                let data = (try? JSONEncoder().encode(codex.sessions)) ?? Data("[]".utf8)
                return (200, String(decoding: data, as: UTF8.self))
            }
        }
    }
    server.configureLobby(web: lobbyWebFolder(), pack: nil)
    server.start(
        onReady: { print("Agent Huddle listening on 127.0.0.1:\(port)") },
        onFailure: { error in
            FileHandle.standardError.write(Data("Agent Huddle: cannot listen on 127.0.0.1:\(port) (\(error)). Is another instance already running? Set HUDDLE_PORT to use a different port.\n".utf8))
            exit(1)
        })
    RunLoop.main.run()
}

/// Polls Spotify's player every 5 s, but only while a lobby page keeps asking for /lobby/state.
@MainActor
final class LobbyMusicPoller {
    private let api: SpotifyAPI, auth: SpotifyAuth, server: HuddleServer
    private var timer: Timer?
    private var lastTouch = Date.distantPast
    init(api: SpotifyAPI, auth: SpotifyAuth, server: HuddleServer) { self.api = api; self.auth = auth; self.server = server }

    func touch() {
        lastTouch = Date()
        guard timer == nil else { return }
        poll()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self, Date().timeIntervalSince(self.lastTouch) < 8 else { t.invalidate(); self?.timer = nil; self?.server.musicPlaying = false; return }
                self.poll()
            }
        }
    }

    private func poll() {
        guard auth.connected else { server.musicPlaying = false; return }
        Task { @MainActor in server.musicPlaying = (try? await api.isPlaying()) ?? false }
    }
}

/// Opening the app again (Spotlight, Finder, Launchpad) while it already runs brings the panel back.
@MainActor
final class ReopenDelegate: NSObject, NSApplicationDelegate {
    var onReopen: () -> Void = {}
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { onReopen(); return true }
}

@MainActor
func runApp() -> Never {
    setvbuf(stdout, nil, _IOLBF, 0)
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)   // Dock icon: a visible way to reopen it, and computer-use tooling skips accessory apps
    let store = SessionStore()
    let state = UIState()
    let scanner = LiveSessionScanner(store: store)
    scanner.start()
    let codex = CodexScanner()
    codex.start()
    let port = HuddleServer.envPort
    let server = HuddleServer(store: store, port: port)
    server.codexProvider = { codex.sessions }
    if HuddleServer.envDebug {
        server.getHandlers["/debug/codex"] = { _ in
            MainActor.assumeIsolated {
                let data = (try? JSONEncoder().encode(codex.sessions)) ?? Data("[]".utf8)
                return (200, String(decoding: data, as: UTF8.self))
            }
        }
    }
    let auth = SpotifyAuth(port: port)
    server.configureLobby(web: lobbyWebFolder(), pack: nil)
    server.start(
        onReady: { print("Agent Huddle listening on 127.0.0.1:\(port)"); MainActor.assumeIsolated { auth.serverListening = true } },
        onFailure: { error in
            MainActor.assumeIsolated { auth.serverListening = false }
            let msg = "Cannot listen on 127.0.0.1:\(port) (\(error)). Another instance running? Set HUDDLE_PORT."
            FileHandle.standardError.write(Data("Agent Huddle: \(msg)\n".utf8))
            state.error = msg
        })
    server.getHandlers["/spotify/callback"] = { [auth] q in MainActor.assumeIsolated { auth.handleCallback(q) } }
    let musicPoller = LobbyMusicPoller(api: SpotifyAPI(auth: auth), auth: auth, server: server)
    server.onLobbyPoll = { MainActor.assumeIsolated { musicPoller.touch() } }
    let queuedObserver = NotificationCenter.default.addObserver(forName: .huddleSongQueued, object: nil, queue: .main) { _ in
        MainActor.assumeIsolated { server.noteSongQueued() }
    }
    let dj = DJModel(auth: auth)
    if HuddleServer.envDebug {   // testing without clicking: POST {"text":"skip"} runs the command, GET returns the bubble text
        server.debugPostHandlers["/debug/dj"] = { body in
            let text = ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["text"] as? String ?? ""
            return MainActor.assumeIsolated {
                guard let c = DJCommand.parse(text) else { return (400, Data("not a command".utf8)) }
                dj.run(c)
                return (200, Data("ok".utf8))
            }
        }
        server.getHandlers["/debug/dj"] = { _ in MainActor.assumeIsolated { (200, dj.bubble) } }
    }
    let panel = PanelController(store: store, state: state, dj: dj, codex: codex)
    state.window = panel.panel
    installDebugSnapshot(panel.panel)
    let sound = SoundNotifier(store: store, ui: state)
    let presence = PresenceController(store: store, ui: state, panel: panel.panel, server: server)
    let menuBar = MenuBarController(store: store, ui: state, panel: panel.panel, presence: presence)
    let reopen = ReopenDelegate()   // NSApplication.delegate is weak: keep it alive below
    reopen.onReopen = { if !presence.willHide { presence.toggle() } }
    app.delegate = reopen
    withExtendedLifetime((scanner, codex, server, panel, sound, menuBar, presence, dj, musicPoller, queuedObserver, reopen)) { app.run() }
    exit(0)
}

/// `--login-item on|off|status`: does what the menu's "Launch at Login" does for the .app this binary lives in, prints the result, exits.
func runLoginItem(_ arg: String?) -> Never {
    guard Bundle.main.bundleIdentifier != nil else { print("run this from inside the .app: /Applications/AgentHuddle.app/Contents/MacOS/AgentHuddle"); exit(2) }
    let svc = SMAppService.mainApp
    do {
        switch arg {
        case "on": if svc.status != .enabled { try svc.register() }
        case "off": if svc.status == .enabled { try svc.unregister() }
        default: break
        }
    } catch { print("login item failed: \(error)"); exit(1) }
    switch svc.status {
    case .enabled: print("login item: on")
    case .requiresApproval: print("login item: needs approval in System Settings > General > Login Items")
    default: print("login item: off")
    }
    exit(0)
}

if let i = CommandLine.arguments.firstIndex(of: "--login-item") { runLoginItem(CommandLine.arguments.dropFirst(i + 1).first) }
if CommandLine.arguments.contains("--headless") { runHeadless() }
MainActor.assumeIsolated { runApp() }
