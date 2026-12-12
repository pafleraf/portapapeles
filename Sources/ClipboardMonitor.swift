import AppKit

/// Vigila el portapapeles y pasa cada copia nueva a la captura (`ClipCapture`), que decide qué se guarda.
final class ClipboardMonitor {
    private let store: HistoryStore
    private let settings: AppSettings
    private var lastChange: Int
    private var timer: Timer?
    private var interval: TimeInterval = 0
    var paused = false

    /// Cada cuánto se mira el portapapeles: rápido mientras usas el Mac, más espaciado si llevas un rato sin tocarlo.
    private static let activeInterval: TimeInterval = 0.5
    private static let idleInterval: TimeInterval = 2.0
    private static let idleAfter: TimeInterval = 60

    init(store: HistoryStore, settings: AppSettings) {
        self.store = store
        self.settings = settings
        self.lastChange = NSPasteboard.general.changeCount
    }

    func start() {
        schedule(Self.activeInterval)
    }

    private func schedule(_ seconds: TimeInterval) {
        timer?.invalidate()
        let t = Timer(timeInterval: seconds, repeats: true) { [weak self] _ in self?.check() }
        // El margen deja que macOS agrupe este despertar con otros y ahorre batería.
        t.tolerance = seconds * 0.5
        RunLoop.main.add(t, forMode: .common)
        timer = t
        interval = seconds
    }

    /// Segundos desde la última pulsación, clic, movimiento del ratón o desplazamiento.
    private func secondsSinceLastInput() -> TimeInterval {
        let types: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown, .mouseMoved, .scrollWheel]
        return types
            .map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }
            .min() ?? 0
    }

    private func adjustInterval() {
        let wanted = secondsSinceLastInput() > Self.idleAfter ? Self.idleInterval : Self.activeInterval
        if wanted != interval { schedule(wanted) }
    }

    /// Se llama después de que la propia app escriba en el portapapeles, para no duplicar.
    func ignoreCurrentChange() {
        lastChange = NSPasteboard.general.changeCount
    }

    private func check() {
        adjustInterval()
        let pb = NSPasteboard.general
        guard pb.changeCount != lastChange else { return }
        lastChange = pb.changeCount
        guard !paused else { return }

        let front = NSWorkspace.shared.frontmostApplication
        if let clip = ClipCapture.capture(from: SystemPasteboardSource(pasteboard: pb),
                                          app: (front?.localizedName, front?.bundleIdentifier),
                                          rules: CaptureRules(settings: settings)) {
            store.add(clip)
        }
    }
}
