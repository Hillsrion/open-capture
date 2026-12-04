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

/// The measured MOProjectCollection (class list entry 0x5fe4c8, class
/// 0x671ea0, metaclass 0x671ec8, superclass ProjectCollectionBase
/// 0x674290, class_ro 0x625d08, name 0x4fa138, RO_HAS_CXX_STRUCTORS,
/// instanceStart 240, instanceSize 320, baseMethods 0x4898a8): the
/// root collection the document content owns - 94 measured methods
/// 0x15aba8..0x1618bc. Milestone 32 ports the awake/built-in family:
/// awakeFromFetch, the seven built-in collection getters/setters with
/// their attempted-read flags, the creation setters' Capture
/// Pilot/Studio Live demands, the flag getters, the child gates, the
/// content surface and the stored-state tail. The collection-content
/// machinery (initContent, the variant/image queries, the KVO
/// override family, the smart-collection detach/proxy pair, the
/// user-collections insertion family) remains for the next milestones.
public class MOProjectCollection: ProjectCollectionBase {

    // MARK: - The attempted-read flags (slots 0x66c2d4..0x66c2ec)

    /// The once-only fetch guards the built-in getters set before
    /// their super fetch; awakeFromFetch (0x15aba8) clears all seven
    /// and each built-in setter clears its own.
    public internal(set) var attemptedTrashCollectionRead = false
    public internal(set) var attemptedCaptureCollectionRead = false
    public internal(set) var attemptedAllImagesCollectionRead = false
    public internal(set) var attemptedLastCaptureCollectionRead = false
    public internal(set) var attemptedLastImportCollectionRead = false
    public internal(set) var attemptedMoveToCollectionRead = false
    public internal(set) var attemptedProcessCollectionRead = false

    /// The recorded super-fetch demand of the built-in getters: the
    /// original's super calls resolve through the CD @dynamic
    /// accessor machinery (unported) - the port records the demand
    /// and answers nil.
    public internal(set) var superBuiltinFetchCalls = 0

    // MARK: - awakeFromFetch (0x15aba8)

    /// Measured awakeFromFetch (0x15aba8): [super awakeFromFetch]
    /// (selref 0x6579b0), a [self content] touch, then the seven
    /// attempted-read flags cleared (strb wzr over slots
    /// 0x66c2d4..0x66c2ec).
    public internal(set) var awakeFromFetchCalls = 0
    public override func awakeFromFetch() {
        super.awakeFromFetch()
        awakeFromFetchCalls += 1
        _ = content
        attemptedTrashCollectionRead = false
        attemptedCaptureCollectionRead = false
        attemptedAllImagesCollectionRead = false
        attemptedLastCaptureCollectionRead = false
        attemptedLastImportCollectionRead = false
        attemptedMoveToCollectionRead = false
        attemptedProcessCollectionRead = false
    }

    // MARK: - The built-in collection mirrors (the base ivar slots)

    /// The _m_allImagesCollection/_m_captureCollection/
    /// _m_lastCapturesCollection/_m_lastImportsCollection/
    /// _m_moveToCollection mirror slots of ProjectCollectionBase (ivar
    /// slots 0x66cce0/0x66cce4/0x66ccec/0x66ccf0/0x66ccd8). The base
    /// declares the ivars but has no accessors - only the measured
    /// subclass getters read them.
    public internal(set) var mAllImagesCollection: MOCollection?
    public internal(set) var mCaptureCollection: MOCollection?
    public internal(set) var mLastCapturesCollection: MOCollection?
    public internal(set) var mLastImportsCollection: MOCollection?
    public internal(set) var mMoveToCollection: MOCollection?

    // MARK: - The built-in getters (the mirror/flag/super law)

    /// Measured trashCollection (0x15ac50): the base's _m_trashCollection
    /// mirror answers first; the attempted flag short-circuits to nil;
    /// otherwise mark attempted and fetch through super (the CD
    /// @dynamic machinery - recorded, answers nil here).
    public override var trashCollection: MOCollection? {
        if mTrashCollection != nil { return mTrashCollection }
        if attemptedTrashCollectionRead { return nil }
        attemptedTrashCollectionRead = true
        superBuiltinFetchCalls += 1
        return nil
    }

    /// Measured captureCollection (0x15ad2c): the same law over the
    /// _m_captureCollection mirror and the capture flag.
    public var captureCollection: MOCollection? {
        if mCaptureCollection != nil { return mCaptureCollection }
        if attemptedCaptureCollectionRead { return nil }
        attemptedCaptureCollectionRead = true
        superBuiltinFetchCalls += 1
        return nil
    }

    /// Measured allImagesCollection (0x15adc8): the same law over the
    /// _m_allImagesCollection mirror.
    public var allImagesCollection: MOCollection? {
        if mAllImagesCollection != nil { return mAllImagesCollection }
        if attemptedAllImagesCollectionRead { return nil }
        attemptedAllImagesCollectionRead = true
        superBuiltinFetchCalls += 1
        return nil
    }

    /// Measured lastCapturesCollection (0x15aea4): the same law over
    /// the _m_lastCapturesCollection mirror.
    public var lastCapturesCollection: MOCollection? {
        if mLastCapturesCollection != nil { return mLastCapturesCollection }
        if attemptedLastCaptureCollectionRead { return nil }
        attemptedLastCaptureCollectionRead = true
        superBuiltinFetchCalls += 1
        return nil
    }

    /// Measured lastImportsCollection (0x15af80): the same law over
    /// the _m_lastImportsCollection mirror.
    public var lastImportsCollection: MOCollection? {
        if mLastImportsCollection != nil { return mLastImportsCollection }
        if attemptedLastImportCollectionRead { return nil }
        attemptedLastImportCollectionRead = true
        superBuiltinFetchCalls += 1
        return nil
    }

    /// Measured moveToCollection (0x15b05c): the same law over the
    /// _m_moveToCollection mirror.
    public var moveToCollection: MOCollection? {
        if mMoveToCollection != nil { return mMoveToCollection }
        if attemptedMoveToCollectionRead { return nil }
        attemptedMoveToCollectionRead = true
        superBuiltinFetchCalls += 1
        return nil
    }

    /// Measured processCollection (0x15b0f8): the same law over the
    /// base's _m_processCollection mirror.
    public override var processCollection: MOCollection? {
        if mProcessCollection != nil { return mProcessCollection }
        if attemptedProcessCollectionRead { return nil }
        attemptedProcessCollectionRead = true
        superBuiltinFetchCalls += 1
        return nil
    }

    // MARK: - The built-in setters (flag clear + super store)

    /// Measured setTrashCollection: (0x15acec): clear the attempted
    /// flag, then [super setTrashCollection:] (selref 0x662448) - the
    /// base's real maintenance law.
    public override func setTrashCollection(_ value: MOCollection?) {
        attemptedTrashCollectionRead = false
        super.setTrashCollection(value)
    }

    /// Measured setAllImagesCollection: (0x15ae64): clear the flag +
    /// the super store (the CD @dynamic machinery - the port records
    /// the demand and updates the mirror the getter reads).
    public func setAllImagesCollection(_ value: MOCollection?) {
        attemptedAllImagesCollectionRead = false
        superBuiltinStoreCalls += 1
        mAllImagesCollection = value
    }

    /// Measured setLastCapturesCollection: (0x15af40): the same law.
    public func setLastCapturesCollection(_ value: MOCollection?) {
        attemptedLastCaptureCollectionRead = false
        superBuiltinStoreCalls += 1
        mLastCapturesCollection = value
    }

