import AppKit
import XCTest
@testable import PortapapelesCore

/// Portapapeles falso: cada elemento tiene sus tipos y datos, y se anota qué tipos se han pedido.
final class FakePasteboard: PasteboardSource {
    final class Item: PasteboardSourceItem {
        let entries: [(type: String, data: Data)]
        weak var owner: FakePasteboard?
        init(_ entries: [(type: String, data: Data)]) { self.entries = entries }
        var types: [String] { entries.map(\.type) }
        func data(forType type: String) -> Data? {
            owner?.requested.append(type)
            return entries.first { $0.type == type }?.data
        }
    }

    let fakeItems: [Item]
    var requested: [String] = []

    init(_ items: [[(type: String, data: Data)]]) {
        fakeItems = items.map(Item.init)
        for item in fakeItems { item.owner = self }
    }

    var items: [PasteboardSourceItem] { fakeItems }
}

final class ClipCaptureTests: XCTestCase {
    private let string = NSPasteboard.PasteboardType.string.rawValue
    private let rtf = NSPasteboard.PasteboardType.rtf.rawValue
    private let html = NSPasteboard.PasteboardType.html.rawValue
    private let png = NSPasteboard.PasteboardType.png.rawValue
    private let tiff = NSPasteboard.PasteboardType.tiff.rawValue
    private let fileURL = NSPasteboard.PasteboardType.fileURL.rawValue

    private func rules(commonOnly: Bool = false, maxBytes: Int = 1_000_000,
                       ignored: Set<String> = []) -> CaptureRules {
        CaptureRules(commonFormatsOnly: commonOnly, maxBytes: maxBytes, ignoredBundleIDs: ignored)
    }

    private func capture(_ pb: FakePasteboard, app: String? = "com.ejemplo.app",
                         rules: CaptureRules? = nil) -> CapturedClip? {
        ClipCapture.capture(from: pb, app: ("Ejemplo", app), rules: rules ?? self.rules())
    }

    private func text(_ s: String) -> Data { Data(s.utf8) }

