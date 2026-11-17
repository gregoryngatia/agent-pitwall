import Carbon.HIToolbox

/// Global shortcut through Carbon; needs no Accessibility permission. init fails if the combination is taken.
final class Hotkey {
    private var ref: EventHotKeyRef?
    private let action: () -> Void

    init?(keyCode: Int, modifiers: Int, action: @escaping () -> Void) {
        self.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let handler: EventHandlerUPP = { _, _, me in
            let hk = Unmanaged<Hotkey>.fromOpaque(me!).takeUnretainedValue()
            DispatchQueue.main.async { hk.action() }
            return noErr
        }
        guard InstallEventHandler(GetApplicationEventTarget(), handler, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil) == noErr,
              RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), EventHotKeyID(signature: 0x48554444, id: 1),
                                  GetApplicationEventTarget(), 0, &ref) == noErr else { return nil }
    }
}
