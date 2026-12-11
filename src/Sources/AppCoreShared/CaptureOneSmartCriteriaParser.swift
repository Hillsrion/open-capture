import DataCore
import Foundation

/// Reads and writes Capture One’s saved MatchOperator criteria.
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
        criteria(from: xml).flatMap(legacyPredicate(from:))
    }

    static func legacyPredicate(from criteria: SmartAlbumCriteria) -> COFilterPredicate? {
        let rules = criteria.groups.flatMap(\.rules).filter(\.enabled)
        if rules.isEmpty { return COFilterPredicate() }
        guard rules.count == 1, let rule = rules.first, rule.comparison == .equal,
              let value = Int(rule.value) else { return nil }
        switch rule.field {
        case .rating: return COFilterPredicate(minRating: value, maxRating: value)
        case .colorTag: return COFilterPredicate(colorTags: [value])
        default: return nil
        }
    }

    public static func criteria(from xml: String?) -> SmartAlbumCriteria? {
        guard let xml, !xml.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return SmartAlbumCriteria()
        }
        guard let document = try? XMLDocument(xmlString: xml, options: [.nodeLoadExternalEntitiesNever]),
              document.dtd == nil, let root = document.rootElement(), let join = join(of: root) else { return nil }
        var groups: [SmartAlbumCriteria.Group] = []
        for child in elements(in: root) {
            if child.name == "Condition", let rule = rule(from: child) {
                // The native reader wraps a root condition in a single-filter OR group.
                groups.append(.init(join: .any, rules: [rule]))
            } else if let groupJoin = Self.join(of: child) {
                let children = elements(in: child)
                let rules = children.compactMap(rule(from:))
                guard rules.count == children.count else { return nil }
                groups.append(.init(join: groupJoin, rules: rules))
            } else {
                return nil
            }
        }
        return SmartAlbumCriteria(join: join, groups: groups)
    }

    public static func xml(from criteria: SmartAlbumCriteria) -> String? {
        guard criteria.isValid else { return nil }
        let groups = criteria.groups.filter { !$0.rules.isEmpty }
        if groups.isEmpty { return "" }
        let body = groups.map { group in
            let conditions = group.rules.map { rule in
                let key = FilterKey.serializableKey(forModelKey: rule.field.rawValue)
                let value = XMLElement(name: "Criterion", stringValue: rule.value).xmlString
                let enabled = rule.enabled ? "YES" : "NO"
                return "<Condition Enabled=\"\(enabled)\"><Key>\(key)</Key><Operator>\(rule.comparison.rawValue)</Operator>\(value)</Condition>"
            }.joined()
            return "<MatchOperator Kind=\"\(group.join.rawValue)\">\(conditions)</MatchOperator>"
        }.joined()
        return "<?xml version=\"1.0\"?><MatchOperator Kind=\"\(criteria.join.rawValue)\">\(body)</MatchOperator>"
    }

    private static func join(of element: XMLElement) -> SmartAlbumCriteria.Join? {
        guard element.name == "MatchOperator", let kind = element.attribute(forName: "Kind")?.stringValue else {
            return nil
        }
        return SmartAlbumCriteria.Join(rawValue: kind.uppercased())
    }

    private static func rule(from element: XMLElement) -> SmartAlbumCriteria.Rule? {
        guard element.name == "Condition" else { return nil }
        let fields = elements(in: element)
        guard fields.count == 3, Set(fields.compactMap(\.name)) == ["Key", "Operator", "Criterion"],
              fields.allSatisfy({ elements(in: $0).isEmpty }),
              let key = element.elements(forName: "Key").first?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              let operation = element.elements(forName: "Operator").first?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              let code = Int(operation), let comparison = SmartAlbumCriteria.Comparison(rawValue: code),
              let value = element.elements(forName: "Criterion").first?.stringValue else { return nil }
        // Older versions of the port stored this alias. Native serialization writes color_tag_index.
        let modelKey = key == "IB_I_COLOR_TAG_INDEX" ? "color_tag_index" : FilterKey.modelKey(forSerializableKey: key)
        guard let field = SmartAlbumCriteria.Field(rawValue: modelKey) else { return nil }
        let rule = SmartAlbumCriteria.Rule(
            field: field, comparison: comparison,
            value: field == .imageName ? value : value.trimmingCharacters(in: .whitespacesAndNewlines),
            enabled: element.attribute(forName: "Enabled")?.stringValue?.lowercased() != "no"
        )
        return rule.isValid ? rule : nil
    }

    private static func elements(in element: XMLElement) -> [XMLElement] {
        (element.children ?? []).compactMap { $0 as? XMLElement }
    }
}
