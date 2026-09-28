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
            // TODO(original parity): recover C1's complete key/operator taxonomy,
            // including nested OR groups and range/text comparisons.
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
