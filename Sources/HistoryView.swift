import SwiftUI
import AppKit
import ImageIO

struct HistoryView: View {
    @ObservedObject var store: HistoryStore
    @ObservedObject var state: PanelState
    @ObservedObject var settings: AppSettings
    let onChoose: (ClipItem, PanelController.ChooseMode) -> Void
    let onRename: (ClipItem) -> Void
    @FocusState private var searchFocused: Bool

    var body: some View {
        let items = HistoryFilter.apply(store.items, query: state.query, texts: state.searchTexts)
        let selected: ClipItem? = items.indices.contains(state.selection) ? items[state.selection] : nil

        HStack(spacing: 0) {
            listColumn(items)
                .frame(width: PanelController.listWidth)
            if settings.showPreview {
                Divider()
                PreviewView(store: store, item: selected)
                    .frame(width: PanelController.previewWidth)
            }
        }
        .frame(height: PanelController.height)
        .background(VisualEffectBackground())
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        )
        .onAppear {
            DispatchQueue.main.async { searchFocused = true }
        }
    }

    @ViewBuilder
    private func listColumn(_ items: [ClipItem]) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Buscar en el historial", text: $state.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .focused($searchFocused)
                if !state.marked.isEmpty {
                    Text("\(state.marked.count) marcados")
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.accentColor.opacity(0.2)))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)

            Divider()

            if items.isEmpty {
                Spacer()
                Text(store.items.isEmpty ? "El historial está vacío.\nCopia algo para empezar." : "Sin resultados")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                                row(item, index: index)
                            }
                        }
                        .padding(6)
                    }
                    .onChange(of: state.selection) { newValue in
                        if items.indices.contains(newValue) {
                            proxy.scrollTo(items[newValue].id)
                        }
                    }
                }
            }

            Divider()

            HStack {
                Text(settings.pasteFormatted
                     ? "↩ pegar  ⇧↩ sin formato  ⇥ marcar  ⌥R nombre  ⌥P fijar"
                     : "↩ pegar sin formato  ⇧↩ con formato  ⇥ marcar  ⌥R nombre")
                Spacer()
                Text("\(store.items.count)")
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
        }
    }

    private func row(_ item: ClipItem, index: Int) -> some View {
        let markIndex = state.marked.firstIndex(of: item.id)
        return RowView(item: item,
                       index: index,
                       selected: index == state.selection,
                       markNumber: markIndex.map { $0 + 1 },
                       store: store)
            .id(item.id)
            .contentShape(Rectangle())
            .onTapGesture {
                if NSEvent.modifierFlags.contains(.command) {
                    if let i = state.marked.firstIndex(of: item.id) {
                        state.marked.remove(at: i)
                    } else {
                        state.marked.append(item.id)
                    }
                } else {
                    onChoose(item, NSEvent.modifierFlags.contains(.shift) ? .pasteAlternate : .pasteDefault)
                }
            }
            .onHover { inside in
                // Solo cuenta si el ratón se ha movido de verdad (no por desplazar la lista con el teclado).
                guard inside else { return }
                let location = NSEvent.mouseLocation
                if location != state.lastMouse {
                    state.lastMouse = location
                    state.selection = index
                }
            }
            .contextMenu {
                Button("Pegar") { onChoose(item, .pasteDefault) }
                if item.kind == .richText {
                    Button(settings.pasteFormatted ? "Pegar sin formato" : "Pegar con formato") {
                        onChoose(item, .pasteAlternate)
                    }
                }
                Button("Copiar sin pegar") { onChoose(item, .copyOnly) }
                Divider()
                Button(item.name == nil ? "Poner nombre…" : "Cambiar nombre…") { onRename(item) }
                Button(item.pinned ? "Desfijar" : "Fijar") { store.togglePin(item) }
                Divider()
                Button("Borrar", role: .destructive) { store.delete(item) }
            }
    }
}

struct RowView: View {
    let item: ClipItem
    let index: Int
    let selected: Bool
    let markNumber: Int?
    let store: HistoryStore

    private var secondary: Color { selected ? Color.white.opacity(0.8) : Color.secondary }

    var body: some View {
        HStack(spacing: 8) {
            if let markNumber {
                Text("\(markNumber)")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(selected ? Color.accentColor : Color.white)
                    .frame(width: 18, height: 18)
                    .background(Circle().fill(selected ? Color.white : Color.accentColor))
            }
            if item.pinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(selected ? Color.white : Color.orange)
            }

            switch item.kind {
            case .image:
                if let image = ThumbnailCache.image(for: item, store: store, maxPixels: 280) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 140, maxHeight: 54, alignment: .leading)
                } else {
                    Text("Imagen")
                }
                Spacer(minLength: 0)
            default:
                if item.kind == .files {
                    Image(systemName: "doc.on.doc").foregroundStyle(secondary)
                }
                VStack(alignment: .leading, spacing: 1) {
                    if let name = item.name {
                        Text(name).fontWeight(.semibold).lineLimit(1)
                        Text(item.title).font(.system(size: 11)).foregroundStyle(secondary).lineLimit(1)
                    } else {
                        Text(item.title).lineLimit(1).truncationMode(.tail)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if item.kind == .richText {
                Text("Aa")
                    .font(.system(size: 10, weight: .semibold, design: .serif))
                    .foregroundStyle(secondary)
                    .help("Tiene formato")
            }
            if index < 9 {
                Text("⌘\(index + 1)")
                    .font(.system(size: 11))
                    .foregroundStyle(secondary)
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .foregroundStyle(selected ? Color.white : Color.primary)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(selected ? Color.accentColor : Color.clear)
        )
    }
}

// MARK: - Vista previa

struct PreviewView: View {
    @ObservedObject var store: HistoryStore
    let item: ClipItem?

