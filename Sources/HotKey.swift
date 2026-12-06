import AppKit
import Carbon

/// Atajo de teclado global. Usa la API de Carbon, que no pide permisos especiales.
final class HotKey {
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private let action: () -> Void
    private(set) var isRegistered = false

    init(keyCode: UInt32, modifiers: UInt32, action: @escaping () -> Void) {
        self.action = action

        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        let selfPointer = Unmanaged.passUnretained(self).toOpaque()

        InstallEventHandler(GetApplicationEventTarget(), { _, _, userData -> OSStatus in
            guard let userData else { return noErr }
            let hotKey = Unmanaged<HotKey>.fromOpaque(userData).takeUnretainedValue()
            DispatchQueue.main.async { hotKey.action() }
            return noErr
        }, 1, &spec, selfPointer, &handlerRef)

        let id = EventHotKeyID(signature: OSType(0x5050_4C53), id: 1) // "PPLS"
        let status = RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &hotKeyRef)
        isRegistered = status == noErr
    }

    deinit {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let handlerRef { RemoveEventHandler(handlerRef) }
    }
}

/// Mantiene registrado el atajo de los ajustes y permite cambiarlo o suspenderlo mientras se graba uno nuevo.
final class HotKeyCenter {
    static let shared = HotKeyCenter()
    var action: (() -> Void)?
    private var hotKey: HotKey?

    @discardableResult
    func register(keyCode: UInt32, modifiers: UInt32) -> Bool {
        hotKey = nil
        let candidate = HotKey(keyCode: keyCode, modifiers: modifiers) { [weak self] in self?.action?() }
        guard candidate.isRegistered else { return false }
        hotKey = candidate
        return true
    }

    func registerFromSettings() -> Bool {
        let s = AppSettings.shared
        return register(keyCode: s.hotKeyCode, modifiers: s.hotKeyModifiers)
    }

    func suspend() { hotKey = nil }

    // MARK: - Conversión desde NSEvent

    static func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if flags.contains(.command) { m |= UInt32(cmdKey) }
        if flags.contains(.option) { m |= UInt32(optionKey) }
        if flags.contains(.control) { m |= UInt32(controlKey) }
        if flags.contains(.shift) { m |= UInt32(shiftKey) }
        return m
    }

    static func display(for event: NSEvent) -> String {
        let flags = event.modifierFlags
        var s = ""
        if flags.contains(.control) { s += "⌃" }
        if flags.contains(.option) { s += "⌥" }
        if flags.contains(.shift) { s += "⇧" }
        if flags.contains(.command) { s += "⌘" }
        let special: [UInt16: String] = [
            49: "Espacio", 36: "↩", 48: "⇥", 51: "⌫", 53: "⎋",
            123: "←", 124: "→", 125: "↓", 126: "↑",
            122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
            98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
        ]
        if let name = special[event.keyCode] {
            s += name
        } else {
            s += (event.charactersIgnoringModifiers ?? "?").uppercased()
        }
        return s
    }
}
