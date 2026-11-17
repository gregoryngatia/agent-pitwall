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
    let port = HuddleServer.envPort
    let server = HuddleServer(store: store, port: port)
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

@MainActor
func runApp() -> Never {
    setvbuf(stdout, nil, _IOLBF, 0)
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let store = SessionStore()
    let state = UIState()
    let scanner = LiveSessionScanner(store: store)
    scanner.start()
    let port = HuddleServer.envPort
    let server = HuddleServer(store: store, port: port)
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
    let panel = PanelController(store: store, state: state, dj: dj)
    state.window = panel.panel
    installDebugSnapshot(panel.panel)
    let sound = SoundNotifier(store: store, ui: state)
    let presence = PresenceController(store: store, ui: state, panel: panel.panel, server: server)
    let menuBar = MenuBarController(store: store, ui: state, panel: panel.panel, presence: presence)
    withExtendedLifetime((scanner, server, panel, sound, menuBar, presence, dj, musicPoller, queuedObserver)) { app.run() }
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
