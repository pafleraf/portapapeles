import AppKit
import Combine
import CryptoKit

/// Historial: lista en memoria + índice y contenidos cifrados en disco.
///
/// Estructura en ~/Library/Application Support/Portapapeles:
///   historial.dat            índice cifrado (HistoryFile)
///   elementos/<uuid>/<n>.bin cada tipo de datos de cada copia, cifrado
final class HistoryStore: ObservableObject {
    @Published private(set) var items: [ClipItem] = []

    let settings: AppSettings
    let folder: URL
    private var itemsFolder: URL { folder.appendingPathComponent("elementos", isDirectory: true) }
    private var historyFile: URL { folder.appendingPathComponent("historial.dat") }
    private var legacyFile: URL { folder.appendingPathComponent("historial.json") }
    private var legacyImages: URL { folder.appendingPathComponent("imagenes", isDirectory: true) }

    static let currentVersion = 3
    private static let searchBlobName = "search.bin"
    /// Por debajo de esta longitud el título ya contiene todo el texto y no hace falta archivo de búsqueda.
    private static let titleLimit = 300

    private var key: SymmetricKey?
    /// Si no hay clave (Llavero inaccesible) todo se guarda solo en memoria.
    private var volatileBlobs: [String: Data] = [:]
    private let io = DispatchQueue(label: "local.rafael.portapapeles.io")
    private var saveScheduled = false

    /// Mensaje para el usuario si algo fue mal al cargar.
    private(set) var loadProblem: String?
    var canPersist: Bool { key != nil }

    init(settings: AppSettings) {
        self.settings = settings
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        folder = base.appendingPathComponent("Portapapeles", isDirectory: true)
        try? FileManager.default.createDirectory(at: itemsFolder, withIntermediateDirectories: true)

        do {
            key = try Vault.loadOrCreateKey()
        } catch {
            loadProblem = "\(error.localizedDescription)\n\nMientras tanto, el historial solo se guardará en memoria y se perderá al cerrar la app."
        }
        load()
    }

    // MARK: - Carga, copia de seguridad y migración

    private func load() {
        let fm = FileManager.default
        guard let key else { return }

        if fm.fileExists(atPath: historyFile.path) {
            do {
                let raw = try Data(contentsOf: historyFile)
                let plain = try Vault.decrypt(raw, key: key)
                let file = try JSONDecoder().decode(HistoryFile.self, from: plain)
                guard file.version <= Self.currentVersion else {
                    throw NSError(domain: "Portapapeles", code: 1, userInfo: [
                        NSLocalizedDescriptionKey: "El historial es de una versión más nueva de la app (\(file.version)).",
                    ])
                }
                items = file.items
                if moveSearchTextsOutOfIndex() { saveNow() }
            } catch {
                let backup = backupDamagedFile()
                loadProblem = """
                No se pudo leer el historial (\(error.localizedDescription)). \
                Se ha guardado una copia en \(backup?.lastPathComponent ?? "la carpeta de datos") \
                y la app empieza con un historial vacío.
                """
            }
        } else if fm.fileExists(atPath: legacyFile.path) {
            migrateFromV1()
        }
        purgeExpired()
    }

    /// Versión 2 → 3: el texto de búsqueda salía en el índice y estaba siempre en memoria.
    /// Ahora va en un archivo cifrado por elemento y solo se carga al abrir el historial.
    private func moveSearchTextsOutOfIndex() -> Bool {
        var changed = false
        for i in items.indices {
            guard let text = items[i].searchText else { continue }
            if text.count > Self.titleLimit {
                writeBlob(Data(text.utf8), item: items[i].id, name: Self.searchBlobName)
                items[i].searchBlob = true
            }
            items[i].searchText = nil
            changed = true
        }
        return changed
    }

    @discardableResult
    private func backupDamagedFile() -> URL? {
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let dest = folder.appendingPathComponent("historial-dañado-\(stamp).dat")
        do {
            try FileManager.default.moveItem(at: historyFile, to: dest)
            return dest
        } catch {
            return nil
        }
    }

