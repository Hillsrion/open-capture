import Foundation
import XCTest
@testable import AppCoreShared

final class CatalogExportAuxiliariesTests: XCTestCase {
    private typealias Aux = CatalogExportAuxiliaries
    private let fm = FileManager.default
    private var root: URL!

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("catalog-aux-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try fm.removeItem(at: root)
    }

    @discardableResult
    private func write(_ path: String) throws -> URL {
        let url = root.appendingPathComponent(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(path.utf8).write(to: url)
        return url
    }

    private func session(_ options: Aux.Options = .nativeDefault,
                         filename: String = "shot.CR3",
                         folder: String? = Aux.defaultSettingsFolderName,
                         requiresMask: Bool = false) throws -> Aux.Inventory {
        try Aux.inventory(originalURL: root.appendingPathComponent(filename), source: .session(),
                          settingsFolderName: folder, options: options, requiresMask: requiresMask)
    }

    private func paths(_ inventory: Aux.Inventory) -> Set<String> {
        Set(inventory.files.map(\.relativePath))
    }

    func testFullFilenameSeparatesStemsAndDifferentOriginalExtensions() throws {
        try write("shot.CR3")
        try write("shot.NEF")
        for name in ["shot.CR3.cos", "shot.CR3.comask", "shot.CR3.lcc", "shot.CR3.2.LCC",
                     "shot.CR3-profile.ICC", "shot.CR3-profile.icm", "shot.CR3suffix.lcc",
                     "shot.CR3x.cos", "shot.CR3x.comask", "shot.NEF.cos", "shot.NEF.comask",
                     "shot.NEF.lcc", "shot.cos", "shot.comask", "shot.lcc", "shot2.CR3.lcc",
                     "unrelated.CR3.cos", "unrelated.CR3.comask"] {
            try write("CaptureOne/Settings1674/\(name)")
        }
        try write("CaptureOne/Settings1674/nested/shot.CR3.lcc")
        let result = try session([.settings, .masks, .lccs, .iccs])
        XCTAssertEqual(paths(result), Set([
            "Settings1674/shot.CR3.cos", "Settings1674/shot.CR3.comask",
            "Settings1674/shot.CR3.lcc", "Settings1674/shot.CR3.2.LCC",
            "Settings1674/shot.CR3-profile.ICC", "Settings1674/shot.CR3-profile.icm",
            // The native prefix comparison has NO delimiter requirement, 0x1dc770-0x1dc788.
            "Settings1674/shot.CR3suffix.lcc"
        ]))
        XCTAssertEqual(result.files.filter { $0.kind == .icc }.count, 2)
        XCTAssertEqual(result.files.filter { $0.kind == .localAdjustmentMask }.count, 1)
        XCTAssertEqual(paths(try session([.settings, .masks, .lccs], filename: "shot.NEF")),
                       ["Settings1674/shot.NEF.cos", "Settings1674/shot.NEF.comask", "Settings1674/shot.NEF.lcc"])
    }

    func testSidecarsUseExactStemAndOnlyXMPNotSiblingOriginals() throws {
        for name in ["shot.CR3", "shot.NEF", "shot.jpg", "shot.XMP",
                     "shot2.xmp", "shot.CR3.xmp", "shot.cos", "shot.txt"] { try write(name) }
        XCTAssertEqual(paths(try session(.sidecars)), Set(["shot.XMP"]))
        XCTAssertEqual(paths(try session(.sidecars, filename: "shot.NEF")), Set(["shot.XMP"]))
        try fm.removeItem(at: root.appendingPathComponent("shot.XMP"))
        try write("Shot.xmp")
        XCTAssertTrue(try session(.sidecars).files.isEmpty)
        try fm.removeItem(at: root.appendingPathComponent("Shot.xmp"))
        try write("shot.xmp")
        XCTAssertEqual(paths(try session(.sidecars)), Set(["shot.xmp"]))
        XCTAssertTrue(try session([]).files.isEmpty)
        XCTAssertFalse(Aux.Options.nativeDefault.contains(.sidecars))
    }

    func testOptionalFlagsAreIndependentAndProxiesIncludeFocusMasks() throws {
        try write("shot.CR3")
        try write("shot.xmp")
        let settings = "CaptureOne/Settings1674/shot.CR3"
        for ext in ["cos", "comask", "lcc", "icc", "icm"] { try write("\(settings).\(ext)") }
        try write("CaptureOne/Cache/Proxies/shot.CR3.cop")
        try write("CaptureOne/Cache/Proxies/shot.CR3.cof")
        try write("CaptureOne/Cache/Thumbnails/shot.CR3.cot")
        for (option, kinds) in [(Aux.Options.settings, Set([Aux.Kind.settings])),
                                (.masks, [.localAdjustmentMask]), (.lccs, [.lcc]),
                                (.iccs, [.icc]), (.sidecars, [.sidecar]),
                                (.proxies, [.proxy, .focusMask])] {
            XCTAssertEqual(Set(try session(option).files.map(\.kind)), kinds)
        }
        XCTAssertEqual(try session().files.count, 7)
    }

    func testLCCTreatsFullFilenamePrefixCaseInsensitively() throws {
        try write("shot.CR3")
        try write("CaptureOne/Settings1674/SHOT.cr3.1.LcC")
        let result = try session(.lccs)
        XCTAssertEqual(paths(result), ["Settings1674/SHOT.cr3.1.LcC"])
    }

    func testDefaultIsFirstNativeSettingsFolderNotFirstExistingFolder() throws {
        try write("shot.CR3")
        try write("CaptureOne/Settings165/shot.CR3.cos")
        try write("CaptureOne/Settings165/shot.CR3.comask")
        XCTAssertTrue(try session([.settings, .masks]).files.isEmpty)
        let old = try session([.settings, .masks], folder: "Settings165")
        XCTAssertEqual(paths(old), ["Settings165/shot.CR3.cos", "Settings165/shot.CR3.comask"])
        XCTAssertEqual(old.settingsFolderURL, root.appendingPathComponent("CaptureOne/Settings165"))
    }

    func testEmptySettingsFolderMaskBranchDependsOnSessionDocument() throws {
        try write("shot.CR3")
        try write("CaptureOne/Settings1674/shot.CR3.comask")
        for folder: String? in [nil, ""] {
            XCTAssertThrowsError(try session(.masks, folder: folder)) { error in
                guard case Aux.InventoryError.unsupportedLayout = error else {
                    return XCTFail("Expected unsupported session empty-folder mask branch, got \(error)")
                }
            }
            let result = try Aux.inventory(originalURL: root.appendingPathComponent("shot.CR3"),
                                           source: .session(hasDocument: false),
                                           settingsFolderName: folder, options: .masks)
            XCTAssertEqual(result.files.map(\.kind), [.localAdjustmentMask])
            XCTAssertTrue(try session(.settings, folder: folder).files.isEmpty)
        }
    }

    func testManagedAndReferencedCatalogSidecarPathsAreNotUUIDLayouts() throws {
        for sidecar in ["2026/10/04/3/shot.CR3", "2025/12/31/17/shot.CR3"] {
            let package = root.appendingPathComponent("source.cocatalog")
            let original = try write("source.cocatalog/Originals/\(sidecar)")
            let mask = "Adjustments/LAM/\(sidecar).comask"
            let proxy = "Cache/Previews/\(sidecar).cop"
            // Native .cof really appends the original filename AGAIN under sidecarPath.
            let focus = "Cache/Previews/\(sidecar)/shot.CR3.cof"
            for path in [mask, proxy, focus] { try write("source.cocatalog/\(path)") }
            try write("source.cocatalog/Adjustments/LAM/unrelated.CR3.comask")
            try write("source.cocatalog/Cache/Previews/unrelated.CR3.cop")
            let result = try Aux.inventory(originalURL: original,
                                           source: .catalog(.init(containingFolderURL: package,
                                                                  sidecarPath: sidecar, hasImportDate: true)),
                                           options: [.settings, .masks, .proxies], requiresMask: true)
            XCTAssertEqual(paths(result), [mask, proxy, focus])
            XCTAssertTrue(result.files.allSatisfy { $0.rootURL.path == package.path })
            XCTAssertFalse(result.files.contains { $0.kind == .settings })
        }
    }

    func testCatalogUsesPackageMaskButStillScansAdjacentLCCsAsNativeHelperDoes() throws {
        let original = try write("referenced/shot.CR3")
        let sidecar = "2026/10/04/19/shot.CR3"
        let package = root.appendingPathComponent("source.cocatalog")
        try write("source.cocatalog/Adjustments/LAM/\(sidecar).comask")
        try write("referenced/CaptureOne/Settings1674/shot.CR3.comask")
        try write("referenced/CaptureOne/Settings1674/shot.CR3.1.lcc")
        try write("referenced/CaptureOne/Settings1674/other.CR3.lcc")
        let result = try Aux.inventory(originalURL: original,
                                       source: .catalog(.init(containingFolderURL: package, sidecarPath: sidecar)),
                                       options: [.masks, .lccs])
        XCTAssertEqual(paths(result), ["Adjustments/LAM/\(sidecar).comask", "Settings1674/shot.CR3.1.lcc"])
    }

    func testNamedCatalogLCCsUseExactReferencedNamesNotWholeProfileFolder() throws {
        let original = try write("shot.CR3")
        let package = root.appendingPathComponent("source.cocatalog")
        try write("source.cocatalog/Adjustments/LCC/Calibrated Lens.lcc")
        try write("source.cocatalog/Adjustments/LCC/Unrelated Lens.lcc")
        let source = Aux.Source.catalog(.init(containingFolderURL: package, sidecarPath: nil))
        let result = try Aux.inventory(originalURL: original, source: source, options: .lccs,
                                       referencedCatalogLCCNames: ["Calibrated Lens", "Calibrated Lens"])
        XCTAssertEqual(paths(result), ["Adjustments/LCC/Calibrated Lens.lcc"])
        XCTAssertEqual(result.files.count, 1)
        XCTAssertThrowsError(try Aux.inventory(originalURL: original, source: source, options: .lccs,
                                              referencedCatalogLCCNames: ["Missing"])) { error in
            XCTAssertEqual(error as? Aux.InventoryError,
                           .missingReferencedLCC(package.appendingPathComponent("Adjustments/LCC/Missing.lcc")))
        }
        XCTAssertThrowsError(try Aux.inventory(originalURL: original, source: source, options: [],
                                              referencedCatalogLCCNames: ["Calibrated Lens"])) { error in
            XCTAssertEqual(error as? Aux.InventoryError, .disabledRequiredAuxiliary(.lcc))
        }
    }

    func testReferencedMaskMustExistAndCannotBeDisabled() throws {
        try write("shot.CR3")
        XCTAssertThrowsError(try session(.masks, requiresMask: true)) { error in
            XCTAssertEqual(error as? Aux.InventoryError,
                           .missingRequiredMask(self.root.appendingPathComponent("CaptureOne/Settings1674/shot.CR3.comask")))
        }
        XCTAssertThrowsError(try session([], requiresMask: true)) { error in
            XCTAssertEqual(error as? Aux.InventoryError, .disabledRequiredAuxiliary(.localAdjustmentMask))
        }
        let package = root.appendingPathComponent("source.cocatalog")
        let source = Aux.Source.catalog(.init(containingFolderURL: package, sidecarPath: "date/7/shot.CR3"))
        XCTAssertThrowsError(try Aux.inventory(originalURL: root.appendingPathComponent("shot.CR3"),
                                              source: source, options: .masks, requiresMask: true)) { error in
            XCTAssertEqual(error as? Aux.InventoryError,
                           .missingRequiredMask(package.appendingPathComponent("Adjustments/LAM/date/7/shot.CR3.comask")))
        }
    }

    func testNamedCatalogICCUsesExactFullNamesAndPreservesExtensionCase() throws {
        let original = try write("shot.CR3")
        let package = root.appendingPathComponent("source.cocatalog")
        try write("source.cocatalog/Adjustments/ICC/Color.v2.ICC")
        try write("source.cocatalog/Adjustments/ICC/Other.icm")
        try write("source.cocatalog/Adjustments/ICC/Unreferenced.icc")
        let result = try Aux.inventory(originalURL: original,
            source: .catalog(.init(containingFolderURL: package, sidecarPath: nil)), options: .iccs,
            referencedCatalogICCNames: ["Color.v2.ICC", "Other.icm", "Color.v2.ICC"])
        XCTAssertEqual(paths(result), ["Adjustments/ICC/Color.v2.ICC", "Adjustments/ICC/Other.icm"])
        XCTAssertEqual(result.files.count, 2)
        XCTAssertTrue(result.files.allSatisfy { $0.kind == .icc && $0.rootURL == package })
    }

    func testNamedCatalogICCIsRequiredAndCannotBeDisabled() throws {
        let original = try write("shot.CR3")
        let package = root.appendingPathComponent("source.cocatalog")
        let source = Aux.Source.catalog(.init(containingFolderURL: package, sidecarPath: nil))
        XCTAssertThrowsError(try Aux.inventory(originalURL: original, source: source, options: .iccs,
            referencedCatalogICCNames: ["Missing.icc"])) { error in
            XCTAssertEqual(error as? Aux.InventoryError,
                .missingReferencedICC(package.appendingPathComponent("Adjustments/ICC/Missing.icc")))
        }
        XCTAssertThrowsError(try Aux.inventory(originalURL: original, source: source, options: [],
            referencedCatalogICCNames: ["Color.icc"])) { error in
            XCTAssertEqual(error as? Aux.InventoryError, .disabledRequiredAuxiliary(.icc))
        }
        XCTAssertThrowsError(try Aux.inventory(originalURL: original, source: .session(), options: .iccs,
            referencedCatalogICCNames: ["Color.icc"]))
    }

    func testNamedCatalogICCRejectsTraversalUnknownExtensionsAndSymlinks() throws {
        let original = try write("shot.CR3")
        let package = root.appendingPathComponent("source.cocatalog")
        let source = Aux.Source.catalog(.init(containingFolderURL: package, sidecarPath: nil))
        for name in ["", ".", "..", "/Color.icc", "../Color.icc", "a/Color.icm", "Color.icc\0",
                     "Color", "Color.txt"] {
            XCTAssertThrowsError(try Aux.inventory(originalURL: original, source: source, options: .iccs,
                referencedCatalogICCNames: [name]))
        }
        let target = try write("outside.icc")
        let folder = package.appendingPathComponent("Adjustments/ICC")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let link = folder.appendingPathComponent("Color.icc")
        try fm.createSymbolicLink(at: link, withDestinationURL: target)
        XCTAssertThrowsError(try Aux.inventory(originalURL: original, source: source, options: .iccs,
            referencedCatalogICCNames: ["Color.icc"])) { error in
            XCTAssertEqual(error as? Aux.InventoryError, .unsafeFile(link))
        }
    }

    func testUnknownCatalogStateAndPackageShapesFailClosed() throws {
        let original = try write("shot.CR3")
        let package = root.appendingPathComponent("source.cocatalog")
        for sidecar: String? in [nil, ""] {
            let source = Aux.Source.catalog(.init(containingFolderURL: package, sidecarPath: sidecar))
            XCTAssertThrowsError(try Aux.inventory(originalURL: original, source: source, options: .masks))
        }
        let unknownDate = Aux.Source.catalog(.init(containingFolderURL: package, sidecarPath: "date/7/shot.CR3"))
        XCTAssertThrowsError(try Aux.inventory(originalURL: original, source: unknownDate, options: .proxies))
        let transient = Aux.Source.catalog(.init(containingFolderURL: package,
                                                sidecarPath: "date/7/shot.CR3", hasImportDate: false))
        XCTAssertThrowsError(try Aux.inventory(originalURL: original, source: transient, options: .proxies))
        // A .cocatalogdb FILE is not document.containingFolderURL.
        let database = try write("source.cocatalogdb")
        let invalid = Aux.Source.catalog(.init(containingFolderURL: database, sidecarPath: "date/7/shot.CR3"))
        XCTAssertThrowsError(try Aux.inventory(originalURL: original, source: invalid, options: .masks))
        for name in ["shot.eip", "shot.EIP"] {
            XCTAssertThrowsError(try Aux.inventory(originalURL: write(name), source: .session(), options: []))
        }
        let directory = root.appendingPathComponent("directory.CR3")
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        XCTAssertThrowsError(try Aux.inventory(originalURL: directory, source: .session()))
        XCTAssertThrowsError(try Aux.inventory(originalURL: original, source: .unsupportedLayout("unknown")))
    }

    func testRejectsTraversalAndSymlinkedAuxiliaries() throws {
        let original = try write("shot.CR3")
        for name in ["../other", "/other", "Settings1674/nested", "..", ".", "a\0b"] {
            XCTAssertThrowsError(try session(.settings, folder: name))
        }
        for path in ["../other", "/other", "a/../other", "a//other", "a/./other", "a/"] {
            let source = Aux.Source.catalog(.init(containingFolderURL: root, sidecarPath: path))
            XCTAssertThrowsError(try Aux.inventory(originalURL: original, source: source, options: .masks))
        }
        let unrelated = try write("unrelated.cos")
        let settings = root.appendingPathComponent("CaptureOne/Settings1674")
        try fm.createDirectory(at: settings, withIntermediateDirectories: true)
        let link = settings.appendingPathComponent("shot.CR3.cos")
        try fm.createSymbolicLink(at: link, withDestinationURL: unrelated)
        XCTAssertThrowsError(try session(.settings)) { error in
            XCTAssertEqual(error as? Aux.InventoryError, .unsafeFile(link))
        }
    }

    func testRejectsSymlinkedSettingsRootBeforeEnumeration() throws {
        try write("shot.CR3")
        let other = root.appendingPathComponent("other")
        try write("other/Settings1674/unrelated.lcc")
        let link = root.appendingPathComponent("CaptureOne")
        try fm.createSymbolicLink(at: link, withDestinationURL: other)
        XCTAssertThrowsError(try session(.lccs)) { error in
            XCTAssertEqual(error as? Aux.InventoryError, .unsafeFile(link))
        }
    }

    func testMatchedDirectoryIsRejectedNotRecursivelyInventoried() throws {
        try write("shot.CR3")
        try write("CaptureOne/Settings1674/shot.CR3.comask/unrelated.CR3")
        XCTAssertThrowsError(try session(.masks))
    }

    func testUnreadableSettingsFolderIsNotTreatedAsAnEmptyInventory() throws {
        try write("shot.CR3")
        try write("CaptureOne/Settings1674/shot.CR3.lcc")
        let folder = root.appendingPathComponent("CaptureOne/Settings1674")
        try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folder.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        XCTAssertThrowsError(try session(.lccs))
    }

    func testReadOnlyInventoryDoesNotChangeFilesOrCreateMissingFolders() throws {
        let original = try write("shot.CR3")
        try write("CaptureOne/Settings1674/shot.CR3.cos")
        let folder = root.appendingPathComponent("CaptureOne/Settings1674")
        let before = try snapshot()
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        let result = try session()
        XCTAssertEqual(result.files.map(\.kind), [.settings])
        XCTAssertEqual(try snapshot(), before)
        let missingRoot = root.appendingPathComponent("MissingCaptureOne")
        XCTAssertTrue(try Aux.inventory(originalURL: original,
                                       source: .session(captureOneFolderURL: missingRoot)).files.isEmpty)
        XCTAssertFalse(fm.fileExists(atPath: missingRoot.path))
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("CaptureOne/Cache").path))
    }

    func testExplicitNativeResolvedRootAndStableOrdering() throws {
        let original = try write("shot.CR3")
        let resolved = root.appendingPathComponent("native-mirror/CaptureOne")
        try write("native-mirror/CaptureOne/Settings165/shot.CR3.z.lcc")
        try write("native-mirror/CaptureOne/Settings165/shot.CR3.a.lcc")
        let first = try Aux.inventory(originalURL: original,
                                      source: .session(captureOneFolderURL: resolved),
                                      settingsFolderName: "Settings165", options: .lccs)
        let second = try Aux.inventory(originalURL: original,
                                       source: .session(captureOneFolderURL: resolved),
                                       settingsFolderName: "Settings165", options: .lccs)
        XCTAssertEqual(first, second)
        XCTAssertEqual(first.files.map(\.relativePath), ["Settings165/shot.CR3.a.lcc", "Settings165/shot.CR3.z.lcc"])
    }

    private struct FileSnapshot: Equatable {
        let data: Data?
        let modificationDate: Date?
    }

    private func snapshot() throws -> [String: FileSnapshot] {
        let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey])!
        var result: [String: FileSnapshot] = [:]
        for case let url as URL in enumerator {
            let attributes = try fm.attributesOfItem(atPath: url.path)
            let data = attributes[.type] as? FileAttributeType == .typeRegular ? try Data(contentsOf: url) : nil
            result[url.path] = FileSnapshot(data: data, modificationDate: attributes[.modificationDate] as? Date)
        }
        return result
    }
}
