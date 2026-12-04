import AppKit
import Carbon
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let store = HistoryStore()
    lazy var monitor = ClipboardMonitor(store: store)
    lazy var panel = PanelController(store: store, monitor: monitor)

    private var statusItem: NSStatusItem!
    private var hotKey: HotKey?
    private let menu = NSMenu()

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

        // ⇧⌘C abre y cierra el historial
        hotKey = HotKey(keyCode: UInt32(kVK_ANSI_C),
                        modifiers: UInt32(cmdKey | shiftKey)) { [weak self] in
            self?.panel.toggle()
        }

        // Si falta el permiso para pegar, macOS muestra su aviso al arrancar.
        if Prefs.autoPaste && !Paster.isTrusted {
            Paster.requestAccess()
        }
    }

    // Clic izquierdo: historial. Clic derecho (o ctrl+clic): menú de opciones.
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

        let open = addItem("Abrir historial", #selector(openHistory))
        open.keyEquivalent = "c"
        open.keyEquivalentModifierMask = [.command, .shift]

        menu.addItem(.separator())

        addItem("Pausar captura", #selector(togglePause)).state = monitor.paused ? .on : .off
        addItem("Pegar automáticamente al elegir", #selector(toggleAutoPaste)).state = Prefs.autoPaste ? .on : .off

        let sizeItem = NSMenuItem(title: "Tamaño del historial", action: nil, keyEquivalent: "")
        let sizeMenu = NSMenu()
        for n in [50, 100, 200, 500, 1000] {
            let item = NSMenuItem(title: "\(n) elementos", action: #selector(setSize(_:)), keyEquivalent: "")
            item.target = self
            item.tag = n
            item.state = store.maxItems == n ? .on : .off
            sizeMenu.addItem(item)
        }
        sizeItem.submenu = sizeMenu
        menu.addItem(sizeItem)

        addItem("Abrir al iniciar sesión", #selector(toggleLogin)).state =
            SMAppService.mainApp.status == .enabled ? .on : .off

        if Paster.isTrusted {
            addItem("Permiso de Accesibilidad: concedido", #selector(askAccessibility)).isEnabled = false
        } else {
            addItem("⚠️ Falta permiso para pegar: activarlo…", #selector(askAccessibility))
        }

        menu.addItem(.separator())
        addItem("Borrar historial…", #selector(clearHistory))
        addItem("Mostrar carpeta de datos", #selector(showDataFolder))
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

    // MARK: - Acciones del menú

    @objc private func openHistory() { panel.show() }

    @objc private func togglePause() { monitor.paused.toggle() }

    @objc private func toggleAutoPaste() { Prefs.autoPaste.toggle() }

    @objc private func setSize(_ sender: NSMenuItem) { store.maxItems = sender.tag }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            showAlert("No se pudo cambiar el inicio automático",
                      "Mueve la app a la carpeta Aplicaciones y vuelve a intentarlo.\n\n\(error.localizedDescription)")
        }
    }

    @objc private func askAccessibility() {
        Paster.requestAccess()
        Paster.openAccessibilitySettings()
    }

    @objc private func clearHistory() {
        let alert = NSAlert()
        alert.messageText = "¿Borrar el historial?"
        alert.informativeText = "Los elementos fijados se conservan."
        alert.addButton(withTitle: "Borrar")
        alert.addButton(withTitle: "Cancelar")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            store.clearUnpinned()
        }
    }

    @objc private func showDataFolder() {
        NSWorkspace.shared.activateFileViewerSelecting([store.folder])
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
