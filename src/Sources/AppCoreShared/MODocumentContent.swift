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
}
