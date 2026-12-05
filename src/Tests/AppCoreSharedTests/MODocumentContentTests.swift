import XCTest
@testable import AppCoreShared

/// The measured MODocumentContent capture/import counter family
/// (0x140a18..0x1419bc): the raw-minus-one storage law, the lazy
/// defaults, the measured 0-vs-1 default difference between the int
/// and NSNumber surfaces, the preference delegation, and the
/// manual/reset laws that preserve the next capture number.
final class MODocumentContentTests: XCTestCase {

    override func setUpWithError() throws {
        for key in ["useImportCounterAsCaptureCounter",
                    "selectedRecipeName", "enabledRecipeNames"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    override func tearDown() {
        for key in ["useImportCounterAsCaptureCounter",
                    "selectedRecipeName", "enabledRecipeNames"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    // MARK: - The raw-minus-one storage law

    func testCaptureCounterRoundTripsOneBased() {
        let content = MODocumentContent(managedObjectContext: nil)
        XCTAssertFalse(content.captureCounterHasBeenSet,
                       "the raw attribute starts unset")
        content.setCaptureCounter(5)
        XCTAssertTrue(content.captureCounterHasBeenSet)
        XCTAssertEqual(content.captureCounter, 5,
                       "the displayed counter is the raw attribute + 1")
        XCTAssertEqual(content.captureCounterAsNSNumber, NSNumber(value: 5))

        content.setCaptureCounterAsNSNumber(nil)
        XCTAssertFalse(content.captureCounterHasBeenSet,
                       "a nil NSNumber clears the raw attribute")
    }

    func testSetCaptureCounterAsNSNumberStoresOneLess() {
        let content = MODocumentContent(managedObjectContext: nil)
        content.setCaptureCounterAsNSNumber(NSNumber(value: 8))
        XCTAssertEqual(content.captureCounter, 8)
        XCTAssertEqual(content.captureCounterAsNSNumber, NSNumber(value: 8))
    }

    func testTheMeasuredDefaultDifferenceBetweenTheTwoSurfaces() {
        // The int surface lazily initializes through
        // setCaptureCounter:(0): the displayed counter starts at 0.
        let intSurface = MODocumentContent(managedObjectContext: nil)
        XCTAssertEqual(intSurface.captureCounter, 0,
                       "the int lazy path leaves the counter at 0")

        // The NSNumber surface lazily initializes through
        // setCaptureCounterAsNSNumber:(@1): the displayed counter
        // starts at 1. The two measured defaults differ.
        let numberSurface = MODocumentContent(managedObjectContext: nil)
        XCTAssertEqual(numberSurface.captureCounterAsNSNumber, NSNumber(value: 1),
                       "the NSNumber lazy path starts the counter at 1")
        XCTAssertEqual(numberSurface.captureCounter, 1)
    }

    func testIncrementDefaultsToOneAndStoresAsIs() {
        let content = MODocumentContent(managedObjectContext: nil)
        XCTAssertFalse(content.captureCounterIncrementHasBeenSet)
        XCTAssertEqual(content.captureCounterIncrement, 1,
                       "the increment lazily initializes to 1")
        content.setCaptureCounterIncrement(3)
        XCTAssertEqual(content.captureCounterIncrement, 3,
                       "the increment stores without the counter offset")
        XCTAssertEqual(content.captureCounterIncrementAsNSNumber, NSNumber(value: 3))
        content.setCaptureCounterIncrementAsNSNumber(nil)
        XCTAssertFalse(content.captureCounterIncrementHasBeenSet)
    }

    // MARK: - The import counter family

    func testImportCounterMirrorsTheCaptureStorageLaw() {
        let content = MODocumentContent(managedObjectContext: nil)
        XCTAssertEqual(content.importCounter, 0)
        XCTAssertEqual(MODocumentContent(managedObjectContext: nil).importCounterAsNSNumber,
                       NSNumber(value: 1),
                       "the import NSNumber lazy path also starts at 1")
        content.setImportCounter(7)
        XCTAssertEqual(content.importCounter, 7)
        XCTAssertEqual(content.importCounterAsNSNumber, NSNumber(value: 7))
        content.setImportCounterAsNSNumber(nil)
        XCTAssertFalse(content.importCounterHasBeenSet)
    }

    // MARK: - The manual/reset laws

    func testResetCounterPositionsTheNextCaptureAtOne() {
        let content = MODocumentContent(managedObjectContext: nil)
        content.resetCounter()
        // setCaptureCounterManually:(1) with increment 1: the
        // displayed counter lands at 0, so the NEXT capture (counter
        // + increment) is numbered 1.
        XCTAssertEqual(content.captureCounter, 0)
        XCTAssertEqual(content.captureCounterIncrement, 1)

        // With a bigger increment the same reset law holds: the next
        // capture is still 1.
        let stepped = MODocumentContent(managedObjectContext: nil)
        stepped.setCaptureCounterIncrement(2)
        stepped.resetCounter()
        XCTAssertEqual(stepped.captureCounter, -1,
                       "1 minus the increment: the next capture is 1")
    }

    func testSetCaptureCounterManuallyPositionsTheNextCapture() {
        let content = MODocumentContent(managedObjectContext: nil)
        content.setCaptureCounterManually(3)
        XCTAssertEqual(content.captureCounter, 2,
                       "the requested number minus the increment of 1")
    }

    func testSetCaptureCounterIncrementManuallyPreservesTheNextCapture() {
        let content = MODocumentContent(managedObjectContext: nil)
        content.setCaptureCounterManually(3)
        XCTAssertEqual(content.captureCounter, 2)

        // Changing the increment to 5 adjusts the displayed counter
        // so the next capture stays at 3 (2 - 5 + 1).
        content.setCaptureCounterIncrementManually(NSNumber(value: 5))
        XCTAssertEqual(content.captureCounterIncrement, 5)
        XCTAssertEqual(content.captureCounter, -2,
                       "the counter absorbs the increment change")
    }

    func testResetImportCounterAndItsIncrementLaw() {
        let content = MODocumentContent(managedObjectContext: nil)
        content.resetImportCounter()
        // The import increment defaults to 0 (the dynamic CD scalar),
        // so resetting to 1 leaves the displayed import counter at 1.
        XCTAssertEqual(content.importCounterIncrement, 0)
        XCTAssertEqual(content.importCounter, 1)

        let adjusted = MODocumentContent(managedObjectContext: nil)
        adjusted.setImportCounterIncrementManually(NSNumber(value: 4))
        XCTAssertEqual(adjusted.importCounterIncrement, 4)
        XCTAssertEqual(adjusted.importCounter, -4,
                       "0 - 4 + 0: the next import stays at 0")
    }

    func testSetImportIncrementStoresTheInt16Truncation() {
        let content = MODocumentContent(managedObjectContext: nil)
        // sxth: the STORED increment truncates to int16 while the
        // counter adjustment uses the full value.
        content.setImportCounterIncrementManually(NSNumber(value: 0x10004))
        XCTAssertEqual(content.importCounterIncrement, 4,
                       "0x10004 truncated to int16 is 4")
        XCTAssertEqual(content.importCounter, -0x10004,
                       "the adjustment used the untruncated 0x10004")
    }

    // MARK: - The recipe family (setSelectedRecipeName: 0x140258,
    // enabledRecipeNames 0x140304, enableRecipeWithName: 0x140310,
    // disableRecipeWithName: 0x140450)

    func testSetSelectedRecipeNameMirrorsTheNewName() {
        let content = MODocumentContent(managedObjectContext: nil)
        XCTAssertNil(UserDefaults.standard.string(forKey: "selectedRecipeName"))

        content.setSelectedRecipeName("JPEG")
        XCTAssertEqual(content.selectedRecipeName, "JPEG")
        XCTAssertEqual(UserDefaults.standard.string(forKey: "selectedRecipeName"),
                       "JPEG",
                       "the new name mirrors into the defaults")

        content.setSelectedRecipeName("TIFF 16-bit")
        XCTAssertEqual(UserDefaults.standard.string(forKey: "selectedRecipeName"),
                       "TIFF 16-bit",
                       "the mirror follows every non-nil store")

        // A nil store leaves the mirror untouched (measured: the
        // defaults write only happens for a non-nil name).
        UserDefaults.standard.setValue("Originals", forKey: "selectedRecipeName")
        content.setSelectedRecipeName(nil)
        XCTAssertNil(content.selectedRecipeName)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "selectedRecipeName"),
                       "Originals",
                       "a nil store does not touch the mirror")
    }

    func testEnableRecipeWithNameIsIdempotentAndMirrors() {
        let content = MODocumentContent(managedObjectContext: nil)
        content.enableRecipeWithName("JPEG")
        XCTAssertEqual(content.enabledRecipeNames, ["JPEG"])
        XCTAssertEqual(
            UserDefaults.standard.stringArray(forKey: "enabledRecipeNames"),
            ["JPEG"],
            "the enabled names mirror into the defaults")

        // The already-enabled path returns before any write.
        UserDefaults.standard.removeObject(forKey: "enabledRecipeNames")
        content.enableRecipeWithName("JPEG")
        XCTAssertEqual(content.enabledRecipeNames, ["JPEG"],
                       "the enabled set does not duplicate")
        XCTAssertNil(
            UserDefaults.standard.stringArray(forKey: "enabledRecipeNames"),
            "the no-op path writes nothing")
    }

    func testDisableRecipeWithNameRemovesEveryMatch() {
        let content = MODocumentContent(managedObjectContext: nil)
        content.enableRecipeWithName("JPEG")
        content.enableRecipeWithName("TIFF 16-bit")
        XCTAssertEqual(content.enabledRecipeNames, ["JPEG", "TIFF 16-bit"])

        // The measured no-op guard keeps enable from duplicating, but
        // the disable walk deletes EVERY matching row - seed a
        // duplicate the way other writers could leave one.
        content.enabledRecipeNames.append("JPEG")
        XCTAssertEqual(content.enabledRecipeNames,
                       ["JPEG", "TIFF 16-bit", "JPEG"])

        content.disableRecipeWithName("JPEG")
        XCTAssertEqual(content.enabledRecipeNames, ["TIFF 16-bit"],
                       "every matching row goes")
        XCTAssertEqual(
            UserDefaults.standard.stringArray(forKey: "enabledRecipeNames"),
            ["TIFF 16-bit"])

        content.disableRecipeWithName("JPEG")
        XCTAssertEqual(content.enabledRecipeNames, ["TIFF 16-bit"],
                       "a missing name changes nothing")
    }

    // MARK: - The awake family (commonAwake 0x13fc44, awakeFromFetch
    // 0x13fcec, awakeFromInsert 0x13fd34,
    // awakeFromInsertWithDocumentUUID:rootCollectionUUID: 0x13fd40)

    func testAwakeFromInsertBuildsTheMeasuredRow() {
        let content = MODocumentContent(managedObjectContext: nil)
        content.awakeFromInsertWithDocumentUUID(
            "DOC-1", rootCollectionUUID: "ROOT-1")
        XCTAssertEqual(content.documentUUID, "DOC-1",
                       "the given document uuid lands")
        XCTAssertEqual(content.uuid, "DOC-1",
                       "the content's uuid IS the document uuid (0x13ff18)")
        XCTAssertEqual(content.rootCollection?.uuid, "ROOT-1",
                       "the root carries the given uuid")
        XCTAssertEqual(content.rootCollection?.name, "root",
                       "the root collection is named \"root\" (0x5e7bc0)")
        XCTAssertNotNil(content.dateCreated)
        XCTAssertEqual(content.dateCreated, content.dateModified,
                       "both stamps take the same now")

        // The save-notification registration commonAwake made.
        NotificationCenter.default.post(
            name: MODocumentContent.objectContextWillSave, object: nil)
        XCTAssertEqual(content.objectContextWillSaveCalls, 1,
                       "the will-save arrival records")
    }

    func testAwakeFromInsertGeneratesMissingIdentities() {
        let content = MODocumentContent(managedObjectContext: nil)
        content.awakeFromInsert()
        XCTAssertNotNil(content.documentUUID,
                       "a nil document uuid generates a UUIDString")
        XCTAssertNotEqual(content.documentUUID, "")
        XCTAssertNotEqual(content.rootCollection?.uuid, content.documentUUID)
        XCTAssertNil(MODocumentContent(managedObjectContext: nil).uuid,
                    "an untouched row has no uuid")
    }

    func testAwakeFromFetchRegistersTheSaveObserverLikeTheInsert() {
        let content = MODocumentContent(managedObjectContext: nil)
        content.awakeFromFetch()
        // The fetched row re-registers the will-save observer through
        // commonAwake - the super wake the port's BaseObject leaves
        // implicit.
        NotificationCenter.default.post(
            name: MODocumentContent.objectContextWillSave, object: nil)
        XCTAssertEqual(content.objectContextWillSaveCalls, 1,
                       "the commonAwake tail of the fetch wake registered the observer")
    }

    // MARK: - The import options/destinations stubs
    // (0x140994..0x140a14) and the includeSubfolderContents pair

    func testImportOptionsFamilyIsTheMeasuredStub() {
        let content = MODocumentContent(managedObjectContext: nil)
        // The int quadruples return 0 and nil.
        XCTAssertEqual(content.importCollectionOptions, 0)
        XCTAssertNil(content.importCollectionOptionsAsNSNumber)
        XCTAssertEqual(content.importDestinationBackupType, 0)
        XCTAssertNil(content.importDestinationBackupTypeAsNSNumber)
        XCTAssertEqual(content.importDestinationFolderType, 0)
        XCTAssertNil(content.importDestinationFolderTypeAsNSNumber)
        // The destination paths and tokens return nil.
        XCTAssertNil(content.importDestinationBackupCustomPath)
        XCTAssertNil(content.importDestinationCapturePath)
        XCTAssertNil(content.importDestinationCustomPath)
        XCTAssertNil(content.importDestinationSessionPath)
        XCTAssertNil(content.importDestinationSubfolderTokens)

        // Every setter is an empty body: writing leaves the getters
        // at the measured stub results.
        content.setImportCollectionOptions(7)
        content.setImportCollectionOptionsAsNSNumber(NSNumber(value: 7))
        content.setImportDestinationBackupType(3)
        content.setImportDestinationBackupTypeAsNSNumber(NSNumber(value: 3))
        content.setImportDestinationFolderType(2)
        content.setImportDestinationFolderTypeAsNSNumber(NSNumber(value: 2))
        content.setImportDestinationBackupCustomPath("/backup")
        content.setImportDestinationCapturePath("/capture")
        content.setImportDestinationCustomPath("/custom")
        content.setImportDestinationSessionPath("/session")
        content.setImportDestinationSubfolderTokens(["<date>"])
        XCTAssertEqual(content.importCollectionOptions, 0)
        XCTAssertNil(content.importDestinationBackupTypeAsNSNumber)
        XCTAssertNil(content.importDestinationBackupCustomPath)
        XCTAssertNil(content.importDestinationSubfolderTokens)
    }

    func testIncludeSubfolderContentsPairAndFolderAliases() {
        let content = MODocumentContent(managedObjectContext: nil)
        XCTAssertFalse(content.includeSubfolderContents,
                       "the ivar byte starts clear")
        content.includeSubfolderContents = true
        XCTAssertTrue(content.foldersIncludeSubfolderContents,
                       "the folders... alias reads the same ivar (0x140250)")
        content.foldersIncludeSubfolderContents = false
        XCTAssertFalse(content.includeSubfolderContents,
                       "the folders... alias writes the same ivar (0x140254)")
        content.foldersIncludeSubfolderContents = true
        XCTAssertTrue(content.includeSubfolderContents)
    }

    // MARK: - The preference delegation

    func testUseImportCounterDelegatesTheCaptureSurface() {
        let content = MODocumentContent(managedObjectContext: nil)
        content.setImportCounter(6)

        content.setUseImportCounterAsCaptureCounter(true)
        XCTAssertEqual(content.useImportCounterAsCaptureCounter, true)
        XCTAssertEqual(content.captureCounter, 6,
                       "the capture counter reads the import counter")

        content.setCaptureCounter(9)
        XCTAssertEqual(content.importCounter, 9,
                       "the capture write landed on the import counter")
        XCTAssertTrue(content.captureCounterHasBeenSet)

        content.setCaptureCounterIncrement(2)
        XCTAssertEqual(content.importCounterIncrement, 2)
        XCTAssertEqual(content.captureCounterIncrement, 2)

        content.setUseImportCounterAsCaptureCounter(false)
        XCTAssertFalse(content.captureCounterHasBeenSet,
                       "the capture-side raw attribute was never touched")
    }
}
