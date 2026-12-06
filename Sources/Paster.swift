import AppKit
import ApplicationServices

/// Devuelve el foco a la app donde estaba el cursor y simula ⌘V. Requiere permiso de Accesibilidad.
enum Paster {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Muestra el aviso del sistema para conceder el permiso.
    static func requestAccess() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Devuelve el foco a `app` y, cuando ya está delante, envía ⌘V.
    static func paste(into app: NSRunningApplication?) {
        if let app {
            if #available(macOS 14.0, *) { NSApp.yieldActivation(to: app) }
            app.activate(options: [])
        }
        waitAndPaste(into: app, attempt: 0)
    }

    private static func waitAndPaste(into app: NSRunningApplication?, attempt: Int) {
        let front = NSWorkspace.shared.frontmostApplication
        let ready = app == nil || front?.processIdentifier == app?.processIdentifier
        if ready || attempt >= 30 {
            // Pequeño margen para que la ventana recupere el campo de texto activo.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { sendCommandV() }
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                waitAndPaste(into: app, attempt: attempt + 1)
            }
        }
    }

    private static func sendCommandV() {
        let source = CGEventSource(stateID: .hidSystemState)
        let vKey: CGKeyCode = 9
        let down = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: true)
        down?.flags = .maskCommand
        let up = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: false)
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    /// Aviso propio cuando falta el permiso. Explica qué hacer y abre Ajustes.
    static func showPermissionAlert() {
        let alert = NSAlert()
        alert.messageText = "Falta un permiso para pegar automáticamente"
        alert.informativeText = """
        El contenido ya está copiado: puedes pegarlo con ⌘V.

        Para que se pegue solo donde tenías el cursor, activa Portapapeles en \
        Ajustes del Sistema > Privacidad y seguridad > Accesibilidad.

        Si ya aparece activado y no funciona, quítalo con el botón − y vuelve a añadirlo.
        """
        alert.addButton(withTitle: "Abrir Ajustes")
        alert.addButton(withTitle: "Ahora no")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            requestAccess()
            openAccessibilitySettings()
        }
    }
}
