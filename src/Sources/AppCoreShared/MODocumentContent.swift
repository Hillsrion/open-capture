import Foundation

/// The measured MODocumentContent capture/import counter family
/// (AppCoreShared 0x140a18..0x1419bc): the per-document naming
/// counters behind the tethered-capture and import counters. The
/// original stores each counter as its DISPLAYED value minus one
/// through dynamic Core Data accessors - the int getter returns raw
/// + 1 (0x140b20) and both int setters store value - 1
/// (setCaptureCounter: 0x140cb4, setImportCounter: 0x141040, and the
/// AsNumber variants 0x140d34/0x141164 via numberWithInt:intValue-1)
/// - and reports unset state through ...HasBeenSet flags. The
/// increments are stored as-is (the AsNumber getters 0x140ec4 carry
/// no offset). The public capture surface delegates to the import
/// counter while the "useImportCounterAsCaptureCounter" preference is
/// on. The port keeps the raw values as optionals (nil = the
/// has-been-set flag reports NO); the Core Data store is the
/// documented substitution.
public final class MODocumentContent: BaseObject {

    /// The raw attributes. nil = unset (...HasBeenSet == NO).
    private var rawCaptureCounter: Int?
    private var rawCaptureCounterIncrement: Int?
    private var rawImportCounter: Int?
    private var rawImportCounterIncrement: Int?

    // MARK: - useImportCounterAsCaptureCounter

    /// Measured -[MODocumentContent useImportCounterAsCaptureCounter]
    /// (0x140a18): the "useImportCounterAsCaptureCounter" user
    /// preference - [[NSUserDefaults standardUserDefaults]
    /// boolForKey:@"useImportCounterAsCaptureCounter"] (CFString
    /// 0x5e7c60).
    public var useImportCounterAsCaptureCounter: Bool {
        UserDefaults.standard.bool(forKey: "useImportCounterAsCaptureCounter")
    }

    /// Measured setUseImportCounterAsCaptureCounter: (0x140a64): a
    /// no-op when the preference already holds the value; otherwise a
    /// nested KVO bracket - willChangeValueForKey:@"captureCounter"
    /// (CFString 0x5db6e0), willChangeValueForKey:
    /// @"captureCounterIncrement" (0x5db6a0), the preference write,
    /// then the didChange pair in reverse order.
    public func setUseImportCounterAsCaptureCounter(_ value: Bool) {
        guard useImportCounterAsCaptureCounter != value else { return }
        willChangeValue(forKey: "captureCounter")
        willChangeValue(forKey: "captureCounterIncrement")
        UserDefaults.standard.set(value, forKey: "useImportCounterAsCaptureCounter")
        didChangeValue(forKey: "captureCounterIncrement")
        didChangeValue(forKey: "captureCounter")
    }

    // MARK: - The capture counter

    /// Measured captureCounter (0x140b20): the import counter while
    /// the preference is on; otherwise the raw attribute + 1, lazily
    /// initialized through setCaptureCounter:(0) when unset.
    public var captureCounter: Int {
        if useImportCounterAsCaptureCounter { return importCounter }
        if !captureCounterHasBeenSet { setCaptureCounter(0) }
        return (rawCaptureCounter ?? 0) + 1
    }

    /// Measured setCaptureCounter: (0x140cb4): a KVO bracket on
    /// @"captureCounter"; the write delegates to setImportCounter:
    /// while the preference is on, otherwise stores value - 1.
    public func setCaptureCounter(_ value: Int) {
        willChangeValue(forKey: "captureCounter")
        if useImportCounterAsCaptureCounter {
            setImportCounter(value)
        } else {
            rawCaptureCounter = value - 1
        }
        didChangeValue(forKey: "captureCounter")
    }

    /// Measured captureCounterHasBeenSet (0x140b98): the import flag
    /// while the preference is on, otherwise the raw attribute's
    /// set state (the dynamic Core Data BOOL accessor).
    public var captureCounterHasBeenSet: Bool {
        if useImportCounterAsCaptureCounter { return importCounterHasBeenSet }
        return rawCaptureCounter != nil
    }

