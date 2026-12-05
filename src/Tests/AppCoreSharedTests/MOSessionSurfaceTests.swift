import XCTest
@testable import AppCoreShared

/// The measured MOSession surface ported onto the flattened
/// SessionBase (milestone 73): the awake pair 0x147b8..0x14858, the
/// foldersIncludeSubfolderContents override 0x149fc, the class
/// method findCollectionWithPath:collections: 0x14864 and the
/// session defaults import family 0x16104..0x1698c.
final class MOSessionSurfaceTests: XCTestCase {

    func testTheSessionAwakePairStampsTheSessionType() {
        let session = SessionBase(documentUUID: "AWAKE-SESSION", type: 1, context: nil)
        // The insert wake with a given uuid (0x1480c): the uuid is
        // FORWARDED to the super row build (it re-stamps) and the
        // type lands 0 - the SESSION type - regardless of the
        // constructed type.
        session.awakeFromInsertWithDocumentUUID("DOC-S", rootCollectionUUID: nil)
        XCTAssertEqual(session.documentUUID, "DOC-S",
                       "the given document uuid re-stamps")
        XCTAssertEqual(session.documentType, 0,
                       "setDocumentType:0 - the session type (0x463920)")
        // The nil-uuid wake (0x147b8) generates a fresh UUIDString.
        session.awakeFromInsert()
        XCTAssertNotEqual(session.documentUUID, "DOC-S",
                          "a nil document uuid generates a UUIDString")
        XCTAssertEqual(session.documentType, 0)
    }

    func testTheSessionFoldersIncludeSubfolderContentsIsUnconditionallyNo() {
        let session = SessionBase(documentUUID: "S", type: 0, context: nil)
        XCTAssertFalse(session.foldersIncludeSubfolderContents,
                       "the session getter is mov w0,#0; ret (0x149fc)")
        // The override ignores the base row entirely: even a session
        // constructed as a catalog-typed document answers NO.
        let typed = SessionBase(documentUUID: "S2", type: 1, context: nil)
        XCTAssertFalse(typed.foldersIncludeSubfolderContents)
    }

    func testTheCatalogFoldersGetterRestoresTheInheritedAliasLaw() {
        let catalog = MOCatalog(documentUUID: "C", context: nil)
        let folder = catalog.addFolderAtPath("/Volumes/Beta/x", transient: false)
        folder.parent = catalog.rootCollection
        catalog.rootCollection.children.append(folder)
        catalog.setupFolders()
        guard let volume = catalog.volumes.first else {
            return XCTFail("the seeded folder builds a volume")
        }
        // The catalog's GETTER is the inherited base alias (the row),
        // not the session's unconditional NO.
        XCTAssertFalse(catalog.foldersIncludeSubfolderContents)
        // A store through the PROPERTY runs the measured setter
        // (0x1ef834): the super store + the volumes' reinit.
        let before = volume.reinitializeContentCalls
        catalog.foldersIncludeSubfolderContents = true
        XCTAssertTrue(catalog.foldersIncludeSubfolderContents,
                      "the row stores through the property setter")
        XCTAssertEqual(volume.reinitializeContentCalls, before + 1,
                      "the property store forwards to the volume reinit")
    }

    // MARK: - +findCollectionWithPath:collections: (0x14864)

    func testFindCollectionWithPathAnswersTheFolderOrAbsolutePathMatch() {
        let folderMatch = CollectionBase(uuid: "F1", context: nil)
        folderMatch.folderPath = "/Sessions/Alpha"
        let absoluteMatch = MOCatalogFolderCollection(uuid: "F2", context: nil)
        absoluteMatch.folderPath = "/nowhere"
        absoluteMatch.absolutePath = "/Volumes/Disk/Alpha"
        let noMatch = CollectionBase(uuid: "F3", context: nil)
        noMatch.folderPath = "/other"
        let collections = [folderMatch, absoluteMatch, noMatch]

        XCTAssertTrue(
            SessionBase.findCollectionWithPath(
                "/Sessions/Alpha", collections: collections) === folderMatch,
            "the folderPath compare answers first (isEqualToPathComponent:)")
        XCTAssertTrue(
            SessionBase.findCollectionWithPath(
                "/Volumes/Disk/Alpha", collections: collections) === absoluteMatch,
            "the absolutePath compare answers when the folderPath differs")
        XCTAssertNil(
            SessionBase.findCollectionWithPath(
                "/missing", collections: collections),
            "no match answers nil")
        XCTAssertNil(
            SessionBase.findCollectionWithPath(nil, collections: collections),
            "a nil path never matches (the msgSend-to-nil law)")
        XCTAssertNil(
            SessionBase.findCollectionWithPath("/other", collections: []),
            "an empty walk answers nil")
    }

    // MARK: - The session import family (0x16104..0x1698c)

