import AppKit
import CryptoKit

/// Almacén del historial: guarda el índice (la lista de elementos) y los contenidos de cada elemento.
///
/// Reglas de la interfaz:
/// - Se puede llamar desde cualquier hilo.
/// - Una lectura ve siempre lo escrito antes, aunque la escritura aún no haya llegado al disco.
/// - `saveIndex` puede agrupar varias llamadas seguidas; `flush` espera a que todo esté guardado.
protocol HistoryStorage: AnyObject {
    /// Elementos guardados, ya en el formato actual, y un aviso para el usuario si algo fue mal.
    func loadIndex() -> (items: [ClipItem], problem: String?)
    func saveIndex(_ items: [ClipItem])
    func write(_ data: Data, item: UUID, name: String)
    func read(item: UUID, name: String) -> Data?
    func remove(items: [UUID])
    func flush()
    /// Carpeta para "Mostrar carpeta de datos"; nil si no se guarda en disco.
    var revealURL: URL? { get }
}

/// Construye el almacén al arrancar: en disco cifrado si el Llavero responde, y si no, en memoria.
func makeHistoryStorage() -> (storage: HistoryStorage, problem: String?) {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    let folder = base.appendingPathComponent("Portapapeles", isDirectory: true)
    do {
        let key = try Vault.loadOrCreateKey()
        return (EncryptedDiskStorage(folder: folder, key: key), nil)
    } catch {
        return (MemoryStorage(), "\(error.localizedDescription)\n\nMientras tanto, el historial solo se guardará en memoria y se perderá al cerrar la app.")
    }
}

// MARK: - En memoria

/// Todo en memoria: se usa si el Llavero no está disponible, y en las pruebas.
final class MemoryStorage: HistoryStorage {
    private let lock = NSLock()
    private var index: [ClipItem] = []
    private var contents: [UUID: [String: Data]] = [:]

    init() {}

    func loadIndex() -> (items: [ClipItem], problem: String?) {
        lock.lock(); defer { lock.unlock() }
        return (index, nil)
    }

    func saveIndex(_ items: [ClipItem]) {
        lock.lock(); defer { lock.unlock() }
        index = items
    }

    func write(_ data: Data, item: UUID, name: String) {
        lock.lock(); defer { lock.unlock() }
        contents[item, default: [:]][name] = data
    }

    func read(item: UUID, name: String) -> Data? {
        lock.lock(); defer { lock.unlock() }
        return contents[item]?[name]
    }

    func remove(items: [UUID]) {
        lock.lock(); defer { lock.unlock() }
        for id in items { contents[id] = nil }
    }

    func flush() {}

    var revealURL: URL? { nil }

    /// Para las pruebas: elementos que aún tienen contenidos guardados.
    var storedItemIDs: Set<UUID> {
        lock.lock(); defer { lock.unlock() }
        return Set(contents.keys)
    }
}

// MARK: - Disco cifrado

/// Índice y contenidos cifrados en disco.
///
/// Estructura de la carpeta:
///   historial.dat            índice cifrado (HistoryFile)
///   elementos/<uuid>/<n>.bin cada tipo de datos de cada copia, cifrado
final class EncryptedDiskStorage: HistoryStorage {
    static let currentVersion = 3

    let folder: URL
    private let key: SymmetricKey
    private let saveDelay: TimeInterval
    /// Todas las operaciones de disco pasan por esta cola, en orden.
    private let io = DispatchQueue(label: "local.rafael.portapapeles.io")
    /// Índice pendiente de escribir (solo se toca desde `io`).
    private var pendingIndex: [ClipItem]?

    private var itemsFolder: URL { folder.appendingPathComponent("elementos", isDirectory: true) }
    var historyFile: URL { folder.appendingPathComponent("historial.dat") }
    var legacyFile: URL { folder.appendingPathComponent("historial.json") }
    var legacyImages: URL { folder.appendingPathComponent("imagenes", isDirectory: true) }

    init(folder: URL, key: SymmetricKey, saveDelay: TimeInterval = 0.4) {
        self.folder = folder
        self.key = key
        self.saveDelay = saveDelay
        try? FileManager.default.createDirectory(at: itemsFolder, withIntermediateDirectories: true)
    }

    var revealURL: URL? { folder }

    // MARK: Índice

    func loadIndex() -> (items: [ClipItem], problem: String?) {
        io.sync { loadIndexOnQueue() }
    }

