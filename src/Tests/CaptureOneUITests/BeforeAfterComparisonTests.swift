import AppCoreShared
import CoreImage
import ImageCore
import XCTest
@testable import CaptureOneUI

/// The comparison tool of the Viewer: its configuration laws, its Before
/// image, and the full-resolution zoom of both sides for Photoshop documents.
final class BeforeAfterComparisonTests: XCTestCase {
    func testComparisonAcceptsDetailWithoutThumbnailsAndRequiresAPair() throws {
        let before = CIImage(color: .black)
        let after = CIImage(color: .white)
        let frames = try XCTUnwrap(ViewerComparisonFrames(beforeCI: before, afterCI: after,
                                                         beforeBitmap: nil, afterBitmap: nil))
        guard case let .graphs(lhs, rhs) = frames else { return XCTFail("Expected full-resolution surfaces") }
        XCTAssertTrue(lhs === before && rhs === after)
        XCTAssertNil(ViewerComparisonFrames(beforeCI: nil, afterCI: after, beforeBitmap: nil, afterBitmap: nil))
    }

    func testComparisonKeysMatchDefaultKeyboardShortcutsResource() {
        let shortcuts = ShortcutManager.createDefaultSet().shortcuts.filter { $0.key == "y" }
        XCTAssertEqual(shortcuts.filter { $0.modifierFlags.isEmpty }.map(\.actionID), ["com.captureone.beforeAfter"])
        XCTAssertEqual(shortcuts.filter { $0.modifierFlags == .shift }.map(\.actionID), ["com.captureone.switchBeforeAfterMode"])
    }

    // MARK: - Configuration (CompareBeforeAfterConfiguration 0x1d74..0x221c)

    private var store: UserDefaults!
    private var suiteName: String!

    override func setUpWithError() throws {
        suiteName = "BeforeAfterComparisonTests-\(UUID().uuidString)"
        store = UserDefaults(suiteName: suiteName)
    }

    override func tearDownWithError() throws {
        store.removePersistentDomain(forName: suiteName)
    }

    func testABareConfigurationStartsInSplitAtTheMiddleAndStaysOff() {
        let controller = COBeforeAfterToolController()
        XCTAssertEqual(controller.mode, .splitScreen)
        XCTAssertEqual(controller.splitPosition, 0.5)
        XCTAssertFalse(controller.isEnabled)
    }

    func testAStoredConfigurationRestoresTheModeAndTheFlag() {
        store.set("Split", forKey: COBeforeAfterToolController.modePersistenceKey)
        store.set(true, forKey: COBeforeAfterToolController.enabledPersistenceKey)
        let restored = COBeforeAfterToolController(persistence: store)
        XCTAssertEqual(restored.mode, .splitScreen)
        XCTAssertTrue(restored.isEnabled)

        store.set("Before", forKey: COBeforeAfterToolController.modePersistenceKey)
        XCTAssertEqual(COBeforeAfterToolController(persistence: store).mode, .fullView)
    }

    func testAStoreWithoutAModeStartsInTheFullView() {
        // keyForString: answers 0 for a missing value, like for any other string.
        let fresh = COBeforeAfterToolController(persistence: store)
        XCTAssertEqual(fresh.mode, .fullView)
        XCTAssertFalse(fresh.isEnabled)
        store.set("Earlier", forKey: COBeforeAfterToolController.modePersistenceKey)
        XCTAssertEqual(COBeforeAfterToolController(persistence: store).mode, .fullView)
    }

    func testEveryEnableChangeRestartsTheSplitAtTheMiddleAndStoresTheFlag() {
        let controller = COBeforeAfterToolController(persistence: store)
        controller.isEnabled = true
        XCTAssertEqual(controller.splitPosition, 0.5)
        XCTAssertTrue(store.bool(forKey: COBeforeAfterToolController.enabledPersistenceKey))
        controller.splitPosition = 0.2
        controller.isEnabled = false
        XCTAssertEqual(controller.splitPosition, 0.5)
        XCTAssertFalse(store.bool(forKey: COBeforeAfterToolController.enabledPersistenceKey))
        controller.splitPosition = 0.8
        // A repeated value is not a change: the position survives and nothing is stored.
        store.removeObject(forKey: COBeforeAfterToolController.enabledPersistenceKey)
        controller.isEnabled = false
        XCTAssertEqual(controller.splitPosition, 0.8)
        XCTAssertNil(store.object(forKey: COBeforeAfterToolController.enabledPersistenceKey))
    }