    /// Measured setLastImportsCollection: (0x15b01c): the same law.
    public func setLastImportsCollection(_ value: MOCollection?) {
        attemptedLastImportCollectionRead = false
        superBuiltinStoreCalls += 1
        mLastImportsCollection = value
    }

    /// The recorded super-store demand shared by the built-in
    /// setters whose super accessor is the unported CD @dynamic
    /// machinery.
    public internal(set) var superBuiltinStoreCalls = 0

    /// The Capture Pilot demand of the creation setters (0x161344/
    /// 0x1614c4/0x161644): when the OLD collection serves the pilot,
    /// [[self document] imageServerManager] takes the new collection
    /// (setCollection: 0x462a00). The image server manager is
    /// unported - the demand records.
    public internal(set) var imageServerManagerSetCollectionCalls = 0

    /// The Studio Live demand of the creation setters: the studio
    /// path runs only when [[document] liveForStudioServerManager]
    /// sharingMode] == 1 (0x46cc00), then setCollections: over the
    /// array of the new collection. The studio manager is unported -
    /// the sharing-mode demand records and the unported manager
    /// renders the not-sharing default.
    public internal(set) var studioSharingModeChecks = 0

    /// Measured setCaptureCollection: (0x161344): read the old
    /// collection; if it serves the Capture Pilot the image server
    /// manager takes the new collection; the studio sharing-mode
    /// check; then clear the attempted flag and [super
    /// setCaptureCollection:] (selref 0x660038 - the CD @dynamic
    /// store, recorded; the mirror updates).
    public func setCaptureCollection(_ value: MOCollection?) {
        if let old = captureCollection, old.servedByCapturePilot {
            imageServerManagerSetCollectionCalls += 1
        }
        studioSharingModeChecks += 1
        attemptedCaptureCollectionRead = false
        superBuiltinStoreCalls += 1
        mCaptureCollection = value
    }

    /// Measured setProcessCollection: (0x1614c4): the setCaptureCollection:
    /// twin ending in the base's real setProcessCollection: (the
    /// maintenance law).
    public override func setProcessCollection(_ value: MOCollection?) {
        if let old = processCollection, old.servedByCapturePilot {
            imageServerManagerSetCollectionCalls += 1
        }
        studioSharingModeChecks += 1
        attemptedProcessCollectionRead = false
        super.setProcessCollection(value)
    }

    /// Measured setMoveToCollection: (0x161644): the setCaptureCollection:
    /// twin over the moveTo mirror.
    public func setMoveToCollection(_ value: MOCollection?) {
        if let old = moveToCollection, old.servedByCapturePilot {
            imageServerManagerSetCollectionCalls += 1
        }
        studioSharingModeChecks += 1
        attemptedMoveToCollectionRead = false
        superBuiltinStoreCalls += 1
        mMoveToCollection = value
    }

    /// Measured setCatalogCollection: (0x1617c4): the plain
    /// _catalogCollection ivar store (slot 0x66c2f8) - a stored
    /// relation, no attempted flag, no super.
    public internal(set) var storedCatalogCollection: MOCollection?
    public func setCatalogCollection(_ value: MOCollection?) {
        storedCatalogCollection = value
    }

    // MARK: - The flag getters

    /// Measured isImageCollapsingSupported (0x15b194): the constant
    /// NO (the base law 0x123a90 answers ![filterEffective]).
    public override var isImageCollapsingSupported: Bool { false }

    /// The _selectedVariantRowIDs ivar (slot 0x66c2f0) stand-in.
    public internal(set) var selectedVariantRowIDsStore: [Int64]?

    /// Measured selectedVariantRowIDs (0x15b19c): a non-nil content
    /// owner proxy answers with the OWN stored rowIDs; a nil proxy
    /// forwards to super (selref 0x65f918 - the base getter family,
    /// unported-empty in the port).
    public var selectedVariantRowIDs: [Int64]? {
        if contentOwnerProxy != nil { return selectedVariantRowIDsStore }
        return nil
    }

    /// The _compareVariantsRowIDs ivar (slot 0x66c2f4) stand-in.
    public internal(set) var compareVariantsRowIDsStore: [Int64]?

    /// Measured compareVariantsRowIDs (0x15b210): the
    /// selectedVariantRowIDs twin over the compare slot.
    public var compareVariantsRowIDs: [Int64]? {
        if contentOwnerProxy != nil { return compareVariantsRowIDsStore }
        return nil
    }

    // MARK: - The child gates

    /// Measured allowsChild: (0x15b284), under the main-thread
    /// bracket: NO for an MOCatalogFolderCollection child; YES when
    /// self IS the document content's root collection; NO for an
    /// MOProjectCollection child; otherwise the child's whole
    /// subtree must be allowed - each of [child children] recursively
    /// answers allowsChild: and any NO denies. The measured base
    /// (MOCollection 0x12a8c8) answers the constant NO.
    public override func allowsChild(_ child: CollectionBase?) -> Bool {
        guard let child = child else { return false }
        if child is MOCatalogFolderCollection { return false }
        let root: AnyObject? =
            (owningDocument as? MOCatalog)?.documentContent.rootCollection
        if root === self { return true }
        if child is MOProjectCollection { return false }
        return child.children.allSatisfy { allowsChild($0) }
    }

    /// Measured allowsChildrenOfClass: (0x15b430): NO for
    /// MOCatalogFolderCollection; a parentless (root) collection
    /// allows everything else; NO for MOProjectCollection; otherwise
    /// defer up the parent chain. The measured base (MOCollection
    /// 0x12a8c0) answers the constant NO.
    public override func allowsChildrenOfClass(_ cls: AnyClass) -> Bool {
        if cls == MOCatalogFolderCollection.self { return false }
        guard let parent = parent else { return true }
        if cls == MOProjectCollection.self { return false }
        return (parent as? MOProjectCollection)?.allowsChildrenOfClass(cls) ?? false
    }

    // MARK: - The content surface

    /// The _content ivar (slot 0x66c308) stand-in (the
    /// CollectionContent class is unported).
    public internal(set) var rawProjectContent: NSObject?

    /// The recorded initContent demand (0x15d5e8 - the content
    /// creation machinery, the next milestone's target).
    public internal(set) var initContentCalls = 0

    /// The recorded content-reset flow demands (the pending-resort
    /// branch of the content getter; the resort renamed from
    /// contentResortCalls when the m60 base resort law took the
    /// name).
    public internal(set) var contentResetResortCalls = 0
    public internal(set) var contentRefilterCalls = 0
    public internal(set) var contentSetSelectedVariantsCalls = 0

    /// Measured content (0x15d8b4): a nil _content lazily runs
    /// [self initContent] (still nil -> the "!!! %@ content failed
    /// initialization" warning, CFString 0x5e94a0, and nil); then the
    /// pending-reset flow when contentResetPending is set AND the
    /// owner proxy is nil: clear the pending flag, [content resort]
    /// (0x45ee40), [content refilter] (0x45d2c0), and
    /// [content setSelectedVariantsWithRowIDs:[self
    /// selectedVariantRowIDs]] over [self resultingVariants]
    /// (0x469fa0). The port keeps the ivar stand-in and records the
    /// flow's demands. A nil _content runs the real initContent
    /// (m35) - a successful build satisfies the read (the original
    /// only re-attempts while the build keeps answering nil, the
    /// "!!! %@ content failed initialization" warning CFString
    /// 0x5e94a0).
    public override var content: NSObject? {
        get {
            if rawProjectContent == nil {
                initContent()
            }
            guard let stored = rawProjectContent else { return nil }
            if contentResetPending, contentOwnerProxy == nil {
                contentResetPending = false
                contentResetResortCalls += 1
                contentRefilterCalls += 1
                contentSetSelectedVariantsCalls += 1
                // The real content methods run when the content is a
                // CollectionContent (the m38 resort/refilter family).
                if let content = stored as? CollectionContent {
                    content.resort()
                    content.refilter()
                }
            }
            return stored
        }
        // The base's mutability renders the measured setContent:
        // (0x161808) - the plain ivar store (the same law the named
        // setContent method carries).
        set { rawProjectContent = newValue }
    }

