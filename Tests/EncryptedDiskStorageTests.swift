import AppKit
import CryptoKit
import XCTest
@testable import PortapapelesCore

/// Almacén en disco cifrado, en una carpeta temporal y con una clave de prueba (sin Llavero).
final class EncryptedDiskStorageTests: XCTestCase {
    private var folder: URL!
    private let key = SymmetricKey(size: .bits256)

    override func setUp() {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("portapapeles-pruebas-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    private func makeStorage() -> EncryptedDiskStorage {
        EncryptedDiskStorage(folder: folder, key: key, saveDelay: 0.05)
    }

    private func item(_ title: String) -> ClipItem {
        var item = ClipItem()
        item.title = title
        return item
    }

    func testIndexAndContentsSurviveReopening() {
        let storage = makeStorage()
        let a = item("a")
        storage.write(Data("hola".utf8), item: a.id, name: "0-0.bin")
        storage.saveIndex([a])
        storage.flush()

        let reopened = makeStorage()
        let loaded = reopened.loadIndex()
        XCTAssertNil(loaded.problem)
        XCTAssertEqual(loaded.items, [a])
        XCTAssertEqual(reopened.read(item: a.id, name: "0-0.bin"), Data("hola".utf8))
    }

    func testFilesOnDiskAreEncrypted() throws {
        let storage = makeStorage()
        let a = item("secreto")
        storage.write(Data("contraseña".utf8), item: a.id, name: "0-0.bin")
        storage.saveIndex([a])
        storage.flush()
        let index = try Data(contentsOf: storage.historyFile)
        XCTAssertNil(index.range(of: Data("secreto".utf8)))
        let blob = try Data(contentsOf: folder.appendingPathComponent("elementos/\(a.id.uuidString)/0-0.bin"))
        XCTAssertNil(blob.range(of: Data("contraseña".utf8)))
    }

    func testReadSeesWriteBeforeItReachesDisk() {
        let storage = makeStorage()
        let id = UUID()
        storage.write(Data("x".utf8), item: id, name: "n")
        XCTAssertEqual(storage.read(item: id, name: "n"), Data("x".utf8))
        storage.remove(items: [id])
        XCTAssertNil(storage.read(item: id, name: "n"))
    }

    func testSeveralSavesInARowKeepTheLastOne() {
        let storage = makeStorage()
        storage.saveIndex([item("1")])
        storage.saveIndex([item("1"), item("2")])
        let last = [item("3")]
        storage.saveIndex(last)
        storage.flush()
        XCTAssertEqual(makeStorage().loadIndex().items, last)
    }

    func testDamagedIndexIsBackedUpAndStartsEmpty() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let storage = makeStorage()
        try Data("basura".utf8).write(to: storage.historyFile)
        let loaded = storage.loadIndex()
        XCTAssertTrue(loaded.items.isEmpty)
        XCTAssertNotNil(loaded.problem)
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertTrue(files.contains { $0.hasPrefix("historial-dañado-") })
        XCTAssertFalse(files.contains("historial.dat"))
    }

    func testIndexFromNewerVersionIsNotLoaded() throws {
        let storage = makeStorage()
        let json = try JSONEncoder().encode(HistoryFile(version: 99, items: [item("futuro")]))
        try Vault.encrypt(json, key: key).write(to: storage.historyFile)
        let loaded = storage.loadIndex()
        XCTAssertTrue(loaded.items.isEmpty)
        XCTAssertTrue(loaded.problem?.contains("99") == true)
    }

    func testMigratesVersion2SearchTextOutOfTheIndex() throws {
        let storage = makeStorage()
        var long = item("largo")
        long.searchText = String(repeating: "a", count: ClipItem.titleLimit + 1)
        var short = item("corto")
        short.searchText = "corto"
        let json = try JSONEncoder().encode(HistoryFile(version: 2, items: [long, short]))
        try Vault.encrypt(json, key: key).write(to: storage.historyFile)

        let items = storage.loadIndex().items
        XCTAssertTrue(items.allSatisfy { $0.searchText == nil })
        XCTAssertEqual(items[0].searchBlob, true)
        XCTAssertNil(items[1].searchBlob)
        XCTAssertEqual(storage.read(item: long.id, name: ClipItem.searchContentName),
                       Data(long.searchText!.utf8))
        // Lo migrado ya está escrito: al volver a abrir no hace falta migrar.
        XCTAssertTrue(makeStorage().loadIndex().items.allSatisfy { $0.searchText == nil })
    }

    func testMigratesVersion1AndRemovesTheOldFiles() throws {
        let storage = makeStorage()
        try FileManager.default.createDirectory(at: storage.legacyImages, withIntermediateDirectories: true)
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        try png.write(to: storage.legacyImages.appendingPathComponent("foto.png"))
        let textID = UUID(), imageID = UUID()
        let date = Date(timeIntervalSince1970: 500)
        let legacy = [
            LegacyItemV1(id: textID, text: "hola", imageFile: nil, date: date, pinned: true, sourceApp: "Notas"),
            LegacyItemV1(id: imageID, text: nil, imageFile: "foto.png", date: date, pinned: false, sourceApp: nil),
            LegacyItemV1(id: UUID(), text: nil, imageFile: "no-existe.png", date: date, pinned: false, sourceApp: nil),
        ]
        try JSONEncoder().encode(legacy).write(to: storage.legacyFile)

        let loaded = storage.loadIndex()
        XCTAssertNil(loaded.problem)
        XCTAssertEqual(loaded.items.map(\.id), [textID, imageID])
        XCTAssertEqual(loaded.items[0].title, "hola")
        XCTAssertTrue(loaded.items[0].pinned)
        XCTAssertEqual(loaded.items[0].date, date)
        XCTAssertEqual(loaded.items[1].kind, .image)
        XCTAssertEqual(storage.read(item: imageID, name: loaded.items[1].pasteboardItems[0].types[0].blob), png)
        XCTAssertFalse(FileManager.default.fileExists(atPath: storage.legacyFile.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: storage.legacyImages.path))
        XCTAssertEqual(makeStorage().loadIndex().items.map(\.id), [textID, imageID])
    }

    func testUnreadableVersion1IsLeftInPlace() throws {
        let storage = makeStorage()
        try Data("no es json".utf8).write(to: storage.legacyFile)
        let loaded = storage.loadIndex()
        XCTAssertTrue(loaded.items.isEmpty)
        XCTAssertNotNil(loaded.problem)
        XCTAssertTrue(FileManager.default.fileExists(atPath: storage.legacyFile.path))
    }
}
