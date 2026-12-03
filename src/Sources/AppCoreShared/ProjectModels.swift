import Foundation

/// The measured ProjectCollectionBase (AppCoreShared class entry
/// 0x5fe4c8 / class 0x671ea0, class_ro 0x633fe8, name 0x4fa138,
/// RO_HAS_CXX_STRUCTORS, instanceStart 240, instanceSize 320): the
/// row-backed translation base between MOCollection and the project
/// collections. 73 measured methods 0x212ff0..0x215ed8. The class
/// methods +rowClass (0x212d94), +automaticallyNotifiesObserversForKey:
/// (0x212da0), +translatedGetters (0x212da8), +translatedSetters
/// (0x212ecc), +entityName (0x212538), +entity (0x2125258), +_ent
/// (0x215244) and +_entListIncludingSubclasses (0x21524c) are the PO
/// managed-object machinery; the translation tables are lazily-built
/// C++ statics (slots 0x68e570/0x68e578 are zero in the image) and
/// stay unported - the row/translation machinery is rendered through
/// the raw column stand-ins below.
///
/// The core laws: init (0x212ff0) is the plain [super init]
/// pass-through (the inherited initializer renders it); dealloc
/// (0x213024) sends setOwnerToNil: (0x4682a0) to the _m_allCollections
/// and _m_enabledRecipes mirrors (slots 0x66ccc0/0x66ccc4), releases
/// and nils them, then [super dealloc] - ARC renders the releases, the
/// owner tracking is unported; reset (0x21309c) is the main-thread
/// bracket (the 0x5b6788 slot) around the walk over
/// [[self translatedSetters] allValues] invoking each setter with
/// nil; valueForKey: (0x2131e0) dispatches through the
/// translatedGetters table by IMP else the super; setValue:forKey:
/// (0x2132d0) is the pure super pass-through (selref 0x662598). The
/// last three are the inherited NSObject defaults in the port (the
/// tables are unported); reset is recorded.
public class ProjectCollectionBase: MOCollection {

    // MARK: - reset (0x21309c)

    /// Measured reset (0x21309c): the main-thread invariant bracket
    /// around the translated-setters-nil walk (the same family as the
    /// SmartCollectionBase/TempFolderCollectionBase resets ported in
    /// milestone 30). The translation tables are unported - the port
    /// records the walk.
    public internal(set) var resetCalls = 0
    public func reset() {
        resetCalls += 1
    }

    // MARK: - The counter increment columns (the short-typed scalars)

    /// Measured captureCounterIncrement (0x21347c): the row
    /// pass-through [[self row] captureCounterIncrement]; the raw
    /// column-9 stand-in reads 0 when the column is null.
    public var captureCounterIncrement: Int {
        Int(rawCaptureCounterIncrement ?? 0)
    }

    /// The row's column-9 stand-in (nil = the null column).
    public internal(set) var rawCaptureCounterIncrement: Int16?

    /// Measured captureCounterIncrementHasBeenSet (0x2134b8): the
    /// column-9 null test.
    public var captureCounterIncrementHasBeenSet: Bool {
        rawCaptureCounterIncrement != nil
    }

    /// Measured captureCounterIncrementAsNSNumber (0x2134f8): nil while
    /// the column is null; numberWithShort: of the row value
    /// otherwise.
    public var captureCounterIncrementAsNSNumber: NSNumber? {
        rawCaptureCounterIncrement.map { NSNumber(value: $0) }
    }

    /// Measured setCaptureCounterIncrement: (0x21358c): a NO-OP when
    /// the row value equals the new value AND column 9 is non-null;
    /// otherwise the "captureCounterIncrement" KVO bracket (CFString
    /// 0x5db6a0) around the row store. The row setter stores the
    /// int16 (short column) truncation of the value.
    public func setCaptureCounterIncrement(_ value: Int) {
        let short = Int16(truncatingIfNeeded: value)
        if let current = rawCaptureCounterIncrement, current == short { return }
        willChangeValue(forKey: "captureCounterIncrement")
        rawCaptureCounterIncrement = short
        didChangeValue(forKey: "captureCounterIncrement")
    }

