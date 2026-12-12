import AppKit
import Combine

/// Historial: la lista de elementos y sus reglas (duplicados, fijados, límite, caducidad).
/// Dónde y cómo se guarda es cosa del almacén (`HistoryStorage`).
final class HistoryStore: ObservableObject {
    @Published private(set) var items: [ClipItem] = []

    let settings: AppSettings
    private let storage: HistoryStorage
    private let now: () -> Date

    /// Mensaje para el usuario si algo fue mal al cargar.
    private(set) var loadProblem: String?
    /// Carpeta de datos, si el historial se guarda en disco.
    var dataFolder: URL? { storage.revealURL }

    init(settings: AppSettings, storage: HistoryStorage, startupProblem: String? = nil,
         now: @escaping () -> Date = Date.init) {
        self.settings = settings
        self.storage = storage
        self.now = now
        let loaded = storage.loadIndex()
        items = loaded.items
        let problems = [startupProblem, loaded.problem].compactMap { $0 }
        loadProblem = problems.isEmpty ? nil : problems.joined(separator: "\n\n")
        purgeExpired()
    }

    // MARK: - Altas

    func add(_ clip: CapturedClip) {
        // Algunas apps reescriben el portapapeles con lo mismo una y otra vez: si ya es el primero, no se toca nada.
        if items.first?.contentHash == clip.hash { return }
        if let i = items.firstIndex(where: { $0.contentHash == clip.hash }) {
            var existing = items.remove(at: i)
            existing.date = now()
            if let app = clip.sourceApp { existing.sourceApp = app }
            items.insert(existing, at: 0)
            persist()
            return
        }
        var (item, contents) = ClipItem.make(from: clip)
        item.date = now()
        for c in contents { storage.write(c.data, item: item.id, name: c.name) }
        items.insert(item, at: 0)
        trim()
        persist()
    }

    /// Carga los textos de búsqueda largos (solo mientras el historial está abierto).
    func loadSearchTexts(completion: @escaping ([UUID: String]) -> Void) {
        let ids = items.filter { $0.searchBlob == true }.map(\.id)
        guard !ids.isEmpty else { completion([:]); return }
        let storage = storage
        DispatchQueue.global(qos: .userInitiated).async {
            var result: [UUID: String] = [:]
            for id in ids {
                if let d = storage.read(item: id, name: ClipItem.searchContentName) {
                    result[id] = String(decoding: d, as: UTF8.self)
                }
            }
            DispatchQueue.main.async { completion(result) }
        }
    }

    // MARK: - Acciones

    func bump(_ item: ClipItem) {
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        var existing = items.remove(at: i)
        existing.date = now()
        items.insert(existing, at: 0)
        persist()
    }

    func togglePin(_ item: ClipItem) {
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[i].pinned.toggle()
        persist()
    }

    func rename(_ item: ClipItem, to name: String?) {
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        let clean = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        items[i].name = (clean?.isEmpty ?? true) ? nil : clean
        // Un fragmento con nombre se fija para que no caduque ni se borre.
        if items[i].name != nil { items[i].pinned = true }
        persist()
    }

    func delete(_ item: ClipItem) {
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        let removed = items.remove(at: i)
        removeContents(of: [removed])
        persist()
    }

    func clearUnpinned() {
        let removed = items.filter { !$0.pinned }
        items.removeAll { !$0.pinned }
        removeContents(of: removed)
        persist()
    }

    func purgeExpired() {
        guard settings.expiryHours > 0 else { return }
        let limit = now().addingTimeInterval(-Double(settings.expiryHours) * 3600)
        let removed = items.filter { !$0.pinned && $0.date < limit }
        guard !removed.isEmpty else { return }
        let ids = Set(removed.map(\.id))
        items.removeAll { ids.contains($0.id) }
        removeContents(of: removed)
        persist()
    }

    func applyLimits() {
        trim()
        purgeExpired()
        persist()
    }