    func testSelectingTheSplitModeRestartsTheSplitStoresTheModeAndEnablesTheTool() {
        let controller = COBeforeAfterToolController(persistence: store)
        XCTAssertEqual(controller.mode, .fullView)
        controller.splitPosition = 0.15
        controller.setMode(.splitScreen)
        XCTAssertEqual(controller.mode, .splitScreen)
        XCTAssertEqual(controller.splitPosition, 0.5)
        XCTAssertTrue(controller.isEnabled)
        XCTAssertEqual(store.string(forKey: COBeforeAfterToolController.modePersistenceKey), "Split")
    }

    func testSelectingTheCurrentModeOnlyMakesSureTheToolIsOn() {
        let controller = COBeforeAfterToolController(persistence: store)
        controller.isEnabled = true
        controller.splitPosition = 0.25
        controller.setMode(.fullView)
        XCTAssertTrue(controller.isEnabled)
        XCTAssertEqual(controller.splitPosition, 0.25)
        XCTAssertNil(store.string(forKey: COBeforeAfterToolController.modePersistenceKey))

        // While the tool is off, selecting the current mode enables it, and
        // the enable change restarts the split like any other.
        controller.isEnabled = false
        controller.splitPosition = 0.35
        controller.setMode(.fullView)
        XCTAssertTrue(controller.isEnabled)
        XCTAssertEqual(controller.splitPosition, 0.5)
        XCTAssertNil(store.string(forKey: COBeforeAfterToolController.modePersistenceKey))
    }

    func testSelectingTheFullViewKeepsTheSplitPosition() {
        let controller = COBeforeAfterToolController(persistence: store)
        controller.setMode(.splitScreen)
        controller.splitPosition = 0.7
        controller.setMode(.fullView)
        XCTAssertEqual(controller.mode, .fullView)
        XCTAssertEqual(controller.splitPosition, 0.7)
        XCTAssertEqual(store.string(forKey: COBeforeAfterToolController.modePersistenceKey), "Before")
    }

    func testTheSwitchCommandAlternatesTheTwoModes() {
        let controller = COBeforeAfterToolController(persistence: store)
        controller.switchMode()
        XCTAssertEqual(controller.mode, .splitScreen)
        controller.switchMode()
        XCTAssertEqual(controller.mode, .fullView)
        XCTAssertTrue(controller.isEnabled)
    }

    func testAConfigurationWithoutTheModesCapabilityReducesToTheFullView() {
        store.set("Split", forKey: COBeforeAfterToolController.modePersistenceKey)
        let reduced = COBeforeAfterToolController(persistence: store, supportsModes: false)
        XCTAssertEqual(reduced.mode, .fullView)
        reduced.setMode(.splitScreen)
        XCTAssertEqual(reduced.mode, .fullView)
        XCTAssertTrue(reduced.isEnabled)
        XCTAssertEqual(store.string(forKey: COBeforeAfterToolController.modePersistenceKey), "Before")
    }

    // MARK: - Photoshop documents at actual pixels

    func testSplitFrameShowsEachDocumentAtActualPixelsForPSD() throws {
        try assertEachSideKeepsItsOwnPixels(version: 1)
    }

    func testSplitFrameShowsEachDocumentAtActualPixelsForPSB() throws {
        try assertEachSideKeepsItsOwnPixels(version: 2)
    }

    func testAFullViewFrameIsTheBeforeOverTheWholeViewer() throws {
        let pair = try documentPair(version: 2)
        let drawable = CGSize(width: 800, height: 600)
        let presentation = actualPixels(pair.before.extent.size, drawable: drawable)

        // The full view and the long press draw the Before alone: their frame
        // is the plain single-image frame, pixel for pixel ...
        let single = try pixels(presentation.frame(pair.before, in: drawable))
        // ... which is also the split frame with the line pushed to the right edge.
        XCTAssertEqual(single, try pixels(presentation.comparisonFrame(before: pair.before, after: pair.after,
                                                                      split: 1, in: drawable)))
        // With the line at the left edge the split frame is the After alone.
        XCTAssertEqual(try pixels(presentation.comparisonFrame(before: pair.before, after: pair.after,
                                                              split: 0, in: drawable)),
                       try pixels(presentation.frame(pair.after, in: drawable)))
    }

