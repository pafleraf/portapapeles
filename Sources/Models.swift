import Foundation
import CryptoKit

/// Qué tipo de contenido es, para el icono y la vista previa.
enum ClipKind: String, Codable {
    case text       // texto sin formato
    case richText   // texto con formato (RTF, HTML, Word…)
    case image
    case files      // archivos copiados en el Finder
}

/// Un tipo de datos guardado (por ejemplo "public.rtf") y el archivo cifrado que lo contiene.
struct StoredType: Codable, Equatable {
    var type: String
    var blob: String
    var size: Int
}

/// Un elemento del portapapeles de macOS. Una copia puede tener varios (p. ej. varios archivos).
struct StoredPasteboardItem: Codable, Equatable {
    var types: [StoredType]
}

struct ClipItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var date = Date()
    var pinned = false
    /// Nombre opcional para usarlo como fragmento ("Consentimiento biológico").
    var name: String?
    var kind: ClipKind = .text
    /// Línea única para la lista (hasta 300 caracteres). Es lo único del texto que vive siempre en memoria.
    var title: String = ""
    /// Solo en historiales de la versión 2: se pasa a un archivo aparte al cargar.
    var searchText: String?
    /// true si el texto para buscar es más largo que el título y está en "search.bin".
    var searchBlob: Bool?
    var sourceApp: String?
    var sourceBundleID: String?
    var contentHash: String = ""
    var totalBytes: Int = 0
    var pasteboardItems: [StoredPasteboardItem] = []

    var hasFormat: Bool { kind == .richText }

    var allTypes: [String] { pasteboardItems.flatMap { $0.types.map(\.type) } }

    /// Por debajo de esta longitud el título ya contiene todo el texto y no hace falta archivo de búsqueda.
    static let titleLimit = 300
    /// Contenido con el texto largo para buscar (solo si supera `titleLimit`).
    static let searchContentName = "search.bin"

    /// Crea el elemento de una copia capturada y la lista de contenidos que hay que guardar para él.
    static func make(from clip: CapturedClip) -> (item: ClipItem, contents: [(name: String, data: Data)]) {
        var item = ClipItem()
        item.kind = clip.kind
        item.sourceApp = clip.sourceApp
        item.sourceBundleID = clip.sourceBundleID
        item.contentHash = clip.hash
        item.totalBytes = clip.totalBytes
        switch clip.kind {
        case .image: item.title = "Imagen"
        default: item.title = TextUtil.oneLine(clip.plainText, limit: titleLimit)
        }
        if item.title.isEmpty { item.title = "(sin texto)" }

        var contents: [(name: String, data: Data)] = []
        item.pasteboardItems = clip.items.enumerated().map { i, entries in
            StoredPasteboardItem(types: entries.enumerated().map { j, entry in
                let name = "\(i)-\(j).bin"
                contents.append((name, entry.data))
                return StoredType(type: entry.type, blob: name, size: entry.data.count)
            })
        }
        if clip.kind != .image, clip.plainText.count > titleLimit {
            contents.append((searchContentName, Data(clip.plainText.prefix(20_000).utf8)))
            item.searchBlob = true
        }
        return (item, contents)
    }
}

/// Archivo del historial (cifrado en disco). La versión permite cambiar el formato sin perder datos.
struct HistoryFile: Codable {
    var version: Int
    var items: [ClipItem]
}

/// Formato de la versión 1 (historial.json sin cifrar), solo para migrarlo.
struct LegacyItemV1: Codable {
    var id: UUID
    var text: String?
    var imageFile: String?
    var date: Date
    var pinned: Bool
    var sourceApp: String?
}

/// Lo que se ha leído del portapapeles en una copia, antes de guardarlo.
struct CapturedClip {
    var items: [[(type: String, data: Data)]]
    var kind: ClipKind
    var plainText: String
    var sourceApp: String?
    var sourceBundleID: String?
    var hash: String
    var totalBytes: Int

    /// Huella del contenido, para no guardar dos veces lo mismo.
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

enum TextUtil {
    static func oneLine(_ text: String, limit: Int = 300) -> String {
        let collapsed = text
            .prefix(limit * 4)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(collapsed.prefix(limit))
    }

    static func byteString(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}