    /// Measured captureCounterAsNSNumber (0x140bf4): lazily
    /// initializes through setCaptureCounterAsNSNumber:(@1) - the
    /// NSConstantIntegerNumber at 0x6039c8 - when unset (NOTE the
    /// measured default difference: the NSNumber surface starts at
    /// 1 while the int surface's lazy setCaptureCounter:(0) leaves it
    /// at 0); the import number while the preference is on; otherwise
    /// numberWithInt(raw + 1).
    public var captureCounterAsNSNumber: NSNumber {
        if !captureCounterHasBeenSet {
            setCaptureCounterAsNSNumber(NSNumber(value: 1))
        }
        if useImportCounterAsCaptureCounter { return importCounterAsNSNumber }
        return NSNumber(value: (rawCaptureCounter ?? 0) + 1)
    }

    /// Measured setCaptureCounterAsNSNumber: (0x140d34): delegates to
    /// setImportCounterAsNSNumber: while the preference is on; a nil
    /// clears the raw attribute; otherwise stores intValue - 1.
    public func setCaptureCounterAsNSNumber(_ value: NSNumber?) {
        if useImportCounterAsCaptureCounter {
            setImportCounterAsNSNumber(value)
            return
        }
        rawCaptureCounter = value.map { $0.intValue - 1 }
    }

    // MARK: - The capture counter increment

    /// Measured captureCounterIncrement (0x140de8): the import
    /// increment while the preference is on; otherwise the raw
    /// attribute, lazily initialized to 1 when unset.
    public var captureCounterIncrement: Int {
        if !captureCounterIncrementHasBeenSet { setCaptureCounterIncrement(1) }
        if useImportCounterAsCaptureCounter { return importCounterIncrement }
        return rawCaptureCounterIncrement ?? 0
    }

    /// Measured setCaptureCounterIncrement: (0x140f34): a KVO bracket
    /// on @"captureCounterIncrement"; the write delegates to
    /// setImportCounterIncrement: while the preference is on,
    /// otherwise stores the value as-is (no offset).
    public func setCaptureCounterIncrement(_ value: Int) {
        willChangeValue(forKey: "captureCounterIncrement")
        if useImportCounterAsCaptureCounter {
            setImportCounterIncrement(value)
        } else {
            rawCaptureCounterIncrement = value
        }
        didChangeValue(forKey: "captureCounterIncrement")
    }

    /// Measured captureCounterIncrementHasBeenSet (0x140e5c): the
    /// import flag while the preference is on, otherwise the raw
    /// attribute's set state.
    public var captureCounterIncrementHasBeenSet: Bool {
        if useImportCounterAsCaptureCounter { return importCounterIncrementHasBeenSet }
        return rawCaptureCounterIncrement != nil
    }

    /// Measured captureCounterIncrementAsNSNumber (0x140ec4): the
    /// import number while the preference is on; otherwise the raw
    /// attribute as-is (no offset, no lazy initialization).
    public var captureCounterIncrementAsNSNumber: NSNumber {
        if useImportCounterAsCaptureCounter { return importCounterIncrementAsNSNumber }
        return NSNumber(value: rawCaptureCounterIncrement ?? 0)
    }

    /// Measured setCaptureCounterIncrementAsNSNumber: (0x140fb4):
    /// delegates to setImportCounterIncrementAsNSNumber: while the
    /// preference is on; a nil clears the raw attribute; otherwise
    /// stores the value as-is.
    public func setCaptureCounterIncrementAsNSNumber(_ value: NSNumber?) {
        if useImportCounterAsCaptureCounter {
            setImportCounterIncrementAsNSNumber(value)
            return
        }
        rawCaptureCounterIncrement = value.map { $0.intValue }
    }

    // MARK: - The import counter

    /// Measured importCounter (0x141078): the raw attribute + 1,
    /// lazily initialized through setImportCounter:(0) when unset.
    public var importCounter: Int {
        if !importCounterHasBeenSet { setImportCounter(0) }
        return (rawImportCounter ?? 0) + 1
    }