    /// Measured setContent: (0x161808): the plain _content ivar store
    /// (slot 0x66c308).
    public func setContent(_ value: NSObject?) {
        rawProjectContent = value
    }

    /// Measured contentResetPending (0x16181c)/
    /// setContentResetPending: (0x16182c): the plain byte flag store
    /// (slot 0x66c30c).
    public var contentResetPending = false

    /// Measured contentOwnerProxy (0x16183c)/
    /// setContentOwnerProxy: (0x16185c): the plain ivar accessor pair
    /// (slot 0x66c310). The proxy is always a smart collection (set
    /// only through setSmartCollectionAsContentOwnerProxy: 0x15d408)
    /// - the port types it accordingly.
    public internal(set) var contentOwnerProxy: MOSmartCollection?
    public func setContentOwnerProxy(_ value: MOSmartCollection?) {
        contentOwnerProxy = value
    }

    /// Measured contentOwnerProxyForKey: (0x15f008): the proxy answers
    /// only for the four forwarding keys - "imageLinksForCollectionRowIDs:"
    /// (CFString 0x65aed8), "unfreeze" (0x6639f8),
    /// "resumeProcessingCountsAndResetStartTime:" (0x65f2a8) and
    /// "selectedVariantsWillChange" (0x65f920); every other key gets
    /// nil.
    public func contentOwnerProxyForKey(_ key: String) -> MOSmartCollection? {
        switch key {
        case "imageLinksForCollectionRowIDs:", "unfreeze",
             "resumeProcessingCountsAndResetStartTime:", "selectedVariantsWillChange":
            return contentOwnerProxy
        default:
            return nil
        }
    }

    // MARK: - The document gates

    /// Measured isCatalogRootProject (0x15f14c): the document type is
    /// 1 (catalog) AND self IS the document content's root
    /// collection. The port reads the SessionBase documentType surface
    /// (1 = catalog) and the MOCatalog documentContent.
    public var isCatalogRootProject: Bool {
        guard let document = owningDocument as? SessionBase,
              document.documentType == 1 else { return false }
        let root: AnyObject? =
            (owningDocument as? MOCatalog)?.documentContent.rootCollection
        return root === self
    }

    /// Measured isVariantBased (0x15b4e4): [[[self document]
    /// documentContent] rootCollection] != self - the root project
    /// collection is NOT variant-based; every other project is. The
    /// stored CollectionBase flag renders it (the creation-set base
    /// flag convention - a stored property cannot be overridden by a
    /// computed one).
    ///
    /// Measured projectForChildrenCollections (0x1606fc): a bare ret -
    /// the receiver answers itself (the override of the base's
    /// [self project] tail 0x12a0f8).
    public override func projectForChildrenCollections() -> BaseObject? {
        self
    }

    // MARK: - The stored-state tail

    /// Measured allImagesVariantCount (0x1617d8): the plain ivar load
    /// (slot 0x66c2fc) - the content machinery writes it.
    public internal(set) var allImagesVariantCount: NSNumber?

    /// Measured insideCatalogVariantCount (0x1617e8): the plain ivar
    /// load (slot 0x66c304).
    public internal(set) var insideCatalogVariantCount: NSNumber?

    /// Measured trashVariantCount (0x1617f8): the plain ivar load
    /// (slot 0x66c300).
    public internal(set) var trashVariantCount: NSNumber?

    /// Measured setSelectedVariantRowIDs: (0x161870): the plain ivar
    /// store (slot 0x66c2f0).
    public func setSelectedVariantRowIDs(_ value: [Int64]?) {
        selectedVariantRowIDsStore = value
    }

    /// Measured setCompareVariantsRowIDs: (0x161884): the plain ivar
    /// store (slot 0x66c2f4).
    public func setCompareVariantsRowIDs(_ value: [Int64]?) {
        compareVariantsRowIDsStore = value
    }

    /// Measured detachedSmartCollections (0x161898)/
    /// setDetachedSmartCollections: (0x1618a8): the plain ivar
    /// accessor pair (slot 0x66c314) - the mutable set the detach
    /// pair maintains.
    public internal(set) var detachedSmartCollections: NSMutableSet?
    public func setDetachedSmartCollections(_ value: NSMutableSet?) {
        detachedSmartCollections = value
    }

    // MARK: - The smart-collection detach pair (0x15cdec/0x15d278)

    /// The recorded detach demands (0x15cdec): the content's
    /// imageLinks/images reads, the transient MOImageInCollection
    /// batch insert ([context insertNewObjectsForEntityNamed:
    /// [MOImageInCollection entityName] numberOfObjects:count
    /// asTransient:1], 0x4515a0), the per-image
    /// finalizeTransientImageInCollectionWithImage: (0x44ae40) +
    /// setCollection:theSmart loop, and the detached CollectionContent
    /// build ([[CollectionContent alloc] initWithImageLinks:
    /// selectedVariantsRowIDs:compareVariantsRowIDs:owner:],
    /// classref 0x66a3a8, 0x4502a0). The content machinery is
    /// unported - the demands record.
    public internal(set) var transientImageLinkInsertCalls = 0
    public internal(set) var detachedContentBuildCalls = 0

    /// Measured detachCollectionContentForSmartCollection: (0x15cdec):
    /// the main-thread assert (MOProjectCollection.m:509, "Should be
    /// on main thread" 0x5e7020); a nil detached set materializes
    /// (0x6697c0, setDetachedSmartCollections:); a set already
    /// containing the smart trips "Should not re-detach a smart
    /// collection" (m:515, 0x5e9440) and the flow CONTINUES (the
    /// POAssertionHandler logs, it does not abort); the content's
    /// imageLinks and images feed the transient batch; the smart's
    /// selected/compare rowID sets build
    /// ([NSSet setWithArray:[smart selectedVariantRowIDs]] and the
    /// compare twin); the smart joins the detached set; a content
    /// owner proxy POINTING AT the smart clears; the detached
    /// CollectionContent builds from the project's imageLinks + the
    /// smart's rowID sets with the smart as owner, and is returned.
    public func detachCollectionContentForSmartCollection(
        _ smart: MOSmartCollection
    ) -> NSObject? {
        if detachedSmartCollections == nil {
            detachedSmartCollections = NSMutableSet()
        }
        if detachedSmartCollections!.contains(smart) {
            assertionFailure(
                "Should not re-detach a smart collection (MOProjectCollection.m:515, 0x5e9440)")
        }
        transientImageLinkInsertCalls += 1
        detachedSmartCollections!.add(smart)
        if contentOwnerProxy === smart {
            setContentOwnerProxy(nil)
        }
        detachedContentBuildCalls += 1
        return CollectionContent(
            links: [], selectedVariantsRowIDs: [], compareVariantsRowIDs: [],
            owner: smart)
    }

    /// Measured undetachCollectionContentForSmartCollection:
    /// (0x15d278): the main-thread assert (m:550); a nil set, or a
    /// set NOT containing the smart, trips "Invalid use of detached
    /// smart collection" (m:551, 0x5e9460) - then the removeObject:
    /// rides the nil-messaging no-op; a contained smart leaves the
    /// set.
    public func undetachCollectionContentForSmartCollection(
        _ smart: MOSmartCollection
    ) {
        guard let set = detachedSmartCollections, set.contains(smart) else {
            assertionFailure(
                "Invalid use of detached smart collection (MOProjectCollection.m:551, 0x5e9460)")
            return
        }
        set.remove(smart)
    }

