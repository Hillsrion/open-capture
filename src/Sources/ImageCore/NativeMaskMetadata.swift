import Foundation

/// Pure policy for native type-1 UserInfo.Name bytes, not the layer display name.
public enum NativeMaskMetadata {
    private static let maximumParsingBytes = 64 * 1024 * 1024

    private enum UpdateError: LocalizedError {
        case parsingLimitExceeded
        case expectedDictionary
        case invalidJSONObject

        var errorDescription: String? {
            switch self {
            case .parsingLimitExceeded: return "Mask metadata exceeds the supported parsing limit."
            case .expectedDictionary: return "Mask metadata must be a JSON dictionary."
            case .invalidJSONObject: return "Mask metadata contains a value that cannot be written as JSON."
            }
        }
    }

    /// LocalAdjustmentMask 0x9ca0 uses NSNumber.integerValue, including JSON
    /// booleans, with -1 for absent, opaque or nonnumeric values. This is NOT a UUID.
    public static func selectedSubmaskIndex(in data: Data) -> Int {
        (dictionary(in: data)?["SelectedSubmaskIndex"] as? NSNumber)?.intValue ?? -1
    }

    /// The native getter (0x9c1c) accepts NSString only; an empty string is present.
    public static func submaskName(in data: Data) -> String? {
        dictionary(in: data)?["SubmaskName"] as? String
    }

    /// metadataValueForKey (0x9448) reading "MaskGenerator": MOVariant's
    /// defaultSubmaskNameForSubmask: maps the AI generators AISubject,
    /// AIBackground and AISkin onto their own submask templates; any other
    /// drawn mask falls back to the Brush template.
    public static func maskGenerator(in data: Data) -> String? {
        dictionary(in: data)?["MaskGenerator"] as? String
    }

    public static func settingSelectedSubmaskIndex(_ index: Int?, in data: Data) throws -> Data {
        try settingValue(index.map { NSNumber(value: $0) }, forKey: "SelectedSubmaskIndex", in: data)
    }

    public static func settingSubmaskName(_ name: String?, in data: Data) throws -> Data {
        try settingValue(name, forKey: "SubmaskName", in: data)
    }

    /// The AI submasks' generator record (the same native setter, 0x9728).
    /// The segmentation flow writes AISubject / AIBackground / AISkin; the
    /// reader side (defaultSubmaskNameForSubmask:) maps them onto their own
    /// submask templates.
    public static func settingMaskGenerator(_ generator: String?, in data: Data) throws -> Data {
        try settingValue(generator, forKey: "MaskGenerator", in: data)
    }

    private static func dictionary(in data: Data) -> NSDictionary? {
        guard !data.isEmpty, data.count <= maximumParsingBytes else { return nil }
        return (try? JSONSerialization.jsonObject(with: data, options: [])) as? NSDictionary
    }

    /// Native setMetadataValue:forKey: (0x9728) starts an empty dictionary for
    /// zero-length userdata, but refuses malformed/non-dictionary JSON. Callers
    /// decide whether its error is fatal; never discard opaque metadata here.
    private static func settingValue(_ value: Any?, forKey key: String, in data: Data) throws -> Data {
        guard data.count <= maximumParsingBytes else { throw UpdateError.parsingLimitExceeded }
        let updated: NSMutableDictionary
        if data.isEmpty { updated = NSMutableDictionary() }
        else {
            let object = try JSONSerialization.jsonObject(with: data, options: [])
            guard let dictionary = object as? NSDictionary,
                  let copy = dictionary.mutableCopy() as? NSMutableDictionary else {
                throw UpdateError.expectedDictionary
            }
            updated = copy
        }
        if let value { updated[key] = value }
        else { updated.removeObject(forKey: key) }
        guard JSONSerialization.isValidJSONObject(updated) else { throw UpdateError.invalidJSONObject }
        return try JSONSerialization.data(withJSONObject: updated, options: .prettyPrinted)
    }

    /// Removes only the AI metadata recognized by LocalAdjustmentMask (0x682c).
    /// Empty, opaque, nonmatching and oversized inputs are returned verbatim.
    /// Matched updates either complete both native setter passes or throw; this
    /// function does not publish data or mutate the caller's input.
    public static func removingAI(from data: Data) throws -> Data {
        guard !data.isEmpty, data.count <= maximumParsingBytes else { return data }

        // metadataValueForKey (0x9448) uses reading options 0. Its caller ignores
        // lookup errors, so malformed JSON must not become an update error.
        let matches = autoreleasepool { () -> Bool in
            guard let object = try? JSONSerialization.jsonObject(with: data, options: []),
                  let dictionary = object as? NSDictionary,
                  let generator = dictionary["MaskGenerator"] as? String else { return false }
            return generator == "AISubject" || generator == "AIBackground" || generator == "AISkin"
        }
        guard matches else { return data }

        // 0x68c0 / 0xee1c: two NSNull setter calls, in this order, even when the
        // second key is absent. Keep the intermediate Foundation round trip.
        var result = data
        for key in ["MaskGenerator", "SkinOptions"] {
            result = try autoreleasepool {
                try removingValue(forKey: key, from: result)
            }
        }
        return result
    }

    private static func removingValue(forKey key: String, from data: Data) throws -> Data {
        // Pretty printing can expand a bounded input. Never parse an oversized
        // intermediate or return a partially stripped result on this path.
        guard data.count <= maximumParsingBytes else { throw UpdateError.parsingLimitExceeded }
        let object = try JSONSerialization.jsonObject(with: data, options: [])
        guard let dictionary = object as? NSDictionary,
              let updated = dictionary.mutableCopy() as? NSMutableDictionary else {
            throw UpdateError.expectedDictionary
        }
        updated.removeObject(forKey: key)
        // Foundation can parse extreme numbers that its writer rejects with an
        // Objective-C exception (not a catchable Swift Error). Refuse that same
        // update before publication without allowing it to crash the application.
        // Check EACH pass: invalid SkinOptions must fail before pass two removes it.
        guard JSONSerialization.isValidJSONObject(updated) else { throw UpdateError.invalidJSONObject }
        // 0x99b0..0x99c4 passes writing options 1, NOT 0 or sortedKeys. An empty
        // dictionary is still serialized as JSON, never as zero-length userdata.
        return try JSONSerialization.data(withJSONObject: updated, options: .prettyPrinted)
    }
}
