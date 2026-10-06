import Foundation
import XCTest
@testable import AppCoreShared
@testable import DataCore

final class CatalogExportProfilesTests: XCTestCase {
    private typealias Profiles = CatalogExportProfiles
    private let fm = FileManager.default
    private var root: URL!
    private var original: URL { root.appendingPathComponent("shot.CR3") }
    private var catalog: Profiles.Source { .catalog(containingFolderURL: root.appendingPathComponent("Source.cocatalog")) }
    private var session: Profiles.Source {
        .session(captureOneFolderURL: root.appendingPathComponent("CaptureOne"),
                 settingsFoldersByPriority: ["Settings1674", "Settings165"], assumesExistence: true)
    }
    private var lens: Profiles.LCC { .init(storedKey: "persisted-lcc-key", displayName: "Lens.v2 Calibration") }
    private var color: Profiles.ICC {
        .init(storedKey: "persisted-icc-key.icm", profileFilename: "Custom Color.v2.ICM",
              profileExtension: "ICM", isAppBundleProfile: false)
    }

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("CatalogProfiles-\(UUID().uuidString)").resolvingSymlinksInPath()
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try write("shot.CR3")
    }

    override func tearDownWithError() throws { try fm.removeItem(at: root) }

    @discardableResult private func write(_ path: String, bytes: Data = Data([1, 2, 3])) throws -> URL {
        let url = root.appendingPathComponent(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: url)
        return url
    }

    func testCatalogStoredKeysAndDestinationNamesAreDistinct() throws {
        let lcc = try write("Source.cocatalog/Adjustments/LCC/persisted-lcc-key.lcc")
        let icc = try write("Source.cocatalog/Adjustments/ICC/persisted-icc-key.icm")
        try write("Source.cocatalog/Adjustments/LCC/unrelated.lcc")
        try write("CaptureOne/Settings1674/shot.CR3-prefixguess.icm")
        let result = try Profiles.resolveNamed(originalURL: original, source: catalog, lccs: [lens, lens], iccs: [color, color])
        XCTAssertEqual(result.inventory.files.count, 2)
        XCTAssertEqual(result.referencedCatalogLCCNames, [lens.storedKey])
        XCTAssertEqual(result.referencedCatalogICCNames, [color.storedKey])
        XCTAssertEqual(result.profileDestinations, [lcc: "Adjustments/LCC/Lens.v2 Calibration.lcc",
                                                   icc: "Adjustments/ICC/Custom Color.v2.ICM"])
        let inventory = try CatalogExportAuxiliaries.inventory(originalURL: original,
            source: .catalog(.init(containingFolderURL: root.appendingPathComponent("Source.cocatalog"), sidecarPath: nil)),
            options: [.lccs, .iccs], referencedCatalogLCCNames: result.referencedCatalogLCCNames,
            referencedCatalogICCNames: result.referencedCatalogICCNames)
        // General auxiliary inventory deliberately also includes the adjacent prefix match.
        XCTAssertEqual(inventory.files.filter { $0.relativePath.hasPrefix("Adjustments/") }, result.inventory.files)
    }

    func testSessionKeepsFullOriginalExtensionAndExactProfileKey() throws {
        let lcc = try write("CaptureOne/Settings165/shot.CR3.persisted-lcc-key.lcc")
        let icc = try write("CaptureOne/Settings165/shot.CR3.persisted-icc-key.icm")
        try write("CaptureOne/Settings165/shot.NEF.persisted-lcc-key.lcc")
        try write("CaptureOne/Settings165/shot.persisted-lcc-key.lcc")
        let result = try Profiles.resolveNamed(originalURL: original, source: session, lccs: [lens], iccs: [color])
        XCTAssertEqual(Set(result.inventory.files.map(\.sourceURL)), [lcc, icc])
        XCTAssertEqual(result.inventory.settingsFolderURL.lastPathComponent, "Settings165")
        XCTAssertTrue(result.referencedCatalogLCCNames.isEmpty)
        XCTAssertTrue(result.referencedCatalogICCNames.isEmpty)
    }

    func testNativePrioritySelectsFolderNotFirstExistingProfile() throws {
        try fm.createDirectory(at: root.appendingPathComponent("CaptureOne/Settings1674"), withIntermediateDirectories: true)
        try write("CaptureOne/Settings165/shot.CR3.persisted-lcc-key.lcc")
        XCTAssertThrowsError(try Profiles.resolveNamed(originalURL: original, source: session, lccs: [lens])) { error in
            XCTAssertEqual(error as? Profiles.ResolutionError,
                .missingProfile(self.root.appendingPathComponent("CaptureOne/Settings1674/shot.CR3.persisted-lcc-key.lcc")))
        }
    }

    func testAssumesExistenceFalseUsesFirstFolderEvenWhenOlderProfileExists() throws {
        try write("CaptureOne/Settings165/shot.CR3.persisted-lcc-key.lcc")
        let source = Profiles.Source.session(captureOneFolderURL: root.appendingPathComponent("CaptureOne"),
            settingsFoldersByPriority: ["Settings1674", "Settings165"], assumesExistence: false)
        XCTAssertThrowsError(try Profiles.resolveNamed(originalURL: original, source: source, lccs: [lens]))
        let expected = try write("CaptureOne/Settings1674/shot.CR3.persisted-lcc-key.lcc")
        XCTAssertEqual(try Profiles.resolveNamed(originalURL: original, source: source, lccs: [lens]).inventory.files.first?.sourceURL, expected)
    }

    func testBundledAndEmbeddedICCRequireNoAuxiliaryCopy() throws {
        let builtin = Profiles.ICC(storedKey: "Camera-ProStandard.icm", profileFilename: "Camera-ProStandard.icm",
                                  profileExtension: "icm", isAppBundleProfile: true)
        let embedded = Profiles.ICC(storedKey: "EMBEDDED", profileFilename: "EMBEDDED",
                                   profileExtension: "", isAppBundleProfile: true)
        let result = try Profiles.resolveNamed(originalURL: original, source: catalog, iccs: [builtin, embedded])
        XCTAssertTrue(result.inventory.files.isEmpty)
        XCTAssertTrue(result.profileDestinations.isEmpty)
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("Source.cocatalog").path))
    }

    func testCustomClassificationCannotBeGuessedFromExtension() throws {
        try write("Source.cocatalog/Adjustments/ICC/custom.icc")
        let unknown = Profiles.ICC(storedKey: "custom.icc", profileFilename: "custom.icc",
                                  profileExtension: "icc", isAppBundleProfile: nil)
        XCTAssertThrowsError(try Profiles.resolveNamed(originalURL: original, source: catalog, iccs: [unknown])) { error in
            XCTAssertEqual(error as? Profiles.ResolutionError, .unknownICCClassification("custom.icc"))
        }
    }

    func testNativeBundleClassificationIncludesHeritageEmbeddedAndLiteralPrefixes() throws {
        let bundle = root.appendingPathComponent("ImageCore.framework/Resources.bundle")
        let heritage = root.appendingPathComponent("Heritage")
        func classify(_ path: String, _ name: String = "Camera") throws -> Bool {
            try Profiles.isAppBundleProfile(profilePath: path, profileName: name,
                imageCoreResourcesBundleURL: bundle, culturalHeritageFolderURL: heritage)
        }
        XCTAssertTrue(try classify(bundle.appendingPathComponent("Camera.icm").path))
        XCTAssertTrue(try classify(bundle.path + "-literal-prefix/Camera.icm"))
        XCTAssertTrue(try classify(heritage.appendingPathComponent("Profiles/Camera.icm").path))
        XCTAssertFalse(try classify(heritage.appendingPathComponent("Other/Camera.icm").path))
        XCTAssertTrue(try classify("", "EMBEDDED"))
        XCTAssertFalse(try classify("", "embedded"))
        XCTAssertFalse(try classify(root.appendingPathComponent("Custom/Camera.icm").path))
    }

    func testOnlyBundleRootResolvesSymlinksForNativeClassification() throws {
        let bundle = root.appendingPathComponent("Bundle")
        try fm.createDirectory(at: bundle, withIntermediateDirectories: true)
        let alias = root.appendingPathComponent("ResourcesAlias")
        try fm.createSymbolicLink(at: alias, withDestinationURL: bundle)
        XCTAssertTrue(try Profiles.isAppBundleProfile(profilePath: bundle.path + "/Camera.icm", profileName: "Camera",
            imageCoreResourcesBundleURL: alias, culturalHeritageFolderURL: root.appendingPathComponent("Heritage")))
        XCTAssertFalse(try Profiles.isAppBundleProfile(profilePath: alias.path + "/Camera.icm", profileName: "Camera",
            imageCoreResourcesBundleURL: alias, culturalHeritageFolderURL: root.appendingPathComponent("Heritage")))
    }

    func testProfileMissingDoesNotFallBackToAdjacentPrefixGuess() throws {
        try write("CaptureOne/Settings1674/shot.CR3.Guessed.lcc")
        XCTAssertThrowsError(try Profiles.resolveNamed(originalURL: original, source: catalog, lccs: [lens]))
        XCTAssertThrowsError(try Profiles.resolveNamed(originalURL: original, source: session, lccs: [lens]))
    }

    func testRejectsUnsafeNamesExtensionsAndUnknownSources() throws {
        for key in ["", ".", "..", "../escape", "/escape", "nested/key", "key\0"] {
            XCTAssertThrowsError(try Profiles.resolveNamed(originalURL: original, source: catalog,
                lccs: [.init(storedKey: key, displayName: "Lens")]))
            XCTAssertThrowsError(try Profiles.resolveNamed(originalURL: original, source: catalog,
                lccs: [.init(storedKey: "Lens", displayName: key)]))
        }
        for filename in ["color", "color.txt", "color.icc.icm/escape", "color.icc\0"] {
            let profile = Profiles.ICC(storedKey: filename, profileFilename: filename,
                                      profileExtension: "icc", isAppBundleProfile: false)
            XCTAssertThrowsError(try Profiles.resolveNamed(originalURL: original, source: catalog, iccs: [profile]))
        }
        XCTAssertThrowsError(try Profiles.resolveNamed(originalURL: original, source: .unsupportedLayout("unknown")))
        XCTAssertThrowsError(try Profiles.resolveNamed(originalURL: root.appendingPathComponent("shot.EIP"), source: catalog))
        XCTAssertThrowsError(try Profiles.resolveNamed(originalURL: original,
            source: .session(captureOneFolderURL: root, settingsFoldersByPriority: [], assumesExistence: true)))
    }

    func testSymlinkedRootIntermediateAndProfileAreRejected() throws {
        let file = try write("Actual/Adjustments/LCC/persisted-lcc-key.lcc")
        let link = root.appendingPathComponent("Source.cocatalog")
        try fm.createSymbolicLink(at: link, withDestinationURL: root.appendingPathComponent("Actual"))
        XCTAssertThrowsError(try Profiles.resolveNamed(originalURL: original, source: catalog, lccs: [lens]))
        try fm.removeItem(at: link)
        try fm.createDirectory(at: link, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: link.appendingPathComponent("Adjustments"), withDestinationURL: root.appendingPathComponent("Actual/Adjustments"))
        XCTAssertThrowsError(try Profiles.resolveNamed(originalURL: original, source: catalog, lccs: [lens]))
        try fm.removeItem(at: link.appendingPathComponent("Adjustments"))
        try fm.createDirectory(at: link.appendingPathComponent("Adjustments/LCC"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: link.appendingPathComponent("Adjustments/LCC/persisted-lcc-key.lcc"), withDestinationURL: file)
        XCTAssertThrowsError(try Profiles.resolveNamed(originalURL: original, source: catalog, lccs: [lens]))
    }

    func testDifferentKeysWithSameDestinationFailClosed() throws {
        try write("Source.cocatalog/Adjustments/LCC/persisted-lcc-key.lcc")
        try write("Source.cocatalog/Adjustments/LCC/another-key.lcc")
        let other = Profiles.LCC(storedKey: "another-key", displayName: lens.displayName)
        XCTAssertThrowsError(try Profiles.resolveNamed(originalURL: original, source: catalog, lccs: [lens, other])) { error in
            XCTAssertEqual(error as? Profiles.ResolutionError, .conflictingDestination("Adjustments/LCC/Lens.v2 Calibration.lcc"))
        }
    }

    func testGraphRequiresExactFrozenNativeKeysForAllTransferredLayers() throws {
        let lens = Profiles.LCC(storedKey: self.lens.storedKey, displayName: self.lens.storedKey)
        let color = Profiles.ICC(storedKey: self.color.storedKey, profileFilename: self.color.storedKey,
                                 profileExtension: "icm", isAppBundleProfile: false)
        try write("Source.cocatalog/Adjustments/LCC/persisted-lcc-key.lcc")
        try write("Source.cocatalog/Adjustments/ICC/persisted-icc-key.icm")
        let layers: [[String: Any]] = [
            ["Z_PK": 20, "ZVARIANT": 10, "ZLENSLCC": lens.storedKey],
            ["Z_PK": 21, "ZVARIANT": 0, "ZICCPROFILE": color.storedKey],
            ["Z_PK": 22, "ZVARIANT": 10, "ZLENSLCC": lens.storedKey]
        ]
        let keys: [Int: Profiles.LayerKeys] = [20: .init(lcc: lens), 21: .init(icc: color), 22: .init(lcc: lens)]
        let graph = graph(layers: layers)
        let result = try Profiles.resolve(graph: graph, sources: [1: catalog], nativeKeysByLayer: keys)
        XCTAssertEqual(result.profilesVerifiedForImages, [1])
        XCTAssertEqual(result.inventories[1]?.files.count, 2)
        let locations: [Int: CatalogExportDatabase.OriginalLocation] = [
            1: .init(url: root.appendingPathComponent("Final/Originals/date/shot.CR3"),
                     isManaged: true, sidecarPath: "date/shot.CR3")
        ]
        let plan = try CatalogExportAssets.plan(graph: graph, originals: locations, inventories: result.inventories,
            profileDestinations: result.profileDestinations, profilesVerifiedForImages: result.profilesVerifiedForImages)
        XCTAssertEqual(Set(plan.auxiliaries.map(\.relativePath)),
                       ["Adjustments/LCC/persisted-lcc-key.lcc", "Adjustments/ICC/persisted-icc-key.icm"])
        XCTAssertThrowsError(try CatalogExportAssets.plan(graph: graph, originals: locations, inventories: result.inventories,
            profileDestinations: result.profileDestinations))
        XCTAssertThrowsError(try Profiles.resolve(graph: graph, sources: [1: catalog])) { error in
            XCTAssertEqual(error as? Profiles.ResolutionError, .unresolvedLayerKey(layer: 20, key: "ZLENSLCC"))
        }
        var incomplete = keys
        incomplete.removeValue(forKey: 22)
        XCTAssertThrowsError(try Profiles.resolve(graph: graph, sources: [1: catalog], nativeKeysByLayer: incomplete))
        var mismatched = keys
        mismatched[20] = .init(lcc: .init(storedKey: "wrong", displayName: lens.displayName))
        XCTAssertThrowsError(try Profiles.resolve(graph: graph, sources: [1: catalog], nativeKeysByLayer: mismatched)) { error in
            XCTAssertEqual(error as? Profiles.ResolutionError, .mismatchedLayerKey(layer: 20, key: "ZLENSLCC"))
        }
    }

    func testSourceGetterResolutionDoesNotCertifyRenamedDestinationWithoutSQLRebinding() throws {
        let lccGraph = graph(layers: [["Z_PK": 20, "ZLENSLCC": lens.storedKey], ["Z_PK": 21]])
        XCTAssertThrowsError(try Profiles.resolve(graph: lccGraph, sources: [1: catalog],
            nativeKeysByLayer: [20: .init(lcc: lens)])) { error in
            XCTAssertEqual(error as? Profiles.ResolutionError, .requiresDestinationRebinding(layer: 20, key: "ZLENSLCC"))
        }
        let iccGraph = graph(layers: [["Z_PK": 20, "ZICCPROFILE": color.storedKey], ["Z_PK": 21]])
        XCTAssertThrowsError(try Profiles.resolve(graph: iccGraph, sources: [1: catalog],
            nativeKeysByLayer: [20: .init(icc: color)])) { error in
            XCTAssertEqual(error as? Profiles.ResolutionError, .requiresDestinationRebinding(layer: 20, key: "ZICCPROFILE"))
        }
        // Filesystem-only resolveNamed still exposes the proven native destination names.
        // It is not the complete-graph certification used to publish a raw SQL transfer.
    }

    func testUnknownRawShapesAndBitmapHashesRemainExplicitlyUnsupported() throws {
        for value: Any in [Data([1]), ["name": lens.storedKey], 1] {
            let graph = graph(layers: [["Z_PK": 20, "ZVARIANT": 10, "ZLENSLCC": value], ["Z_PK": 21]])
            XCTAssertThrowsError(try Profiles.resolve(graph: graph, sources: [1: catalog], nativeKeysByLayer: [20: .init(lcc: lens)])) { error in
                XCTAssertEqual(error as? Profiles.ResolutionError, .unresolvedLayerKey(layer: 20, key: "ZLENSLCC"))
            }
        }
        let hashed = graph(layers: [["Z_PK": 20, "ZLENSLCCBITMAPHASH": "ABC"], ["Z_PK": 21]])
        XCTAssertThrowsError(try Profiles.resolve(graph: hashed, sources: [1: catalog])) { error in
            XCTAssertEqual(error as? Profiles.ResolutionError, .unresolvedLayerKey(layer: 20, key: "ZLENSLCCBITMAPHASH"))
        }
    }

    func testEmptyProfileGraphAndProvenBuiltinGraphCanBeCertifiedWithoutFiles() throws {
        let empty = graph(layers: [["Z_PK": 20, "ZLENSLCC": NSNull(), "ZICCPROFILE": ""], ["Z_PK": 21]])
        let result = try Profiles.resolve(graph: empty, sources: [1: catalog])
        XCTAssertEqual(result.profilesVerifiedForImages, [1])
        XCTAssertTrue(result.inventories[1]!.files.isEmpty)
        let builtin = Profiles.ICC(storedKey: "EMBEDDED", profileFilename: "EMBEDDED", profileExtension: "", isAppBundleProfile: true)
        let embedded = graph(layers: [["Z_PK": 20, "ZICCPROFILE": "EMBEDDED"], ["Z_PK": 21]])
        XCTAssertEqual(try Profiles.resolve(graph: embedded, sources: [1: catalog], nativeKeysByLayer: [20: .init(icc: builtin)])
            .profilesVerifiedForImages, [1])
        XCTAssertThrowsError(try Profiles.resolve(graph: empty, sources: [1: catalog], nativeKeysByLayer: [20: .init(lcc: lens)]))
    }

    func testMalformedGraphAndOutOfScopeKeysNeverCertifyImages() throws {
        XCTAssertThrowsError(try Profiles.resolve(graph: graph(layers: [["Z_PK": 20]]), sources: [1: catalog]))
        XCTAssertThrowsError(try Profiles.resolve(graph: graph(layers: [["Z_PK": 20], ["Z_PK": 21], ["Z_PK": 22]]), sources: [1: catalog]))
        XCTAssertThrowsError(try Profiles.resolve(graph: graph(layers: [["Z_PK": 20], ["Z_PK": 21]]), sources: [:]))
        XCTAssertThrowsError(try Profiles.resolve(graph: graph(layers: [["Z_PK": 20], ["Z_PK": 21]]), sources: [1: catalog],
            nativeKeysByLayer: [99: .init(lcc: lens)]))
    }

    func testLCCRegistrationHashUsesUppercaseSHA1OfExactProfileData() {
        XCTAssertEqual(Profiles.lccRegistrationHash(profileData: Data("abc".utf8)), "A9993E364706816ABA3E25717850C26C9CD0D89D")
        XCTAssertEqual(Profiles.lccRegistrationHash(profileData: Data()), "DA39A3EE5E6B4B0D3255BFEF95601890AFD80709")
        XCTAssertNotEqual(Profiles.lccRegistrationHash(profileData: Data([0, 1])), Profiles.lccRegistrationHash(profileData: Data([1, 0])))
    }

    func testNamedResolutionIsReadOnlyAndNeverInventoriesUnreferencedFiles() throws {
        let profile = try write("Source.cocatalog/Adjustments/LCC/persisted-lcc-key.lcc", bytes: Data([0, 255, 3]))
        try write("Source.cocatalog/Adjustments/LCC/unrelated.lcc")
        let before = try fm.subpathsOfDirectory(atPath: root.path).sorted()
        let bytes = try Data(contentsOf: profile)
        let modified = try fm.attributesOfItem(atPath: profile.path)[.modificationDate] as? Date
        let first = try Profiles.resolveNamed(originalURL: original, source: catalog, lccs: [lens])
        XCTAssertEqual(first, try Profiles.resolveNamed(originalURL: original, source: catalog, lccs: [lens]))
        XCTAssertEqual(first.inventory.files.map(\.sourceURL), [profile])
        XCTAssertEqual(try fm.subpathsOfDirectory(atPath: root.path).sorted(), before)
        XCTAssertEqual(try Data(contentsOf: profile), bytes)
        XCTAssertEqual(try fm.attributesOfItem(atPath: profile.path)[.modificationDate] as? Date, modified)
    }

    func testSealedResolutionPlansMixedCustomBundleAndEmbeddedICCs() throws {
        let custom = Profiles.ICC(storedKey: "custom.icm", profileFilename: "custom.icm",
                                  profileExtension: "icm", isAppBundleProfile: false)
        let bundle = Profiles.ICC(storedKey: "Camera-ProStandard.icm", profileFilename: "Camera-ProStandard.icm",
                                  profileExtension: "icm", isAppBundleProfile: true)
        let embedded = Profiles.ICC(storedKey: "EMBEDDED", profileFilename: "EMBEDDED",
                                    profileExtension: "", isAppBundleProfile: true)
        let file = try write("Source.cocatalog/Adjustments/ICC/custom.icm")
        let graph = graph(layers: [
            ["Z_PK": 20, "ZICCPROFILE": custom.storedKey],
            ["Z_PK": 21, "ZICCPROFILE": bundle.storedKey],
            ["Z_PK": 22, "ZVARIANT": 10, "ZICCPROFILE": embedded.storedKey]
        ])
        let resolution = try Profiles.resolve(graph: graph, sources: [1: catalog], nativeKeysByLayer: [
            20: .init(icc: custom), 21: .init(icc: bundle), 22: .init(icc: embedded)
        ])
        XCTAssertEqual(resolution.bundledICCKeysByLayer, [21: bundle.storedKey, 22: embedded.storedKey])
        XCTAssertEqual(resolution.bundledICCKeysByImage, [1: [bundle.storedKey, embedded.storedKey]])
        let plan = try CatalogExportAssets.plan(graph: graph, originals: finalLocations,
            inventories: resolution.inventories, profileResolution: resolution)
        XCTAssertEqual(plan.auxiliaries.map(\.sourceURL), [file])
        XCTAssertEqual(plan.auxiliaries.map(\.relativePath), ["Adjustments/ICC/custom.icm"])
        // The legacy image-level assertion must not infer which unmatched keys are bundled.
        XCTAssertThrowsError(try CatalogExportAssets.plan(graph: graph, originals: finalLocations,
            inventories: resolution.inventories, profileDestinations: resolution.profileDestinations,
            profilesVerifiedForImages: resolution.profilesVerifiedForImages))
    }

    func testBundleLookingFilenameStillRequiresExactCustomFileAndClassification() throws {
        let key = "Camera-ProStandard.icm"
        let graph = graph(layers: [["Z_PK": 20, "ZICCPROFILE": key], ["Z_PK": 21]])
        let custom = Profiles.ICC(storedKey: key, profileFilename: key,
                                  profileExtension: "icm", isAppBundleProfile: false)
        XCTAssertThrowsError(try Profiles.resolve(graph: graph, sources: [1: catalog],
            nativeKeysByLayer: [20: .init(icc: custom)])) { error in
            XCTAssertEqual(error as? Profiles.ResolutionError,
                .missingProfile(self.root.appendingPathComponent("Source.cocatalog/Adjustments/ICC/\(key)")))
        }
        try write("Source.cocatalog/Adjustments/ICC/\(key)")
        let unknown = Profiles.ICC(storedKey: key, profileFilename: key,
                                   profileExtension: "icm", isAppBundleProfile: nil)
        XCTAssertThrowsError(try Profiles.resolve(graph: graph, sources: [1: catalog],
            nativeKeysByLayer: [20: .init(icc: unknown)]))
        let resolution = try Profiles.resolve(graph: graph, sources: [1: catalog], nativeKeysByLayer: [20: .init(icc: custom)])
        XCTAssertTrue(resolution.bundledICCKeysByImage.isEmpty)
        XCTAssertEqual(try CatalogExportAssets.plan(graph: graph, originals: finalLocations,
            inventories: resolution.inventories, profileResolution: resolution).auxiliaries.count, 1)
    }

    func testSealedResolutionRejectsChangedReferencesSettingsAndOriginal() throws {
        let layers: [[String: Any]] = [["Z_PK": 20, "ZEXPOSURE": 0.0], ["Z_PK": 21]]
        let originalGraph = graph(layers: layers)
        let resolution = try Profiles.resolve(graph: originalGraph, sources: [1: catalog])
        for revised in [
            graph(layers: [["Z_PK": 20, "ZEXPOSURE": 1.0], ["Z_PK": 21]]),
            graph(layers: [["Z_PK": 20, "ZICCPROFILE": "EMBEDDED"], ["Z_PK": 21]]),
            graph(layers: layers, sourceURL: root.appendingPathComponent("other.CR3")),
            graph(layers: layers, variants: [["Z_PK": 10, "ZIMAGE": 1, "ZDEFAULTLAYER": 21, "ZCOMBINEDSETTINGS": 20]])
        ] {
            XCTAssertThrowsError(try CatalogExportAssets.plan(graph: revised, originals: finalLocations,
                inventories: resolution.inventories, profileResolution: resolution)) { error in
                XCTAssertEqual(error as? Profiles.ResolutionError, .staleResolution)
            }
        }
    }

    func testSealedRevisionDistinguishesUnicodeTextBytesAndMetadata() throws {
        let layers: [[String: Any]] = [["Z_PK": 20], ["Z_PK": 21]]
        let composed = "caf\u{00e9}"
        let decomposed = "cafe\u{0301}"
        XCTAssertEqual(composed, decomposed) // Swift text equality is insufficient for SQL evidence.
        let originalGraph = graph(layers: layers, metadata: [["Z_PK": 30, "ZCAPTION": composed, "ZOPAQUE": Data([0, 255])]])
        let resolution = try Profiles.resolve(graph: originalGraph, sources: [1: catalog])
        try resolution.validate(graph: originalGraph)
        for metadata: [[String: Any]] in [
            [["Z_PK": 30, "ZCAPTION": decomposed, "ZOPAQUE": Data([0, 255])]],
            [["Z_PK": 30, "ZCAPTION": composed, "ZOPAQUE": Data([0, 254])]],
            [["Z_PK": 30, "ZCAPTION": composed, "ZOPAQUE": NSNull()]]
        ] {
            XCTAssertThrowsError(try resolution.validate(graph: graph(layers: layers, metadata: metadata))) { error in
                XCTAssertEqual(error as? Profiles.ResolutionError, .staleResolution)
            }
        }
    }

    func testSealedPlanRejectsMissingDuplicatedForeignAndInventedProfiles() throws {
        let key = "custom.icm"
        try write("Source.cocatalog/Adjustments/ICC/\(key)")
        let graph = graph(layers: [["Z_PK": 20, "ZICCPROFILE": key], ["Z_PK": 21]])
        let resolution = try Profiles.resolve(graph: graph, sources: [1: catalog], nativeKeysByLayer: [
            20: .init(icc: .init(storedKey: key, profileFilename: key, profileExtension: "icm", isAppBundleProfile: false))
        ])
        let inventory = resolution.inventories[1]!
        let profile = inventory.files[0]
        let fake = CatalogExportAuxiliaries.File(kind: .icc, sourceURL: root.appendingPathComponent("foreign.icm"),
            rootURL: profile.rootURL, relativePath: profile.relativePath)
        for files in [[], [profile, profile], [fake]] {
            let altered = CatalogExportAuxiliaries.Inventory(originalURL: inventory.originalURL,
                settingsFolderURL: inventory.settingsFolderURL, files: files)
            XCTAssertThrowsError(try CatalogExportAssets.plan(graph: graph, originals: finalLocations,
                inventories: [1: altered], profileResolution: resolution))
        }
        let foreign = CatalogExportAuxiliaries.Inventory(originalURL: root.appendingPathComponent("other.CR3"),
            settingsFolderURL: inventory.settingsFolderURL, files: inventory.files)
        XCTAssertThrowsError(try CatalogExportAssets.plan(graph: graph, originals: finalLocations,
            inventories: [1: foreign], profileResolution: resolution))
        XCTAssertThrowsError(try CatalogExportAssets.plan(graph: graph, originals: finalLocations,
            inventories: [2: inventory], profileResolution: resolution))
    }

    func testNativeStoredKeyMatchingAndDestinationRebindingAreByteExact() throws {
        let composed = "caf\u{00e9}.icc"
        let decomposed = "cafe\u{0301}.icc"
        let graph = graph(layers: [["Z_PK": 20, "ZICCPROFILE": composed], ["Z_PK": 21]])
        let wrongKey = Profiles.ICC(storedKey: decomposed, profileFilename: decomposed,
                                    profileExtension: "icc", isAppBundleProfile: true)
        XCTAssertThrowsError(try Profiles.resolve(graph: graph, sources: [1: catalog],
            nativeKeysByLayer: [20: .init(icc: wrongKey)])) { error in
            XCTAssertEqual(error as? Profiles.ResolutionError, .mismatchedLayerKey(layer: 20, key: "ZICCPROFILE"))
        }
        let renamed = Profiles.ICC(storedKey: composed, profileFilename: decomposed,
                                   profileExtension: "icc", isAppBundleProfile: false)
        XCTAssertThrowsError(try Profiles.resolve(graph: graph, sources: [1: catalog],
            nativeKeysByLayer: [20: .init(icc: renamed)])) { error in
            XCTAssertEqual(error as? Profiles.ResolutionError, .requiresDestinationRebinding(layer: 20, key: "ZICCPROFILE"))
        }
    }

    func testSealedProfileInventoryCanBeCombinedWithNonProfileAuxiliaries() throws {
        let graph = graph(layers: [["Z_PK": 20], ["Z_PK": 21]])
        let resolution = try Profiles.resolve(graph: graph, sources: [1: catalog])
        let inventory = resolution.inventories[1]!
        let proxy = CatalogExportAuxiliaries.File(kind: .proxy, sourceURL: root.appendingPathComponent("shot.CR3.cop"),
            rootURL: root, relativePath: "Cache/Proxies/shot.CR3.cop")
        let combined = CatalogExportAuxiliaries.Inventory(originalURL: original,
            settingsFolderURL: inventory.settingsFolderURL, files: [proxy])
        let plan = try CatalogExportAssets.plan(graph: graph, originals: finalLocations,
            inventories: [1: combined], profileResolution: resolution)
        XCTAssertEqual(plan.auxiliaries.map(\.relativePath), ["Cache/Previews/date/shot.CR3.cop"])
    }

    func testResolutionCannotCertifyCrossImageLayerOwnerOrMissingVariant() throws {
        let graph = graph(layers: [["Z_PK": 20, "ZVARIANT": 11], ["Z_PK": 21]])
        XCTAssertThrowsError(try Profiles.resolve(graph: graph, sources: [1: catalog]))
        let foreign = graphWithTwoImagesAndCrossOwnedLayer()
        XCTAssertThrowsError(try Profiles.resolve(graph: foreign, sources: [1: catalog, 2: catalog])) { error in
            XCTAssertEqual(error as? Profiles.ResolutionError,
                .invalidGraph("Foreign layer owner or internal image reference"))
        }
    }

    private var finalLocations: [Int: CatalogExportDatabase.OriginalLocation] {
        [1: .init(url: root.appendingPathComponent("Final/Originals/date/shot.CR3"),
                  isManaged: true, sidecarPath: "date/shot.CR3")]
    }

    private func graphWithTwoImagesAndCrossOwnedLayer() -> CatalogExportGraph {
        CatalogExportGraph(collections: [], images: [["Z_PK": 1], ["Z_PK": 2]],
            variants: [["Z_PK": 10, "ZIMAGE": 1, "ZDEFAULTLAYER": 20], ["Z_PK": 11, "ZIMAGE": 2]],
            layers: [["Z_PK": 20, "ZVARIANT": 11]], metadata: [], locations: [], imageMembership: [], variantMembership: [],
            originals: [.init(imageRowID: 1, sourceURL: original, shouldCopy: true),
                        .init(imageRowID: 2, sourceURL: root.appendingPathComponent("other.CR3"), shouldCopy: true)], missingOriginals: [])
    }

    private func graph(layers: [[String: Any]], metadata: [[String: Any]] = [],
                       sourceURL: URL? = nil, variants: [[String: Any]]? = nil) -> CatalogExportGraph {
        CatalogExportGraph(collections: [], images: [["Z_PK": 1]],
            variants: variants ?? [["Z_PK": 10, "ZIMAGE": 1, "ZDEFAULTLAYER": 20, "ZCOMBINEDSETTINGS": 21]],
            layers: layers, metadata: metadata, locations: [], imageMembership: [], variantMembership: [],
            originals: [.init(imageRowID: 1, sourceURL: sourceURL ?? original, shouldCopy: true)], missingOriginals: [])
    }
}