    // MARK: - The content owner proxy pair (0x15d408/0x15d578)

    /// The recorded snapshot demand of the proxy set: [self
    /// resultingVariants] -> selectedIndexes -> rowIDsAtIndexes: ->
    /// setSelectedVariantRowIDs: (the variant-row machinery is
    /// unported).
    public internal(set) var selectedIndexesSnapshotCalls = 0

    /// Measured setSmartCollectionAsContentOwnerProxy: (0x15d408): a
    /// non-nil proxy trips the "Sanity check" assert (m:556,
    /// 0x5d4fe0) and the flow continues; when contentResetPending is
    /// NO the selected-variants rowID snapshot runs and the pending
    /// flag sets; a DETACHED smart does NOT become the proxy (the
    /// 0x15d54c tbnz) - an attached one does.
    public func setSmartCollectionAsContentOwnerProxy(
        _ smart: MOSmartCollection
    ) {
        if contentOwnerProxy != nil {
            assertionFailure("Sanity check (MOProjectCollection.m:556, 0x5d4fe0)")
        }
        if !contentResetPending {
            selectedIndexesSnapshotCalls += 1
            contentResetPending = true
        }
        if !smart.isDetachedFromProject {
            setContentOwnerProxy(smart)
        }
    }

    /// Measured unsetSmartCollectionAsContentOwnerProxy: (0x15d578):
    /// the proxy clears only when it IS the given smart (the pointer
    /// identity gate).
    public func unsetSmartCollectionAsContentOwnerProxy(
        _ smart: MOSmartCollection
    ) {
        if contentOwnerProxy === smart {
            setContentOwnerProxy(nil)
        }
    }

    // MARK: - The variant/image link inserts and the persisted links

    /// Measured readPersistedVariantLinks (0x15d1b4): [[self
    /// managedObjectContext] variantLinksForUserProject:] - the
    /// context's variant-links query (unported, the demand records).
    public internal(set) var readPersistedVariantLinksCalls = 0
    public override func readPersistedVariantLinks() -> [BaseObject] {
        readPersistedVariantLinksCalls += 1
        return []
    }

    /// Measured insertNewVariantLink (0x15d200): [context
    /// insertNewObjectForEntityNamed:[MOVariantInCollection
    /// entityName] (classref 0x669af8) asTransient:YES] - the new
    /// transient link returns. The insert machinery is unported; the
    /// demand records.
    public internal(set) var insertNewVariantLinkCalls = 0
    public override func insertNewVariantLink() -> BaseObject? {
        insertNewVariantLinkCalls += 1
        return nil
    }

    /// Measured insertNewImageLink (0x15c2d0): [context
    /// insertNewObjectForEntityNamed:[MOImageInCollection
    /// entityName] (classref 0x6697f0) asTransient:YES] - the
    /// MOSmartCollection.insertNewImageLink twin (m29).
    public internal(set) var insertNewImageLinkCalls = 0
    public override func insertNewImageLink() -> BaseObject? {
        insertNewImageLinkCalls += 1
        return nil
    }

    // MARK: - The proxy-forwarding filter family (0x15eec0/0x15ef64)

    /// Measured unfilter (0x15eec0): a non-nil content owner proxy
    /// forwards to the proxy's own unfilter; a nil proxy forwards to
    /// super (the MOCollection law).
    public override func unfilter() -> NSPredicate? {
        if let proxy = contentOwnerProxy {
            return proxy.unfilter()
        }
        return super.unfilter()
    }

    /// Measured filter (0x15ef64): the unfilter twin - the proxy's
    /// own filter when set, else the MOCollection compound.
    public override func filter() -> NSPredicate? {
        if let proxy = contentOwnerProxy {
            return proxy.filter()
        }
        return super.filter()
    }

    // MARK: - The user-collections walks (0x15ba00/0x15bd54/0x15bf68)

    /// Measured userCollections (0x15ba00): the children walk keeping
    /// the USER collections - skipping [self catalogCollection] (the
    /// pointer compare), the allImagesCollection, the
    /// MOCatalogFolderCollection kind (classref 0x669ba0), the
    /// lastCapturesCollection AND the children whose PARENT is it, the
    /// lastImportsCollection and the children whose parent is it, and
    /// the trashCollection. The isEqual: compares render as identity -
    /// the built-in getters answer the mirror stand-ins; the parent
    /// compares only fire when the built-in answers non-nil (an
    /// unset mirror is the port's stand-in for the CD fault that
    /// never answers nil in the original).
    public var userCollections: [CollectionBase] {
        let catalog = catalogCollection
        let allImages = allImagesCollection
        let lastCaptures = lastCapturesCollection
        let lastImports = lastImportsCollection
        let trash = trashCollection
        return children.filter { child in
            if child === catalog { return false }
            if child === allImages { return false }
            if child is MOCatalogFolderCollection { return false }
            if child === lastCaptures { return false }
            if let lastCaptures = lastCaptures, child.parent === lastCaptures { return false }
            if child === lastImports { return false }
            if let lastImports = lastImports, child.parent === lastImports { return false }
            if child === trash { return false }
            return true
        }
    }

    /// Measured cloudCollections (0x15bd54): the children walk keeping
    /// the MOCloudCollection-kind children (classref 0x669810) minus
    /// the catalogCollection. The cloud-collection class is unported -
    /// no child can pass the kind test in the port; the walk answers
    /// empty.
    public var cloudCollections: [CollectionBase] {
        _ = catalogCollection
        return []
    }

    /// Measured folderCollectionsIncludingTransient: (0x15bf68): the
    /// allCollections walk skipping the seven built-ins
    /// (trash/capture/allImages/lastCaptures/lastImports/moveTo/
    /// process, isEqual: each); the including flag gates the
    /// per-entry isTransient filter - with YES the filter is SKIPPED
    /// entirely (the 0x15c1f0 tbnz jumps past the isTransient test,
    /// reusing the branch's w0), with NO a transient entry skips.
    public func folderCollectionsIncludingTransient(_ including: Bool) -> [MOCollection] {
        let skips: [MOCollection?] = [
            trashCollection, captureCollection, allImagesCollection,
            lastCapturesCollection, lastImportsCollection,
            moveToCollection, processCollection,
        ]
        return allCollections.filter { entry in
            if skips.contains(where: { $0 === entry }) { return false }
            if !including && entry.isTransient { return false }
            return true
        }
    }

    /// Measured allFolderCollections (0x15c2c0): the tail call with
    /// YES.
    public var allFolderCollections: [MOCollection] {
        folderCollectionsIncludingTransient(true)
    }

    /// Measured nonTransientFolderCollections (0x15c2c8): the tail call
    /// with NO.
    public var nonTransientFolderCollections: [MOCollection] {
        folderCollectionsIncludingTransient(false)
    }

    // MARK: - The insertion family (0x15b554/0x15b5d0/0x15beec)

    /// The recorded class-factory demands: [cls
    /// collectionWithName:parent:] (0x443ac0) and [cls
    /// collectionWithName:parent:transient:index:] (0x443b00) - the CD
    /// creation machinery is unported; the demands record and nil
    /// answers.
    public internal(set) var collectionWithNameParentCalls = 0
    public internal(set) var collectionWithNameParentTransientIndexCalls = 0