    /// Convierte el historial de la versión 1 (texto plano sin cifrar) al formato nuevo y borra el antiguo.
    private func migrateFromV1() {
        guard let data = try? Data(contentsOf: legacyFile),
              let legacy = try? JSONDecoder().decode([LegacyItemV1].self, from: data) else {
            loadProblem = "No se pudo leer el historial de la versión anterior. Se ha dejado tal cual en la carpeta de datos."
            return
        }
        var migrated: [ClipItem] = []
        for old in legacy {
            var entries: [(type: String, data: Data)] = []
            var kind = ClipKind.text
            var plain = ""
            if let text = old.text {
                entries = [(NSPasteboard.PasteboardType.string.rawValue, Data(text.utf8))]
                plain = text
            } else if let file = old.imageFile,
                      let png = try? Data(contentsOf: legacyImages.appendingPathComponent(file)) {
                entries = [(NSPasteboard.PasteboardType.png.rawValue, png)]
                kind = .image
            } else {
                continue
            }
            let clip = CapturedClip(items: [entries], kind: kind, plainText: plain,
                                    sourceApp: old.sourceApp, sourceBundleID: nil,
                                    hash: Self.hash(of: [entries]),
                                    totalBytes: entries.reduce(0) { $0 + $1.data.count })
            var item = makeItem(from: clip)
            item.id = old.id
            item.date = old.date
            item.pinned = old.pinned
            writeBlobs(clip, for: item)
            writeSearchBlobIfNeeded(clip, for: &item)
            migrated.append(item)
        }
        items = migrated
        saveNow()
        io.sync {}
        // Solo se borra el formato antiguo cuando el nuevo ya está escrito.
        if FileManager.default.fileExists(atPath: historyFile.path) {
            try? FileManager.default.removeItem(at: legacyFile)
            try? FileManager.default.removeItem(at: legacyImages)
        }
    }

    // MARK: - Altas

    func add(_ clip: CapturedClip) {
        // Algunas apps reescriben el portapapeles con lo mismo una y otra vez: si ya es el primero, no se toca nada.
        if items.first?.contentHash == clip.hash { return }
        if let i = items.firstIndex(where: { $0.contentHash == clip.hash }) {
            var existing = items.remove(at: i)
            existing.date = Date()
            if let app = clip.sourceApp { existing.sourceApp = app }
            items.insert(existing, at: 0)
            scheduleSave()
            return
        }
        var item = makeItem(from: clip)
        writeBlobs(clip, for: item)
        writeSearchBlobIfNeeded(clip, for: &item)
        items.insert(item, at: 0)
        trim()
        scheduleSave()
    }

    private func makeItem(from clip: CapturedClip) -> ClipItem {
        var item = ClipItem()
        item.kind = clip.kind
        item.sourceApp = clip.sourceApp
        item.sourceBundleID = clip.sourceBundleID
        item.contentHash = clip.hash
        item.totalBytes = clip.totalBytes
        switch clip.kind {
        case .image: item.title = "Imagen"
        default: item.title = TextUtil.oneLine(clip.plainText)
        }
        if item.title.isEmpty { item.title = "(sin texto)" }
        item.pasteboardItems = clip.items.enumerated().map { i, entries in
            StoredPasteboardItem(types: entries.enumerated().map { j, entry in
                StoredType(type: entry.type, blob: "\(i)-\(j).bin", size: entry.data.count)
            })
        }
        return item
    }

    private func writeSearchBlobIfNeeded(_ clip: CapturedClip, for item: inout ClipItem) {
        guard clip.kind != .image, clip.plainText.count > Self.titleLimit else { return }
        writeBlob(Data(clip.plainText.prefix(20_000).utf8), item: item.id, name: Self.searchBlobName)
        item.searchBlob = true
    }

