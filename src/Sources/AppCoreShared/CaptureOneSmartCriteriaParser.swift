import DataCore
import Foundation

/// Decodes the verified single-condition subset of Capture One's MatchOperator XML.
public enum CaptureOneSmartCriteriaParser {
    /// Emits only the criterion forms verified against the original session XML.
    public static func xml(from predicate: COFilterPredicate) -> String? {
        guard predicate.searchText == nil else { return nil }
        let prefix = "<?xml version=\"1.0\"?><MatchOperator Kind=\"AND\"><MatchOperator Kind=\"AND\">"
        let suffix = "</MatchOperator></MatchOperator>"
        if let rating = predicate.minRating {
            guard predicate.maxRating == rating, (0...5).contains(rating), predicate.colorTags == nil else { return nil }
            return "\(prefix)<Condition Enabled=\"YES\"><Key>IB_I_BASIC_RATING</Key><Operator>0</Operator><Criterion>\(rating)</Criterion></Condition>\(suffix)"
        }
        guard predicate.maxRating == nil else { return nil }
        if let tags = predicate.colorTags {
            guard tags.count == 1, let tag = tags.first, (0...7).contains(tag) else { return nil }
            return "\(prefix)<Condition Enabled=\"YES\"><Key>IB_I_COLOR_TAG_INDEX</Key><Operator>0</Operator><Criterion>\(tag)</Criterion></Condition>\(suffix)"
        }
        return ""
    }

    public static func predicate(from xml: String?) -> COFilterPredicate? {
        guard let xml, !xml.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return COFilterPredicate()
        }
        guard let data = xml.data(using: .utf8) else { return nil }
        let collector = ConditionCollector()
        let parser = XMLParser(data: data)
        parser.delegate = collector
        guard parser.parse(), collector.conditions.count == 1,
              let condition = collector.conditions.first,
              condition.operatorCode == 0,
              let criterion = Int(condition.criterion) else {
            return nil
        }
        switch condition.key {
        case "IB_I_BASIC_RATING":
            return COFilterPredicate(minRating: criterion, maxRating: criterion)
        case "IB_I_COLOR_TAG_INDEX":
            return COFilterPredicate(colorTags: [criterion])
        default:
            // Measured BLOCKED(original parity): the complete taxonomy is not
            // statically recoverable. The native XML schema is fully measured -
            // FilterXMLConverter deserializes nested MatchOperator groups
            // (Kind AND/OR via _groupOperatorFromXML: 0x8a1cc, recursion through
            // _filterGroupFromXML: 0x8a428) with per-Condition
            // Enabled/Key/Operator/Criterion children (0x8a25c) and builds filters
            // through filterWithModelKey:filterOperator:serializedCriterion:,
            // mapping serializable keys to model keys via +[FilterKey
            // modelKeyForSerializableKey:] 0x84bac over the dispatch_once-built
            // MOVariant(Defaults) key tables (modelKeysForImgCoreKeys 0x8ddfc).
            // The serializable-key namespace measured in AppCoreShared covers the
            // IB_I_* settings vocabulary (BASIC_RATING, WIDTH, HEIGHT, ISO, LENSID,
            // MULTISHOT_*, USER_CROP_*, EXP_*, plus the *_DEFAULT processing keys),
            // but the smart-album UI's criteria registry is Main-side stripped.
            // The port fails closed on unmeasurable shapes rather than guessing a
            // decode; the verified single-condition subset matches the only real
            // native sample (the Sarah document's "Cinq étoiles" album), and its
            // empty-criteria form matches the session All-Images smart collection.
            return nil
        }
    }

    private final class ConditionCollector: NSObject, XMLParserDelegate {
        struct Condition {
            let key: String
            let operatorCode: Int
            let criterion: String
        }

        var conditions: [Condition] = []
        private var enabled = false
        private var currentElement = ""
        private var key = ""
        private var operatorText = ""
        private var criterion = ""

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String]) {
            if elementName == "Condition" {
                enabled = attributeDict["Enabled"]?.uppercased() != "NO"
                key = ""
                operatorText = ""
                criterion = ""
            }
            currentElement = elementName
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard enabled else { return }
            switch currentElement {
            case "Key": key += string
            case "Operator": operatorText += string
            case "Criterion": criterion += string
            default: break
            }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?) {
            if elementName == "Condition", enabled,
               let code = Int(operatorText.trimmingCharacters(in: .whitespacesAndNewlines)) {
                conditions.append(Condition(
                    key: key.trimmingCharacters(in: .whitespacesAndNewlines),
                    operatorCode: code,
                    criterion: criterion.trimmingCharacters(in: .whitespacesAndNewlines)
                ))
            }
            currentElement = ""
        }
    }
}
