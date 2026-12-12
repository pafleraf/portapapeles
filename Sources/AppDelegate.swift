import AppKit
import Combine

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let settings = AppSettings.shared
    lazy var store: HistoryStore = {
        let made = makeHistoryStorage()
        return HistoryStore(settings: settings, storage: made.storage, startupProblem: made.problem)
    }()
    lazy var monitor = ClipboardMonitor(store: store, settings: settings)
    lazy var panel = PanelController(store: store, monitor: monitor, settings: settings)
    lazy var settingsWindow = SettingsWindowController(store: store)

    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private var expiryTimer: Timer?
    private var expiryObserver: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "doc.on.clipboard",
                                   accessibilityDescription: "Portapapeles")
            button.target = self
            button.action = #selector(statusClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        menu.delegate = self

        monitor.start()
        panel.openSettings = { [weak self] in self?.settingsWindow.show() }

        HotKeyCenter.shared.action = { [weak self] in self?.panel.toggle() }
        if !HotKeyCenter.shared.registerFromSettings() {
            showAlert("El atajo \(settings.hotKeyDisplay) no está disponible",
                      "Lo usa otra app o el sistema. Elige otro en Ajustes.")
            settingsWindow.show()
        }

        // Caducidad: el temporizador solo existe si el borrado automático está activado.
        expiryObserver = settings.$expiryHours.sink { [weak self] hours in
            self?.configureExpiryTimer(hours: hours)
        }

        if let problem = store.loadProblem {
            showAlert("Aviso sobre el historial", problem)
        }

        // Si falta el permiso para pegar, macOS muestra su aviso al arrancar.
        if settings.autoPaste && !Paster.isTrusted {
            Paster.requestAccess()
        }
    }

    private func configureExpiryTimer(hours: Int) {
        expiryTimer?.invalidate()
        expiryTimer = nil
        guard hours > 0 else { return }
        let t = Timer(timeInterval: 60, repeats: true) { [weak self] _ in self?.store.purgeExpired() }
        t.tolerance = 20
        RunLoop.main.add(t, forMode: .common)
        expiryTimer = t
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.flush()
    }

    // Clic izquierdo: historial. Clic derecho (o ctrl+clic): menú.
    @objc private func statusClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else {
            panel.toggle()
        }
    }

    // MARK: - Menú

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        addItem("Abrir historial (\(settings.hotKeyDisplay))", #selector(openHistory))
        menu.addItem(.separator())
        addItem("Pausar captura", #selector(togglePause)).state = monitor.paused ? .on : .off
        if !Paster.isTrusted {
            addItem("⚠️ Falta permiso para pegar: activarlo…", #selector(askAccessibility))
        }
        menu.addItem(.separator())
        let prefs = addItem("Ajustes…", #selector(openSettings))
        prefs.keyEquivalent = ","
        addItem("Borrar historial…", #selector(clearHistory))
        menu.addItem(.separator())
        addItem("Salir", #selector(quit)).keyEquivalent = "q"
    }

    @discardableResult
    private func addItem(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        return item
    }

    @objc private func openHistory() { panel.show() }
    @objc private func togglePause() { monitor.paused.toggle() }
    @objc private func openSettings() { settingsWindow.show() }

    @objc private func askAccessibility() {
        Paster.requestAccess()
        Paster.openAccessibilitySettings()
    }

    @objc private func clearHistory() {
        let alert = NSAlert()
        alert.messageText = "¿Borrar el historial?"
        alert.informativeText = "Los elementos fijados y los fragmentos con nombre se conservan."
        alert.addButton(withTitle: "Borrar")
        alert.addButton(withTitle: "Cancelar")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            store.clearUnpinned()
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }

    private func showAlert(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