    /// Carga los textos de búsqueda largos (solo mientras el historial está abierto).
    func loadSearchTexts(completion: @escaping ([UUID: String]) -> Void) {
        let ids = items.filter { $0.searchBlob == true }.map(\.id)
        guard !ids.isEmpty else { completion([:]); return }
        if key == nil {
            var result: [UUID: String] = [:]
            for id in ids {
                if let d = readBlob(item: id, name: Self.searchBlobName) { result[id] = String(decoding: d, as: UTF8.self) }
            }
            completion(result)
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            var result: [UUID: String] = [:]
            for id in ids {
                if let d = self.readBlob(item: id, name: Self.searchBlobName) {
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
        existing.date = Date()
        items.insert(existing, at: 0)
        scheduleSave()
    }

    func togglePin(_ item: ClipItem) {
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[i].pinned.toggle()
        scheduleSave()
    }

    func rename(_ item: ClipItem, to name: String?) {
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        let clean = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        items[i].name = (clean?.isEmpty ?? true) ? nil : clean
        // Un fragmento con nombre se fija para que no caduque ni se borre.
        if items[i].name != nil { items[i].pinned = true }
        scheduleSave()
    }

    func delete(_ item: ClipItem) {
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        let removed = items.remove(at: i)
        removeBlobs(of: [removed])
        scheduleSave()
    }

    func clearUnpinned() {
        let removed = items.filter { !$0.pinned }
        items.removeAll { !$0.pinned }
        removeBlobs(of: removed)
        scheduleSave()
    }

    func purgeExpired() {
        guard settings.expiryHours > 0 else { return }
        let limit = Date().addingTimeInterval(-Double(settings.expiryHours) * 3600)
        let removed = items.filter { !$0.pinned && $0.date < limit }
        guard !removed.isEmpty else { return }
        let ids = Set(removed.map(\.id))
        items.removeAll { ids.contains($0.id) }
        removeBlobs(of: removed)
        scheduleSave()
    }

    func applyLimits() {
        trim()
        purgeExpired()
        scheduleSave()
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
        removeBlobs(of: removed)
    }

    // MARK: - Lectura de contenidos

    func data(for item: ClipItem, type: String) -> Data? {
        for stored in item.pasteboardItems {
            if let t = stored.types.first(where: { $0.type == type }) {
                return readBlob(item: item.id, name: t.blob)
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
                  let d = readBlob(item: item.id, name: t.blob),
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
                if let d = readBlob(item: item.id, name: t.blob) {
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

    // MARK: - Disco

    private func blobURL(item: UUID, name: String) -> URL {
        itemsFolder.appendingPathComponent(item.uuidString, isDirectory: true).appendingPathComponent(name)
    }

    private func writeBlobs(_ clip: CapturedClip, for item: ClipItem) {
        for (i, entries) in clip.items.enumerated() {
            for (j, entry) in entries.enumerated() {
                writeBlob(entry.data, item: item.id, name: "\(i)-\(j).bin")
            }
        }
    }

    private func writeBlob(_ data: Data, item: UUID, name: String) {
        guard let key else {
            volatileBlobs["\(item.uuidString)/\(name)"] = data
            return
        }
        let url = blobURL(item: item, name: name)
        io.async {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            if let sealed = try? Vault.encrypt(data, key: key) {
                try? sealed.write(to: url, options: .atomic)
            }
        }
    }

    private func readBlob(item: UUID, name: String) -> Data? {
        guard let key else { return volatileBlobs["\(item.uuidString)/\(name)"] }
        let url = blobURL(item: item, name: name)
        return io.sync {
            guard let raw = try? Data(contentsOf: url) else { return nil }
            return try? Vault.decrypt(raw, key: key)
        }
    }

    private func removeBlobs(of removed: [ClipItem]) {
        let ids = removed.map(\.id)
        for id in ids {
            volatileBlobs = volatileBlobs.filter { !$0.key.hasPrefix(id.uuidString) }
            ThumbnailCache.forget(id)
        }
        let folder = itemsFolder
        io.async {
            for id in ids {
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(id.uuidString, isDirectory: true))
            }
        }
    }

    private func scheduleSave() {
        guard !saveScheduled else { return }
        saveScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            self?.saveScheduled = false
            self?.saveNow()
        }
    }

    func saveNow() {
        guard let key else { return }
        let snapshot = HistoryFile(version: Self.currentVersion, items: items)
        let url = historyFile
        io.async {
            guard let json = try? JSONEncoder().encode(snapshot),
                  let sealed = try? Vault.encrypt(json, key: key) else { return }
            try? sealed.write(to: url, options: .atomic)
        }
    }

    /// Espera a que termine todo lo pendiente de escribir (al salir de la app).
    func flush() {
        saveNow()
        io.sync {}
    }

    static func hash(of items: [[(type: String, data: Data)]]) -> String {
        var hasher = SHA256()
        for entries in items {
            for entry in entries.sorted(by: { $0.type < $1.type }) {
                hasher.update(data: Data(entry.type.utf8))
                hasher.update(data: entry.data)
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