    func saveIndex(_ items: [ClipItem]) {
        io.async {
            let alreadyScheduled = self.pendingIndex != nil
            self.pendingIndex = items
            guard !alreadyScheduled else { return }
            self.io.asyncAfter(deadline: .now() + self.saveDelay) { self.writePendingIndex() }
        }
    }

    func flush() {
        io.sync { writePendingIndex() }
    }

    private func writePendingIndex() {
        guard let items = pendingIndex else { return }
        pendingIndex = nil
        writeIndexNow(items)
    }

    private func writeIndexNow(_ items: [ClipItem]) {
        let snapshot = HistoryFile(version: Self.currentVersion, items: items)
        guard let json = try? JSONEncoder().encode(snapshot),
              let sealed = try? Vault.encrypt(json, key: key) else { return }
        try? sealed.write(to: historyFile, options: .atomic)
    }

    // MARK: Contenidos

    func write(_ data: Data, item: UUID, name: String) {
        io.async { self.writeContentNow(data, item: item, name: name) }
    }

    func read(item: UUID, name: String) -> Data? {
        io.sync {
            guard let raw = try? Data(contentsOf: contentURL(item: item, name: name)) else { return nil }
            return try? Vault.decrypt(raw, key: key)
        }
    }

    func remove(items: [UUID]) {
        let folder = itemsFolder
        io.async {
            for id in items {
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(id.uuidString, isDirectory: true))
            }
        }
    }

    private func contentURL(item: UUID, name: String) -> URL {
        itemsFolder.appendingPathComponent(item.uuidString, isDirectory: true).appendingPathComponent(name)
    }

    private func writeContentNow(_ data: Data, item: UUID, name: String) {
        let url = contentURL(item: item, name: name)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        if let sealed = try? Vault.encrypt(data, key: key) {
            try? sealed.write(to: url, options: .atomic)
        }
    }

    // MARK: Carga, copia de seguridad y migración (siempre en `io`)

    private func loadIndexOnQueue() -> (items: [ClipItem], problem: String?) {
        let fm = FileManager.default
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
                var items = file.items
                if moveSearchTextsOutOfIndex(&items) { writeIndexNow(items) }
                return (items, nil)
            } catch {
                let backup = backupDamagedFile()
                return ([], """
                No se pudo leer el historial (\(error.localizedDescription)). \
                Se ha guardado una copia en \(backup?.lastPathComponent ?? "la carpeta de datos") \
                y la app empieza con un historial vacío.
                """)
            }
        } else if fm.fileExists(atPath: legacyFile.path) {
            return migrateFromV1()
        }
        return ([], nil)
    }

    /// Versión 2 → 3: el texto de búsqueda salía en el índice y estaba siempre en memoria.
    /// Ahora va en un archivo cifrado por elemento y solo se carga al abrir el historial.
    private func moveSearchTextsOutOfIndex(_ items: inout [ClipItem]) -> Bool {
        var changed = false
        for i in items.indices {
            guard let text = items[i].searchText else { continue }
            if text.count > ClipItem.titleLimit {
                writeContentNow(Data(text.utf8), item: items[i].id, name: ClipItem.searchContentName)
                items[i].searchBlob = true
            }
            items[i].searchText = nil
            changed = true
        }
        return changed
    }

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
    private func migrateFromV1() -> (items: [ClipItem], problem: String?) {
        guard let data = try? Data(contentsOf: legacyFile),
              let legacy = try? JSONDecoder().decode([LegacyItemV1].self, from: data) else {
            return ([], "No se pudo leer el historial de la versión anterior. Se ha dejado tal cual en la carpeta de datos.")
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
                                    hash: CapturedClip.hash(of: [entries]),
                                    totalBytes: entries.reduce(0) { $0 + $1.data.count })
            var (item, contents) = ClipItem.make(from: clip)
            item.id = old.id
            item.date = old.date
            item.pinned = old.pinned
            for c in contents { writeContentNow(c.data, item: item.id, name: c.name) }
            migrated.append(item)
        }
        writeIndexNow(migrated)
        // Solo se borra el formato antiguo cuando el nuevo ya está escrito.
        if FileManager.default.fileExists(atPath: historyFile.path) {
            try? FileManager.default.removeItem(at: legacyFile)
            try? FileManager.default.removeItem(at: legacyImages)
        }
        return (migrated, nil)
    }
}