    /// Measured insertUserCollectionNamed:class: (0x15b554): the
    /// "userCollections" KVO bracket (CFString 0x5e92e0) around the
    /// class factory [cls collectionWithName:name parent:self].
    public func insertUserCollectionNamed(
        _ name: String, class collectionClass: AnyClass
    ) -> CollectionBase? {
        willChangeValue(forKey: "userCollections")
        collectionWithNameParentCalls += 1
        didChangeValue(forKey: "userCollections")
        return nil
    }

    /// Measured insertUserCollectionNamed:class:atIndex: (0x15b5d0):
    /// the index resolves against the user collections' position in
    /// the children - when index < [userCollections count], the
    /// neighbor at that index maps through [children
    /// indexOfObject:neighbor]; otherwise the insertion index is
    /// [children count]; then the "userCollections" bracket around
    /// [cls collectionWithName:name parent:self
    /// transient:[self isTransient] index:resolvedIndex].
    public func insertUserCollectionNamed(
        _ name: String, class collectionClass: AnyClass, at index: Int
    ) -> CollectionBase? {
        let users = userCollections
        let resolved: Int
        if index < users.count {
            resolved = children.firstIndex { $0 === users[index] } ?? children.count
        } else {
            resolved = children.count
        }
        willChangeValue(forKey: "userCollections")
        collectionWithNameParentTransientIndexCalls += 1
        didChangeValue(forKey: "userCollections")
        return nil
    }

    /// Measured insertFolderCollectionNamed:class: (0x15beec): the
    /// "foldersCollections" KVO bracket (CFString 0x5e9320 - the
    /// plural "folders" is the original's own key) around the plain
    /// factory [cls collectionWithName:name parent:self].
    public func insertFolderCollectionNamed(
        _ name: String, class collectionClass: AnyClass
    ) -> CollectionBase? {
        willChangeValue(forKey: "foldersCollections")
        collectionWithNameParentCalls += 1
        didChangeValue(forKey: "foldersCollections")
        return nil
    }

    // MARK: - catalogCollection (0x15b6f8)

    /// Measured catalogCollection (0x15b6f8): the block built and
    /// performed on the main thread with waitUntilDone (POBlockOps
    /// classref 0x6698e0, 0x45a4c0). The block (invoke 0x15b828): a
    /// NON-root project answers ITSELF; the catalog root answers the
    /// _catalogCollection ivar (slot 0x66c2f8) when set, otherwise
    /// fetches ([[context] objectsOfType:[MOCatalogInternalImagesCollection
    /// entityName] (classref 0x669db8)] anyObject) or creates ([context
    /// insertNewObjectForEntityNamed:] + setName:@"Catalog" (CFString
    /// 0x5e9300) + setParent:self) into the ivar. The port renders the
    /// block synchronously: the non-root SELF answer and the ivar
    /// answer are real; the fetch-or-create records (the class is
    /// unported).
    public internal(set) var catalogCollectionBlockCalls = 0
    public internal(set) var catalogCollectionFetchOrCreateCalls = 0
    public var catalogCollection: CollectionBase? {
        catalogCollectionBlockCalls += 1
        if !isCatalogRootProject { return self }
        if let stored = storedCatalogCollection { return stored }
        catalogCollectionFetchOrCreateCalls += 1
        return nil
    }

    // MARK: - The image-fetch family (0x15c348/0x15c8b0/0x15cd18)

    /// Measured imageIDsToFetchForCatalog (0x15c348): the db's
    /// syncReading:error: query over the document content's root
    /// collection (the rootCollectionHasBeenSet checks), with the
    /// logAtFile:andLine:withMessage:/closeDueToError: failure paths -
    /// the sqlite layer is unported; the demand records and the empty
    /// ID set answers.
    public internal(set) var imageIDsToFetchForCatalogCalls = 0
    public func imageIDsToFetchForCatalog() -> [Int64] {
        imageIDsToFetchForCatalogCalls += 1
        return []
    }

    /// Measured imageIDsToFetchForSession (0x15c8b0): the db/_ent/rowid
    /// machinery (the trash collection's rowid among the entity
    /// numbers) - unported; the demand records and the empty ID set
    /// answers.
    public internal(set) var imageIDsToFetchForSessionCalls = 0
    public func imageIDsToFetchForSession() -> [Int64] {
        imageIDsToFetchForSessionCalls += 1
        return []
    }

    /// Measured fetchImages (0x15cd18): the document-type dispatch - 1
    /// (catalog) fetches through imageIDsToFetchForCatalog, otherwise
    /// imageIDsToFetchForSession - then [[context] objectsForClass:
    /// MOImage (classref 0x669800) withRowIDs:] (0x458b60). The object
    /// machinery is unported; the demands record and the empty set
    /// answers.
    public internal(set) var fetchImagesCalls = 0
    public func fetchImages() -> [BaseObject] {
        fetchImagesCalls += 1
        if let document = owningDocument as? SessionBase, document.documentType == 1 {
            _ = imageIDsToFetchForCatalog()
        } else {
            _ = imageIDsToFetchForSession()
        }
        return []
    }

    // MARK: - The content getters (milestone 35: 0x15d5e8..0x15e3a4)

    /// The proxy-manipulation warning (CFString 0x5e94c0, the
    /// POAssertionHandler failure the content-subset getters raise
    /// when a smart collection is the selected collection): "In
    /// general the project should not be directly manipulated using
    /// its content 'subsets' when a smart collection is the selected
    /// collection". The original's handler logs and CONTINUES; the
    /// port rides assertionFailure (traps in Debug - tests never set
    /// a proxy over these getters).
    private static let proxyManipulationWarning =
        "In general the project should not be directly manipulated using its content "
        + "'subsets' when a smart collection is the selected collection"

    /// Measured initContent (0x15d5e8): the main-thread assert;
    /// [self fetchImages]; the transient MOImageInCollection batch
    /// ([context insertNewObjectsForEntityNamed: numberOfObjects:
    /// [images count] asTransient:1], classref 0x6697f0); a discarded
    /// [NSDate timeIntervalSinceReferenceDate] clock probe
    /// (classref 0x6699d0); the per-image finalize +
    /// setCollection:self loop; the proxy save/clear bracket;
    /// [[CollectionContent alloc] initWithImageLinks:forCollection:]
    /// (0x450280) + setContent:; the selected/compare rowID
    /// snapshots over [self resultingVariants] (each demanded TWICE -
    /// the rowIDs from the first call, the indexes from the second);
    /// [self checkPrimaryAndCompareVariants] (0x443060); the proxy
    /// restore. The image/link machinery is unported - the batch
    /// demand records and the real CollectionContent build runs over
    /// the empty link set.
    public internal(set) var checkPrimaryAndCompareVariantsCalls = 0
    public override func initContent() {
        initContentCalls += 1
        let images = fetchImages()
        transientImageLinkInsertCalls += 1
        for image in images {
            finalizeTransientImageInCollectionWithImageCalls += 1
            setCollectionOnLinkCalls += 1
            _ = image
        }
        let savedProxy = contentOwnerProxy
        setContentOwnerProxy(nil)
        let content = CollectionContent(links: [], forCollection: self)
        setContent(content)
        if let rv1 = resultingVariants() as? CollectionContentVariantsWithSelection,
           let rv2 = resultingVariants() as? CollectionContentVariantsWithSelection {
            setSelectedVariantRowIDs(
                rv1.rowIDs(at: rv2.selectedIndexes).map { Int64(bitPattern: $0) })
        }
        if let rv3 = resultingVariants() as? CollectionContentVariantsWithSelection,
           let rv4 = resultingVariants() as? CollectionContentVariantsWithSelection {
            setCompareVariantsRowIDs(
                rv3.rowIDs(at: rv4.compareVariantsIndexes())
                    .map { Int64(bitPattern: $0) })
        }
        checkPrimaryAndCompareVariantsCalls += 1
        setContentOwnerProxy(savedProxy)
    }