    /// Measured setImportCounter: (0x141040): stores value - 1 (no
    /// KVO bracket on the import side).
    public func setImportCounter(_ value: Int) {
        rawImportCounter = value - 1
    }

    /// Measured importCounterHasBeenSet (0x1410d0's dynamic accessor):
    /// the raw attribute's set state.
    public var importCounterHasBeenSet: Bool {
        rawImportCounter != nil
    }

    /// Measured importCounterAsNSNumber (0x1410d0): lazily
    /// initializes through setImportCounterAsNSNumber:(@1) when
    /// unset; otherwise numberWithInt(raw + 1).
    public var importCounterAsNSNumber: NSNumber {
        if !importCounterHasBeenSet {
            setImportCounterAsNSNumber(NSNumber(value: 1))
        }
        return NSNumber(value: (rawImportCounter ?? 0) + 1)
    }

    /// Measured setImportCounterAsNSNumber: (0x141164): a nil clears
    /// the raw attribute; otherwise stores intValue - 1.
    public func setImportCounterAsNSNumber(_ value: NSNumber?) {
        rawImportCounter = value.map { $0.intValue - 1 }
    }

    /// The dynamic Core Data accessors behind the import increment
    /// (no explicit implementation in the binary - the capture-side
    /// setters 0x140f34/0x140fb4 delegate into them): the port keeps
    /// the raw attribute with the CD scalar default 0 for unset
    /// reads.
    public var importCounterIncrement: Int {
        rawImportCounterIncrement ?? 0
    }

    public func setImportCounterIncrement(_ value: Int) {
        rawImportCounterIncrement = value
    }

    public var importCounterIncrementHasBeenSet: Bool {
        rawImportCounterIncrement != nil
    }

    public var importCounterIncrementAsNSNumber: NSNumber {
        NSNumber(value: importCounterIncrement)
    }

    public func setImportCounterIncrementAsNSNumber(_ value: NSNumber?) {
        rawImportCounterIncrement = value.map { $0.intValue }
    }

    // MARK: - The awake family (0x13fc44..0x13ff18)

    /// The "ObjectContextWillSaveNotification" name (CFString
    /// 0x5d4940 via the slot at 0x5b9098) commonAwake registers for
    /// (0x13fc44: [NSNotificationCenter defaultCenter]
    /// addObserver:self selector:@selector
    /// (_objectContextWillSaveNotification:) name:... object:<the
    /// context>).
    public static let objectContextWillSave =
        Notification.Name("ObjectContextWillSaveNotification")

    /// The measured document uuid surface: -[MODocumentContent uuid]
    /// (0x13ff18) is a tail call to documentUUID - the content row's
    /// uuid IS the document's.
    public var documentUUID: String?
    public var uuid: String? { documentUUID }

    /// The measured dateCreated/dateModified stamps
    /// (awakeFromInsertWithDocumentUUID:rootCollectionUUID: sets both
    /// through setDateCreated:/setDateModified: with
    /// [NSDate dateWithTimeIntervalSinceNow:0], 0x13fe60..0x13fe84).
    public var dateCreated: Date?
    public var dateModified: Date?

    /// The recorded _objectContextWillSaveNotification: demand
    /// (0x13ff1c): the save handler checks the row's isAlive and then
    /// walks the root collection through two stack blocks (the
    /// save-time pipeline; the port has no save context, so the
    /// handler records the arrival - consistent with the recorded
    /// preSaveOnObjectContext:error: pass-through).
    public internal(set) var objectContextWillSaveCalls = 0

    private var willSaveObserver: NSObjectProtocol?

    /// The measured rootCollection: awakeFromInsertWithDocumentUUID:
    /// inserts an MOProjectCollection row (classref 0x669da8) through
    /// the context and stores it via setRootCollection:; the row is
    /// named @"root" (CFString 0x5e7bc0) and carries the
    /// rootCollectionUUID when given. The port substitutes an
    /// MOCatalogFolderCollection (the port's root-collection class;
    /// the port's uuid field is non-optional, so a nil
    /// rootCollectionUUID initializes with a fresh uuid where the
    /// original leaves the row's uuid unset).
    public private(set) var rootCollection: MOCatalogFolderCollection?

