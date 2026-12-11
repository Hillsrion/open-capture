import XCTest
import SwiftUI
import DataCore
@testable import AppCoreShared
@testable import CaptureOneUI

final class LibraryToolViewTests: XCTestCase {
    @MainActor
    func testFolderRenameKeepsBrowserEditsAndRetargetsLiveObservation() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("browser-rename-\(UUID().uuidString)")
        let capture = root.appendingPathComponent("Capture")
        try FileManager.default.createDirectory(at: capture, withIntermediateDirectories: true)
        let commands = AppCommandCenter.shared
        let adjustments = AdjustmentToolController.shared
        defer {
            commands.session = nil
            commands.browser.dataSource = []
            commands.notice = nil
            adjustments.currentVariant = nil
            DataCoreManager.shared.closeDatabase()
            try? FileManager.default.removeItem(at: root)
        }
        try Data("fixture".utf8).write(to: capture.appendingPathComponent("selected.nef"))
        try DataCoreManager.shared.createDatabase(at: root.appendingPathComponent("Session.cosessiondb"), for: 0)
        let session = SessionBase(dictionary: try DataCoreManager.shared.reader().fetchSessionInfo(), context: nil)
        session.rootFolder = root.path
        try session.addUserFavourite(path: capture.path)
        commands.configure(session: session, recipeManager: OutputRecipeManager.shared, batchQueue: BatchQueue())
        let favorite = try XCTUnwrap(session.arrangedUserFavouriteCollections.first)
        commands.selectFavoriteFolder(favorite)
        let image = try XCTUnwrap(commands.browser.dataSource.first)
        let variant = try XCTUnwrap(image.primaryVariant)
        let layer = try XCTUnwrap(variant.layers.first)
        adjustments.currentVariant = variant
        adjustments.exposure = 2.75
        variant.mcVariant?.setObject(2.75, forKey: "ZEXPOSURE")
        let notification = expectation(forNotification: .COFolderPathsDidRelocate, object: session)
        let renamed = try commands.renameFolder(at: capture, to: "Shoot")
        wait(for: [notification], timeout: 1)
        XCTAssertTrue(commands.browser.dataSource.first === image)
        XCTAssertTrue(adjustments.currentVariant === variant)
        XCTAssertTrue(variant.layers.first === layer)
        XCTAssertEqual(image.path, renamed.appendingPathComponent("selected.nef").path)
        XCTAssertTrue(session.arrangedUserFavouriteCollections.first === favorite)
        XCTAssertEqual(favorite.folderPath, renamed.path)
        XCTAssertNil(commands.notice)
        let added = expectation(forNotification: .COFolderCollectionDidSync, object: nil) { _ in
            MainActor.assumeIsolated { commands.browser.dataSource.count == 2 }
        }
        try Data("fixture".utf8).write(to: renamed.appendingPathComponent("new.nef"))
        wait(for: [added], timeout: 5)
        XCTAssertTrue(adjustments.currentVariant === variant)
        XCTAssertTrue(variant.layers.first === layer)
        XCTAssertEqual((variant.mcVariant?.objectForKey("ZEXPOSURE") as? NSNumber)?.doubleValue, 2.75)
        XCTAssertEqual(favorite.itemCount, 2)
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchImageRows().count, 2)
        XCTAssertNil(commands.notice)
    }

    @MainActor
    func testFailedFolderRenameRestartsOldObservationWithoutReplacingSelection() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("browser-rename-failure-\(UUID().uuidString)")
        let capture = root.appendingPathComponent("Capture")
        try FileManager.default.createDirectory(at: capture, withIntermediateDirectories: true)
        let commands = AppCommandCenter.shared
        let adjustments = AdjustmentToolController.shared
        defer {
            commands.session = nil
            commands.browser.dataSource = []
            commands.notice = nil
            adjustments.currentVariant = nil
            DataCoreManager.shared.closeDatabase()
            try? FileManager.default.removeItem(at: root)
        }
        try Data("fixture".utf8).write(to: capture.appendingPathComponent("selected.nef"))
        try DataCoreManager.shared.createDatabase(at: root.appendingPathComponent("Session.cosessiondb"), for: 0)
        let session = SessionBase(dictionary: try DataCoreManager.shared.reader().fetchSessionInfo(), context: nil)
        session.rootFolder = root.path
        commands.configure(session: session, recipeManager: OutputRecipeManager.shared, batchQueue: BatchQueue())
        commands.selectFileSystemFolder(at: capture)
        let image = try XCTUnwrap(commands.browser.dataSource.first)
        let variant = try XCTUnwrap(image.primaryVariant)
        adjustments.currentVariant = variant
        try DataCoreManager.shared.execute(query: """
            CREATE TRIGGER reject_rename BEFORE UPDATE OF ZRELATIVEPATH ON ZPATHLOCATION
            BEGIN SELECT RAISE(ABORT, 'injected rename failure'); END;
            """)
        XCTAssertThrowsError(try commands.renameFolder(at: capture, to: "Shoot"))
        XCTAssertTrue(commands.browser.dataSource.first === image)
        XCTAssertTrue(adjustments.currentVariant === variant)
        XCTAssertEqual(image.path, capture.appendingPathComponent("selected.nef").path)
        try DataCoreManager.shared.execute(query: "DROP TRIGGER reject_rename;")
        let added = expectation(forNotification: .COFolderCollectionDidSync, object: nil) { _ in
            MainActor.assumeIsolated { commands.browser.dataSource.count == 2 }
        }
        try Data("fixture".utf8).write(to: capture.appendingPathComponent("new.nef"))
        wait(for: [added], timeout: 5)
        XCTAssertTrue(adjustments.currentVariant === variant)
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchImageRows().count, 2)
    }

    @MainActor
    func testSystemFolderNodesRetainIdentityWhileTheirSubtreePathsMove() {
        let node = FileSystemNode(path: "/photos/Capture")
        let child = FileSystemNode(path: "/photos/Capture/Nested")
        node.children = [child]
        let oldID = node.id
        let oldChildID = child.id
        node.relocateFolderPaths(FolderPathRelocation(source: URL(fileURLWithPath: node.path),
                                                    destination: URL(fileURLWithPath: "/photos/Shoot")))
        XCTAssertEqual(node.path, "/photos/Shoot")
        XCTAssertEqual(node.name, "Shoot")
        XCTAssertEqual(child.path, "/photos/Shoot/Nested")
        XCTAssertEqual(child.name, "Nested")
        XCTAssertEqual(node.id, oldID)
        XCTAssertEqual(child.id, oldChildID)
        XCTAssertTrue(node.children?.first === child)
    }

    @MainActor
    func testExpandedSystemFolderNodeKeepsMonitoringAfterDirectoryRename() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("node-rename-watch-\(UUID().uuidString)")
        let source = root.appendingPathComponent("Capture")
        let destination = root.appendingPathComponent("Shoot")
        try FileManager.default.createDirectory(at: source.appendingPathComponent("Existing"), withIntermediateDirectories: true)
        let node = FileSystemNode(path: source.path)
        defer {
            node.isExpanded = false
            try? FileManager.default.removeItem(at: root)
        }
        let loaded = expectation(description: "Initial directory scan")
        var initialReceived = false
        let initialSubscription = node.$children.sink { children in
            if !initialReceived, children?.contains(where: { $0.name == "Existing" }) == true {
                initialReceived = true
                loaded.fulfill()
            }
        }
        node.isExpanded = true
        wait(for: [loaded], timeout: 5)
        initialSubscription.cancel()
        let child = try XCTUnwrap(node.children?.first)
        try FileManager.default.moveItem(at: source, to: destination)
        node.relocateFolderPaths(FolderPathRelocation(source: source, destination: destination))
        let added = expectation(description: "Renamed directory remains observed")
        var addedReceived = false
        let subscription = node.$children.sink { children in
            if !addedReceived, children?.contains(where: { $0.name == "Added" }) == true {
                addedReceived = true
                added.fulfill()
            }
        }
        defer { subscription.cancel() }
        try FileManager.default.createDirectory(at: destination.appendingPathComponent("Added"), withIntermediateDirectories: false)
        wait(for: [added], timeout: 5)
        XCTAssertTrue(node.children?.contains { $0 === child } == true)
        XCTAssertEqual(child.path, destination.appendingPathComponent("Existing").path)
        XCTAssertTrue(node.isExpanded)
    }

    @MainActor
    func testFavoriteRowUsesLiveCountAndNameWithoutLosingEditingBindings() {
        let favorite = CollectionBase(uuid: "favorite", context: nil)
        favorite.name = "Capture"
        favorite.itemCount = 3
        var editedName = "Renamed"
        var commits = 0
        let row = FavoriteLibraryRow(
            favorite: favorite, icon: "folder", isSelected: true, isEditing: true,
            editedName: Binding(get: { editedName }, set: { editedName = $0 }),
            isTargeted: false, onCommitRename: { commits += 1 }
        )
        XCTAssertEqual(row.renderedRow.count, 3)
        XCTAssertEqual(row.renderedRow.title, "Capture")
        favorite.itemCount = 7
        favorite.name = "New Capture"
        XCTAssertEqual(row.renderedRow.count, 7)
        XCTAssertEqual(row.renderedRow.title, "New Capture")
        XCTAssertTrue(row.renderedRow.isSelected)
        XCTAssertTrue(row.renderedRow.isEditing)
        row.renderedRow.editedName = "Edited"
        XCTAssertEqual(editedName, "Edited")
        row.renderedRow.onCommitRename?()
        XCTAssertEqual(commits, 1)
        favorite.itemCount = 0
        XCTAssertEqual(row.renderedRow.count, 0)
    }

    @MainActor
    func testLibrarySortCommandKeepsBrowserSelectionAndReportsPersistenceFailures() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("library-sort-command-\(UUID().uuidString)")
        let database = root.appendingPathComponent("Catalog.cocatalogdb")
        let commands = AppCommandCenter.shared
        let adjustments = AdjustmentToolController.shared
        defer {
            commands.session = nil
            commands.browser.dataSource = []
            commands.notice = nil
            adjustments.currentVariant = nil
            DataCoreManager.shared.closeDatabase()
            try? FileManager.default.removeItem(at: root)
        }
        try DataCoreManager.shared.createDatabase(at: database, for: 1)
        let session = SessionBase(dictionary: try DataCoreManager.shared.reader().fetchSessionInfo(), context: nil)
        session.rootFolder = root.path
        let zulu = try session.addUserAlbum(name: "Zulu")
        let alpha = try session.addUserAlbum(name: "Alpha")
        commands.configure(session: session, recipeManager: OutputRecipeManager.shared, batchQueue: BatchQueue())
        let image = ImageBase(imageUUID: "image", path: root.appendingPathComponent("frame.nef").path, context: nil)
        let variant = VariantBase(variantUUID: "variant", image: image, context: nil)
        variant.mcVariant = MCVariant(dictionary: ["ZEXPOSURE": 1.25])
        image.variants = [variant]
        commands.browser.dataSource = [image]
        adjustments.currentVariant = variant
        commands.notice = nil
        commands.sortLibraryCollectionsByName()
        XCTAssertEqual(session.arrangedUserAlbumCollections.map(\.uuid), [alpha.uuid, zulu.uuid])
        XCTAssertTrue(session.arrangedUserAlbumCollections.first === alpha)
        XCTAssertTrue(commands.browser.dataSource.first === image)
        XCTAssertTrue(adjustments.currentVariant === variant)
        XCTAssertEqual(variant.mcVariant?.objectForKey("ZEXPOSURE") as? Double, 1.25)
        XCTAssertNil(commands.notice)

        try DataCoreManager.shared.writer().updateCollectionName(uuid: zulu.uuid, name: "0 First")
        zulu.name = "0 First"
        session.isDirty = false
        try DataCoreManager.shared.execute(query: """
            CREATE TRIGGER reject_sort BEFORE UPDATE OF ZCOLLECTIONINDEX ON ZCOLLECTION
            BEGIN SELECT RAISE(ABORT, 'injected sort failure'); END;
            """)
        commands.sortLibraryCollectionsByName()
        XCTAssertEqual(commands.notice?.title, "Sort Collections Failed")
        XCTAssertEqual(session.arrangedUserAlbumCollections.map(\.uuid), [alpha.uuid, zulu.uuid])
        XCTAssertTrue(adjustments.currentVariant === variant)
        XCTAssertFalse(session.isDirty)
    }

    @MainActor
    func testLiveFolderRefreshPreservesSelectionAndEditsThenStopsWhenLeavingFolder() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("browser-folder-watch-\(UUID().uuidString)")
        let capture = root.appendingPathComponent("Capture")
        try FileManager.default.createDirectory(at: capture, withIntermediateDirectories: true)
        let commands = AppCommandCenter.shared
        let adjustments = AdjustmentToolController.shared
        defer {
            commands.session = nil
            adjustments.currentVariant = nil
            DataCoreManager.shared.closeDatabase()
            commands.browser.dataSource = []
            commands.notice = nil
            try? FileManager.default.removeItem(at: root)
        }
        for name in ["first.nef", "selected.nef"] {
            try Data("fixture".utf8).write(to: capture.appendingPathComponent(name))
        }
        try DataCoreManager.shared.createDatabase(at: root.appendingPathComponent("Session.cosessiondb"), for: 0)
        let session = SessionBase(documentUUID: UUID().uuidString, type: 0, context: nil)
        session.rootFolder = root.path
        commands.configure(session: session, recipeManager: OutputRecipeManager.shared, batchQueue: BatchQueue())
        try session.addUserFavourite(path: capture.path)
        commands.refreshCollectionsFromDocument()
        let favorite = try XCTUnwrap(session.arrangedUserFavouriteCollections.first { $0.folderPath == capture.path })
        commands.selectSessionFolder(type: .capture)
        let selected = try XCTUnwrap(commands.browser.dataSource.last?.primaryVariant)
        let layer = try XCTUnwrap(selected.layers.first)
        adjustments.currentVariant = selected
        adjustments.exposure = 2.75
        selected.mcVariant?.setObject(2.75, forKey: "ZEXPOSURE")
        let added = expectation(forNotification: .COFolderCollectionDidSync, object: nil) { _ in
            MainActor.assumeIsolated { commands.browser.dataSource.count == 3 }
        }
        try Data("fixture".utf8).write(to: capture.appendingPathComponent("third.nef"))
        wait(for: [added], timeout: 5)
        XCTAssertTrue(adjustments.currentVariant === selected)
        XCTAssertTrue(adjustments.currentVariant?.layers.first === layer)
        XCTAssertEqual((selected.mcVariant?.objectForKey("ZEXPOSURE") as? NSNumber)?.doubleValue, 2.75)
        XCTAssertEqual(favorite.itemCount, 3)
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchImageRows().count, 3)
        XCTAssertNil(commands.notice)

        let removed = expectation(forNotification: .COFolderCollectionDidSync, object: nil) { _ in
            MainActor.assumeIsolated { commands.browser.dataSource.count == 2 }
        }
        try FileManager.default.removeItem(at: capture.appendingPathComponent("selected.nef"))
        wait(for: [removed], timeout: 5)
        XCTAssertFalse(commands.browser.dataSource.contains { $0.imageUUID == selected.image?.imageUUID })
        XCTAssertTrue(adjustments.currentVariant === commands.browser.dataSource.first?.primaryVariant)
        XCTAssertEqual(favorite.itemCount, 2)

        commands.selectAllDocumentImages()
        let ignored = expectation(forNotification: .COFolderCollectionDidSync, object: nil)
        ignored.isInverted = true
        try Data("fixture".utf8).write(to: capture.appendingPathComponent("not-browsed.nef"))
        wait(for: [ignored], timeout: 0.5)
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchImageRows().count, 3)
        XCTAssertEqual(commands.browser.dataSource.count, 3)
    }

    @MainActor
    func testSessionFolderDiscoveryCreatesDurableVariantsUsableByTrashActions() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("browser-discovery-\(UUID().uuidString)")
        let capture = root.appendingPathComponent("Capture")
        try FileManager.default.createDirectory(at: capture, withIntermediateDirectories: true)
        let commands = AppCommandCenter.shared
        defer {
            DataCoreManager.shared.closeDatabase()
            commands.browser.dataSource = []
            commands.session = nil
            commands.notice = nil
            try? FileManager.default.removeItem(at: root)
        }
        try Data("raw".utf8).write(to: capture.appendingPathComponent("discovered.nef"))
        try DataCoreManager.shared.createDatabase(at: root.appendingPathComponent("Session.cosessiondb"), for: 0)
        let session = SessionBase(documentUUID: UUID().uuidString, type: 0, context: nil)
        session.rootFolder = root.path
        commands.configure(session: session, recipeManager: OutputRecipeManager.shared, batchQueue: BatchQueue())
        commands.notice = nil
        commands.selectSessionFolder(type: .capture)
        let variant = try XCTUnwrap(commands.browser.dataSource.first?.primaryVariant)
        XCTAssertTrue(variant.hasLoadedPersistedLayers)
        XCTAssertEqual(commands.documentImageCount, 1)
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchImageRows().count, 1)

        commands.selectSessionFolder(type: .capture)
        XCTAssertEqual(commands.browser.dataSource.first?.primaryVariant?.variantUUID, variant.variantUUID)
        commands.moveToTrash(try XCTUnwrap(commands.browser.dataSource.first?.primaryVariant))
        XCTAssertNil(commands.notice)
        XCTAssertTrue(commands.browser.dataSource.isEmpty)
        XCTAssertEqual(commands.trashImageCount, 1)
        commands.selectSessionFolder(type: .trash)
        let trashed = try XCTUnwrap(commands.browser.dataSource.first?.primaryVariant)
        XCTAssertEqual(trashed.variantUUID, variant.variantUUID)
        XCTAssertTrue(trashed.isReadOnly)
        commands.restoreFromTrash(trashed)
        XCTAssertNil(commands.notice)
        XCTAssertEqual(commands.documentImageCount, 1)
        XCTAssertEqual(commands.trashImageCount, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: capture.appendingPathComponent("discovered.nef").path))
    }

    @MainActor
    func testFavoriteCountsReflectDiscoveredImagesAndPhysicalMoveWithoutReplacingCollections() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("favorite-discovery-\(UUID().uuidString)")
        let capture = root.appendingPathComponent("Capture")
        try FileManager.default.createDirectory(at: capture, withIntermediateDirectories: true)
        let commands = AppCommandCenter.shared
        defer {
            DataCoreManager.shared.closeDatabase()
            commands.browser.dataSource = []
            commands.session = nil
            commands.notice = nil
            try? FileManager.default.removeItem(at: root)
        }
        try Data("raw".utf8).write(to: capture.appendingPathComponent("frame.nef"))
        try DataCoreManager.shared.createDatabase(at: root.appendingPathComponent("Session.cosessiondb"), for: 0)
        let session = SessionBase(documentUUID: UUID().uuidString, type: 0, context: nil)
        session.rootFolder = root.path
        commands.configure(session: session, recipeManager: OutputRecipeManager.shared, batchQueue: BatchQueue())
        commands.selectSessionFolder(type: .capture)
        try session.addUserFavourite(path: capture.path)
        try session.addUserFavourite(path: root.appendingPathComponent("Selects").path)
        commands.refreshCollectionsFromDocument()
        let source = try XCTUnwrap(session.arrangedUserFavouriteCollections.first { $0.folderPath == capture.path })
        let target = try XCTUnwrap(session.arrangedUserFavouriteCollections.first { $0.folderPath == root.appendingPathComponent("Selects").path })
        XCTAssertEqual(source.itemCount, 1)
        XCTAssertEqual(target.itemCount, 0)
        let variant = try XCTUnwrap(commands.browser.dataSource.first?.primaryVariant)
        try SessionFolderManager.shared.moveToFavorite(variant: variant, favorite: target)
        commands.refreshBrowserAfterMove()
        XCTAssertEqual(source.itemCount, 0)
        XCTAssertEqual(target.itemCount, 1)
        XCTAssertTrue(session.arrangedUserFavouriteCollections.first { $0.uuid == source.uuid } === source)
        XCTAssertTrue(session.arrangedUserFavouriteCollections.first { $0.uuid == target.uuid } === target)
    }
    
    func testSessionBaseExposesCollections() {
        let context = ObjectContext()
        let session = SessionBase(documentUUID: "test-session", type: 0, context: context)
        
        XCTAssertNotNil(session.arrangedUserAlbumCollections)
        XCTAssertNotNil(session.arrangedUserCachedFolderCollections)
        XCTAssertNotNil(session.arrangedUserFavouriteCollections)
    }

    func testLibraryToolViewInitialization() {
        let context = ObjectContext()
        let session = SessionBase(documentUUID: "test-session", type: 0, context: context)
        
        // Add sample data to ensure it can consume that data - the
        // measured tree classes under the session root (the m74
        // computed arranged* laws).
        let root = MOCollection(uuid: "ui-root", context: context)
        session.sessionRootCollection = root
        let album = MOAlbumCollection(uuid: "album-1", context: context)
        album.name = "My Test Album"
        root.children.append(album)

        let smartAlbum = MOSmartCollection(uuid: "smart-1", context: context)
        smartAlbum.name = "5 Stars"
        root.children.append(smartAlbum)

        let cached = MOTempFolderCollection(uuid: "cached-1", context: context)
        cached.folderPath = "/Users/test/Pictures"
        root.children.append(cached)

        let favorite = MOFolderCollection(uuid: "favorite-1", context: context)
        favorite.name = "Favorite Project"
        root.children.append(favorite)
        
        let view = LibraryToolView(session: session)
        XCTAssertNotNil(view)
        
        // Since we cannot introspect the SwiftUI view reliably without ViewInspector,
        // we test that the underlying model state correctly holds the data that the UI will bind to.
        XCTAssertEqual(session.arrangedUserAlbumCollections.count, 2)
        XCTAssertEqual(session.arrangedUserCachedFolderCollections.count, 1)
        XCTAssertEqual(session.arrangedUserFavouriteCollections.count, 1)
    }

    @MainActor
    func testBrowserAppliesAdHocPredicateAlongsideSearchCriteria() {
        let previous = SearchManager.shared.criteria
        defer { SearchManager.shared.criteria = previous }
        SearchManager.shared.resetFilters()

        func image(_ uuid: String, name: String, rating: Int, tag: Int) -> ImageBase {
            let image = ImageBase(imageUUID: uuid, path: "/tmp/\(name)", context: nil)
            image.displayName = name
            let variant = VariantBase(variantUUID: "\(uuid)-variant", image: image, context: nil)
            variant.mcVariant = MCVariant(dictionary: ["ZRATING": rating, "ZCOLOR_TAG": tag])
            image.variants = [variant]
            return image
        }

        let browser = CImageBrowser()
        browser.dataSource = [
            image("one", name: "portrait.CR3", rating: 5, tag: 4),
            image("two", name: "landscape.CR3", rating: 3, tag: 1)
        ]
        let exactFive = COFilterPredicate(minRating: 5, maxRating: 5, colorTags: [4])
        let view = COImageBrowserView(browser: browser, predicate: .constant(exactFive),
                                     selectedVariant: .constant(nil))
        XCTAssertEqual(view.filteredItems.map(\.id), ["one-variant"])

        let textView = COImageBrowserView(
            browser: browser, predicate: .constant(COFilterPredicate(searchText: "land")),
            selectedVariant: .constant(nil)
        )
        XCTAssertEqual(textView.filteredItems.map(\.id), ["two-variant"])

        SearchManager.shared.criteria.minRating = 4
        XCTAssertTrue(textView.filteredItems.isEmpty)
    }

    @MainActor
    func testSmartAlbumShowsAndNavigatesMatchingVariantsOfTheSameOriginal() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let databaseURL = directory.appendingPathComponent("Variants.cocatalogdb")
        let manager = DataCoreManager.shared
        let commands = AppCommandCenter.shared
        let originalBrowser = commands.browser
        let originalSession = commands.session
        let controller = AdjustmentToolController.shared
        let originalSelection = controller.currentVariant
        let originalCriteria = SearchManager.shared.criteria
        let originalExportSelection = commands.selectedVariantsForExport
        defer {
            manager.closeDatabase()
            commands.browser = originalBrowser
            commands.session = originalSession
            controller.currentVariant = originalSelection
            commands.selectedVariantsForExport = originalExportSelection
            SearchManager.shared.criteria = originalCriteria
            try? FileManager.default.removeItem(at: directory)
        }
        SearchManager.shared.resetFilters()
        try manager.createDatabase(at: databaseURL, for: 1)
        let writer = manager.writer()
        let imageRow = try writer.registerImportedImage(uuid: "original", path: directory.appendingPathComponent("Portrait.jpg").path,
                                                        fileName: "Portrait.jpg", copyIntoCatalog: false)
        func addVariant(_ uuid: String, rating: Int, tag: Int) throws {
            try writer.createVariant(uuid: uuid, imagePK: imageRow)
            try writer.updateVariantMetadata(uuid: uuid, rating: rating, colorTag: tag)
        }
        try addVariant("primary", rating: 1, tag: 4)
        try addVariant("second", rating: 4, tag: 4)
        try addVariant("third", rating: 5, tag: 1)

        let session = SessionBase(documentUUID: "variant-browser", type: 1, context: ObjectContext())
        let album = try XCTUnwrap(try session.addUserAlbum(name: "Selected Variants", isSmart: true) as? MOSmartCollection)
        let criteria = SmartAlbumCriteria(groups: [.init(rules: [.init(field: .rating, comparison: .atLeast, value: "4")])])
        let xml = try XCTUnwrap(CaptureOneSmartCriteriaParser.xml(from: criteria))
        try writer.updateSmartAlbumCriteria(uuid: album.uuid, name: "Selected Variants", criteriaXML: xml)
        album.loadAlbumCriteria(xml: xml)
        commands.browser = CImageBrowser()
        commands.configure(session: session, recipeManager: OutputRecipeManager.shared, batchQueue: BatchQueue())
        commands.selectCollection(album)
        commands.refreshCollectionsFromDocument()

        let items = commands.browser.items
        XCTAssertEqual(album.itemCount, 2)
        XCTAssertEqual(commands.browser.dataSource.map(\.imageUUID), ["original"])
        XCTAssertEqual(commands.browser.dataSource.first?.primaryVariant?.variantUUID, "primary")
        XCTAssertEqual(items.map(\.id), ["second", "third"])
        XCTAssertEqual(items.map(\.variantNumber), [2, 3])
        XCTAssertEqual(try album.fetchVariants(), items.map(\.id))
        XCTAssertEqual(controller.currentVariant?.variantUUID, "second")
        commands.selectNextVariant()
        XCTAssertEqual(controller.currentVariant?.variantUUID, "third")
        commands.selectPreviousVariant()
        XCTAssertEqual(controller.currentVariant?.variantUUID, "second")

        let scoped = COImageBrowserView(browser: commands.browser, predicate: .constant(.init(colorTags: [1])),
                                        selectedVariant: .constant(nil))
        XCTAssertEqual(scoped.filteredItems.map(\.id), ["third"])
        let interactor = ImageBrowserInteractor()
        interactor.updateVariants(items.map(\.variant))
        XCTAssertEqual(interactor.selectItems(["primary", "second"])?.variantUUID, "second")
        XCTAssertEqual(interactor.selectedVariants, ["second"])
        let third = try XCTUnwrap(items.last?.variant)
        interactor.select(variant: third, isMultiSelect: false, isRangeSelect: true)
        XCTAssertEqual(interactor.actionVariants(for: third).map(\.variantUUID), ["second", "third"])

        commands.updateSelectedVariantsForExport(from: ["primary", "second", "third"])
        XCTAssertEqual(commands.selectedVariantsForExport.map(\.variantUUID), ["second", "third"])
        try XCTUnwrap(controller.currentVariant).rating = 2
        XCTAssertEqual(commands.browser.items.map(\.id), ["third"])
        XCTAssertEqual(controller.currentVariant?.variantUUID, "third")
        XCTAssertEqual(commands.selectedVariantsForExport.map(\.variantUUID), ["third"])
        XCTAssertEqual(album.itemCount, 1)

        commands.selectAllDocumentImages()
        XCTAssertEqual(commands.browser.items.map(\.id), ["primary"])
        XCTAssertFalse(commands.browser.content.showsVariants)
    }

    @MainActor
    func testOpenSmartAlbumRefreshesAfterPersistedRatingChange() throws {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sarah - Outdoor field studio.cosessiondb")
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("smart-refresh-\(UUID().uuidString).cosessiondb")
        try FileManager.default.copyItem(at: source, to: destination)
        defer {
            DataCoreManager.shared.closeDatabase()
            AppCommandCenter.shared.browser.dataSource = []
        }
        defer { try? FileManager.default.removeItem(at: destination) }
        try DataCoreManager.shared.openDatabase(at: destination)
        let context = ObjectContext()
        let info = try DataCoreManager.shared.reader().fetchSessionInfo()
        let session = SessionBase(dictionary: info, context: context)
        let images = try DatabaseImageLoader.loadImages(
            reader: DataCoreManager.shared.reader(), databaseURL: destination, context: context
        )
        try session.synchronizeCollections(images: images)
        let smart = try XCTUnwrap(session.arrangedUserAlbumCollections
            .first { $0.name == "Cinq étoiles" } as? MOSmartCollection)
        let commands = AppCommandCenter.shared
        commands.configure(session: session, recipeManager: OutputRecipeManager.shared,
                           batchQueue: BatchQueue())
        commands.selectCollection(smart)
        XCTAssertTrue(commands.browser.dataSource.isEmpty)

        let variant = try XCTUnwrap(images.first?.primaryVariant)
        let uuid = variant.variantUUID
        variant.rating = 5
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        XCTAssertEqual(smart.itemCount, 1)
        XCTAssertEqual(commands.browser.dataSource.count, 1)
        XCTAssertEqual(commands.browser.dataSource.first?.primaryVariant?.variantUUID, uuid)
        let storedMetadata = try DataCoreManager.shared.reader().fetchVariantMetadata(uuid: uuid)
        XCTAssertEqual(storedMetadata["ZBASIC_RATING"] as? Int, 5)

        variant.rating = 0
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        XCTAssertEqual(smart.itemCount, 0)
        XCTAssertTrue(commands.browser.dataSource.isEmpty)

        let colorSmart = try XCTUnwrap(try session.addUserCollection(
            name: "Green", type: 2
        ) as? MOSmartCollection)
        let green = COFilterPredicate(colorTags: [VariantBase.ColorTag.green.rawValue])
        let xml = try XCTUnwrap(CaptureOneSmartCriteriaParser.xml(from: green))
        try DataCoreManager.shared.writer().updateSmartAlbumCriteria(
            uuid: colorSmart.uuid, name: "Green", criteriaXML: xml
        )
        colorSmart.predicate = green
        commands.selectCollection(colorSmart)
        XCTAssertTrue(commands.browser.dataSource.isEmpty)
        variant.colorTag = .green
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        XCTAssertEqual(colorSmart.itemCount, 1)
        XCTAssertEqual(commands.browser.dataSource.first?.primaryVariant?.variantUUID, uuid)

        let grouped = SmartAlbumCriteria(groups: [.init(rules: [
            .init(field: .colorTag, value: "4"),
            .init(field: .rating, comparison: .atLeast, value: "4"),
        ])])
        let groupedXML = try XCTUnwrap(CaptureOneSmartCriteriaParser.xml(from: grouped))
        try DataCoreManager.shared.writer().updateSmartAlbumCriteria(
            uuid: colorSmart.uuid, name: "Green and rated", criteriaXML: groupedXML
        )
        colorSmart.loadAlbumCriteria(xml: groupedXML)
        commands.refreshCollectionsFromDocument()
        XCTAssertTrue(commands.browser.dataSource.isEmpty)
        variant.rating = 4
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        XCTAssertEqual(colorSmart.itemCount, 1)
        XCTAssertEqual(commands.browser.dataSource.first?.primaryVariant?.variantUUID, uuid)
    }

    @MainActor
    func testBrowserFolderAndCountsRefreshAfterSessionTrashMove() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("browser-trash-\(UUID().uuidString)", isDirectory: true)
        let capture = root.appendingPathComponent("Capture", isDirectory: true)
        try FileManager.default.createDirectory(at: capture, withIntermediateDirectories: true)
        defer {
            DataCoreManager.shared.closeDatabase()
            try? FileManager.default.removeItem(at: root)
        }
        let source = capture.appendingPathComponent("photo.nef")
        try "raw".write(to: source, atomically: true, encoding: .utf8)
        let databaseURL = root.appendingPathComponent("Session.cosessiondb")
        try DataCoreManager.shared.createDatabase(at: databaseURL, for: 0)
        let imagePK = try DataCoreManager.shared.writer().registerImportedImage(
            uuid: "browser-trash-image", path: source.path,
            fileName: source.lastPathComponent, copyIntoCatalog: false
        )
        try DataCoreManager.shared.writer().createVariant(uuid: "browser-trash-variant", imagePK: imagePK)
        let session = SessionBase(dictionary: try DataCoreManager.shared.reader().fetchSessionInfo(),
                                  context: ObjectContext())
        session.rootFolder = root.path
        let commands = AppCommandCenter.shared
        commands.configure(session: session, recipeManager: OutputRecipeManager.shared,
                           batchQueue: BatchQueue())
        commands.selectSessionFolder(type: .capture)
        XCTAssertEqual(commands.browser.dataSource.map(\.imageUUID), ["browser-trash-image"])
        let variant = try XCTUnwrap(commands.browser.dataSource.first?.primaryVariant)

        try SessionFolderManager.shared.move(variant: variant, to: .trash, in: session)
        commands.refreshBrowserAfterMove()
        XCTAssertTrue(commands.browser.dataSource.isEmpty)
        XCTAssertEqual(commands.documentImageCount, 0)
        XCTAssertEqual(commands.trashImageCount, 1)
        commands.selectSessionFolder(type: .trash)
        XCTAssertEqual(commands.browser.dataSource.map(\.imageUUID), ["browser-trash-image"])
    }

    @MainActor
    func testBrowserTrashRestoreAndPermanentDeleteActionsRefreshCounts() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("browser-delete-\(UUID().uuidString)", isDirectory: true)
        let capture = root.appendingPathComponent("Capture", isDirectory: true)
        try FileManager.default.createDirectory(at: capture, withIntermediateDirectories: true)
        defer {
            DataCoreManager.shared.closeDatabase()
            AppCommandCenter.shared.browser.dataSource = []
            AppCommandCenter.shared.session = nil
            try? FileManager.default.removeItem(at: root)
        }
        let source = capture.appendingPathComponent("photo.nef")
        try "raw".write(to: source, atomically: true, encoding: .utf8)
        try DataCoreManager.shared.createDatabase(at: root.appendingPathComponent("Session.cosessiondb"), for: 0)
        let imageID = try DataCoreManager.shared.writer().registerImportedImage(
            uuid: "browser-delete-image", path: source.path,
            fileName: source.lastPathComponent, copyIntoCatalog: false
        )
        try DataCoreManager.shared.writer().createVariant(uuid: "browser-delete-variant", imagePK: imageID)
        let session = SessionBase(dictionary: try DataCoreManager.shared.reader().fetchSessionInfo(),
                                  context: ObjectContext())
        session.rootFolder = root.path
        let commands = AppCommandCenter.shared
        commands.configure(session: session, recipeManager: OutputRecipeManager.shared,
                           batchQueue: BatchQueue())
        commands.notice = nil
        commands.selectSessionFolder(type: .capture)

        let first = try XCTUnwrap(commands.browser.dataSource.first?.primaryVariant)
        commands.moveToTrash(first)
        XCTAssertNil(commands.notice)
        XCTAssertEqual(commands.documentImageCount, 0)
        XCTAssertEqual(commands.trashImageCount, 1)
        commands.selectSessionFolder(type: .trash)
        let trashed = try XCTUnwrap(commands.browser.dataSource.first?.primaryVariant)
        commands.restoreFromTrash(trashed)
        XCTAssertNil(commands.notice)
        XCTAssertEqual(commands.documentImageCount, 1)
        XCTAssertEqual(commands.trashImageCount, 0)

        commands.selectSessionFolder(type: .capture)
        let restored = try XCTUnwrap(commands.browser.dataSource.first?.primaryVariant)
        commands.moveToTrash(restored)
        commands.selectSessionFolder(type: .trash)
        let toDelete = try XCTUnwrap(commands.browser.dataSource.first?.primaryVariant)
        let trashedPath = try XCTUnwrap(toDelete.image?.path)
        commands.deletePermanently(toDelete)
        XCTAssertNil(commands.notice)
        XCTAssertEqual(commands.documentImageCount, 0)
        XCTAssertEqual(commands.trashImageCount, 0)
        XCTAssertTrue(commands.browser.dataSource.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: trashedPath))
        XCTAssertTrue(try DataCoreManager.shared.reader().fetchImageRows().isEmpty)
    }
}