    /// The per-image finalizeTransientImageInCollectionWithImage:
    /// (0x44ae40) demand record of the initContent loop.
    public internal(set) var finalizeTransientImageInCollectionWithImageCalls = 0
    /// The [link setCollection:self] (0x462a00) demand record of the
    /// initContent loop.
    public internal(set) var setCollectionOnLinkCalls = 0

    /// Measured imageLinks (0x15da34): the proxy-set assert
    /// (POAssertionHandler, MOProjectCollection.m:646) then the
    /// main-thread assert, then the super forward (objc_msgSendSuper2)
    /// to the MOCollection chain [[self content] imageLinks].
    public override func imageLinks() -> CollectionContentImageLinks? {
        if contentOwnerProxy != nil {
            assertionFailure(Self.proxyManipulationWarning)
        }
        return super.imageLinks()
    }

    /// Measured unfilteredVariants (0x15db08): the same law over
    /// MOProjectCollection.m:651.
    public override func unfilteredVariants() -> CollectionContentVariants? {
        if contentOwnerProxy != nil {
            assertionFailure(Self.proxyManipulationWarning)
        }
        return super.unfilteredVariants()
    }

    /// Measured resultingVariants (0x15dbdc): the same law over
    /// MOProjectCollection.m:656.
    public override func resultingVariants() -> CollectionContentVariants? {
        if contentOwnerProxy != nil {
            assertionFailure(Self.proxyManipulationWarning)
        }
        return super.resultingVariants()
    }

    /// Measured selectedVariants (0x15dcb0): a proxy set answers the
    /// PROXY's own selectedVariants (the smart inherits the
    /// MOCollection chain over its own content slot); a nil proxy
    /// forwards to the super chain.
    public override func selectedVariants() -> [Any]? {
        if let proxy = contentOwnerProxy {
            return proxy.selectedVariants()
        }
        return super.selectedVariants()
    }

    /// Measured compareVariants (0x15dd54): the selectedVariants twin.
    public override func compareVariants() -> [Any]? {
        if let proxy = contentOwnerProxy {
            return proxy.compareVariants()
        }
        return super.compareVariants()
    }

    /// Measured primaryVariant (0x15ddf8): a proxy set answers the
    /// proxy's own; a nil proxy forwards to the CollectionBase
    /// rowid-backed getter (0x61c38).
    public override var primaryVariant: BaseObject? {
        if let proxy = contentOwnerProxy {
            return proxy.primaryVariant
        }
        return super.primaryVariant
    }

    /// Measured setPrimaryVariant: (0x15de9c): a proxy set forwards to
    /// the proxy and ENDS (no super); a nil proxy forwards into the
    /// super chain - the MOCollection setter law (0x11ff78,
    /// milestone 55) intercepts before the CollectionBase store
    /// (0x61d14) its _setPrimaryVariant: tail reaches.
    public override func setPrimaryVariant(_ value: BaseObject?) {
        if let proxy = contentOwnerProxy {
            proxy.setPrimaryVariant(value)
            return
        }
        super.setPrimaryVariant(value)
    }

    /// Measured setSelectedVariants:withPrimaryVariant: (0x15df40): a
    /// proxy set forwards to the proxy (the smart's own m29 law);
    /// a nil proxy forwards to the MOCollection base (0x125fd0, the
    /// main-thread assert + the per-variant selection build).
    public override func setSelectedVariants(
        _ variants: [Any], withPrimaryVariant primary: Any?
    ) {
        if let proxy = contentOwnerProxy {
            proxy.setSelectedVariants(variants, withPrimaryVariant: primary)
            return
        }
        super.setSelectedVariants(variants, withPrimaryVariant: primary)
    }

    /// Measured variantCount (0x15e004): the constant zero (x0 = 0) -
    /// the project itself carries no variants.
    public override func variantCount() -> Int { 0 }

    /// Measured countOfVariants (0x15e00c): the content feeds
    /// variantCountForFilter: with [super unfilter] (the
    /// objc_msgSendSuper2 forward, NOT the proxy-forwarding own
    /// override), under the main-thread assert.
    public override func countOfVariants() -> Int {
        let content = self.content
        let un = super.unfilter()
        return (content as? CollectionContent)?.variantCountForFilter(un) ?? 0
    }

    /// Measured variants (0x15e094): a proxy set answers
    /// [[self content] variantsForFilter:[super unfilter]] (0x472c20);
    /// a nil proxy forwards to the MOCollection chain
    /// [[[content] unfilteredVariants] allVariants].
    public override func variants() -> [Any]? {
        if contentOwnerProxy != nil {
            let content = self.content
            let un = super.unfilter()
            return (content as? CollectionContent)?.variantsForFilter(un) ?? []
        }
        return super.variants()
    }

    /// Measured filteredVariants (0x15e170): the variants twin over
    /// [super filter] (the full compound).
    public override func filteredVariants() -> [Any]? {
        if contentOwnerProxy != nil {
            let content = self.content
            let fl = super.filter()
            return (content as? CollectionContent)?.variantsForFilter(fl) ?? []
        }
        return super.filteredVariants()
    }

    /// Measured images (0x15e24c): a proxy set answers
    /// [[self content] imagesForVariantFilter:[super unfilter]]
    /// (0x44e660); a nil proxy forwards to the MOCollection chain.
    public override func images() -> [Any]? {
        if contentOwnerProxy != nil {
            let content = self.content
            let un = super.unfilter()
            return (content as? CollectionContent)?
                .imagesForVariantFilter(un).map { $0 } ?? []
        }
        return super.images()
    }

    /// Measured filteredImages (0x15e328): the images twin over
    /// [super filter].
    public override func filteredImages() -> [Any]? {
        if contentOwnerProxy != nil {
            let content = self.content
            let fl = super.filter()
            return (content as? CollectionContent)?
                .imagesForVariantFilter(fl).map { $0 } ?? []
        }
        return super.filteredImages()
    }

    // MARK: - The mutators (milestone 36: 0x15e404..0x15ed20)

    /// The detached-smarts walk helper: the mutable set's members as
    /// smart collections.
    private var detachedSmarts: [MOSmartCollection] {
        (detachedSmartCollections?.allObjects as? [MOSmartCollection]) ?? []
    }

    /// Measured addVariants: (0x15e404): the [super addVariants:]
    /// forward comes FIRST (objc_msgSendSuper2, before any local
    /// work), then the detached-smarts walk ([smart
    /// projectAddVariants:variants], 0x45bd00), then the keyword
    /// accumulation - the per-variant valueForKey/cast:/
    /// componentsSeparatedByString: walk into a mutable set
    /// (classref 0x6697c0) - and the document keyword-cache update:
    /// the library's isKeywordStringInLibrary: filter
    /// (predicateWithBlock:, 0x45aec0) drops the known strings, and
    /// when unknown strings remain they feed
    /// keywordLibraryByAddingKeywordStrings: (0x453d80) +
    /// updateKeywordLibrary: (0x4714e0) on
    /// [[self document] documentKeywordCache]. The keyword machinery
    /// is unported - the demand records; the super forward and the
    /// detached walk are real.
    public internal(set) var keywordAccumulationCalls = 0
    public override func addVariants(_ variants: [Any]) {
        super.addVariants(variants)
        for smart in detachedSmarts {
            smart.projectAddVariants(variants)
        }
        keywordAccumulationCalls += 1
    }