    /// Measured setCaptureCounterIncrementAsNSNumber: (0x213668):
    /// shortValue: with the scalar setter's no-op guard; a nil clears
    /// the column under the bracket (the original stores 1 then
    /// setNullCol: 0x467a20 - the observable law is the null column),
    /// but only when the column was set.
    public func setCaptureCounterIncrementAsNSNumber(_ value: NSNumber?) {
        if let value = value {
            setCaptureCounterIncrement(Int(Int16(truncatingIfNeeded: value.intValue)))
        } else if rawCaptureCounterIncrement != nil {
            willChangeValue(forKey: "captureCounterIncrement")
            rawCaptureCounterIncrement = nil
            didChangeValue(forKey: "captureCounterIncrement")
        }
    }

    /// Measured outputCounterIncrement (0x2137d8 .. 0x2139c4): the
    /// same family over column a ("outputCounterIncrement" bracket,
    /// CFString 0x5db5e0).
    public var outputCounterIncrement: Int {
        Int(rawOutputCounterIncrement ?? 0)
    }
    public internal(set) var rawOutputCounterIncrement: Int16?
    public var outputCounterIncrementHasBeenSet: Bool {
        rawOutputCounterIncrement != nil
    }
    public var outputCounterIncrementAsNSNumber: NSNumber? {
        rawOutputCounterIncrement.map { NSNumber(value: $0) }
    }
    public func setOutputCounterIncrement(_ value: Int) {
        let short = Int16(truncatingIfNeeded: value)
        if let current = rawOutputCounterIncrement, current == short { return }
        willChangeValue(forKey: "outputCounterIncrement")
        rawOutputCounterIncrement = short
        didChangeValue(forKey: "outputCounterIncrement")
    }
    public func setOutputCounterIncrementAsNSNumber(_ value: NSNumber?) {
        if let value = value {
            setOutputCounterIncrement(Int(Int16(truncatingIfNeeded: value.intValue)))
        } else if rawOutputCounterIncrement != nil {
            willChangeValue(forKey: "outputCounterIncrement")
            rawOutputCounterIncrement = nil
            didChangeValue(forKey: "outputCounterIncrement")
        }
    }

    /// Measured importCounterIncrement (0x2148a4 .. 0x214a90): the
    /// same family over column f ("importCounterIncrement" bracket,
    /// CFString 0x5db7a0).
    public var importCounterIncrement: Int {
        Int(rawImportCounterIncrement ?? 0)
    }
    public internal(set) var rawImportCounterIncrement: Int16?
    public var importCounterIncrementHasBeenSet: Bool {
        rawImportCounterIncrement != nil
    }
    public var importCounterIncrementAsNSNumber: NSNumber? {
        rawImportCounterIncrement.map { NSNumber(value: $0) }
    }
    public func setImportCounterIncrement(_ value: Int) {
        let short = Int16(truncatingIfNeeded: value)
        if let current = rawImportCounterIncrement, current == short { return }
        willChangeValue(forKey: "importCounterIncrement")
        rawImportCounterIncrement = short
        didChangeValue(forKey: "importCounterIncrement")
    }
    public func setImportCounterIncrementAsNSNumber(_ value: NSNumber?) {
        if let value = value {
            setImportCounterIncrement(Int(Int16(truncatingIfNeeded: value.intValue)))
        } else if rawImportCounterIncrement != nil {
            willChangeValue(forKey: "importCounterIncrement")
            rawImportCounterIncrement = nil
            didChangeValue(forKey: "importCounterIncrement")
        }
    }

