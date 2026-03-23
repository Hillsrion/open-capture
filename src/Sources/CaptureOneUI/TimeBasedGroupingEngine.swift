import Foundation
import AppCoreShared

public enum TimeBasedGroupingInterval: Int, CaseIterable, Identifiable {
    case auto = 0
    case oneHour = 1
    case oneDay = 2
    case oneWeek = 3

    public var id: Int { rawValue }

    public var displayName: String {
        switch self {
        case .auto: return "Auto"
        case .oneHour: return "1 Hour"
        case .oneDay: return "1 Day"
        case .oneWeek: return "1 Week"
        }
    }

    public var seconds: TimeInterval? {
        switch self {
        case .auto: return nil
        case .oneHour: return 60 * 60
        case .oneDay: return 60 * 60 * 24
        case .oneWeek: return 60 * 60 * 24 * 7
        }
    }
}

public final class TimeBasedGroupingEngine {
    public static let shared = TimeBasedGroupingEngine()

    private init() {}

    public func group(variants: [VariantBase], interval: TimeBasedGroupingInterval) -> [CullGroup] {
        let datedVariants = variants.compactMap { variant -> (VariantBase, Date)? in
            guard let date = variant.image?.captureDate else { return nil }
            return (variant, date)
        }
        let undatedVariants = variants.filter { $0.image?.captureDate == nil }

        guard !datedVariants.isEmpty else {
            return undatedVariants.isEmpty ? [] : [CullGroup(name: "Unknown Date", variants: undatedVariants)]
        }

        let sorted = datedVariants.sorted { $0.1 < $1.1 }
        let effectiveInterval = resolveInterval(for: sorted.map { $0.1 }, interval: interval)

        var groups: [CullGroup] = []
        var currentVariants: [VariantBase] = []
        var currentStart = sorted[0].1
        var lastDate = sorted[0].1

        for (variant, date) in sorted {
            if date.timeIntervalSince(lastDate) > effectiveInterval {
                groups.append(CullGroup(name: groupName(for: currentStart, interval: interval, effectiveInterval: effectiveInterval), variants: currentVariants))
                currentVariants = [variant]
                currentStart = date
            } else {
                currentVariants.append(variant)
            }
            lastDate = date
        }

        if !currentVariants.isEmpty {
            groups.append(CullGroup(name: groupName(for: currentStart, interval: interval, effectiveInterval: effectiveInterval), variants: currentVariants))
        }

        if !undatedVariants.isEmpty {
            groups.append(CullGroup(name: "Unknown Date", variants: undatedVariants))
        }

        return groups
    }

    private func resolveInterval(for dates: [Date], interval: TimeBasedGroupingInterval) -> TimeInterval {
        if let fixed = interval.seconds {
            return fixed
        }

        guard dates.count > 1 else {
            return TimeBasedGroupingInterval.oneHour.seconds ?? 3600
        }

        let sortedDates = dates.sorted()
        var gaps: [TimeInterval] = []
        gaps.reserveCapacity(sortedDates.count - 1)
        for index in 1..<sortedDates.count {
            gaps.append(sortedDates[index].timeIntervalSince(sortedDates[index - 1]))
        }

        let medianGap = gaps.sorted()[gaps.count / 2]
        if medianGap >= 60 * 60 * 24 * 2 {
            return TimeBasedGroupingInterval.oneWeek.seconds ?? 60 * 60 * 24 * 7
        }
        if medianGap >= 60 * 60 * 6 {
            return TimeBasedGroupingInterval.oneDay.seconds ?? 60 * 60 * 24
        }
        return TimeBasedGroupingInterval.oneHour.seconds ?? 3600
    }

    private func groupName(for date: Date, interval: TimeBasedGroupingInterval, effectiveInterval: TimeInterval) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale.current

        if interval == .oneWeek || effectiveInterval >= 60 * 60 * 24 * 6 {
            formatter.dateStyle = .medium
            formatter.timeStyle = .none
            return "Week of \(formatter.string(from: date))"
        }

        if interval == .oneDay || effectiveInterval >= 60 * 60 * 12 {
            formatter.dateStyle = .medium
            formatter.timeStyle = .none
            return formatter.string(from: date)
        }

        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}