    /// Measured awakeFromInsertWithDocumentUUID:rootCollectionUUID:
    /// (0x13fd40): the super call (selref 0x6579c0) first, then the
    /// root collection insert + setRootCollection:, the name @"root",
    /// the root's uuid when given, both dates stamped with now, the
    /// documentUUID (the argument, or a generated [[NSUUID UUID]
    /// UUIDString] when nil), and commonAwake. awakeFromInsert
    /// (0x13fd34) is the nil/nil tail call.
    public func awakeFromInsertWithDocumentUUID(
        _ documentUUID: String?, rootCollectionUUID: String?
    ) {
        let root = MOCatalogFolderCollection(
            uuid: rootCollectionUUID ?? UUID().uuidString,
            context: managedObjectContext)
        rootCollection = root
        root.name = "root"
        let now = Date()
        dateCreated = now
        dateModified = now
        self.documentUUID = documentUUID ?? UUID().uuidString
        commonAwake()
    }

    /// Measured awakeFromInsert (0x13fd34):
    /// awakeFromInsertWithDocumentUUID:nil rootCollectionUUID:nil.
    public func awakeFromInsert() {
        awakeFromInsertWithDocumentUUID(nil, rootCollectionUUID: nil)
    }

    /// Measured commonAwake (0x13fc44): the center registers self for
    /// the ObjectContextWillSaveNotification (name via the slot
    /// 0x5b9098) with the selector _objectContextWillSaveNotification:
    /// (selref 0x6553f8) and the context as the object. The port has
    /// no context-issued notification - the observer takes any poster
    /// (documented substitution) and records the arrival.
    public func commonAwake() {
        willSaveObserver = NotificationCenter.default.addObserver(
            forName: MODocumentContent.objectContextWillSave,
            object: nil, queue: nil
        ) { [weak self] _ in
                self?.objectContextWillSave()
            }
    }

    /// Measured -[MODocumentContent awakeFromFetch] (0x13fcec): the
    /// [super awakeFromFetch] (the NSManagedObject wake - the
    /// msgSendSuper over the classref 0x66af38/selref 0x6579b0)
    /// then [self commonAwake] - the fetched row re-registers the
    /// save observer like the inserted one. The port's BaseObject
    /// has no super wake machinery - the commonAwake tail renders.
    public func awakeFromFetch() {
        commonAwake()
    }

    /// The recorded save-notification arrival.
    public func objectContextWillSave() {
        objectContextWillSaveCalls += 1
    }

    deinit {
        if let willSaveObserver {
            NotificationCenter.default.removeObserver(willSaveObserver)
        }
    }

    // MARK: - The recipe family

    /// The EnabledOutputRecipe rows' names. The original keeps a
    /// to-many enabledRecipes relationship of EnabledOutputRecipe
    /// entity rows and derives the names through
    /// valueForKeyPath:@"enabledRecipes.name" (0x140304; the KVC path
    /// CFString 0x5e7c00). The port keeps the names as the
    /// documented substitution for the rows.
    public internal(set) var enabledRecipeNames: [String] = []

    /// The selected recipe name the super store keeps (the original's
    /// dynamic Core Data accessor, selref 0x661e90).
    private var rawSelectedRecipeName: String?

    /// Measured -[MODocumentContent setSelectedRecipeName:]
    /// (0x140258): the store rides the super accessor, then the NEW
    /// name - read back after the store - mirrors into the user
    /// defaults under "selectedRecipeName" (CFString 0x5e7be0), and
    /// only when non-nil: a nil store leaves the mirror untouched.
    public var selectedRecipeName: String? {
        rawSelectedRecipeName
    }

    public func setSelectedRecipeName(_ name: String?) {
        willChangeValue(forKey: "selectedRecipeName")
        rawSelectedRecipeName = name
        didChangeValue(forKey: "selectedRecipeName")
        if let name {
            UserDefaults.standard.setValue(name, forKey: "selectedRecipeName")
        }
    }