    /// Measured processCollectionOptions (0x2141ec .. 0x2143d8): the
    /// same family over column d ("processCollectionOptions" bracket,
    /// CFString 0x5db720).
    public var processCollectionOptions: Int {
        Int(rawProcessCollectionOptions ?? 0)
    }
    public internal(set) var rawProcessCollectionOptions: Int16?
    public var processCollectionOptionsHasBeenSet: Bool {
        rawProcessCollectionOptions != nil
    }
    public var processCollectionOptionsAsNSNumber: NSNumber? {
        rawProcessCollectionOptions.map { NSNumber(value: $0) }
    }
    public func setProcessCollectionOptions(_ value: Int) {
        let short = Int16(truncatingIfNeeded: value)
        if let current = rawProcessCollectionOptions, current == short { return }
        willChangeValue(forKey: "processCollectionOptions")
        rawProcessCollectionOptions = short
        didChangeValue(forKey: "processCollectionOptions")
    }
    public func setProcessCollectionOptionsAsNSNumber(_ value: NSNumber?) {
        if let value = value {
            setProcessCollectionOptions(Int(Int16(truncatingIfNeeded: value.intValue)))
        } else if rawProcessCollectionOptions != nil {
            willChangeValue(forKey: "processCollectionOptions")
            rawProcessCollectionOptions = nil
            didChangeValue(forKey: "processCollectionOptions")
        }
    }

    /// Measured captureCollectionOptions (0x214c00 .. 0x214dec): the
    /// same family over column 0x10 ("captureCollectionOptions"
    /// bracket, CFString 0x5db7e0).
    public var captureCollectionOptions: Int {
        Int(rawCaptureCollectionOptions ?? 0)
    }
    public internal(set) var rawCaptureCollectionOptions: Int16?
    public var captureCollectionOptionsHasBeenSet: Bool {
        rawCaptureCollectionOptions != nil
    }
    public var captureCollectionOptionsAsNSNumber: NSNumber? {
        rawCaptureCollectionOptions.map { NSNumber(value: $0) }
    }
    public func setCaptureCollectionOptions(_ value: Int) {
        let short = Int16(truncatingIfNeeded: value)
        if let current = rawCaptureCollectionOptions, current == short { return }
        willChangeValue(forKey: "captureCollectionOptions")
        rawCaptureCollectionOptions = short
        didChangeValue(forKey: "captureCollectionOptions")
    }
    public func setCaptureCollectionOptionsAsNSNumber(_ value: NSNumber?) {
        if let value = value {
            setCaptureCollectionOptions(Int(Int16(truncatingIfNeeded: value.intValue)))
        } else if rawCaptureCollectionOptions != nil {
            willChangeValue(forKey: "captureCollectionOptions")
            rawCaptureCollectionOptions = nil
            didChangeValue(forKey: "captureCollectionOptions")
        }
    }

    // MARK: - The counter columns (the int-typed scalars)

    /// Measured captureCounter (0x213b34 .. 0x213d20): the same family
    /// over int column b; the AsNSNumber variant uses numberWithInt:
    /// ("captureCounter" bracket, CFString 0x5db6e0). Unlike
    /// MODocumentContent's capture counter there is no +1 offset - a
    /// pure row pass-through.
    public var captureCounter: Int {
        Int(rawCaptureCounter ?? 0)
    }
    public internal(set) var rawCaptureCounter: Int32?
    public var captureCounterHasBeenSet: Bool {
        rawCaptureCounter != nil
    }
    public var captureCounterAsNSNumber: NSNumber? {
        rawCaptureCounter.map { NSNumber(value: $0) }
    }
    public func setCaptureCounter(_ value: Int) {
        let int = Int32(truncatingIfNeeded: value)
        if let current = rawCaptureCounter, current == int { return }
        willChangeValue(forKey: "captureCounter")
        rawCaptureCounter = int
        didChangeValue(forKey: "captureCounter")
    }
    public func setCaptureCounterAsNSNumber(_ value: NSNumber?) {
        if let value = value {
            setCaptureCounter(Int(Int32(truncatingIfNeeded: value.intValue)))
        } else if rawCaptureCounter != nil {
            willChangeValue(forKey: "captureCounter")
            rawCaptureCounter = nil
            didChangeValue(forKey: "captureCounter")
        }
    }

