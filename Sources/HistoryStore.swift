import AppKit
import Combine
import CryptoKit

struct ClipItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var text: String?
    var imageFile: String?
    var date = Date()
    var pinned = false
    var sourceApp: String?

    /// Texto de una sola línea para mostrar en la lista.
    var title: String {
        guard let text else { return "Imagen" }
        let collapsed = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return String(collapsed.prefix(300))
    }
}

enum Prefs {
    static var autoPaste: Bool {
        get { UserDefaults.standard.object(forKey: "autoPaste") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "autoPaste") }
    }
}

enum HistoryFilter {
    /// Fijados primero, luego el resto en orden de uso. Filtra por texto o por app de origen.
    static func apply(_ items: [ClipItem], query: String) -> [ClipItem] {
        let ordered = items.filter { $0.pinned } + items.filter { !$0.pinned }
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return ordered }
        return ordered.filter {
            ($0.text ?? "").localizedCaseInsensitiveContains(q)
                || ($0.sourceApp ?? "").localizedCaseInsensitiveContains(q)
        }
    }
}

final class HistoryStore: ObservableObject {
    @Published private(set) var items: [ClipItem] = []

    let folder: URL
    var imagesFolder: URL { folder.appendingPathComponent("imagenes", isDirectory: true) }
    private var historyFile: URL { folder.appendingPathComponent("historial.json") }

    var maxItems: Int {
        get {
            let v = UserDefaults.standard.integer(forKey: "maxItems")
            return v > 0 ? v : 200
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "maxItems")
            trim()
            save()
        }
    }

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        folder = base.appendingPathComponent("Portapapeles", isDirectory: true)
        try? FileManager.default.createDirectory(at: imagesFolder, withIntermediateDirectories: true)
        load()
    }

    // MARK: - Altas

    func addText(_ text: String, app: String?) {
        if let i = items.firstIndex(where: { $0.text == text }) {
            var existing = items.remove(at: i)
            existing.date = Date()
            if let app { existing.sourceApp = app }
            items.insert(existing, at: 0)
        } else {
            items.insert(ClipItem(text: text, sourceApp: app), at: 0)
        }
        trim()
        save()
    }

    func addImage(_ png: Data, app: String?) {
        let name = Self.sha256(png) + ".png"
        if let i = items.firstIndex(where: { $0.imageFile == name }) {
            var existing = items.remove(at: i)
            existing.date = Date()
            items.insert(existing, at: 0)
        } else {
            let url = imagesFolder.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: url.path) {
                try? png.write(to: url)
            }
            items.insert(ClipItem(imageFile: name, sourceApp: app), at: 0)
        }
        trim()
        save()
    }

    // MARK: - Acciones

    func bump(_ item: ClipItem) {
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        var existing = items.remove(at: i)
        existing.date = Date()
        items.insert(existing, at: 0)
        save()
    }

    func togglePin(_ item: ClipItem) {
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[i].pinned.toggle()
        save()
    }

    func delete(_ item: ClipItem) {
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        let removed = items.remove(at: i)
        deleteImageFile(removed)
        save()
    }

    func clearUnpinned() {
        let removed = items.filter { !$0.pinned }
        items.removeAll { !$0.pinned }
        removed.forEach(deleteImageFile)
        save()
    }

    func imageURL(_ item: ClipItem) -> URL? {
        item.imageFile.map { imagesFolder.appendingPathComponent($0) }
    }

    func writeToPasteboard(_ item: ClipItem) {
        let pb = NSPasteboard.general
        pb.clearContents()
        if let text = item.text {
            pb.setString(text, forType: .string)
        } else if let url = imageURL(item), let image = NSImage(contentsOf: url) {
            pb.writeObjects([image])
        }
    }

    // MARK: - Persistencia

    private func trim() {
        var unpinned = 0
        var kept: [ClipItem] = []
        var removed: [ClipItem] = []
        for item in items {
            if item.pinned {
                kept.append(item)
            } else {
                unpinned += 1
                if unpinned <= maxItems { kept.append(item) } else { removed.append(item) }
            }
        }
        items = kept
        removed.forEach(deleteImageFile)
    }

    private func deleteImageFile(_ item: ClipItem) {
        guard let url = imageURL(item) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private func load() {
        guard let data = try? Data(contentsOf: historyFile),
              let decoded = try? JSONDecoder().decode([ClipItem].self, from: data) else { return }
        items = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: historyFile, options: .atomic)
    }

    private static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