    /// Measured enableRecipeWithName: (0x140310): a no-op when the
    /// name is already enabled ([[self enabledRecipeNames]
    /// containsObject:] returns early, before any write); otherwise
    /// an EnabledOutputRecipe row is inserted
    /// (insertNewObjectForEntityNamed: with the entity name
    /// CFString 0x5dbcc0), given the name (setValue:forKey:@"name",
    /// key CFString 0x5d1f40) and added to the enabledRecipes
    /// to-many; the enabled names then mirror into the user defaults
    /// under "enabledRecipeNames" (CFString 0x5e7c20). The port
    /// appends the name as the row substitution.
    public func enableRecipeWithName(_ name: String) {
        guard !enabledRecipeNames.contains(name) else { return }
        enabledRecipeNames.append(name)
        UserDefaults.standard.setValue(
            enabledRecipeNames, forKey: "enabledRecipeNames")
    }

    /// Measured disableRecipeWithName: (0x140450): walks a SNAPSHOT
    /// of the enabledRecipes to-many (arrayWithArray: - the mutation
    /// happens while enumerating a copy) and removes EVERY row whose
    /// name matches, deleting each row from the context
    /// (deleteObject:); the enabled names then mirror into the user
    /// defaults under "enabledRecipeNames". No KVO brackets on this
    /// surface.
    public func disableRecipeWithName(_ name: String) {
        enabledRecipeNames.removeAll { $0 == name }
        UserDefaults.standard.setValue(
            enabledRecipeNames, forKey: "enabledRecipeNames")
    }

    // MARK: - The manual/reset surface

    /// Measured resetCounter (0x1418cc): setCaptureCounterManually:(1)
    /// - with the default increment 1 the displayed counter lands at
    /// 0, so the NEXT capture is numbered 1.
    public func resetCounter() {
        setCaptureCounterManually(1)
    }

    /// Measured setCaptureCounterManually: (0x1418d4):
    /// setCaptureCounter:(value - captureCounterIncrement) - the
    /// displayed counter moves to value minus the increment so the
    /// next capture (counter + increment) lands on the requested
    /// number.
    public func setCaptureCounterManually(_ value: Int) {
        setCaptureCounter(value - captureCounterIncrement)
    }

    /// Measured resetImportCounter (0x141938):
    /// setImportCounterManually:(@1) - the NSConstantIntegerNumber at
    /// 0x6039c8.
    public func resetImportCounter() {
        setImportCounterManually(NSNumber(value: 1))
    }

    /// Measured setImportCounterManually: (0x141900):
    /// setImportCounter:([value intValue] - importCounterIncrement).
    public func setImportCounterManually(_ value: NSNumber) {
        setImportCounter(value.intValue - importCounterIncrement)
    }

    /// Measured setImportCounterIncrementManually: (0x141944): stores
    /// the new increment truncated to int16 (sxth) through
    /// setImportCounterIncrement:, then adjusts the counter by the
    /// UNtruncated value to preserve the next capture number:
    /// setImportCounter:(counter - [value intValue] + oldIncrement).
    public func setImportCounterIncrementManually(_ value: NSNumber) {
        let oldIncrement = importCounterIncrement
        setImportCounterIncrement(Int(Int16(truncatingIfNeeded: value.intValue)))
        setImportCounter(importCounter - value.intValue + oldIncrement)
    }

    /// Measured setCaptureCounterIncrementManually: (0x1419bc): the
    /// capture-side twin of setImportCounterIncrementManually: -
    /// stores the int16-truncated increment through
    /// setCaptureCounterIncrement:, then adjusts the capture counter
    /// by the untruncated value.
    public func setCaptureCounterIncrementManually(_ value: NSNumber) {
        let oldIncrement = captureCounterIncrement
        setCaptureCounterIncrement(Int(Int16(truncatingIfNeeded: value.intValue)))
        setCaptureCounter(captureCounter - value.intValue + oldIncrement)
    }

    // MARK: - The import options/destinations stubs
    // (0x140994..0x140a14)

