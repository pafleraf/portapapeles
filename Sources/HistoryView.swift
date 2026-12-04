import SwiftUI
import AppKit

struct HistoryView: View {
    @ObservedObject var store: HistoryStore
    @ObservedObject var state: PanelState
    let onChoose: (ClipItem, Bool) -> Void
    @FocusState private var searchFocused: Bool

    var body: some View {
        let items = HistoryFilter.apply(store.items, query: state.query)

        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Buscar en el historial", text: $state.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .focused($searchFocused)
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
                                RowView(item: item,
                                        index: index,
                                        selected: index == state.selection,
                                        imageURL: store.imageURL(item))
                                    .id(item.id)
                                    .contentShape(Rectangle())
                                    .onTapGesture { onChoose(item, true) }
                                    .onHover { inside in if inside { state.selection = index } }
                                    .contextMenu {
                                        Button("Pegar") { onChoose(item, true) }
                                        Button("Copiar sin pegar") { onChoose(item, false) }
                                        Button(item.pinned ? "Desfijar" : "Fijar") { store.togglePin(item) }
                                        Divider()
                                        Button("Borrar", role: .destructive) { store.delete(item) }
                                    }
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
                Text("↩ pegar   ⌥↩ solo copiar   ⌥P fijar   ⌥⌫ borrar")
                Spacer()
                Text("\(store.items.count)")
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
        }
        .frame(width: 440, height: 480)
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
}

struct RowView: View {
    let item: ClipItem
    let index: Int
    let selected: Bool
    let imageURL: URL?

    var body: some View {
        HStack(spacing: 8) {
            if item.pinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(selected ? Color.white : Color.orange)
            }

            if let url = imageURL, let image = ThumbnailCache.image(for: url) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 140, maxHeight: 54, alignment: .leading)
                Spacer(minLength: 0)
            } else {
                Text(item.title)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if index < 9 {
                Text("⌘\(index + 1)")
                    .font(.system(size: 11))
                    .foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary)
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
        .help(item.text.map { String($0.prefix(1500)) } ?? (item.sourceApp ?? ""))
    }
}

enum ThumbnailCache {
    private static let cache = NSCache<NSURL, NSImage>()

    static func image(for url: URL) -> NSImage? {
        if let cached = cache.object(forKey: url as NSURL) { return cached }
        guard let image = NSImage(contentsOf: url) else { return nil }
        cache.setObject(image, forKey: url as NSURL)
        return image
    }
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