    func testTheSessionImportFamilyReadsAndWritesTheSessionDefaults() {
        let session = SessionBase(documentUUID: "S", type: 0, context: nil)
        let defaults = UserDefaults.standard
        let optionsKey = "IMPORT_COLLECTION_OPTIONS_SESSION"
        let folderTypeKey = "IMPORT_DESTINATION_FOLDER_TYPE_SESSION"
        let capturePathKey = "IMPORT_DESTINATION_CAPTURE_PATH_SESSION"
        let tokensKey = "IMPORT_DESTINATION_SUBFOLDER_TOKENS_SESSION"
        let originalValues: [String: Any?] = [
            optionsKey: defaults.object(forKey: optionsKey),
            folderTypeKey: defaults.object(forKey: folderTypeKey),
            capturePathKey: defaults.object(forKey: capturePathKey),
            tokensKey: defaults.object(forKey: tokensKey),
        ]
        defer {
            for (key, value) in originalValues {
                if let value = value as? NSObject {
                    defaults.set(value, forKey: key)
                } else {
                    defaults.removeObject(forKey: key)
                }
            }
        }
        for (key, _) in originalValues {
            defaults.removeObject(forKey: key)
        }

        // The int reads: a nil object answers 0, the raw AsNSNumber
        // answers nil.
        XCTAssertEqual(session.importCollectionOptions, 0,
                       "the unset key answers 0 (0x16104)")
        XCTAssertNil(session.importCollectionOptionsAsNSNumber,
                     "the raw defaults object is nil when unset")
        // The int store: the numberWithShort wrap round-trips.
        session.setImportCollectionOptions(2)
        XCTAssertEqual(session.importCollectionOptions, 2)
        XCTAssertEqual(session.importCollectionOptionsAsNSNumber, 2 as NSNumber)
        session.setImportDestinationFolderTypeAsNSNumber(3 as NSNumber)
        XCTAssertEqual(session.importDestinationFolderType, 3,
                       "the AsNSNumber setter forwards the shortValue")

        // The string pair: setObject: round-trips; nil REMOVES.
        session.setImportDestinationCapturePath("/sess/capture")
        XCTAssertEqual(session.importDestinationCapturePath, "/sess/capture")
        session.setImportDestinationCapturePath(nil)
        XCTAssertNil(session.importDestinationCapturePath)

        // The subfolder tokens: the SESSION law is PLAIN - the
        // folder-type 3/4 branch and the empty-array constant belong
        // to the CATALOG override (0x1f0d2c), not here (0x16934).
        session.setImportDestinationSubfolderTokens(["Image Date"])
        XCTAssertEqual(session.importDestinationSubfolderTokens, ["Image Date"])
        session.setImportDestinationFolderType(3)
        XCTAssertEqual(session.importDestinationSubfolderTokens, ["Image Date"],
                       "the type 3 still reads the stored array (no branch)")
        session.setImportDestinationSubfolderTokens(["Camera"])
        XCTAssertEqual(
            defaults.stringArray(forKey: tokensKey), ["Camera"],
            "the type 3 store still WRITES (no skip, unlike the catalog 0x1f0e44)")
        XCTAssertEqual(session.importDestinationSubfolderTokens, ["Camera"])
    }

    func testTheCatalogOverridesKeepTheCatalogKeys() {
        let session = SessionBase(documentUUID: "S", type: 0, context: nil)
        let catalog = MOCatalog(documentUUID: "C", context: nil)
        let sessionKey = "IMPORT_COLLECTION_OPTIONS_SESSION"
        let catalogKey = "IMPORT_COLLECTION_OPTIONS_CATALOG"
        let originals: [String: Any?] = [
            sessionKey: UserDefaults.standard.object(forKey: sessionKey),
            catalogKey: UserDefaults.standard.object(forKey: catalogKey),
        ]
        defer {
            for (key, value) in originals {
                if let value = value as? NSObject {
                    UserDefaults.standard.set(value, forKey: key)
                } else {
                    UserDefaults.standard.removeObject(forKey: key)
                }
            }
        }
        UserDefaults.standard.removeObject(forKey: sessionKey)
        UserDefaults.standard.removeObject(forKey: catalogKey)

        // The session store writes ONLY the session key; the catalog
        // override reads the catalog key and stays 0.
        session.setImportCollectionOptions(5)
        XCTAssertEqual(session.importCollectionOptions, 5)
        XCTAssertEqual(catalog.importCollectionOptions, 0,
                       "the catalog override keeps the _CATALOG keys (m72)")
        // And the catalog store does not leak into the session key.
        catalog.setImportCollectionOptions(7)
        XCTAssertEqual(catalog.importCollectionOptions, 7)
        XCTAssertEqual(session.importCollectionOptions, 5,
                       "the session family keeps the _SESSION keys")
    }
}