    /// Measured outputCounter (0x213e90 .. 0x21407c): the same family
    /// over int column c ("outputCounter" bracket, CFString
    /// 0x5db5a0).
    public var outputCounter: Int {
        Int(rawOutputCounter ?? 0)
    }
    public internal(set) var rawOutputCounter: Int32?
    public var outputCounterHasBeenSet: Bool {
        rawOutputCounter != nil
    }
    public var outputCounterAsNSNumber: NSNumber? {
        rawOutputCounter.map { NSNumber(value: $0) }
    }
    public func setOutputCounter(_ value: Int) {
        let int = Int32(truncatingIfNeeded: value)
        if let current = rawOutputCounter, current == int { return }
        willChangeValue(forKey: "outputCounter")
        rawOutputCounter = int
        didChangeValue(forKey: "outputCounter")
    }
    public func setOutputCounterAsNSNumber(_ value: NSNumber?) {
        if let value = value {
            setOutputCounter(Int(Int32(truncatingIfNeeded: value.intValue)))
        } else if rawOutputCounter != nil {
            willChangeValue(forKey: "outputCounter")
            rawOutputCounter = nil
            didChangeValue(forKey: "outputCounter")
        }
    }

    /// Measured importCounter (0x214548 .. 0x214734): the same family
    /// over int column e ("importCounter" bracket, CFString
    /// 0x5db760). No +1 offset here - the MODocumentContent counter
    /// law does not apply to the project's own import counter.
    public var importCounter: Int {
        Int(rawImportCounter ?? 0)
    }
    public internal(set) var rawImportCounter: Int32?
    public var importCounterHasBeenSet: Bool {
        rawImportCounter != nil
    }
    public var importCounterAsNSNumber: NSNumber? {
        rawImportCounter.map { NSNumber(value: $0) }
    }
    public func setImportCounter(_ value: Int) {
        let int = Int32(truncatingIfNeeded: value)
        if let current = rawImportCounter, current == int { return }
        willChangeValue(forKey: "importCounter")
        rawImportCounter = int
        didChangeValue(forKey: "importCounter")
    }
    public func setImportCounterAsNSNumber(_ value: NSNumber?) {
        if let value = value {
            setImportCounter(Int(Int32(truncatingIfNeeded: value.intValue)))
        } else if rawImportCounter != nil {
            willChangeValue(forKey: "importCounter")
            rawImportCounter = nil
            didChangeValue(forKey: "importCounter")
        }
    }

    // MARK: - The string columns

    /// Measured selectedRecipeName (0x214f5c): the row pass-through.
    public var selectedRecipeName: String? {
        rawSelectedRecipeName
    }
    public internal(set) var rawSelectedRecipeName: String?

    /// Measured setSelectedRecipeName: (0x214fa0): a POINTER-equality
    /// no-op, then the "selectedRecipeName" KVO bracket (CFString
    /// 0x5e7be0) around the row store. The port's value equality is
    /// the stored-property rendering of the pointer test.
    public func setSelectedRecipeName(_ value: String?) {
        guard rawSelectedRecipeName != value else { return }
        willChangeValue(forKey: "selectedRecipeName")
        rawSelectedRecipeName = value
        didChangeValue(forKey: "selectedRecipeName")
    }

    /// Measured captureNamingTokenBasedFormat (0x215050): the row
    /// pass-through; setSelectedRecipeName's setter twin.
    public var captureNamingTokenBasedFormat: String? {
        rawCaptureNamingTokenBasedFormat
    }
    public internal(set) var rawCaptureNamingTokenBasedFormat: String?

    /// Measured setCaptureNamingTokenBasedFormat: (0x215094): the
    /// pointer-equality no-op + "captureNamingTokenBasedFormat"
    /// bracket (CFString 0x5f6b40) around the row store.
    public func setCaptureNamingTokenBasedFormat(_ value: String?) {
        guard rawCaptureNamingTokenBasedFormat != value else { return }
        willChangeValue(forKey: "captureNamingTokenBasedFormat")
        rawCaptureNamingTokenBasedFormat = value
        didChangeValue(forKey: "captureNamingTokenBasedFormat")
    }

