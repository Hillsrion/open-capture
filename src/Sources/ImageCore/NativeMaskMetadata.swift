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
