import Foundation

/// Reads Capture One's persisted multi-shot metadata from an image model.
public final class SequenceManager {
    public static let shared = SequenceManager()

    private init() {}

    public func detectSequence(in variant: VariantBase) -> SequenceInfo? {
        guard let settings = variant.image?.mcImage?.settings else { return nil }
        return detectSequence(in: settings)
    }

    public func detectSequence(in metadata: [String: Any]) -> SequenceInfo? {
        guard let sequenceID = stringValue(in: metadata, aliases: Self.sequenceIDAliases),
              !sequenceID.isEmpty,
              let currentShot = integerValue(in: metadata, aliases: Self.countAliases),
              let totalShots = integerValue(in: metadata, aliases: Self.totalAliases),
              let rawType = integerValue(in: metadata, aliases: Self.typeAliases),
              let type = SequenceType(rawValue: rawType),
              currentShot > 0,
              totalShots >= currentShot else {
            return nil
        }

        return SequenceInfo(
            sequenceID: sequenceID,
            totalShots: totalShots,
            currentShotNumber: currentShot,
            type: type
        )
    }

    /// Converts ImageIO's nested dictionaries to the four database fields used by
    /// Capture One for multi-shot metadata.
    public func databaseMetadata(from imageProperties: [String: Any]) -> [String: Any] {
        guard let sequence = detectSequence(in: imageProperties) else { return [:] }
        return [
            "ZMULTISHOT_SEQUENCEID": sequence.sequenceID,
            "ZMULTISHOT_TYPE": sequence.type.rawValue,
            "ZMULTISHOT_COUNT": sequence.currentShotNumber,
            "ZMULTISHOT_TOTAL": sequence.totalShots
        ]
    }

    /// Prepares the original external-editor roundtrip entry point.
    public func exportToHeliconFocus(variants: [VariantBase]) {
        guard !variants.isEmpty else { return }
        // Measured BLOCKED(original parity): no 16.7 binary slice contains a
        // Helicon reference (checked AppCoreShared, Main and ModelCore strings),
        // and no external-editor launch surface exists beyond the "Focus Stacking"
        // operation name - the staged-TIFFs/launch/monitor/re-import contract is
        // not statically present, so the port refuses to invent it.
        print("[Sequence] Helicon Focus roundtrip is unavailable for \(variants.count) variants.")
    }

    private func stringValue(in metadata: [String: Any], aliases: [String]) -> String? {
        if let string = value(in: metadata, aliases: aliases) as? String {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return nil
    }

    private func integerValue(in metadata: [String: Any], aliases: [String]) -> Int? {
        guard let value = value(in: metadata, aliases: aliases) else { return nil }
        if let number = value as? NSNumber { return number.intValue }
        if let string = value as? String, let parsed = Int(string) { return parsed }
        return nil
    }

    private func value(in metadata: [String: Any], aliases: [String]) -> Any? {
        for alias in aliases {
            if let value = metadata[alias] { return value }
        }
        let normalizedAliases = Set(aliases.map(normalizedKey))
        for (key, value) in metadata where normalizedAliases.contains(normalizedKey(key)) {
            return value
        }
        for nested in metadata.values {
            if let dictionary = nested as? [String: Any],
               let value = value(in: dictionary, aliases: aliases) {
                return value
            }
        }
        return nil
    }

    private func normalizedKey(_ key: String) -> String {
        key.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    private static let sequenceIDAliases = [
        "ZMULTISHOT_SEQUENCEID", "multishot_sequenceid", "IB_S_MULTISHOT_SEQUENCEID"
    ]
    private static let typeAliases = [
        "ZMULTISHOT_TYPE", "multishot_type", "IB_I_MULTISHOT_TYPE"
    ]
    private static let countAliases = [
        "ZMULTISHOT_COUNT", "multishot_count", "IB_I_MULTISHOT_COUNT"
    ]
    private static let totalAliases = [
        "ZMULTISHOT_TOTAL", "multishot_total", "IB_I_MULTISHOT_TOTAL"
    ]
}

public struct SequenceInfo: Equatable, Codable {
    public let sequenceID: String
    public let totalShots: Int
    public let currentShotNumber: Int
    public let type: SequenceType

    public init(sequenceID: String, totalShots: Int, currentShotNumber: Int, type: SequenceType) {
        self.sequenceID = sequenceID
        self.totalShots = totalShots
        self.currentShotNumber = currentShotNumber
        self.type = type
    }

    public var isComplete: Bool { currentShotNumber == totalShots }
    public var progressDescription: String { "\(currentShotNumber) / \(totalShots) (\(type.displayName))" }
}

/// Exact `ModelCore::MultiShotType` raw values recovered from Capture One 16.7.
public enum SequenceType: Int, Codable, CaseIterable {
    case undefined = -1
    case bracketingShutterTime = 0
    case bracketingAperture = 1
    case bracketingISO = 2
    case hyperfocal = 3
    case timeLapse = 4
    case hdr = 5
    case focusStacking = 6

    public var displayName: String {
        switch self {
        case .undefined: return "Undefined"
        case .bracketingShutterTime: return "Bracketing: Shutter Speed"
        case .bracketingAperture: return "Bracketing: Aperture"
        case .bracketingISO: return "Bracketing: ISO"
        case .hyperfocal: return "Hyperfocal"
        case .timeLapse: return "Time Lapse"
        case .hdr: return "HDR"
        case .focusStacking: return "Focus Stacking"
        }
    }
}