    /// Measured name (0x215144): the row pass-through; the port's
    /// stored CollectionBase name is the row stand-in.
    /// Measured setName: (0x215188): the POINTER-equality no-op, then
    /// the "name" KVO bracket (CFString 0x5d1f40) around the row
    /// store - the same law the flattened SmartCollectionBase carries
    /// (milestone 30). The port's value equality is the stored-
    /// property rendering.
    public func setName(_ newName: String?) {
        guard name != newName else { return }
        willChangeValue(forKey: "name")
        name = newName
        didChangeValue(forKey: "name")
    }

    // MARK: - The to-many mirror arrays

    /// The _m_allCollections mirror (ivar slot 0x66ccc0) stand-in.
    /// The original is a POTrackingArray the context's reverse-change
    /// notifications keep in sync; the port's array is the fetch
    /// stand-in.
    public internal(set) var mAllCollections: [MOCollection]?

    /// Measured allCollections (0x2152a4): the cached fetch - a nil
    /// mirror locks the context and fetches
    /// [FetchArray fetchArrayForClass:MOCollection owner:self
    /// ownerKey:@"allCollections" filter:@"zproject = %lli"
    /// (self's rowid) sortFlags:1], registers the rev-add/rev-remove
    /// tracking (setRevAdd:/setRevRemove:) and stores the mirror; a
    /// non-nil mirror returns directly with NO fetch. The fetch
    /// machinery is unported - the port records the demand and
    /// materializes an empty fetch result.
    public internal(set) var fetchAllCollectionsCalls = 0
    public var allCollections: [MOCollection] {
        if mAllCollections == nil {
            fetchAllCollectionsCalls += 1
            mAllCollections = []
        }
        return mAllCollections!
    }

    /// Measured allCollectionsHasBeenSet (0x2153fc):
    /// [[self allCollections] count] != 0 - the fetch-count test.
    public var allCollectionsHasBeenSet: Bool {
        !allCollections.isEmpty
    }

    /// Measured allCollectionsIsNil (0x21543c): the _m_allCollections
    /// mirror's nil test (ivar slot 0x66ccc0) - NOT the row column.
    public var allCollectionsIsNil: Bool {
        mAllCollections == nil
    }

    /// Measured setAllCollections: (0x215454): the tail call
    /// [_m_allCollections setArray:] - a nil mirror is a nil-messaging
    /// no-op, a materialized mirror replaces its content.
    public func setAllCollections(_ value: [MOCollection]) {
        guard mAllCollections != nil else { return }
        mAllCollections = value
    }

    /// The _m_enabledRecipes mirror (ivar slot 0x66ccc4) stand-in.
    public internal(set) var mEnabledRecipes: [BaseObject]?

    /// Measured enabledRecipes (0x215464): the cached fetch twin of
    /// allCollections - [FetchArray fetchArrayForClass:
    /// EnabledOutputRecipeBase owner:self ownerKey:@"enabledRecipes"
    /// filter:@"zenabledInProject = %lli" sortFlags:1] with the
    /// rev-add/rev-remove registration. The recipe machinery is
    /// unported - the port records the demand and materializes an
    /// empty fetch result.
    public internal(set) var fetchEnabledRecipesCalls = 0
    public var enabledRecipes: [BaseObject] {
        if mEnabledRecipes == nil {
            fetchEnabledRecipesCalls += 1
            mEnabledRecipes = []
        }
        return mEnabledRecipes!
    }

    /// Measured enabledRecipesHasBeenSet (0x2155bc): the count test.
    public var enabledRecipesHasBeenSet: Bool {
        !enabledRecipes.isEmpty
    }

    /// Measured enabledRecipesIsNil (0x2155fc): the mirror's nil test
    /// (ivar slot 0x66ccc4).
    public var enabledRecipesIsNil: Bool {
        mEnabledRecipes == nil
    }

