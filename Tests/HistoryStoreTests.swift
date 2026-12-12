import AppKit
import XCTest
@testable import PortapapelesCore

/// Reglas del historial, probadas con el almacén en memoria.
final class HistoryStoreTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!
    private var settings: AppSettings!
    private var storage: MemoryStorage!
    private var clock = Date(timeIntervalSince1970: 1_000_000)

    override func setUp() {
        suiteName = "portapapeles-pruebas-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        settings = AppSettings(defaults: defaults)
        storage = MemoryStorage()
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func makeStore() -> HistoryStore {
        HistoryStore(settings: settings, storage: storage, now: { [unowned self] in self.clock })
    }

    private func textClip(_ text: String, app: String? = nil) -> CapturedClip {
        let entries = [(type: NSPasteboard.PasteboardType.string.rawValue, data: Data(text.utf8))]
        return CapturedClip(items: [entries], kind: .text, plainText: text, sourceApp: app,
                            sourceBundleID: nil, hash: CapturedClip.hash(of: [entries]),
                            totalBytes: text.utf8.count)
    }

    func testNewCopyGoesFirstAndItsTextCanBeReadBack() {
        let store = makeStore()
        store.add(textClip("uno"))
        store.add(textClip("dos"))
        XCTAssertEqual(store.items.map(\.title), ["dos", "uno"])
        XCTAssertEqual(store.fullPlainText(store.items[1]), "uno")
    }

    func testRepeatingTheFirstCopyChangesNothing() {
        let store = makeStore()
        store.add(textClip("uno"))
        let before = store.items
        clock += 10
        store.add(textClip("uno"))
        XCTAssertEqual(store.items, before)
    }

    func testRepeatingAnOlderCopyMovesItToTheTopWithoutDuplicating() {
        let store = makeStore()
        store.add(textClip("uno"))
        store.add(textClip("dos"))
        clock += 10
        store.add(textClip("uno", app: "Notas"))
        XCTAssertEqual(store.items.map(\.title), ["uno", "dos"])
        XCTAssertEqual(store.items[0].date, clock)
        XCTAssertEqual(store.items[0].sourceApp, "Notas")
    }

    func testLimitKeepsPinnedItemsAndDropsContentsOfTheOldest() {
        settings.maxItems = 2
        let store = makeStore()
        store.add(textClip("fijado"))
        store.togglePin(store.items[0])
        store.add(textClip("a"))
        store.add(textClip("b"))
        let oldestID = store.items.first { $0.title == "a" }!.id
        store.add(textClip("c"))
        XCTAssertEqual(Set(store.items.map(\.title)), ["fijado", "b", "c"])
        XCTAssertFalse(storage.storedItemIDs.contains(oldestID))
    }

    func testExpiryRemovesOnlyOldUnpinnedItems() {
        settings.expiryHours = 1
        let store = makeStore()
        store.add(textClip("viejo"))
        store.add(textClip("viejo fijado"))
        store.togglePin(store.items[0])
        clock += 2 * 3600
        store.add(textClip("nuevo"))
        store.purgeExpired()
        XCTAssertEqual(Set(store.items.map(\.title)), ["viejo fijado", "nuevo"])
    }

    func testNamingPinsAndEmptyNameClearsIt() {
        let store = makeStore()
        store.add(textClip("texto"))
        store.rename(store.items[0], to: "  Consentimiento  ")
        XCTAssertEqual(store.items[0].name, "Consentimiento")
        XCTAssertTrue(store.items[0].pinned)
        store.rename(store.items[0], to: "   ")
        XCTAssertNil(store.items[0].name)
    }

    func testDeleteAndClearRemoveContents() {
        let store = makeStore()
        store.add(textClip("a"))
        store.add(textClip("b"))
        store.togglePin(store.items[0])
        store.delete(store.items[1])
        XCTAssertEqual(store.items.map(\.title), ["b"])
        store.add(textClip("c"))
        store.clearUnpinned()
        XCTAssertEqual(store.items.map(\.title), ["b"])
        XCTAssertEqual(storage.storedItemIDs, [store.items[0].id])
    }

    func testLongTextGetsSearchContentThatLoadsLater() {
        let store = makeStore()
        let long = String(repeating: "palabra ", count: 100) + "aguja"
        store.add(textClip(long))
        XCTAssertEqual(store.items[0].searchBlob, true)
        XCTAssertFalse(store.items[0].title.contains("aguja"))

        let done = expectation(description: "textos")
        store.loadSearchTexts { texts in
            XCTAssertTrue(texts[store.items[0].id]?.hasSuffix("aguja") == true)
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
    }

    func testHistoryIsReloadedFromStorage() {
        let store = makeStore()
        store.add(textClip("guardado"))
        store.flush()
        let reopened = makeStore()
        XCTAssertEqual(reopened.items.map(\.title), ["guardado"])
        XCTAssertEqual(reopened.fullPlainText(reopened.items[0]), "guardado")
    }

    func testStartupProblemIsReported() {
        let store = HistoryStore(settings: settings, storage: storage, startupProblem: "Sin Llavero")
        XCTAssertEqual(store.loadProblem, "Sin Llavero")
        XCTAssertNil(store.dataFolder)
    }
}
