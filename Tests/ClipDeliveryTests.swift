import AppKit
import XCTest
@testable import PortapapelesCore

/// macOS falso: anota en orden todo lo que la entrega hace con él.
final class FakeDeliverySystem: DeliverySystem {
    var log: [String] = []
    var trusted = true
    var writeSucceeds = true
    var writtenItems: [[(type: String, data: Data)]]?
    var writtenText: String?

    func write(_ items: [[(type: String, data: Data)]]) -> Bool {
        log.append("escribir formatos"); writtenItems = items; return writeSucceeds
    }
    func write(text: String) -> Bool {
        log.append("escribir texto"); writtenText = text; return writeSucceeds
    }
    var canPaste: Bool { trusted }
    func showPermissionAlert() { log.append("aviso de permiso") }
    func activate(_ app: NSRunningApplication?) { log.append("activar destino") }
    func paste(into app: NSRunningApplication?) { log.append("pegar") }
    func beep() { log.append("pitido") }
}

final class ClipDeliveryTests: XCTestCase {
    private var suiteName: String!
    private var settings: AppSettings!
    private var history: HistoryStore!
    private var system: FakeDeliverySystem!
    private var delivery: ClipDelivery!

    private let string = NSPasteboard.PasteboardType.string.rawValue
    private let rtf = NSPasteboard.PasteboardType.rtf.rawValue
    private let png = NSPasteboard.PasteboardType.png.rawValue

    override func setUp() {
        suiteName = "portapapeles-pruebas-\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        settings.pasteFormatted = true
        settings.autoPaste = true
        history = HistoryStore(settings: settings, storage: MemoryStorage())
        system = FakeDeliverySystem()
        delivery = ClipDelivery(history: history, settings: settings, system: system,
                                ownWrite: { [unowned self] in self.system.log.append("avisar al vigilante") })
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suiteName)
    }

    @discardableResult
    private func add(_ kind: ClipKind, _ entries: [(type: String, data: Data)], plain: String) -> ClipItem {
        history.add(CapturedClip(items: [entries], kind: kind, plainText: plain, sourceApp: nil,
                                 sourceBundleID: nil, hash: CapturedClip.hash(of: [entries]),
                                 totalBytes: entries.reduce(0) { $0 + $1.data.count }))
        return history.items[0]
    }

    private func richItem() -> ClipItem {
        add(.richText, [(string, Data("hola".utf8)), (rtf, Data("{\\rtf1 hola}".utf8))], plain: "hola")
    }

    private func deliver(_ item: ClipItem, marked: [ClipItem] = [], _ mode: DeliveryMode) {
        delivery.deliver(item, marked: marked, mode: mode, to: nil) { reactivate in
            system.log.append(reactivate ? "cerrar panel y volver al destino" : "cerrar panel")
        }
    }

    // 1
    func testEnterPastesWithFormatWhenThatIsTheSetting() {
        deliver(richItem(), .pasteDefault)
        XCTAssertEqual(system.writtenItems?.first?.map(\.type), [string, rtf])
        XCTAssertNil(system.writtenText)
    }

    func testEnterPastesPlainWhenTheSettingIsReversed() {
        settings.pasteFormatted = false
        deliver(richItem(), .pasteDefault)
        XCTAssertEqual(system.writtenText, "hola")
        XCTAssertNil(system.writtenItems)
    }

    func testShiftEnterDoesTheOpposite() {
        deliver(richItem(), .pasteAlternate)
        XCTAssertEqual(system.writtenText, "hola")
        settings.pasteFormatted = false
        system.writtenText = nil
        deliver(richItem(), .pasteAlternate)
        XCTAssertEqual(system.writtenItems?.first?.map(\.type), [string, rtf])
    }

    // 2
    func testImagesAndFilesAlwaysKeepAllTheirFormats() {
        settings.pasteFormatted = false
        let image = add(.image, [(png, Data([0x89, 0x50]))], plain: "")
        deliver(image, .pasteDefault)
        XCTAssertEqual(system.writtenItems?.first?.map(\.type), [png])

        let fileURL = NSPasteboard.PasteboardType.fileURL.rawValue
        let files = add(.files, [(fileURL, Data("file:///tmp/a.txt".utf8))], plain: "a.txt")
        deliver(files, .pasteDefault)
        XCTAssertEqual(system.writtenItems?.first?.map(\.type), [fileURL])
        XCTAssertNil(system.writtenText)
    }

    // 3
    func testPasteOrder() {
        deliver(richItem(), .pasteDefault)
        XCTAssertEqual(system.log, ["escribir formatos", "avisar al vigilante", "cerrar panel", "pegar"])
    }

    // 4
    func testCopyOnlyClosesBackToTheTargetWithoutPasting() {
        deliver(richItem(), .copyOnly)
        XCTAssertEqual(system.log, ["escribir formatos", "avisar al vigilante", "cerrar panel y volver al destino"])
    }

    // 5
    func testWithoutAutoPasteEnterOnlyCopies() {
        settings.autoPaste = false
        deliver(richItem(), .pasteDefault)
        XCTAssertEqual(system.log, ["escribir formatos", "avisar al vigilante", "cerrar panel y volver al destino"])
    }

    // 6
    func testWithoutPermissionItWarnsAndDoesNotPaste() {
        system.trusted = false
        deliver(richItem(), .pasteDefault)
        XCTAssertEqual(system.log, ["escribir formatos", "avisar al vigilante", "cerrar panel",
                                    "aviso de permiso", "activar destino"])
    }

    func testCopyOnlyNeedsNoPermission() {
        system.trusted = false
        deliver(richItem(), .copyOnly)
        XCTAssertFalse(system.log.contains("aviso de permiso"))
    }

    // 7
    func testMarkedItemsArePastedTogetherInMarkedOrderAndStayWhereTheyAre() {
        let uno = add(.text, [(string, Data("uno".utf8))], plain: "uno")
        let dos = add(.text, [(string, Data("dos".utf8))], plain: "dos")
        let tres = add(.text, [(string, Data("tres".utf8))], plain: "tres")
        let before = history.items.map(\.id)
        deliver(tres, marked: [uno, tres], .pasteAlternate)
        XCTAssertEqual(system.writtenText, "uno\ntres")
        XCTAssertEqual(history.items.map(\.id), before)
        XCTAssertEqual(system.log.last, "pegar")
        _ = dos
    }

    func testASingleItemMovesToTheTop() {
        let uno = add(.text, [(string, Data("uno".utf8))], plain: "uno")
        add(.text, [(string, Data("dos".utf8))], plain: "dos")
        deliver(uno, .pasteDefault)
        XCTAssertEqual(history.items.first?.id, uno.id)
    }

    // 8
    func testFailedWriteBeepsAndLeavesThePanelOpen() {
        system.writeSucceeds = false
        deliver(richItem(), .pasteDefault)
        XCTAssertEqual(system.log, ["escribir formatos", "avisar al vigilante", "pitido"])
    }

    /// Comportamiento actual (no necesariamente el deseado): las imágenes marcadas se pegan como su título.
    func testMarkedImagesArePastedAsTheirTitle() {
        let image = add(.image, [(png, Data([0x89]))], plain: "")
        let image2 = add(.image, [(png, Data([0x50]))], plain: "")
        deliver(image, marked: [image, image2], .pasteDefault)
        XCTAssertEqual(system.writtenText, "Imagen\nImagen")
    }
}
