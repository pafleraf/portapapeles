import Foundation
import Carbon

struct IgnoredApp: Codable, Hashable, Identifiable {
    var bundleID: String
    var name: String
    var id: String { bundleID }
}

/// Preferencias de la app, guardadas en UserDefaults.
final class AppSettings: ObservableObject {
    static let shared = AppSettings(defaults: .standard)
    private let defaults: UserDefaults

    @Published var maxItems: Int { didSet { defaults.set(maxItems, forKey: "maxItems") } }
    @Published var autoPaste: Bool { didSet { defaults.set(autoPaste, forKey: "autoPaste") } }
    /// true: Intro pega con formato y ⇧Intro sin formato. false: al revés.
    @Published var pasteFormatted: Bool { didSet { defaults.set(pasteFormatted, forKey: "pasteFormatted") } }
    @Published var showPreview: Bool { didSet { defaults.set(showPreview, forKey: "showPreview") } }
    /// 0 = nunca caduca.
    @Published var expiryHours: Int { didSet { defaults.set(expiryHours, forKey: "expiryHours") } }
    @Published var maxItemMB: Int { didSet { defaults.set(maxItemMB, forKey: "maxItemMB") } }
    /// Guardar solo texto, RTF, HTML, imagen y archivos (más ligero; puede perder formatos propios de algunas apps).
    @Published var commonFormatsOnly: Bool { didSet { defaults.set(commonFormatsOnly, forKey: "commonFormatsOnly") } }
    @Published var ignoredApps: [IgnoredApp] {
        didSet { defaults.set(try? JSONEncoder().encode(ignoredApps), forKey: "ignoredApps") }
    }
    @Published var hotKeyCode: UInt32 { didSet { defaults.set(Int(hotKeyCode), forKey: "hotKeyCode") } }
    @Published var hotKeyModifiers: UInt32 { didSet { defaults.set(Int(hotKeyModifiers), forKey: "hotKeyModifiers") } }
    @Published var hotKeyDisplay: String { didSet { defaults.set(hotKeyDisplay, forKey: "hotKeyDisplay") } }

    static let defaultIgnoredApps: [IgnoredApp] = [
        IgnoredApp(bundleID: "com.apple.Passwords", name: "Contraseñas"),
        IgnoredApp(bundleID: "com.apple.keychainaccess", name: "Acceso a Llaveros"),
        IgnoredApp(bundleID: "com.1password.1password", name: "1Password"),
        IgnoredApp(bundleID: "com.agilebits.onepassword7", name: "1Password 7"),
        IgnoredApp(bundleID: "com.bitwarden.desktop", name: "Bitwarden"),
    ]

    /// `defaults` distinto de `.standard` solo en las pruebas, para no tocar los ajustes reales.
    init(defaults: UserDefaults) {
        self.defaults = defaults
        let d = defaults
        maxItems = d.object(forKey: "maxItems") as? Int ?? 200
        autoPaste = d.object(forKey: "autoPaste") as? Bool ?? true
        pasteFormatted = d.object(forKey: "pasteFormatted") as? Bool ?? true
        showPreview = d.object(forKey: "showPreview") as? Bool ?? true
        expiryHours = d.object(forKey: "expiryHours") as? Int ?? 0
        maxItemMB = d.object(forKey: "maxItemMB") as? Int ?? 20
        commonFormatsOnly = d.object(forKey: "commonFormatsOnly") as? Bool ?? false
        if let data = d.data(forKey: "ignoredApps"),
           let apps = try? JSONDecoder().decode([IgnoredApp].self, from: data) {
            ignoredApps = apps
        } else {
            ignoredApps = AppSettings.defaultIgnoredApps
        }
        hotKeyCode = UInt32(d.object(forKey: "hotKeyCode") as? Int ?? kVK_ANSI_C)
        hotKeyModifiers = UInt32(d.object(forKey: "hotKeyModifiers") as? Int ?? (cmdKey | shiftKey))
        hotKeyDisplay = d.string(forKey: "hotKeyDisplay") ?? "⇧⌘C"
    }

    func isIgnored(_ bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return ignoredApps.contains { $0.bundleID == bundleID }
    }
}