    private func tiffImage() -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        return rep.tiffRepresentation!
    }

    // 1
    func testIgnoredAppIsNotCapturedAndNothingIsRead() {
        let pb = FakePasteboard([[(string, text("hola"))]])
        XCTAssertNil(capture(pb, app: "com.1password.1password",
                             rules: rules(ignored: ["com.1password.1password"])))
        XCTAssertTrue(pb.requested.isEmpty)
    }

    func testPrivateContentIsNotCapturedAndNothingIsRead() {
        let pb = FakePasteboard([[(string, text("contraseña")),
                                  ("org.nspasteboard.ConcealedType", text(""))]])
        XCTAssertNil(capture(pb))
        XCTAssertTrue(pb.requested.isEmpty)
    }

    func testPrivateTypeInALaterItemAlsoBlocks() {
        let pb = FakePasteboard([[(string, text("a"))], [("com.agilebits.onepassword", text("x"))]])
        XCTAssertNil(capture(pb))
    }

    // 2
    func testPromisedFileTypesAreNeverRequested() {
        let pb = FakePasteboard([[(string, text("hola")),
                                  ("com.apple.pasteboard.promised-file-url", text("x"))]])
        let clip = capture(pb)
        XCTAssertEqual(clip?.items.first?.map(\.type), [string])
        XCTAssertFalse(pb.requested.contains("com.apple.pasteboard.promised-file-url"))
    }

    // 3
    func testCommonFormatsOnlyDoesNotRequestOtherTypes() {
        let pb = FakePasteboard([[(string, text("hola")), ("com.microsoft.word.doc", text("doc"))]])
        let clip = capture(pb, rules: rules(commonOnly: true))
        XCTAssertEqual(clip?.items.first?.map(\.type), [string])
        XCTAssertEqual(pb.requested, [string])
    }

    func testWithoutCommonFormatsOnlyEverythingIsKept() {
        let pb = FakePasteboard([[(string, text("hola")), ("com.microsoft.word.doc", text("doc"))]])
        XCTAssertEqual(capture(pb)?.items.first?.count, 2)
    }

    func testCommonFormatsOnlyKeepsPNGInsteadOfTIFF() {
        let pb = FakePasteboard([[(tiff, tiffImage())]])
        let clip = capture(pb, rules: rules(commonOnly: true))
        XCTAssertEqual(clip?.items.first?.map(\.type), [png])
        XCTAssertEqual(clip?.kind, .image)
    }

    // 4
    func testOverLimitDropsAccessoryFormatsFirst() {
        let big = Data(repeating: 1, count: 500)
        let pb = FakePasteboard([[(string, text("hola")), (rtf, text("{\\rtf1 hola}")), ("com.otra.app", big)]])
        let clip = capture(pb, rules: rules(maxBytes: 100))
        XCTAssertEqual(Set(clip?.items.first?.map(\.type) ?? []), [string, rtf])
        XCTAssertEqual(clip?.totalBytes, 4 + 12)
    }

    func testStillOverLimitKeepsOnlyText() {
        let bigRTF = Data(repeating: 65, count: 500)
        let pb = FakePasteboard([[(string, text("hola")), (rtf, bigRTF)]])
        let clip = capture(pb, rules: rules(maxBytes: 100))
        XCTAssertEqual(clip?.items.first?.map(\.type), [string])
        XCTAssertEqual(clip?.kind, .text)
    }

    func testTooLargeEvenAsTextIsDropped() {
        let pb = FakePasteboard([[(string, Data(repeating: 65, count: 500))]])
        XCTAssertNil(capture(pb, rules: rules(maxBytes: 100)))
    }

    func testOverLimitImageWithoutTextIsDropped() {
        let pb = FakePasteboard([[(png, Data(repeating: 1, count: 500))]])
        XCTAssertNil(capture(pb, rules: rules(maxBytes: 100)))
    }

    // 5
    func testPlainText() {
        let clip = capture(FakePasteboard([[(string, text("hola mundo"))]]))
        XCTAssertEqual(clip?.kind, .text)
        XCTAssertEqual(clip?.plainText, "hola mundo")
        XCTAssertEqual(clip?.sourceApp, "Ejemplo")
        XCTAssertEqual(clip?.sourceBundleID, "com.ejemplo.app")
    }

    func testTextWithFormat() {
        XCTAssertEqual(capture(FakePasteboard([[(string, text("hola")), (html, text("<b>hola</b>"))]]))?.kind,
                       .richText)
        XCTAssertEqual(capture(FakePasteboard([[(string, text("hola")), (rtf, text("{\\rtf1}"))]]))?.kind,
                       .richText)
    }

    func testImage() {
        let clip = capture(FakePasteboard([[(png, Data([0x89, 0x50]))]]))
        XCTAssertEqual(clip?.kind, .image)
    }

    func testFilesUseTheirNamesAsText() {
        let pb = FakePasteboard([
            [(fileURL, text("file:///Users/yo/informe.pdf"))],
            [(fileURL, text("file:///Users/yo/foto%20playa.jpg"))],
        ])
        let clip = capture(pb)
        XCTAssertEqual(clip?.kind, .files)
        XCTAssertEqual(clip?.plainText, "informe.pdf, foto playa.jpg")
        XCTAssertEqual(clip?.items.count, 2)
    }

    // 6
    func testSameContentGivesSameHashWhateverTheOrder() {
        let a = capture(FakePasteboard([[(string, text("hola")), (html, text("<b>hola</b>"))]]))
        let b = capture(FakePasteboard([[(html, text("<b>hola</b>")), (string, text("hola"))]]))
        XCTAssertNotNil(a)
        XCTAssertEqual(a?.hash, b?.hash)
        XCTAssertNotEqual(a?.hash, capture(FakePasteboard([[(string, text("adiós"))]]))?.hash)
    }

    // 7
    func testEmptyPasteboardGivesNothing() {
        XCTAssertNil(capture(FakePasteboard([])))
        XCTAssertNil(capture(FakePasteboard([[(string, Data())]])))
    }

    func testOnlyWhitespaceAndNoImageGivesNothing() {
        XCTAssertNil(capture(FakePasteboard([[(string, text("  \n\t "))]])))
    }

    func testUnknownTypesWithoutTextOrImageGiveNothing() {
        XCTAssertNil(capture(FakePasteboard([[("com.otra.app", text("datos"))]])))
    }
}
