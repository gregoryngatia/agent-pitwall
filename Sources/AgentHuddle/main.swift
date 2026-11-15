import AppKit
import Foundation
import HuddleCore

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
    server.start(
        onReady: { print("Agent Huddle listening on 127.0.0.1:\(port)") },
        onFailure: { error in
            FileHandle.standardError.write(Data("Agent Huddle: cannot listen on 127.0.0.1:\(port) (\(error)). Is another instance already running? Set HUDDLE_PORT to use a different port.\n".utf8))
            exit(1)
        })
    RunLoop.main.run()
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
    server.start(
        onReady: { print("Agent Huddle listening on 127.0.0.1:\(port)"); MainActor.assumeIsolated { auth.serverListening = true } },
        onFailure: { error in
            MainActor.assumeIsolated { auth.serverListening = false }
            let msg = "Cannot listen on 127.0.0.1:\(port) (\(error)). Another instance running? Set HUDDLE_PORT."
            FileHandle.standardError.write(Data("Agent Huddle: \(msg)\n".utf8))
            state.error = msg
        })
    server.getHandlers["/spotify/callback"] = { [auth] q in MainActor.assumeIsolated { auth.handleCallback(q) } }
    let dj = DJModel(auth: auth)
    let panel = PanelController(store: store, state: state, dj: dj)
    state.window = panel.panel
    installDebugSnapshot(panel.panel)
    let sound = SoundNotifier(store: store, ui: state)
    let menuBar = MenuBarController(store: store, ui: state, panel: panel.panel)
    withExtendedLifetime((scanner, server, panel, sound, menuBar, dj)) { app.run() }
    exit(0)
}

if CommandLine.arguments.contains("--headless") { runHeadless() }
MainActor.assumeIsolated { runApp() }