    /// Measured -[MODocumentContent importCollectionOptions] /
    /// importCollectionOptionsAsNSNumber / setImportCollectionOptions: /
    /// setImportCollectionOptionsAsNSNumber: (0x140994, 0x14099c,
    /// 0x1409a4, 0x1409a8): the whole import options/destinations
    /// surface is STUBBED in the original binary - the int getter
    /// returns 0, the AsNSNumber getter returns nil, and both
    /// setters are empty bodies. The import dialog's settings never
    /// round-trip through MODocumentContent in 16.7; the port models
    /// the same dead surface. The argument types (Int / NSNumber /
    /// String) are the documented substitution - the original stubs
    /// ignore their arguments, so only the return laws are
    /// observable.
    public var importCollectionOptions: Int { 0 }

    public var importCollectionOptionsAsNSNumber: NSNumber? { nil }

    public func setImportCollectionOptions(_ value: Int) {}

    public func setImportCollectionOptionsAsNSNumber(_ value: NSNumber?) {}

    /// Measured importDestinationBackupType family
    /// (0x1409ac..0x1409c0): the same stub quadruple as
    /// importCollectionOptions - int 0, nil, empty setters.
    public var importDestinationBackupType: Int { 0 }

    public var importDestinationBackupTypeAsNSNumber: NSNumber? { nil }

    public func setImportDestinationBackupType(_ value: Int) {}

    public func setImportDestinationBackupTypeAsNSNumber(_ value: NSNumber?) {}

    /// Measured importDestinationFolderType family
    /// (0x1409c4..0x1409d8): the same stub quadruple.
    public var importDestinationFolderType: Int { 0 }

    public var importDestinationFolderTypeAsNSNumber: NSNumber? { nil }

    public func setImportDestinationFolderType(_ value: Int) {}

    public func setImportDestinationFolderTypeAsNSNumber(_ value: NSNumber?) {}

    /// Measured importDestinationBackupCustomPath pair (0x1409dc,
    /// 0x1409e4): nil getter, empty setter.
    public var importDestinationBackupCustomPath: String? { nil }

    public func setImportDestinationBackupCustomPath(_ value: String?) {}

    /// Measured importDestinationCapturePath pair (0x1409e8,
    /// 0x1409f0): nil getter, empty setter.
    public var importDestinationCapturePath: String? { nil }

    public func setImportDestinationCapturePath(_ value: String?) {}

    /// Measured importDestinationCustomPath pair (0x1409f4,
    /// 0x1409fc): nil getter, empty setter.
    public var importDestinationCustomPath: String? { nil }

    public func setImportDestinationCustomPath(_ value: String?) {}

    /// Measured importDestinationSessionPath pair (0x140a00,
    /// 0x140a08): nil getter, empty setter.
    public var importDestinationSessionPath: String? { nil }

    public func setImportDestinationSessionPath(_ value: String?) {}

    /// Measured importDestinationSubfolderTokens pair (0x140a0c,
    /// 0x140a14): nil getter, empty setter. The original returns an
    /// unspecified object (the token list of the import subfolder
    /// naming scheme); the port types it as the token strings.
    public var importDestinationSubfolderTokens: [String]? { nil }

    public func setImportDestinationSubfolderTokens(_ value: [String]?) {}

    // MARK: - The includeSubfolderContents pair
    // (0x141a40/0x141a50 + the folder aliases 0x140250/0x140254)

    /// Measured -[MODocumentContent includeSubfolderContents]
    /// (0x141a40) / setIncludeSubfolderContents: (0x141a50): a plain
    /// ivar-backed BOOL byte (offset slot 0x66c1c4) - no Core Data
    /// attribute, no KVO bracket. The port's stored property is the
    /// direct analog. NOTE: this is the DOCUMENT-level flag, a
    /// different surface from MOCatalogFolderCollection's own
    /// includesChildContents.
    public var includeSubfolderContents = false

    /// Measured foldersIncludeSubfolderContents (0x140250) /
    /// setFoldersIncludeSubfolderContents: (0x140254): pure tail
    /// branches to includeSubfolderContents /
    /// setIncludeSubfolderContents: - the "folders..." names are
    /// aliases of the same ivar.
    public var foldersIncludeSubfolderContents: Bool {
        get { includeSubfolderContents }
        set { includeSubfolderContents = newValue }
    }
}
