import AppKit
import SwiftUI

final class PanelState: ObservableObject {
    @Published var query = "" {
        didSet { if query != oldValue { selection = 0 } }
    }
    @Published var selection = 0
}

/// Ventana sin bordes que acepta teclado.
final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class PanelController: NSObject, NSWindowDelegate {
    private let store: HistoryStore
    private let monitor: ClipboardMonitor
    let state = PanelState()

    private let panel: KeyPanel
    private var keyMonitor: Any?
    private var previousApp: NSRunningApplication?
    private var isHiding = false
    private let size = NSSize(width: 440, height: 480)

    init(store: HistoryStore, monitor: ClipboardMonitor) {
        self.store = store
        self.monitor = monitor
        panel = KeyPanel(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.borderless],
                         backing: .buffered,
                         defer: true)
        super.init()
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.delegate = self
    }

    var isVisible: Bool { panel.isVisible }

    func toggle() {
        panel.isVisible ? hide(activatePrevious: true) : show()
    }

    func show() {
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApp = front
        }
        state.query = ""
        state.selection = 0

        let view = HistoryView(store: store, state: state) { [weak self] item, paste in
            self?.choose(item, paste: paste)
        }
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: size)
        panel.contentView = hosting
        panel.setContentSize(size)
        positionNearMouse()

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        installKeyMonitor()
    }

    func hide(activatePrevious: Bool) {
        guard panel.isVisible, !isHiding else { return }
        isHiding = true
        removeKeyMonitor()
        panel.orderOut(nil)
        isHiding = false
        if activatePrevious, let previousApp {
            if #available(macOS 14.0, *) { NSApp.yieldActivation(to: previousApp) }
            previousApp.activate(options: [])
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        hide(activatePrevious: false)
    }

    // MARK: - Elegir un elemento

    private func choose(_ item: ClipItem, paste: Bool) {
        store.writeToPasteboard(item)
        monitor.ignoreCurrentChange()
        store.bump(item)

        let target = previousApp
        let shouldPaste = paste && Prefs.autoPaste

        if shouldPaste && !Paster.isTrusted {
            hide(activatePrevious: false)
            Paster.showPermissionAlert()
            target?.activate(options: [])
            return
        }

        hide(activatePrevious: !shouldPaste)
        if shouldPaste {
            Paster.paste(into: target)
        }
    }

    // MARK: - Teclado

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel.isKeyWindow else { return event }
            return self.handle(event) ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    /// Devuelve true si la tecla se ha gestionado aquí.
    private func handle(_ event: NSEvent) -> Bool {
        let items = HistoryFilter.apply(store.items, query: state.query)
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let selected: ClipItem? = items.indices.contains(state.selection) ? items[state.selection] : nil

        switch event.keyCode {
        case 53: // Esc
            hide(activatePrevious: true)
            return true
        case 125: // Flecha abajo
            if !items.isEmpty { state.selection = min(state.selection + 1, items.count - 1) }
            return true
        case 126: // Flecha arriba
            state.selection = max(state.selection - 1, 0)
            return true
        case 36, 76: // Intro
            if let selected { choose(selected, paste: !flags.contains(.option)) }
            return true
        case 51 where flags.contains(.option): // ⌥⌫ borra el elemento
            if let selected {
                store.delete(selected)
                let remaining = HistoryFilter.apply(store.items, query: state.query).count
                state.selection = max(0, min(state.selection, remaining - 1))
            }
            return true
        default:
            break
        }

        // ⌥P fija o desfija. Se usa keyCode 35 (tecla P) porque ⌥P escribe "π".
        if event.keyCode == 35 && flags.contains(.option) {
            if let selected { store.togglePin(selected) }
            return true
        }

        // ⌘1 … ⌘9 pegan directamente
        if flags.contains(.command),
           let ch = event.charactersIgnoringModifiers,
           let n = Int(ch), (1...9).contains(n) {
            if items.indices.contains(n - 1) { choose(items[n - 1], paste: true) }
            return true
        }
        return false
    }

    // MARK: - Posición

    private func positionNearMouse() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        // El ratón queda sobre la barra de búsqueda, así no selecciona ninguna fila al abrir.
        var origin = NSPoint(x: mouse.x - 16, y: mouse.y - size.height + 16)
        origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
        origin.y = min(max(origin.y, visible.minY + 8), visible.maxY - size.height - 8)
        panel.setFrameOrigin(origin)
    }
}