    /// Measured removeVariants: (0x15e800): the DETACHED WALK comes
    /// first ([smart projectRemoveVariants:variants], 0x45bd40),
    /// THEN the [super removeVariants:] forward - the reverse of the
    /// addVariants: order.
    public override func removeVariants(_ variants: [Any]) {
        for smart in detachedSmarts {
            smart.projectRemoveVariants(variants)
        }
        super.removeVariants(variants)
    }

    /// Measured childDidRemoveVariantLinks: (0x15e938): for each
    /// removed link the variant no longer referenced by THIS project
    /// - none of [variant collectionLinks] answers a collection
    /// whose [project] is self - collects into a
    /// arrayWithCapacity: array; a non-empty collection runs
    /// [self removeVariants:] then [self refilter] (0x45d2c0). The
    /// link/variant machinery is unported - the demand records.
    public internal(set) var childDidRemoveVariantLinksCalls = 0
    public func childDidRemoveVariantLinks(_ links: [Any]) {
        childDidRemoveVariantLinksCalls += 1
    }

    /// Measured removeAllImages (0x15ebc4): the detached-smarts walk
    /// ([smart removeAllImages], 0x45d860 - the smart's own empty
    /// stub), then the [super removeAllImages] forward.
    public override func removeAllImages() {
        for smart in detachedSmarts {
            smart.removeAllImages()
        }
        super.removeAllImages()
    }

    /// Measured deleteFromManagedObjectContext_keepImageSettings:
    /// (0x15ecd4): the walk rides a COPY of the detached set
    /// ([[self detachedSmartCollections] copy]) so the cascade may
    /// mutate the set - each smart deletes itself
    /// (deleteFromManagedObjectContext_keepImageSettings:,
    /// 0x4472c0 - the smart's own m29 cascade) - then the [super
    /// deleteFromManagedObjectContext_keepImageSettings:] forward.
    public override func deleteFromManagedObjectContext(
        keepImageSettings: Bool
    ) {
        for smart in detachedSmarts {
            smart.deleteFromManagedObjectContext(keepImageSettings: keepImageSettings)
        }
        super.deleteFromManagedObjectContext(keepImageSettings: keepImageSettings)
    }

    // MARK: - The KVO override family (milestone 37: 0x15f1ec..0x161340)

    /// The recorded undo-manager bracket demands (the
    /// [[self undoManager] disableUndoRegistration:] /
    /// enableUndoRegistration: pairs, 0x470be0/0x448220/0x448c80).
    public internal(set) var undoRegistrationBracketCalls = 0

    /// The recorded variantCount KVO bracket demands - the
    /// willChangeValueForKey:@"variantCount" (CFString 0x5e7200)
    /// notifications the family issues on the allImages, trash and
    /// catalog collections.
    public internal(set) var variantCountWillChangeBracketCalls = 0
    public internal(set) var variantCountDidChangeBracketCalls = 0

    /// The recorded deep-notification demands of the family (the
    /// per-link image/variant walks and the
    /// collectionLinks/imageLinksAtIndexes machinery).
    public internal(set) var kvoDeepNotificationCalls = 0

    /// Measured willChangeValueForKey: (0x15f1ec): a proxy for the
    /// key (contentOwnerProxyForKey: - the four forwarding keys)
    /// answers the PROXY's own notification and the flow ENDS (no
    /// super); a "trashCollection" key (CFString 0x5d37c0) on a
    /// documentType==0 project that IS the document content's root
    /// collection re-collects every content imageLink's variants and
    /// re-adds them under the undo-registration bracket
    /// ([[self undoManager] disableUndoRegistration:] ...
    /// [self addVariants:collected] ... enableUndoRegistration:);
    /// every other path forwards to [super willChangeValueForKey:].
    public override func willChangeValue(forKey key: String) {
        if let proxy = contentOwnerProxyForKey(key) {
            proxy.willChangeValue(forKey: key)
            return
        }
        if key == "trashCollection",
           let document = owningDocument as? SessionBase,
           document.documentType == 0,
           (owningDocument as? MOCatalog)?.documentContent.rootCollection === self {
            kvoDeepNotificationCalls += 1
            undoRegistrationBracketCalls += 1
            addVariants([])
        }
        super.willChangeValue(forKey: key)
    }

    /// Measured didChangeValueForKey: (0x15f4b8): the same law with a
    /// nil-document guard on the trashCollection branch.
    public override func didChangeValue(forKey key: String) {
        if let proxy = contentOwnerProxyForKey(key) {
            proxy.didChangeValue(forKey: key)
            return
        }
        if key == "trashCollection",
           owningDocument != nil,
           let document = owningDocument as? SessionBase,
           document.documentType == 0,
           (owningDocument as? MOCatalog)?.documentContent.rootCollection === self {
            kvoDeepNotificationCalls += 1
            undoRegistrationBracketCalls += 1
            addVariants([])
        }
        super.didChangeValue(forKey: key)
    }

    /// Measured willChange:valuesAtIndexes:forKey: (0x15f7a4): the
    /// proxy branch forwards verbatim and ends; then
    /// [super willChange:valuesAtIndexes:forKey:] runs; then the
    /// extra law - a REPLACEMENT change (NSKeyValueChange 3) on the
    /// "imageLinks" key of the catalog root pre-notifies the
    /// allImages, trash and catalog collections
    /// (willChangeValueForKey:@"variantCount") and walks the affected
    /// links' variants through
    /// variantsCountChangedForImage:by:; a REPLACEMENT change on the
    /// "allCollections" key walks the affected collections through
    /// shouldUpdateOnImageInCollectionChangesForCollection:
    /// changeKind: and notifies
    /// collection:willChange:imageLinksAtIndexes: over the content's
    /// full link range.
    public override func willChange(
        _ change: NSKeyValueChange, valuesAt indexes: IndexSet, forKey key: String
    ) {
        if let proxy = contentOwnerProxyForKey(key) {
            proxy.willChange(change, valuesAt: indexes, forKey: key)
            return
        }
        super.willChange(change, valuesAt: indexes, forKey: key)
        guard change == .replacement else { return }
        if key == "imageLinks" && isCatalogRootProject {
            variantCountWillChangeBracketCalls += 1
            kvoDeepNotificationCalls += 1
        } else if key == "allCollections" {
            let affected = (allCollections as NSArray).objects(at: indexes)
            for case let collection as MOCollection in affected {
                if shouldUpdateOnImageInCollectionChanges(
                    collection, changeKind: Int(NSKeyValueChange.replacement.rawValue)) {
                    collectionWillChangeImageLinksBracketCalls += 1
                }
            }
        }
    }

    /// Measured didChange:valuesAtIndexes:forKey: (0x15fc74): the
    /// twin - the REPLACEMENT-on-imageLinks branch runs the
    /// variantCount DID bracket on the built-ins.
    public override func didChange(
        _ change: NSKeyValueChange, valuesAt indexes: IndexSet, forKey key: String
    ) {
        if let proxy = contentOwnerProxyForKey(key) {
            proxy.didChange(change, valuesAt: indexes, forKey: key)
            return
        }
        super.didChange(change, valuesAt: indexes, forKey: key)
        guard change == .replacement else { return }
        if key == "imageLinks" && isCatalogRootProject {
            variantCountDidChangeBracketCalls += 1
            kvoDeepNotificationCalls += 1
        } else if key == "allCollections" {
            let affected = (allCollections as NSArray).objects(at: indexes)
            for case let collection as MOCollection in affected {
                if shouldUpdateOnImageInCollectionChanges(
                    collection, changeKind: Int(NSKeyValueChange.replacement.rawValue)) {
                    collectionDidChangeImageLinksBracketCalls += 1
                }
            }
        }
    }

