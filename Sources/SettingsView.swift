import SwiftUI
import AppKit
import ServiceManagement
import UniformTypeIdentifiers
import Combine

final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let store: HistoryStore

    init(store: HistoryStore) {
        self.store = store
    }

    /// Al cerrar los Ajustes se libera la ventana entera; se vuelve a crear la próxima vez.
    func windowWillClose(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in self?.window = nil }
    }

    func show() {
        if window == nil {
            let view = SettingsView(settings: AppSettings.shared, store: store,
                                    ui: SettingsUIState(), recorder: ShortcutRecorderModel(settings: AppSettings.shared))
            let hosting = NSHostingController(rootView: view)
            let w = NSWindow(contentViewController: hosting)
            w.title = "Ajustes de Portapapeles"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

/// Estado de la ventana. Se usa una clase en lugar de @State porque, sin Xcode completo,
/// @State necesita un complemento de macros que las herramientas de línea de comandos no incluyen.
final class SettingsUIState: ObservableObject {
    @Published var loginEnabled = SMAppService.mainApp.status == .enabled
    @Published var loginMessage: String?
    @Published var accessibilityOK = Paster.isTrusted
}

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    let store: HistoryStore
    @ObservedObject var ui: SettingsUIState
    let recorder: ShortcutRecorderModel

    private let permissionTimer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    private let sizeOptions = [50, 100, 200, 500, 1000]
    private let mbOptions = [5, 20, 50, 100]
    private let expiryOptions: [(hours: Int, label: String)] = [
        (0, "Nunca"), (1, "1 hora"), (8, "8 horas"), (24, "1 día"), (168, "7 días"), (720, "30 días"),
    ]

    var body: some View {
        Form {
            Section("General") {
                LabeledContent("Atajo para abrir el historial") {
                    ShortcutRecorder(settings: settings, model: recorder)
                }
                Toggle("Abrir al iniciar sesión", isOn: Binding(
                    get: { ui.loginEnabled },
                    set: { setLogin($0) }
                ))
                if let loginMessage = ui.loginMessage {
                    Text(loginMessage).font(.caption).foregroundStyle(.orange)
                }
                Toggle("Mostrar vista previa", isOn: $settings.showPreview)
            }

            Section {
                Toggle("Pegar automáticamente al elegir", isOn: $settings.autoPaste)
                Picker("Al pulsar ↩", selection: $settings.pasteFormatted) {
                    Text("Pegar con formato").tag(true)
                    Text("Pegar sin formato").tag(false)
                }
                HStack {
                    Image(systemName: ui.accessibilityOK ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(ui.accessibilityOK ? Color.green : Color.orange)
                    Text(ui.accessibilityOK ? "Permiso de Accesibilidad concedido"
                                         : "Falta el permiso de Accesibilidad para pegar solo")
                    Spacer()
                    if !ui.accessibilityOK {
                        Button("Activar…") {
                            Paster.requestAccess()
                            Paster.openAccessibilitySettings()
                        }
                    }
                }
            } header: {
                Text("Pegado")
            } footer: {
                Text("⇧↩ hace lo contrario de lo que elijas aquí. ⌥↩ solo copia, sin pegar.")
            }

            Section("Historial") {
                Picker("Elementos que se guardan", selection: $settings.maxItems) {
                    ForEach(sizeOptions, id: \.self) { Text("\($0)").tag($0) }
                }
                Picker("Tamaño máximo por elemento", selection: $settings.maxItemMB) {
                    ForEach(mbOptions, id: \.self) { Text("\($0) MB").tag($0) }
                }
                Toggle("Guardar solo formatos comunes", isOn: $settings.commonFormatsOnly)
                Text("Guarda solo texto, texto con formato (RTF y HTML), imágenes en PNG y archivos. Ocupa menos y la app que copias trabaja menos, pero se pierden formatos propios de algunas apps: por ejemplo, una tabla de Word puede pegarse en PowerPoint como texto en lugar de como tabla.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("Borrar automáticamente lo no fijado tras", selection: $settings.expiryHours) {
                    ForEach(expiryOptions.indices, id: \.self) { i in
                        Text(expiryOptions[i].label).tag(expiryOptions[i].hours)
                    }
                }
                HStack {
                    Button("Borrar historial…") { confirmClear() }
                    if let folder = store.dataFolder {
                        Button("Mostrar carpeta de datos") {
                            NSWorkspace.shared.activateFileViewerSelecting([folder])
                        }
                    }
                }
            }

            Section {
                if settings.ignoredApps.isEmpty {
                    Text("Ninguna").foregroundStyle(.secondary)
                }
                ForEach(settings.ignoredApps) { app in
                    HStack {
                        AppIconView(bundleID: app.bundleID)
                        Text(app.name)
                        Spacer()
                        Button {
                            settings.ignoredApps.removeAll { $0.bundleID == app.bundleID }
                        } label: {
                            Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Quitar de la lista")
                    }
                }
                HStack {
                    Menu("Añadir app abierta") {
                        ForEach(runningApps(), id: \.bundleID) { app in
                            Button(app.name) { addIgnored(app) }
                        }
                    }
                    .fixedSize()
                    Button("Elegir app…") { chooseApp() }
                }
            } header: {
                Text("Privacidad: apps ignoradas")
            } footer: {
                Text("Lo que copies en estas apps no se guarda. Añade aquí el programa de historia clínica si no quieres que los datos de pacientes queden en el historial. El historial se guarda cifrado en tu Mac y la clave está en el Llavero.")
            }
        }
        .formStyle(.grouped)
        .frame(width: 540, height: 680)
        .onReceive(permissionTimer) { _ in
            ui.accessibilityOK = Paster.isTrusted
        }
        .onChange(of: settings.maxItems) { _ in store.applyLimits() }
        .onChange(of: settings.expiryHours) { _ in store.applyLimits() }
    }

    // MARK: - Acciones

    private func setLogin(_ enable: Bool) {
        do {
            if enable {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            ui.loginMessage = nil
        } catch {
            ui.loginMessage = "No se pudo cambiar: \(error.localizedDescription). La app tiene que estar en la carpeta Aplicaciones."
        }
        let status = SMAppService.mainApp.status
        ui.loginEnabled = status == .enabled
        if enable && status == .requiresApproval {
            ui.loginMessage = "macOS pide aprobarlo en Ajustes del Sistema > General > Ítems de inicio."
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    private func confirmClear() {
        let alert = NSAlert()
        alert.messageText = "¿Borrar el historial?"
        alert.informativeText = "Los elementos fijados y los fragmentos con nombre se conservan."
        alert.addButton(withTitle: "Borrar")
        alert.addButton(withTitle: "Cancelar")
        if alert.runModal() == .alertFirstButtonReturn {
            store.clearUnpinned()
        }
    }

    private func runningApps() -> [IgnoredApp] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app -> IgnoredApp? in
                guard let id = app.bundleIdentifier, !settings.isIgnored(id),
                      id != Bundle.main.bundleIdentifier else { return nil }
                return IgnoredApp(bundleID: id, name: app.localizedName ?? id)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func addIgnored(_ app: IgnoredApp) {
        guard !settings.isIgnored(app.bundleID) else { return }
        settings.ignoredApps.append(app)
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        panel.prompt = "Ignorar"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { continue }
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            addIgnored(IgnoredApp(bundleID: id, name: name))
        }
    }
}

struct AppIconView: View {
    let bundleID: String

    var body: some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: 18, height: 18)
        } else {
            Image(systemName: "app.dashed")
                .frame(width: 18, height: 18)
        }
    }
}

/// Lógica del grabador de atajos (clase por el mismo motivo que SettingsUIState).
final class ShortcutRecorderModel: ObservableObject {
    @Published var recording = false
    @Published var error: String?
    private var monitor: Any?
    private let settings: AppSettings

    init(settings: AppSettings) {
        self.settings = settings
    }

    func toggle() {
        recording ? stop(restore: true) : start()
    }

    func start() {
        error = nil
        recording = true
        HotKeyCenter.shared.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handle(event)
            return nil
        }
    }

    private func handle(_ event: NSEvent) {
        if event.keyCode == 53 { // Esc cancela
            stop(restore: true)
            return
        }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard flags.contains(.command) || flags.contains(.option) || flags.contains(.control) else {
            error = "Usa al menos ⌘, ⌥ o ⌃."
            return
        }
        let code = UInt32(event.keyCode)
        let mods = HotKeyCenter.carbonModifiers(flags)
        if HotKeyCenter.shared.register(keyCode: code, modifiers: mods) {
            settings.hotKeyCode = code
            settings.hotKeyModifiers = mods
            settings.hotKeyDisplay = HotKeyCenter.display(for: event)
            stop(restore: false)
        } else {
            error = "Esa combinación ya la usa otra app o el sistema."
            HotKeyCenter.shared.suspend()
        }
    }

    func stop(restore: Bool) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
        if restore { _ = HotKeyCenter.shared.registerFromSettings() }
    }
}

/// Botón que graba un atajo nuevo: pulsarlo y luego la combinación.
struct ShortcutRecorder: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var model: ShortcutRecorderModel

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Button(model.recording ? "Pulsa la combinación…" : settings.hotKeyDisplay) {
                model.toggle()
            }
            .frame(minWidth: 150)
            if let error = model.error {
                Text(error).font(.caption).foregroundStyle(.orange)
            }
        }
        .onDisappear { if model.recording { model.stop(restore: true) } }
    }
}
