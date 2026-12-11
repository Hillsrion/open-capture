import Foundation

/// The two levels of MatchOperator emitted by FilterXMLConverter at 0x8a7d0.
/// The root joins groups, and each group joins its active conditions.
public struct SmartAlbumCriteria {
    public enum Join: String, CaseIterable {
        case all = "AND"
        case any = "OR"

        fileprivate var predicateType: NSCompoundPredicate.LogicalType { self == .all ? .and : .or }
    }

    public enum Field: String, CaseIterable {
        case rating = "basic_rating"
        case colorTag = "color_tag_index"
        case imageName = "displayName"
        case iso = "iso"

        public var operators: [Comparison] {
            switch self {
            case .rating, .iso: return [.equal, .notEqual, .atLeast, .atMost, .less, .greater]
            case .colorTag: return [.equal, .notEqual]
            case .imageName: return [.contains, .notContains, .textEqual, .textNotEqual, .begins, .ends]
            }
        }

        public var defaultValue: String {
            switch self {
            case .rating: return "5"
            case .colorTag: return "4"
            case .imageName: return ""
            case .iso: return "100"
            }
        }

        fileprivate func accepts(_ value: String) -> Bool {
            switch self {
            case .rating: return Int(value).map { (0...5).contains($0) } ?? false
            case .colorTag: return Int(value).map { (0...7).contains($0) } ?? false
            case .imageName: return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value != "--"
            case .iso: return Int(value).map { (0...Int(Int32.max)).contains($0) } ?? false
            }
        }
    }

    public enum Comparison: Int {
        case equal = 0, notEqual, atLeast, atMost, less, greater, contains
        case notContains = 8, begins, ends
        case textEqual = 16, textNotEqual
    }

    public struct Rule: Identifiable {
        public let id = UUID()
        public var field: Field
        public var comparison: Comparison
        public var value: String
        public var enabled: Bool

        public init(field: Field = .rating, comparison: Comparison = .equal, value: String = "5", enabled: Bool = true) {
            self.field = field
            self.comparison = comparison
            self.value = value
            self.enabled = enabled
        }

        public var isValid: Bool {
            field.operators.contains(comparison) && field.accepts(value)
        }
    }

    public struct Group: Identifiable {
        public let id = UUID()
        public var join: Join
        public var rules: [Rule]

        public init(join: Join = .all, rules: [Rule] = [Rule()]) {
            self.join = join
            self.rules = rules
        }
    }

    public var join: Join
    public var groups: [Group]

    public init(join: Join = .all, groups: [Group] = []) {
        self.join = join
        self.groups = groups
    }

    public var isValid: Bool { groups.allSatisfy { $0.rules.allSatisfy(\.isValid) } }

    func makePredicate() -> NSPredicate? {
        let predicates = groups.compactMap { group -> NSPredicate? in
            let filters = FilterGroup()
            filters.setGroupOperator(group.join == .all ? 1 : 0)
            for rule in group.rules where rule.enabled {
                guard let filter = Filter.filter(withModelKey: rule.field.rawValue,
                                                 filterOperator: rule.comparison.rawValue,
                                                 serializedCriterion: rule.value) else { continue }
                filter.active = true
                filters.addFilter(filter)
            }
            return filters.predicate
        }
        return predicates.isEmpty ? nil : NSCompoundPredicate(type: join.predicateType, subpredicates: predicates)
    }
}
