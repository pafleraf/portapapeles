import AppKit
import SwiftUI

final class PanelState: ObservableObject {
    @Published var query = "" {
        didSet { if query != oldValue { selection = 0 } }
    }
    @Published var selection = 0
    /// Elementos marcados para pegarlos juntos, en el orden en que se marcaron.
    @Published var marked: [UUID] = []
    /// Textos largos para buscar; solo se cargan mientras el historial está abierto.
    @Published var searchTexts: [UUID: String] = [:]
    /// Última posición del ratón: si no cambia, el paso por encima de una fila es por desplazamiento, no por el ratón.
    var lastMouse: NSPoint = .zero
}

/// Ventana sin bordes que acepta teclado.
final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class PanelController: NSObject, NSWindowDelegate {
    private let store: HistoryStore
    private let monitor: ClipboardMonitor
    private let settings: AppSettings
    let state = PanelState()
    var openSettings: (() -> Void)?

    private let panel: KeyPanel
    private var keyMonitor: Any?
    private var previousApp: NSRunningApplication?
    private var isHiding = false

    static let listWidth: CGFloat = 440
    static let previewWidth: CGFloat = 340
    static let height: CGFloat = 500

    private var size: NSSize {
        NSSize(width: Self.listWidth + (settings.showPreview ? Self.previewWidth : 0), height: Self.height)
    }

    init(store: HistoryStore, monitor: ClipboardMonitor, settings: AppSettings) {
        self.store = store
        self.monitor = monitor
        self.settings = settings
        panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: Self.listWidth, height: Self.height),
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

    var visibleItems: [ClipItem] { HistoryFilter.apply(store.items, query: state.query, texts: state.searchTexts) }

    func toggle() {
        panel.isVisible ? hide(activatePrevious: true) : show()
    }

    func show(keepQuery: Bool = false) {
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApp = front
        }
        if !keepQuery {
            state.query = ""
            state.selection = 0
            state.marked = []
        }
        state.lastMouse = NSEvent.mouseLocation

        let view = HistoryView(store: store, state: state, settings: settings,
                               onChoose: { [weak self] item, mode in self?.choose(item, mode: mode) },
                               onRename: { [weak self] item in self?.rename(item) })
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: size)
        panel.contentView = hosting
        panel.setContentSize(size)
        positionNearMouse()

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        installKeyMonitor()

        if state.searchTexts.isEmpty {
            store.loadSearchTexts { [weak self] texts in
                guard let self, self.panel.isVisible else { return }
                self.state.searchTexts = texts
            }
        }
    }

    func hide(activatePrevious: Bool) {
        guard panel.isVisible, !isHiding else { return }
        isHiding = true
        removeKeyMonitor()
        panel.orderOut(nil)
        // Al cerrar se libera todo lo que solo sirve con el historial abierto:
        // la interfaz, las miniaturas, las vistas previas y los textos de búsqueda.
        panel.contentView = nil
        ThumbnailCache.clear()
        PreviewCache.clear()
        state.searchTexts = [:]
        isHiding = false
        if activatePrevious, let previousApp {
            if #available(macOS 14.0, *) { NSApp.yieldActivation(to: previousApp) }
            previousApp.activate(options: [])
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        hide(activatePrevious: false)
    }

    // MARK: - Elegir

    enum ChooseMode {
        case pasteDefault     // ↩
        case pasteAlternate   // ⇧↩: lo contrario del ajuste (con/sin formato)
        case copyOnly         // ⌥↩
    }

    private func choose(_ item: ClipItem, mode: ChooseMode) {
        // Si hay elementos marcados, se pegan todos juntos.
        let marked = state.marked.compactMap { id in store.items.first { $0.id == id } }
        let ok: Bool
        if !marked.isEmpty {
            ok = store.writeToPasteboard(joined: marked)
        } else {
            let formatted = mode == .pasteAlternate ? !settings.pasteFormatted : settings.pasteFormatted
            ok = store.writeToPasteboard(item, formatted: formatted)
            store.bump(item)
        }
        monitor.ignoreCurrentChange()
        guard ok else { NSSound.beep(); return }

        let target = previousApp
        let shouldPaste = mode != .copyOnly && settings.autoPaste

        if shouldPaste && !Paster.isTrusted {
            hide(activatePrevious: false)
            Paster.showPermissionAlert()
            target?.activate(options: [])
            return
        }
        hide(activatePrevious: !shouldPaste)
        if shouldPaste { Paster.paste(into: target) }
    }

    private func toggleMark(_ item: ClipItem) {
        if let i = state.marked.firstIndex(of: item.id) {
            state.marked.remove(at: i)
        } else {
            state.marked.append(item.id)
        }
    }

    func rename(_ item: ClipItem) {
        hide(activatePrevious: false)
        let alert = NSAlert()
        alert.messageText = "Nombre del fragmento"
        alert.informativeText = "Con nombre, el elemento queda fijado y puedes buscarlo por ese nombre. Déjalo vacío para quitarlo."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.stringValue = item.name ?? ""
        field.placeholderString = "Por ejemplo: Consentimiento biológico"
        alert.accessoryView = field
        alert.addButton(withTitle: "Guardar")
        alert.addButton(withTitle: "Cancelar")
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            store.rename(item, to: field.stringValue)
        }
        show(keepQuery: true)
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
        let items = visibleItems
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let selected: ClipItem? = items.indices.contains(state.selection) ? items[state.selection] : nil

        switch event.keyCode {
        case 53: // Esc: primero quita las marcas; si no hay, cierra
            if state.marked.isEmpty { hide(activatePrevious: true) } else { state.marked = [] }
            return true
        case 125: // ↓
            if !items.isEmpty { state.selection = min(state.selection + 1, items.count - 1) }
            return true
        case 126: // ↑
            state.selection = max(state.selection - 1, 0)
            return true
        case 36, 76: // ↩
            if let selected {
                let mode: ChooseMode = flags.contains(.option) ? .copyOnly
                    : flags.contains(.shift) ? .pasteAlternate : .pasteDefault
                choose(selected, mode: mode)
            }
            return true
        case 48: // ⇥ marca o desmarca y baja
            if let selected {
                toggleMark(selected)
                if state.selection < items.count - 1 { state.selection += 1 }
            }
            return true
        case 51 where flags.contains(.option): // ⌥⌫ borra
            if let selected {
                state.marked.removeAll { $0 == selected.id }
                store.delete(selected)
                let remaining = visibleItems.count
                state.selection = max(0, min(state.selection, remaining - 1))
            }
            return true
        case 35 where flags.contains(.option): // ⌥P fija (keyCode, porque ⌥P escribe "π")
            if let selected { store.togglePin(selected) }
            return true
        case 15 where flags.contains(.option): // ⌥R nombre
            if let selected { DispatchQueue.main.async { self.rename(selected) } }
            return true
        case 43 where flags.contains(.command): // ⌘, ajustes
            hide(activatePrevious: false)
            openSettings?()
            return true
        default:
            break
        }

        // ⌘1 … ⌘9 pegan directamente
        if flags.contains(.command),
           let ch = event.charactersIgnoringModifiers,
           let n = Int(ch), (1...9).contains(n) {
            if items.indices.contains(n - 1) { choose(items[n - 1], mode: .pasteDefault) }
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

enum HistoryFilter {
    /// Fijados primero, luego el resto en orden de uso. Busca en el nombre, el texto y la app de origen.
    static func apply(_ items: [ClipItem], query: String, texts: [UUID: String]) -> [ClipItem] {
        let ordered = items.filter { $0.pinned } + items.filter { !$0.pinned }
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return ordered }
        return ordered.filter {
            ($0.name ?? "").localizedCaseInsensitiveContains(q)
                || $0.title.localizedCaseInsensitiveContains(q)
                || (texts[$0.id] ?? "").localizedCaseInsensitiveContains(q)
                || ($0.sourceApp ?? "").localizedCaseInsensitiveContains(q)
        }
    }
}