    /// Measured setEnabledRecipes: (0x215614): the
    /// [_m_enabledRecipes setArray:] tail call.
    public func setEnabledRecipes(_ value: [BaseObject]) {
        guard mEnabledRecipes != nil else { return }
        mEnabledRecipes = value
    }

    // MARK: - The trashCollection relation

    /// The row's trashCollection column stand-in (the rowid the
    /// original stores through [row setTrashCollection:]).
    public internal(set) var trashCollectionRowID: Int64?

    /// The _m_trashCollection mirror (ivar slot 0x66cccc) stand-in.
    public internal(set) var mTrashCollection: MOCollection?

    /// Measured trashCollection (0x215a4c): under the context lock,
    /// [[managedObjectContext] objectForClass:MOCollection (classref
    /// 0x669808) withRowID:[row trashCollection]] - the to-one fetch.
    /// The port records the demand; the mirror (populated by the
    /// setter) is the fetch stand-in.
    public internal(set) var fetchTrashCollectionCalls = 0
    public var trashCollection: MOCollection? {
        fetchTrashCollectionCalls += 1
        return mTrashCollection
    }

    /// Measured trashCollectionHasBeenSet (0x2159d4): the row's
    /// column value != 0 test.
    public var trashCollectionHasBeenSet: Bool {
        (trashCollectionRowID ?? 0) != 0
    }

    /// Measured trashCollectionIsNil (0x215a14): the _m_trashCollection
    /// mirror's nil test.
    public var trashCollectionIsNil: Bool {
        mTrashCollection == nil
    }

    /// The recorded inverse-relation maintenance demands (the
    /// _relationshipMaintenance_removeObjectWithRowid:/
    /// _addObjectWithRowid: calls the to-one setters make through the
    /// context's trashFolderInProjects (0x215c08),
    /// processFolderInProjects and captureDestinations reverse keys).
    public internal(set) var relationshipMaintenanceRemoveCalls = 0
    public internal(set) var relationshipMaintenanceAddCalls = 0

    /// Measured setTrashCollection: (0x215b28): a rowid-equality
    /// no-op (the new value's rowid vs the row column), then the
    /// "trashCollection" KVO bracket (CFString 0x5d37c0) around the
    /// old object's trashFolderInProjects remove-maintenance, the
    /// row store and the new object's add-maintenance. The port
    /// reads the value's rowid through the CollectionBase rowid
    /// surface (databaseRowID) and records the maintenance demands.
    public func setTrashCollection(_ value: MOCollection?) {
        let newRowID = value?.databaseRowID
        if (trashCollectionRowID ?? 0) == (newRowID ?? 0) { return }
        willChangeValue(forKey: "trashCollection")
        if mTrashCollection != nil { relationshipMaintenanceRemoveCalls += 1 }
        trashCollectionRowID = newRowID
        mTrashCollection = value
        if value != nil { relationshipMaintenanceAddCalls += 1 }
        didChangeValue(forKey: "trashCollection")
    }

    /// Measured setTrashCollection_rowid: (0x215cd0): the same
    /// rowid-equality no-op, then the "trashCollection" bracket
    /// around the row store - the maintenance-free fast path.
    public func setTrashCollection_rowid(_ value: Int64) {
        if trashCollectionRowID == value { return }
        willChangeValue(forKey: "trashCollection")
        trashCollectionRowID = value
        didChangeValue(forKey: "trashCollection")
    }

    // MARK: - The processCollection relation

    /// The row's processCollection column stand-in.
    public internal(set) var processCollectionRowID: Int64?

    /// The _m_processCollection mirror (ivar slot 0x66ccd0) stand-in.
    public internal(set) var mProcessCollection: MOCollection?

    /// Measured processCollection (0x215dfc): the
    /// objectForClass:MOCollection (classref 0x669808) fetch twin of
    /// trashCollection, under the context lock.
    public internal(set) var fetchProcessCollectionCalls = 0
    public var processCollection: MOCollection? {
        fetchProcessCollectionCalls += 1
        return mProcessCollection
    }