    func testSplitFrameFollowsZoomAndPanOnOneSharedCanvas() throws {
        let image = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 4000, height: 3000))
        let other = CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: CGRect(x: 0, y: 0, width: 4000, height: 3000))
        let drawable = CGSize(width: 200, height: 160)
        let width = Int(drawable.width)
        for center in [CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0.25, y: 0.75)] {
            for zoom in [1.0, 2.5, 4.0] {
                let presentation = ViewerViewportPresentation(zoom: zoom, center: center)
                let frame = presentation.comparisonFrame(before: image, after: other, split: 0.375, in: drawable)
                XCTAssertEqual(frame.extent, CGRect(origin: .zero, size: drawable))
                let framePixels = try pixels(frame)
                // The images share one canvas: outside it the backdrop shows,
                // inside it the only variable is the line, at the split
                // position times the width.
                let line = Int(0.375 * drawable.width)
                let canvas = presentation.image(image, in: drawable).extent
                // A minified edge pixel blends with the backdrop: a one-pixel
                // band around the canvas stays out of the comparison.
                let inner = canvas.insetBy(dx: 1, dy: 1)
                let outer = canvas.insetBy(dx: -1, dy: -1)
                var expected = [UInt8](repeating: 0, count: width * Int(drawable.height) * 4)
                var compared = 0
                for index in 0..<(expected.count / 4) {
                    let x = index % width
                    let y = Int(drawable.height) - 1 - index / width
                    let point = CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(y) + 0.5)
                    let color: [UInt8]
                    if inner.contains(point) {
                        color = x < line ? [255, 0, 0, 255] : [0, 0, 255, 255]
                    } else if !outer.contains(point) {
                        color = [26, 26, 26, 255]
                    } else {
                        // The band: the frame keeps its own value there.
                        color = Array(framePixels[(index * 4)..<(index * 4 + 4)])
                        expected.replaceSubrange((index * 4)..<(index * 4 + 4), with: color)
                        continue
                    }
                    expected.replaceSubrange((index * 4)..<(index * 4 + 4), with: color)
                    compared += 1
                }
                XCTAssertGreaterThan(compared, width * Int(drawable.height) / 2)
                XCTAssertEqual(framePixels, expected, "zoom \(zoom), center \(center)")
            }
        }
    }

    func testTheLineIsKeptInsideTheViewerAndReachesItsEdges() throws {
        // The two images fill the 200 x 100 drawable exactly.
        let image = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 400, height: 200))
        let other = CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: CGRect(x: 0, y: 0, width: 400, height: 200))
        let drawable = CGSize(width: 200, height: 100)
        let presentation = ViewerViewportPresentation.fit
        func ends(of split: Double) throws -> (left: [UInt8], right: [UInt8]) {
            let frame = try pixels(presentation.comparisonFrame(before: image, after: other, split: split, in: drawable))
            // One pixel inside the left and right edges of the middle row.
            let middle = (50 * 200 + 1) * 4
            return (Array(frame[middle..<(middle + 4)]), Array(frame[(middle + 198 * 4)..<(middle + 198 * 4 + 4)]))
        }
        // Beyond the edges the position clamps, as the original's line layout does.
        XCTAssertEqual(try ends(of: -0.5).left, [0, 0, 255, 255])
        XCTAssertEqual(try ends(of: 1.5).right, [255, 0, 0, 255])
        XCTAssertEqual(try ends(of: 0).left, [0, 0, 255, 255])
        XCTAssertEqual(try ends(of: 1).right, [255, 0, 0, 255])
        XCTAssertEqual(try ends(of: 0.5).left, [255, 0, 0, 255])
        XCTAssertEqual(try ends(of: 0.5).right, [0, 0, 255, 255])
        XCTAssertEqual(try ends(of: 0.25).left, [255, 0, 0, 255])
        XCTAssertEqual(try ends(of: 0.25).right, [0, 0, 255, 255])
    }

    func testEachSideDecodesOnlyItsOwnTiles() throws {
        let size = CGSize(width: 2560, height: 1536)
        let before = CountingProvider(color: [255, 0, 0, 255])
        let after = CountingProvider(color: [0, 0, 255, 255])
        let tileSize = 512
        func graph(_ provider: CountingProvider) -> CIImage {
            CIImage(imageProvider: provider, size: Int(size.width), Int(size.height), format: .RGBA8,
                    colorSpace: CGColorSpaceCreateDeviceRGB(), options: [.providerTileSize: tileSize])
        }
        let drawable = CGSize(width: 800, height: 600)
        // Actual pixels: an 800 x 600 window of the 2560 x 1536 document.
        let presentation = ViewerViewportPresentation(zoom: 3.2, center: CGPoint(x: 0.5, y: 0.5))
        let frame = presentation.comparisonFrame(before: graph(before), after: graph(after), split: 0.5, in: drawable)
        let framePixels = try pixels(frame)
        XCTAssertEqual(Array(framePixels[0..<4]), [255, 0, 0, 255])
        XCTAssertEqual(Array(framePixels[(framePixels.count - 4)...]), [0, 0, 255, 255])

        // 5 x 3 tiles per image. A side is read for its half of the window
        // only: never for the other half, nor for the rest of the document.
        XCTAssertGreaterThan(before.requests, 0)
        XCTAssertGreaterThan(after.requests, 0)
        XCTAssertLessThanOrEqual(before.requests, 2 * 3 + 2, "Before tiles under a 400 x 600 window")
        XCTAssertLessThanOrEqual(after.requests, 2 * 3 + 2, "After tiles under a 400 x 600 window")
        XCTAssertLessThan(before.requests + after.requests, 2 * 5 * 3)
    }

    func testTheViewerReadsPhotoshopDetailInEveryComparisonState() {
        // The comparison tool and the long press used to switch the Photoshop
        // document back to its scaled proxy.
        XCTAssertTrue(COViewerView.viewerDetailRequested(zoom: 2, pixelZoom: 3.2))
        XCTAssertTrue(COViewerView.viewerDetailRequested(zoom: 1, pixelZoom: 1))
        XCTAssertTrue(COViewerView.viewerDetailRequested(zoom: 0.5, pixelZoom: 0.4))
        XCTAssertFalse(COViewerView.viewerDetailRequested(zoom: 1, pixelZoom: 3.2))
        XCTAssertTrue(COViewerView.viewerDetailRequested(zoom: 4, pixelZoom: 3.2))
        XCTAssertFalse(COViewerView.viewerDetailRequested(zoom: 1, pixelZoom: nil))
    }

    // MARK: - Helpers

    private struct DocumentPair {
        let before: CIImage
        let after: CIImage
        let root: URL
    }

    /// Two 2560 x 1440 Photoshop documents of one version. Their pixels
    /// encode their own coordinates (red = x & 255, green = y & 255,
    /// blue = (x + y) & 255), so the two images differ at every pixel and a
    /// scaled or blurred read can never pass for a 1:1 one.
    private func documentPair(version: UInt16) throws -> DocumentPair {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("BeforeAfter-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let width = 2560
        let height = 1440
        func write(inverted: Bool) throws -> CIImage {
            let url = root.appendingPathComponent("canvas-\(inverted).\(version == 1 ? "psd" : "psb")")
            var file = Data(capacity: 44 + width * height * 3)
            func field<T: FixedWidthInteger>(_ value: T) {
                var bigEndian = value.bigEndian
                withUnsafeBytes(of: &bigEndian) { file.append(contentsOf: $0) }
            }
            func plane(_ sample: (Int, Int) -> Int) {
                var bytes = [UInt8](repeating: 0, count: width * height)
                for y in 0..<height {
                    for x in 0..<width { bytes[y * width + x] = UInt8(sample(x, y) & 255) }
                }
                file.append(contentsOf: bytes)
            }
            let flip = inverted ? 255 : 0
            file.append(Data("8BPS".utf8))
            field(version)
            file.append(Data(count: 6))
            field(UInt16(3))
            field(UInt32(height))
            field(UInt32(width))
            field(UInt16(8))
            field(UInt16(3))
            field(UInt32(0))
            field(UInt32(0))
            file.append(Data(count: version == 1 ? 4 : 8))
            field(UInt16(0))
            plane { x, _ in (x & 255) ^ flip }
            plane { _, y in (y & 255) ^ flip }
            plane { x, y in ((x + y) & 255) ^ flip }
            try file.write(to: url)
            // The linear film curve leaves the chain empty, so the decoded
            // graph is the document itself: every pixel can be checked
            // against the value written above.
            var untouched = IC_ProcessSettings()
            untouched.toneCurveID = "Linear"
            return try XCTUnwrap(RawImageEngine.shared.developPhotoshopDetail(
                at: url, with: untouched, viewport: CGRect(x: 0, y: 0, width: 1, height: 1)
            ))
        }
        return DocumentPair(before: try write(inverted: false), after: try write(inverted: true), root: root)
    }

    private func actualPixels(_ image: CGSize, drawable: CGSize) -> ViewerViewportPresentation {
        ViewerViewportPresentation(
            zoom: ViewerViewportPresentation.pixelZoom(image: image, drawable: drawable) ?? 1,
            center: CGPoint(x: 0.5, y: 0.5), keepsImageVisible: true
        )
    }

    private func assertEachSideKeepsItsOwnPixels(version: UInt16) throws {
        let pair = try documentPair(version: version)
        let documentSize = CGSize(width: 2560, height: 1440)
        XCTAssertEqual(pair.before.extent.size, documentSize)
        XCTAssertEqual(pair.after.extent, pair.before.extent)
        // Each document's own decoded raster is the reference for its side.
        let referenceBefore = try pixels(pair.before)
        let referenceAfter = try pixels(pair.after)
        XCTAssertNotEqual(referenceBefore, referenceAfter)
        // The references are the documents' own stored pixels, which encode
        // their coordinates: a bitmap row is the file row of the same index.
        let documentWidth = Int(documentSize.width)
        let documentHeight = Int(documentSize.height)
        for (x, y) in [(0, 0), (2000, 3), (1234, 700), (2559, 1439)] {
            let index = (y * documentWidth + x) * 4
            XCTAssertEqual(Array(referenceBefore[index..<(index + 4)]),
                           [UInt8(x & 255), UInt8(y & 255), UInt8((x + y) & 255), 255], "Before source \(x), \(y)")
            XCTAssertEqual(Array(referenceAfter[index..<(index + 4)]),
                           [UInt8((x & 255) ^ 255), UInt8((y & 255) ^ 255), UInt8(((x + y) & 255) ^ 255), 255],
                           "After source \(x), \(y)")
        }

        let drawable = CGSize(width: 800, height: 600)
        let presentation = actualPixels(documentSize, drawable: drawable)
        let placed = presentation.image(pair.before, in: drawable)
        XCTAssertEqual(placed.extent.size, documentSize, "no scaling at actual pixels")
        let origin = placed.extent.origin

        let frame = try pixels(presentation.comparisonFrame(before: pair.before, after: pair.after, split: 0.5, in: drawable))
        let width = Int(drawable.width)
        let height = Int(drawable.height)
        let line = width / 2
        // The frame each side must show: the value written in ITS OWN file at
        // the pixel under it, unscaled. A bitmap row is the top; Core Image's
        // origin is the bottom left; a file row is a bitmap row.
        var expected = [UInt8](repeating: 0, count: width * height * 4)
        for row in 0..<height {
            let fileRow = documentHeight - 1 - ((height - 1 - row) - Int(origin.y))
            for column in 0..<width {
                let fileColumn = column - Int(origin.x)
                let invert = column < line ? 0 : 255
                let value: [UInt8] = [UInt8((fileColumn & 255) ^ invert), UInt8((fileRow & 255) ^ invert),
                                      UInt8(((fileColumn + fileRow) & 255) ^ invert), 255]
                let target = (row * width + column) * 4
                expected.replaceSubrange(target..<(target + 4), with: value)
                // The same pixel read from the side's own decoded raster.
                let reference = column < line ? referenceBefore : referenceAfter
                XCTAssertEqual(Array(reference[(fileRow * documentWidth + fileColumn) * 4..<(fileRow * documentWidth + fileColumn) * 4 + 4]),
                               value, "reference \(fileColumn), \(fileRow)")
            }
        }
        XCTAssertEqual(frame, expected)
    }

    private func pixels(_ image: CIImage) throws -> [UInt8] {
        let width = Int(image.extent.width.rounded())
        let height = Int(image.extent.height.rounded())
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let context = CIContext(options: [.workingColorSpace: CGColorSpaceCreateDeviceRGB()])
        context.render(image, toBitmap: &rgba, rowBytes: width * 4,
                       bounds: CGRect(origin: .zero, size: CGSize(width: width, height: height)),
                       format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        return rgba
    }
}

/// A tiled provider that counts the tiles Core Image asks for.
private final class CountingProvider: NSObject {
    let color: [UInt8]
    private(set) var requests = 0

    init(color: [UInt8]) {
        self.color = color
    }

    override func provideImageData(_ data: UnsafeMutableRawPointer, bytesPerRow rowBytes: Int, origin x: Int, _ y: Int,
                                   size width: Int, _ height: Int, userInfo: Any?) {
        requests += 1
        for row in 0..<height {
            let target = data.advanced(by: row * rowBytes)
            for column in 0..<width {
                for channel in 0..<4 {
                    target.storeBytes(of: color[channel], toByteOffset: column * 4 + channel, as: UInt8.self)
                }
            }
        }
    }
}
