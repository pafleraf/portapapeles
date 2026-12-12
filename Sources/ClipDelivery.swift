import AppKit

/// Cómo se ha elegido el elemento en el panel.
enum DeliveryMode {
    case pasteDefault     // ↩
    case pasteAlternate   // ⇧↩: lo contrario del ajuste (con/sin formato)
    case copyOnly         // ⌥↩
}

/// Lo que la entrega necesita de macOS.
protocol DeliverySystem {
    /// Sustituye el portapapeles por estos elementos, cada uno con sus formatos.
    func write(_ items: [[(type: String, data: Data)]]) -> Bool
    /// Sustituye el portapapeles por un texto sin formato.
    func write(text: String) -> Bool
    /// true si hay permiso de Accesibilidad para pulsar ⌘V.
    var canPaste: Bool { get }
    func showPermissionAlert()
    func activate(_ app: NSRunningApplication?)
    /// Devuelve el foco a `app` y pulsa ⌘V.
    func paste(into app: NSRunningApplication?)
    func beep()
}

/// Entrega: pone lo elegido en el portapapeles y, si toca, lo pega en la app donde estabas.
///
/// El orden importa y vive solo aquí: escribir, avisar al vigilante (para que no guarde
/// otra vez lo que acaba de escribir la propia app), cerrar el panel y pegar.
final class ClipDelivery {
    private let history: HistoryStore
    private let settings: AppSettings
    private let system: DeliverySystem
    private let ownWrite: () -> Void

    init(history: HistoryStore, settings: AppSettings,
         system: DeliverySystem, ownWrite: @escaping () -> Void) {
        self.history = history
        self.settings = settings
        self.system = system
        self.ownWrite = ownWrite
    }

    /// Con `marked` no vacío se pegan todos juntos, uno por línea y en el orden marcado (las imágenes se omiten),
    /// y suben al principio del historial en ese mismo orden.
    /// `closePanel(true)` cierra el panel y devuelve el foco a la app de destino.
    func deliver(_ item: ClipItem, marked: [ClipItem], mode: DeliveryMode,
                 to target: NSRunningApplication?,
                 closePanel: (_ reactivateTarget: Bool) -> Void) {
        let formatted = mode == .pasteAlternate ? !settings.pasteFormatted : settings.pasteFormatted
        let ok: Bool
        if !marked.isEmpty {
            let pasted = marked.filter { $0.kind != .image }
            ok = writeJoined(pasted, formatted: formatted)
            // El primero marcado queda arriba del todo.
            if ok { for m in pasted.reversed() { history.bump(m) } }
        } else {
            ok = write(item, formatted: formatted)
            history.bump(item)
        }
        ownWrite()
        guard ok else { system.beep(); return }

        let shouldPaste = mode != .copyOnly && settings.autoPaste
        if shouldPaste && !system.canPaste {
            closePanel(false)
            system.showPermissionAlert()
            system.activate(target)
            return
        }
        closePanel(!shouldPaste)
        if shouldPaste { system.paste(into: target) }
    }

    /// Sin formato solo afecta al texto; imágenes y archivos se escriben siempre completos.
    private func write(_ item: ClipItem, formatted: Bool) -> Bool {
        if !formatted, item.kind == .text || item.kind == .richText, let text = history.fullPlainText(item) {
            return system.write(text: text)
        }
        return system.write(history.contents(of: item))
    }

    /// Varios elementos uno por línea. Con formato y si alguno lo tiene, se juntan como RTF
    /// conservando el de cada uno (el HTML no se interpreta: se toma su texto); si no, como texto.
    private func writeJoined(_ items: [ClipItem], formatted: Bool) -> Bool {
        let texts = items.compactMap { item in history.fullPlainText(item).map { (item, $0) } }
        guard !texts.isEmpty else { return false }
        let plain = texts.map(\.1).joined(separator: "\n")
        guard formatted, items.contains(where: { $0.kind == .richText }) else {
            return system.write(text: plain)
        }
        let joined = NSMutableAttributedString()
        let plainAttributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13)]
        for (i, (item, text)) in texts.enumerated() {
            if i > 0 { joined.append(NSAttributedString(string: "\n", attributes: plainAttributes)) }
            joined.append(item.kind == .richText ? (history.attributedText(item)
                ?? NSAttributedString(string: text, attributes: plainAttributes))
                : NSAttributedString(string: text, attributes: plainAttributes))
        }
        let range = NSRange(location: 0, length: joined.length)
        guard let rtf = try? joined.data(from: range, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) else {
            return system.write(text: plain)
        }
        return system.write([[(type: NSPasteboard.PasteboardType.rtf.rawValue, data: rtf),
                              (type: NSPasteboard.PasteboardType.string.rawValue, data: Data(plain.utf8))]])
    }
}

// MARK: - Adaptador del sistema

/// El portapapeles y el teclado reales de macOS.
struct SystemDelivery: DeliverySystem {
    func write(_ items: [[(type: String, data: Data)]]) -> Bool {
        let objects = items.map { entries -> NSPasteboardItem in
            let pbItem = NSPasteboardItem()
            for entry in entries { pbItem.setData(entry.data, forType: NSPasteboard.PasteboardType(entry.type)) }
            return pbItem
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        return pb.writeObjects(objects)
    }

    func write(text: String) -> Bool {
        let pb = NSPasteboard.general
        pb.clearContents()
        return pb.setString(text, forType: .string)
    }

    var canPaste: Bool { Paster.isTrusted }
    func showPermissionAlert() { Paster.showPermissionAlert() }
    func activate(_ app: NSRunningApplication?) { app?.activate(options: []) }
    func paste(into app: NSRunningApplication?) { Paster.paste(into: app) }
    func beep() { NSSound.beep() }
}