    /// The recorded collection:willChange:/didChange:
    /// imageLinksAtIndexes: bracket demands.
    public internal(set) var collectionWillChangeImageLinksBracketCalls = 0
    public internal(set) var collectionDidChangeImageLinksBracketCalls = 0

    /// Measured variantsWillChange:valuesAtIndexes:forImage:
    /// inImageLink: (0x160154): the pure [super ...] forward.
    public func variantsWillChange(
        _ change: NSKeyValueChange, valuesAtIndexes indexes: IndexSet,
        forImage image: BaseObject, inImageLink link: BaseObject
    ) {
        // the msgSendSuper2 forward to the MOCollection notification
        // chain (unported base machinery - the demand records)
        kvoDeepNotificationCalls += 1
    }

    /// Measured variantsDidChange:valuesAtIndexes:forImage:
    /// inImageLink: (0x160188): the [super ...] forward, then on the
    /// catalog root the full variantCount bracket - the three
    /// built-ins' willChangeValueForKey: bracket,
    /// [variantsCountChangedForImage:by:] over the image's variants,
    /// and the didChangeValueForKey: bracket.
    public func variantsDidChange(
        _ change: NSKeyValueChange, valuesAtIndexes indexes: IndexSet,
        forImage image: BaseObject, inImageLink link: BaseObject
    ) {
        kvoDeepNotificationCalls += 1
        guard isCatalogRootProject else { return }
        variantCountWillChangeBracketCalls += 1
        variantCountDidChangeBracketCalls += 1
    }

    /// Measured variantsCountChangedForImage:by: (0x160330): the
    /// per-image counter bookkeeping - a TRASHED image adds the
    /// delta to the _trashVariantCount ivar (slot 0x66c300), any
    /// other image adds it to _allImagesVariantCount (slot
    /// 0x66c2fc); an INSIDE-CATALOG image additionally adds it to
    /// _insideCatalogVariantCount (slot 0x66c304). The m32 ivar
    /// loads (0x1617d8/0x1617e8/0x1617f8) render the stores.
    public func variantsCountChangedForImage(_ image: BaseObject, by delta: Int64) {
        // The image's isTrashed/isInsideCatalog surfaces ride the
        // unported row machinery; the port applies the deltas to the
        // measured counter laws through the trashed/inside flags the
        // tests set.
        if imageTrashFlags[image] == true {
            trashVariantCount = NSNumber(
                value: (trashVariantCount?.int64Value ?? 0) + delta)
        } else {
            allImagesVariantCount = NSNumber(
                value: (allImagesVariantCount?.int64Value ?? 0) + delta)
        }
        if imageInsideCatalogFlags[image] == true {
            insideCatalogVariantCount = NSNumber(
                value: (insideCatalogVariantCount?.int64Value ?? 0) + delta)
        }
    }

    /// The test-side stand-ins for the image membership flags the
    /// counter law reads ([image isTrashed] 0x4534a0 /
    /// [image isInsideCatalog] 0x4528c0).
    public var imageTrashFlags: [BaseObject: Bool] = [:]
    public var imageInsideCatalogFlags: [BaseObject: Bool] = [:]

    /// Measured variantPropertyChanged:forKey:oldValue:newValue:
    /// (0x1603b4): the proxy branch forwards to the proxy and ends;
    /// then [super variantPropertyChanged:...] runs; then on the
    /// catalog root the key-branched variantCount brackets (the
    /// boolValue plumbing over the new value and the
    /// isEqualToString: gates, CFStrings 0x5dcfc0-family) - the deep
    /// notification machinery records.
    public func variantPropertyChanged(
        _ variant: BaseObject, forKey key: String, oldValue: Any?, newValue: Any?
    ) {
        if let proxy = contentOwnerProxy {
            proxyIsVariantPropertyChangedForwards += 1
            return
        }
        kvoDeepNotificationCalls += 1
        guard isCatalogRootProject else { return }
        variantCountWillChangeBracketCalls += 1
    }

    /// The proxy-branch forward demand record of
    /// variantPropertyChanged (0x472960 on the proxy).
    public internal(set) var proxyIsVariantPropertyChangedForwards = 0

    /// Measured collection:willChange:imageLinksAtIndexes:
    /// (0x160700): the NSKeyValueChangeRemoval gate (the cmp #3 at
    /// 0x160754), then the
    /// shouldUpdateOnImageInCollectionChanges gate (changeKind 3),
    /// then the affected-links walk ([[content imageLinks]
    /// imageLinksAtIndexes:] -> per link [link image] ->
    /// countOfCollectionsInContainingImage: -> the variants walk) -
    /// the link machinery is unported, the demands record. The m64
    /// MOCollection KVO to-many imageLinks branch sends it.
    public func collectionWillChangeImageLinks(
        _ collection: MOCollection, change: NSKeyValueChange, atIndexes indexes: IndexSet
    ) {
        guard change == .removal,
            shouldUpdateOnImageInCollectionChanges(collection, changeKind: 3) else { return }
        kvoDeepNotificationCalls += 1
    }

    /// Measured collection:didChange:imageLinksAtIndexes:
    /// (0x160940): the NSKeyValueChangeInsertion gate (the cmp #2 at
    /// 0x160994), the twin gate with changeKind 2 and the walk (the
    /// isVariantBased branch over the affected links' variants). The
    /// m64 MOCollection KVO to-many imageLinks branch sends it.
    public func collectionDidChangeImageLinks(
        _ collection: MOCollection, change: NSKeyValueChange, atIndexes indexes: IndexSet
    ) {
        guard change == .insertion,
            shouldUpdateOnImageInCollectionChanges(collection, changeKind: 2) else { return }
        kvoDeepNotificationCalls += 1
    }

    /// Measured countOfCollectionsInContainingImage: (0x160c84): the
    /// count of the image's collectionLinks whose collection's
    /// project is self (the documentType-branched walk over
    /// [image collectionLinks]) - the link machinery is unported,
    /// the demand records and zero answers.
    public internal(set) var countOfCollectionsInContainingImageCalls = 0
    public func countOfCollectionsInContainingImage(_ image: BaseObject) -> Int {
        countOfCollectionsInContainingImageCalls += 1
        return 0
    }

    /// Measured
    /// shouldUpdateOnImageInCollectionChangesForCollection:
    /// changeKind: (0x1610dc): the default YES survives to the
    /// isTransient answer; a SMART ALBUM answers NO (the isSmartAlbum
    /// branch, 0x161304); the session branch (documentType == 0)
    /// gates the session-folder classes down to the temp-folder
    /// isTransient test. The port renders the confirmed gates.
    public func shouldUpdateOnImageInCollectionChanges(
        _ collection: MOCollection, changeKind: Int
    ) -> Bool {
        if collection is MOSmartCollection { return false }
        if collection is MOTempFolderCollection {
            return !collection.isTransient
        }
        return true
    }

    /// Measured -[MOSmartCollection sortOrder] (0x15ee1c): the same
    /// proxy-forwarding law - the proxy's own sortOrder answers when
    /// the proxy is set, else super. The port's stored
    /// CollectionBase sortOrder renders it (a stored property
    /// cannot be overridden by a computed one - the isSmartAlbum
    /// convention).
    ///
    /// Measured -[MOSmartCollection manualSortIndexes] (0x15d990):
    /// the proxy's own manualSortIndexes answer when the proxy is
    /// set, else the MOCollection lazy fetch - the m69 move made
    /// the base member a method, so the forwarding override renders
    /// (the m15-era stored stand-in could not).
    public override func manualSortIndexes() -> [UInt64: Int] {
        if let proxy = contentOwnerProxy {
            return proxy.manualSortIndexes()
        }
        return super.manualSortIndexes()
    }
}