    private func trim() {
        var unpinned = 0
        var kept: [ClipItem] = []
        var removed: [ClipItem] = []
        for item in items {
            if item.pinned {
                kept.append(item)
            } else {
                unpinned += 1
                if unpinned <= settings.maxItems { kept.append(item) } else { removed.append(item) }
            }
        }
        guard !removed.isEmpty else { return }
        items = kept
        removeContents(of: removed)
    }

    // MARK: - Lectura de contenidos

    func data(for item: ClipItem, type: String) -> Data? {
        for stored in item.pasteboardItems {
            if let t = stored.types.first(where: { $0.type == type }) {
                return storage.read(item: item.id, name: t.blob)
            }
        }
        return nil
    }

    /// Texto completo sin formato (o rutas de los archivos).
    func fullPlainText(_ item: ClipItem) -> String? {
        if item.kind == .files {
            let paths = fileURLs(item).map(\.path)
            return paths.isEmpty ? nil : paths.joined(separator: "\n")
        }
        if let d = data(for: item, type: NSPasteboard.PasteboardType.string.rawValue) {
            return String(data: d, encoding: .utf8)
        }
        return item.title.isEmpty ? nil : item.title
    }

    func fileURLs(_ item: ClipItem) -> [URL] {
        let type = NSPasteboard.PasteboardType.fileURL.rawValue
        return item.pasteboardItems.compactMap { stored -> URL? in
            guard let t = stored.types.first(where: { $0.type == type }),
                  let d = storage.read(item: item.id, name: t.blob),
                  let s = String(data: d, encoding: .utf8) else { return nil }
            return URL(string: s)
        }
    }

    /// Datos de la imagen sin decodificar; las miniaturas se generan reducidas a partir de ellos.
    func imageData(_ item: ClipItem) -> Data? {
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            if let d = data(for: item, type: type.rawValue) { return d }
        }
        return nil
    }

    /// Texto con formato para la vista previa: RTF o RTFD. El HTML no se interpreta aquí porque
    /// convertirlo carga WebKit en la app y esa memoria ya no se libera; se muestra como texto.
    func attributedText(_ item: ClipItem) -> NSAttributedString? {
        if let d = data(for: item, type: NSPasteboard.PasteboardType.rtf.rawValue),
           let s = NSAttributedString(rtf: d, documentAttributes: nil) { return s }
        if let d = data(for: item, type: NSPasteboard.PasteboardType.rtfd.rawValue),
           let s = NSAttributedString(rtfd: d, documentAttributes: nil) { return s }
        return nil
    }

    // MARK: - Escribir en el portapapeles

    /// Pone el elemento en el portapapeles. Con `formatted` false, solo el texto plano.
    @discardableResult
    func writeToPasteboard(_ item: ClipItem, formatted: Bool) -> Bool {
        let pb = NSPasteboard.general
        if !formatted, item.kind == .text || item.kind == .richText, let text = fullPlainText(item) {
            pb.clearContents()
            return pb.setString(text, forType: .string)
        }
        var objects: [NSPasteboardItem] = []
        for stored in item.pasteboardItems {
            let pbItem = NSPasteboardItem()
            for t in stored.types {
                if let d = storage.read(item: item.id, name: t.blob) {
                    pbItem.setData(d, forType: NSPasteboard.PasteboardType(t.type))
                }
            }
            objects.append(pbItem)
        }
        pb.clearContents()
        return pb.writeObjects(objects)
    }

    /// Varios elementos seguidos, uno por línea, como texto plano.
    @discardableResult
    func writeToPasteboard(joined items: [ClipItem]) -> Bool {
        let text = items.compactMap { fullPlainText($0) }.joined(separator: "\n")
        guard !text.isEmpty else { return false }
        let pb = NSPasteboard.general
        pb.clearContents()
        return pb.setString(text, forType: .string)
    }

    // MARK: - Guardado

    private func removeContents(of removed: [ClipItem]) {
        storage.remove(items: removed.map(\.id))
    }

    private func persist() {
        storage.saveIndex(items)
    }

    /// Espera a que termine todo lo pendiente de escribir (al salir de la app).
    func flush() {
        storage.saveIndex(items)
        storage.flush()
    }
}
