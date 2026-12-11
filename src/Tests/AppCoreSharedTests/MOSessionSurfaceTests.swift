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

    // MARK: - The tree-derived family (milestone 74: 0x14a04..0x16100)

    /// The measured tree fixture: the root with one child of every
    /// arranged family class.
    private func makeSeededSession() -> (SessionBase, MOCollection) {
        let session = SessionBase(documentUUID: "TREE", type: 0, context: nil)
        let root = MOCollection(uuid: "tree-root", context: nil)
        session.sessionRootCollection = root
        let album = MOAlbumCollection(uuid: "album", context: nil)
        let smart = MOSmartCollection(uuid: "smart", context: nil)
        let favourite = MOFolderCollection(uuid: "favourite", context: nil)
        let cached = MOTempFolderCollection(uuid: "cached", context: nil)
        let sessionFolder = MOSessionFolderCollection(uuid: "sf", context: nil)
        let plain = CollectionBase(uuid: "plain", context: nil)
        root.children = [album, smart, favourite, cached, sessionFolder, plain]
        return (session, root)
    }

    func testTheArrangedFamiliesDeriveFromTheTreeClasses() {
        let (session, root) = makeSeededSession()
        XCTAssertEqual(session.arrangedUserCollections.count, 6,
                       "the raw children answer (0x160c0)")
        XCTAssertTrue(session.arrangedUserAlbumCollections.map { $0.uuid }
                        == ["album", "smart"],
                       "albums = the exact MOAlbumCollection children then the exact MOSmartCollection ones (0x14c9c)")
        XCTAssertTrue(session.arrangedUserFavouriteCollections.map { $0.uuid }
                        == ["favourite"],
                       "favourites = the exact MOFolderCollection children (0x14bc8)")
        XCTAssertTrue(session.arrangedUserCachedFolderCollections.map { $0.uuid }
                        == ["cached"],
                       "cached folders = the exact MOTempFolderCollection children (0x14d64)")
        XCTAssertTrue(session.arrangedSessionFolderCollections.map { $0.uuid }
                        == ["sf"],
                       "the recursive walk gates MOSessionFolderCollection (0x14dbc)")
        // The EXACT-class law: a subclass child never matches the
        // gates (isMemberOfClass, not isKindOfClass).
        let catalogFolder = MOCatalogFolderCollection(uuid: "cf", context: nil)
        let tempSubclassChild = MOTempFolderCollection(uuid: "temp2", context: nil)
        root.children.append(catalogFolder)
        root.children.append(tempSubclassChild)
        // temp2 IS an exact MOTempFolderCollection - it joins.
        XCTAssertEqual(session.arrangedUserCachedFolderCollections.count, 2)
        XCTAssertFalse(session.arrangedUserFavouriteCollections.contains {
            $0.uuid == "cf"
        }, "the catalog folder subclass never reaches the favourites gate")
    }

    func testArrangedFixedCollectionsAnswersTheFourValueForKeys() {
        let session = SessionBase(documentUUID: "F", type: 0, context: nil)
        XCTAssertEqual(session.arrangedFixedCollections, [],
                       "all four rows nil - the empty array (0x14a04)")
        let capture = CollectionBase(uuid: "cap", context: nil)
        let process = CollectionBase(uuid: "proc", context: nil)
        session.captureCollection = capture
        session.processCollection = process
        XCTAssertTrue(session.arrangedFixedCollections.map { $0.uuid }
                        == ["cap", "proc"],
                       "the nil moveTo/trash entries are skipped, the order kept")
        let moveTo = CollectionBase(uuid: "move", context: nil)
        let trash = CollectionBase(uuid: "trash", context: nil)
        session.moveToCollection = moveTo
        session.trashCollection = trash
        XCTAssertTrue(session.arrangedFixedCollections.map { $0.uuid }
                        == ["cap", "move", "proc", "trash"],
                       "capture, moveTo, process, trash - the valueForKey: order")
    }

    func testTheRecursiveSessionFolderWalkAddsParentsAndSkipsOtherClasses() {
        let (session, root) = makeSeededSession()
        let nested = MOSessionFolderCollection(uuid: "nested", context: nil)
        let nestedPlain = MOAlbumCollection(uuid: "nested-album", context: nil)
        let sessionFolder = try! XCTUnwrap(
            root.children.first { $0.uuid == "sf" })
        sessionFolder.children = [nested, nestedPlain]

        XCTAssertEqual(session.arrangedSessionFolderCollections.map { $0.uuid },
                       ["sf", "nested"],
                       "the parent-add then the recursive child walk (0x14e5c)")
        XCTAssertEqual(
            session.arrangedSessionCollectionsOfParent(root).map { $0.uuid },
            ["sf"],
            "the non-recursive variant answers the DIRECT children only (0x15044)")
        XCTAssertEqual(
            session.arrangedSessionCollectionsOfParent(sessionFolder)
                .map { $0.uuid },
            ["nested"],
            "the direct walk of the nested parent")
    }

    func testSortSessionCollectionsByRelativePathComparesComponents() {
        let session = SessionBase(documentUUID: "SORT", type: 0, context: nil)
        func folder(_ uuid: String, _ path: String?) -> CollectionBase {
            let collection = MOSessionFolderCollection(uuid: uuid, context: nil)
            collection.folderPath = path
            return collection
        }
        let sorted = session.sortSessionCollectionsByRelativePath([
            folder("b10", "Shoot/IMG 10"),
            folder("b2", "Shoot/IMG 2"),
            folder("a", "Shoot"),
            folder("nil", nil),
        ])
        XCTAssertEqual(sorted.map { $0.uuid }, ["a", "b2", "b10", "nil"],
                       "localizedStandardCompare is numeric (IMG 2 before IMG 10), "
                           + "the shorter prefix first, the nil path LAST (0x151f4)")
    }

    func testTheSessionFindsRunTheClassMethodWalk() {
        let (session, root) = makeSeededSession()
        let capture = CollectionBase(uuid: "cap", context: nil)
        let favourite = try! XCTUnwrap(
            root.children.first { $0.uuid == "favourite" })
        let cached = try! XCTUnwrap(
            root.children.first { $0.uuid == "cached" })
        let sessionFolder = try! XCTUnwrap(
            root.children.first { $0.uuid == "sf" })
        favourite.folderPath = "/favs"
        cached.folderPath = "/cached"
        sessionFolder.folderPath = "/sessions"
        capture.folderPath = "/capture"
        session.captureCollection = capture

        // fixedCollectionWithPath / isFixedCollectionPath (0x14b18)
        XCTAssertTrue(session.fixedCollectionWithPath("/capture") === capture)
        XCTAssertTrue(session.isFixedCollectionPath("/capture"))
        XCTAssertFalse(session.isFixedCollectionPath("/favs"),
                       "the fixed find walks arrangedFixedCollections only")
        // favouriteCollectionWithPath / isFavorite (0x14c20/0x15754)
        XCTAssertTrue(session.favouriteCollectionWithPath("/favs") === favourite)
        XCTAssertTrue(session.isFavorite("/favs"))
        XCTAssertFalse(session.isFavorite("/capture"),
                       "the favourites walk never sees the fixed rows")
        // sessionFolderCollectionWithPath (0x153b4)
        XCTAssertTrue(session.sessionFolderCollectionWithPath("/sessions")
                        === sessionFolder)
        XCTAssertTrue(session.isSessionFolderCollectionPath("/sessions"))
        // the withParent variant (0x15464): the DIRECT children
        XCTAssertTrue(session.sessionFolderCollectionWithPath(
            "/sessions", withParent: root) === sessionFolder)
        XCTAssertNil(session.sessionFolderCollectionWithPath(
            "/sessions", withParent: favourite),
            "a non-matching parent answers nil")
        // cachedCollectionWithPath (0x15f20)
        XCTAssertTrue(session.cachedCollectionWithPath("/cached") === cached)
        XCTAssertNil(session.cachedCollectionWithPath("/favs"),
                     "the cached walk sees only the temp children")
    }

    func testIndexOfUserCollectionCountsExactClassMatches() {
        let (session, _) = makeSeededSession()
        let secondAlbum = MOAlbumCollection(uuid: "album2", context: nil)
        session.sessionRootCollection?.children.append(secondAlbum)
        // The root children: album, smart, favourite, cached, sf,
        // plain, album2.
        XCTAssertEqual(session.indexOfUserCollectionWithClass(
            MOAlbumCollection.self, atPos: 0), 0,
            "the first exact album answers its arranged index (0x15628)")
        XCTAssertEqual(session.indexOfUserCollectionWithClass(
            MOAlbumCollection.self, atPos: 1), 6,
            "the SECOND exact album - the plain CollectionBase and the other classes never count")
        XCTAssertEqual(session.indexOfUserFavouriteCollectionAtPos(0), 2,
                       "the favourite tail-jump (0x156e4)")
        XCTAssertEqual(session.indexOfUserAlbumCollectionAtPos(0), 0,
                       "the album tail-jump (0x1571c)")
        XCTAssertEqual(session.indexOfUserCollectionWithClass(
            MOSmartCollection.self, atPos: 5), 7,
                       "an unmet position answers the COUNT - the append position")
        let empty = SessionBase(documentUUID: "E", type: 0, context: nil)
        XCTAssertEqual(empty.indexOfUserCollectionWithClass(
            MOAlbumCollection.self, atPos: 0), 0,
                       "the empty list answers 0")
    }

    func testTheAwakeBuildsTheRootRowAndKeepsItAcrossRewakes() {
        let session = SessionBase(documentUUID: "ROOT", type: 0, context: nil)
        session.awakeFromInsertWithDocumentUUID("DOC-R", rootCollectionUUID: "ROOT-UUID")
        let root = session.sessionRootCollection
        XCTAssertNotNil(root, "the insert wake renders the root row build (0x13fd40)")
        XCTAssertEqual(root?.name, "root", "the row build stamps the @\"root\" name")
        XCTAssertEqual(root?.uuid, "ROOT-UUID",
                       "the forwarded rootCollectionUUID becomes the root's uuid")
        session.awakeFromInsert()
        XCTAssertTrue(session.sessionRootCollection === root,
                      "the re-wake keeps the constructed root")
        // The writers build the root on first touch (the root-row
        // invariant).
        let bare = SessionBase(documentUUID: "BARE", type: 0, context: nil)
        let built = bare.ensureSessionRoot()
        XCTAssertTrue(bare.sessionRootCollection === built)
        XCTAssertEqual(built.name, "root")
    }

    // MARK: - The addPaths family (milestone 75: 0x157e0..0x15f20)

    /// A real on-disk directory (the isDirectoryPath filter reads
    /// the file system, 0x1a6504).
    private func makeDirectory(_ name: String) throws -> String {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("m75-\(name)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: url, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: url)
        }
        return url.path
    }

    func testAddPathsToFavoritesFiltersAndInsertsTheFolderRows() throws {
        let session = SessionBase(documentUUID: "ADD-FAV", type: 0, context: nil)
        let directory = try makeDirectory("fav")
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("m75-file-\(UUID().uuidString)").path
        FileManager.default.createFile(atPath: file, contents: Data("x".utf8))
        addTeardownBlock {
            try? FileManager.default.removeItem(atPath: file)
        }

        // The empty list answers nil BEFORE the undo window (0x15bf0).
        XCTAssertNil(session.addPathsToFavorites([], at: -1, withSettings: nil))
        // The filter: the directory passes, the file and the
        // missing path drop out; a no-match run answers nil.
        XCTAssertNil(session.addPathsToFavorites(
            [file, "/missing/m75"], at: -1, withSettings: nil))

        let created = try XCTUnwrap(session.addPathsToFavorites(
            [directory, file, "/missing/m75"],
            at: -1, withSettings: ["name": "My Fav"]))
        XCTAssertEqual(created.count, 1,
                       "only the on-disk directory survives the filter")
        let row = try XCTUnwrap(created.first as? MOFolderCollection)
        XCTAssertEqual(row.folderPath, directory,
                       "the setValue:forKey:@\"folderPath\" store (0x5d3820)")
        XCTAssertEqual(row.name, "My Fav",
                       "the settings dictionary applies to the row")
        XCTAssertTrue(session.isFavorite(directory),
                      "the new row is findable through the favourite walk")
        XCTAssertTrue(session.arrangedUserFavouriteCollections.contains {
            $0 === row
        }, "the append landed in the root's children")
        XCTAssertTrue(session.libraryUserCollections.isEmpty)
        XCTAssertTrue(session.undoManager.isUndoRegistrationEnabled,
                       "the undo window closed (enableUndoRegistration 0x15bcc)")

        // The dedup gate: the already-favorited path drops out.
        XCTAssertNil(session.addPathsToFavorites(
            [directory], at: -1, withSettings: nil),
            "the @\"FolderCollection\" entity skips the favorited paths")
    }

    func testAddPathsToCachedFoldersBuildsTheTempRows() throws {
        let session = SessionBase(documentUUID: "ADD-CACHE", type: 0, context: nil)
        let directory = try makeDirectory("cached")
        let created = try XCTUnwrap(session.addPathsToCachedFolders(
            [directory], at: -1, withSettings: nil))
        let row = try XCTUnwrap(created.first as? MOTempFolderCollection)
        XCTAssertEqual(row.folderPath, directory)
        XCTAssertTrue(session.arrangedUserCachedFolderCollections.contains {
            $0 === row
        }, "the @\"TempFolderCollection\" literal rows join the cached walk")
        XCTAssertTrue(session.libraryUserCollections.isEmpty)
    }

    func testAddPathsToSessionFoldersInsertsUnderTheGivenParent() throws {
        let session = SessionBase(documentUUID: "ADD-SF", type: 0, context: nil)
        let root = session.ensureSessionRoot()
        let parent = MOSessionFolderCollection(uuid: "sf-parent", context: nil)
        root.children.append(parent)
        let directory = try makeDirectory("session-folder")

        let created = try XCTUnwrap(session.addPathsToSessionFolders(
            [directory], at: -1, withSettings: nil, withParent: parent))
        let row = try XCTUnwrap(created.first as? MOSessionFolderCollection)
        XCTAssertTrue(parent.children.contains { $0 === row },
                      "the row lands under the GIVEN parent, not the root")
        XCTAssertFalse(root.children.contains { $0 === row })
        XCTAssertTrue(session.isSessionFolderCollectionPath(directory),
                      "the recursive walk finds the new row")
        XCTAssertTrue(session.arrangedSessionFolderCollections.contains {
            $0 === row
        })

        // The dedup gate: the already-session-foldered path drops out.
        XCTAssertNil(session.addPathsToSessionFolders(
            [directory], at: -1, withSettings: nil, withParent: parent),
            "the @\"SessionFolderCollection\" entity skips the existing rows")
    }

    func testTheEngineIndexLawInsertsAtTheComputedPosition() throws {
        let session = SessionBase(documentUUID: "ADD-IDX", type: 0, context: nil)
        let existingPath = try makeDirectory("existing-fav")
        let existing = MOFolderCollection(uuid: "existing", context: nil)
        existing.folderPath = existingPath
        session.ensureSessionRoot().children.append(existing)
        let newPath = try makeDirectory("new-fav")

        // at: 0 - the insert index is
        // indexOfUserFavouriteCollectionAtPos(0): the FIRST exact
        // MOFolderCollection child's position - the new row lands
        // BEFORE the existing one (0x15ab4).
        let created = try XCTUnwrap(session.addPathsToFavorites(
            [newPath], at: 0, withSettings: nil))
        let newRow = try XCTUnwrap(created.first)
        XCTAssertEqual(
            session.arrangedUserFavouriteCollections.map { $0.uuid },
            [newRow.uuid, "existing"],
            "the computed insert index puts the new row first")
        // The position advances per inserted row (x25++ at 0x15ac8)
        // - a second at: 0 run after the dedup filter... use a fresh
        // path to observe the advance.
        let thirdPath = try makeDirectory("third-fav")
        let third = try XCTUnwrap(session.addPathsToFavorites(
            [thirdPath], at: 1, withSettings: nil))
        XCTAssertEqual(
            session.arrangedUserFavouriteCollections.map { $0.uuid },
            [newRow.uuid, third.first?.uuid, "existing"],
            "the position advanced - at: 1 lands after the first inserted row")
    }
}