    var body: some View {
        VStack(spacing: 0) {
            if let item {
                content(item)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                details(item)
            } else {
                Spacer()
                Text("Sin selección").foregroundStyle(.secondary)
                Spacer()
            }
        }
    }

    @ViewBuilder
    private func content(_ item: ClipItem) -> some View {
        switch item.kind {
        case .image:
            if let image = ThumbnailCache.image(for: item, store: store, maxPixels: 640) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(12)
            }
        case .files:
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(store.fileURLs(item), id: \.self) { url in
                        HStack(spacing: 8) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                                .resizable()
                                .frame(width: 20, height: 20)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(url.lastPathComponent).lineLimit(1)
                                Text(url.deletingLastPathComponent().path)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
        default:
            // El texto con formato suele traer colores pensados para fondo blanco: se muestra sobre "papel".
            TextPreview(attributed: PreviewCache.text(for: item, store: store), paper: item.kind == .richText)
                .id(item.id)
        }
    }

    private func details(_ item: ClipItem) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if let app = item.sourceApp {
                Label(app, systemImage: "app")
            }
            Label(Self.dateFormatter.localizedString(for: item.date, relativeTo: Date()), systemImage: "clock")
            Label(detailLine(item), systemImage: "info.circle")
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func detailLine(_ item: ClipItem) -> String {
        let kind: String
        switch item.kind {
        case .text: kind = "Texto sin formato"
        case .richText: kind = "Texto con formato"
        case .image: kind = "Imagen"
        case .files: kind = "Archivos"
        }
        return "\(kind) · \(TextUtil.byteString(item.totalBytes))"
    }

    private static let dateFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "es_ES")
        f.unitsStyle = .full
        return f
    }()
}

/// Texto de solo lectura con formato y selección.
struct TextPreview: NSViewRepresentable {
    let attributed: NSAttributedString
    var paper = false

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = paper
        scroll.backgroundColor = .white
        if let textView = scroll.documentView as? NSTextView {
            textView.isEditable = false
            textView.isSelectable = true
            textView.drawsBackground = paper
            textView.backgroundColor = .white
            textView.textContainerInset = NSSize(width: 8, height: 10)
            textView.textStorage?.setAttributedString(attributed)
        }
        return scroll
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let textView = nsView.documentView as? NSTextView,
              textView.textStorage?.isEqual(to: attributed) == false else { return }
        textView.textStorage?.setAttributedString(attributed)
    }
}

// MARK: - Cachés

/// Miniaturas reducidas: nunca se decodifica la imagen a tamaño completo.
enum ThumbnailCache {
    private static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 80
        return c
    }()

    static func image(for item: ClipItem, store: HistoryStore, maxPixels: Int) -> NSImage? {
        let key = "\(item.id.uuidString)-\(maxPixels)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let data = store.imageData(item),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        // Tamaño en puntos para pantallas Retina (2 píxeles por punto).
        let image = NSImage(cgImage: cg, size: NSSize(width: cg.width / 2, height: cg.height / 2))
        cache.setObject(image, forKey: key)
        return image
    }

    static func forget(_ id: UUID) {
        // Las claves llevan el tamaño; al vaciar al cerrar el panel desaparecen todas.
        PreviewCache.forget(id)
    }

    static func clear() { cache.removeAllObjects() }
}

enum PreviewCache {
    private static let cache = NSCache<NSString, NSAttributedString>()
    private static let maxCharacters = 50_000

    static func text(for item: ClipItem, store: HistoryStore) -> NSAttributedString {
        let key = item.id.uuidString as NSString
        if let cached = cache.object(forKey: key) { return cached }

        let result: NSAttributedString
        if item.kind == .richText, let rich = store.attributedText(item) {
            result = rich.length > maxCharacters
                ? rich.attributedSubstring(from: NSRange(location: 0, length: maxCharacters))
                : rich
        } else {
            let plain = String((store.fullPlainText(item) ?? item.title).prefix(maxCharacters))
            result = NSAttributedString(string: plain, attributes: [
                .font: NSFont.systemFont(ofSize: 13),
                .foregroundColor: NSColor.labelColor,
            ])
        }
        cache.setObject(result, forKey: key)
        return result
    }

    static func forget(_ id: UUID) {
        cache.removeObject(forKey: id.uuidString as NSString)
    }

    static func clear() { cache.removeAllObjects() }
}

struct VisualEffectBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