    /// Measured processCollectionHasBeenSet (0x215d84): the row's
    /// column value != 0 test.
    public var processCollectionHasBeenSet: Bool {
        (processCollectionRowID ?? 0) != 0
    }

    /// Measured processCollectionIsNil (0x215dc4): the
    /// _m_processCollection mirror's nil test (ivar slot 0x66ccd0).
    public var processCollectionIsNil: Bool {
        mProcessCollection == nil
    }

    /// Measured setProcessCollection: (0x215ed8): the
    /// setTrashCollection: twin over the processFolderInProjects
    /// reverse key ("processCollection" bracket, CFString 0x5d37a0).
    public func setProcessCollection(_ value: MOCollection?) {
        let newRowID = value?.databaseRowID
        if (processCollectionRowID ?? 0) == (newRowID ?? 0) { return }
        willChangeValue(forKey: "processCollection")
        if mProcessCollection != nil { relationshipMaintenanceRemoveCalls += 1 }
        processCollectionRowID = newRowID
        mProcessCollection = value
        if value != nil { relationshipMaintenanceAddCalls += 1 }
        didChangeValue(forKey: "processCollection")
    }

    // MARK: - The captureDestinationLocation relation

    /// The _m_captureDestinationLocation mirror (ivar slot 0x66ccc8)
    /// stand-in. The MOPathLocation value class has no rowid surface
    /// in the port - the column-vs-mirror distinction of the original
    /// is rendered through the mirror alone.
    public internal(set) var mCaptureDestinationLocation: MOPathLocation?

    /// Measured captureDestinationLocation (0x21569c): under the
    /// context lock, [[managedObjectContext] objectForClass:
    /// MOPathLocation (classref 0x669f08) withRowID:
    /// [row captureDestinationLocation]]. The port records the
    /// demand; the mirror is the fetch stand-in.
    public internal(set) var fetchCaptureDestinationLocationCalls = 0
    public var captureDestinationLocation: MOPathLocation? {
        fetchCaptureDestinationLocationCalls += 1
        return mCaptureDestinationLocation
    }

    /// Measured captureDestinationLocationHasBeenSet (0x215624): the
    /// row's column value != 0 test - the port reads the mirror (the
    /// value class has no rowid surface).
    public var captureDestinationLocationHasBeenSet: Bool {
        mCaptureDestinationLocation != nil
    }

    /// Measured captureDestinationLocationIsNil (0x215664): the
    /// mirror's nil test (ivar slot 0x66ccc8).
    public var captureDestinationLocationIsNil: Bool {
        mCaptureDestinationLocation == nil
    }

    /// Measured setCaptureDestinationLocation: (0x215778): the
    /// setTrashCollection: twin over the captureDestinations reverse
    /// key ("captureDestinationLocation" bracket, CFString
    /// 0x5db980). The original compares the values' rowids; the port
    /// substitutes pointer identity (the MOPathLocation value has no
    /// rowid surface).
    public func setCaptureDestinationLocation(_ value: MOPathLocation?) {
        if mCaptureDestinationLocation === value { return }
        willChangeValue(forKey: "captureDestinationLocation")
        if mCaptureDestinationLocation != nil { relationshipMaintenanceRemoveCalls += 1 }
        mCaptureDestinationLocation = value
        if value != nil { relationshipMaintenanceAddCalls += 1 }
        didChangeValue(forKey: "captureDestinationLocation")
    }

    /// Measured setCaptureDestinationLocation_rowid: (0x215920): the
    /// rowid-equality no-op + "captureDestinationLocation" bracket
    /// around the row store - the maintenance-free fast path. The
    /// port has no rowid surface to store into (the mirror is the
    /// stand-in) - the fast path is recorded.
    public internal(set) var setCaptureDestinationLocationRowIDCalls = 0
    public func setCaptureDestinationLocation_rowid(_ value: Int64) {
        setCaptureDestinationLocationRowIDCalls += 1
    }
}
