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
        let resolvedInterval = resolveInterval(for: sorted.map { $0.1 }, interval: interval)
        let effectiveInterval = resolvedInterval.seconds ?? 3600

        var groups: [CullGroup] = []
        var currentBucket: Date?
        var currentVariants: [VariantBase] = []

        for (variant, date) in sorted {
            let bucketStart = bucketStartDate(for: date, interval: resolvedInterval, fallbackSeconds: effectiveInterval)
            if let activeBucket = currentBucket, activeBucket != bucketStart {
                groups.append(CullGroup(name: groupName(for: activeBucket, interval: resolvedInterval), variants: currentVariants))
                currentVariants = [variant]
                currentBucket = bucketStart
            } else {
                if currentBucket == nil {
                    currentBucket = bucketStart
                }
                currentVariants.append(variant)
            }
        }

        if let currentBucket, !currentVariants.isEmpty {
            groups.append(CullGroup(name: groupName(for: currentBucket, interval: resolvedInterval), variants: currentVariants))
        }

        if !undatedVariants.isEmpty {
            groups.append(CullGroup(name: "Unknown Date", variants: undatedVariants))
        }

        return groups
    }

    private func resolveInterval(for dates: [Date], interval: TimeBasedGroupingInterval) -> TimeBasedGroupingInterval {
        if interval != .auto {
            return interval
        }

        guard dates.count > 1 else {
            return .oneHour
        }

        let sortedDates = dates.sorted()
        var gaps: [TimeInterval] = []
        gaps.reserveCapacity(sortedDates.count - 1)
        for index in 1..<sortedDates.count {
            gaps.append(sortedDates[index].timeIntervalSince(sortedDates[index - 1]))
        }

        let medianGap = gaps.sorted()[gaps.count / 2]
        if medianGap >= 60 * 60 * 24 * 2 {
            return .oneWeek
        }
        if medianGap >= 60 * 60 * 6 {
            return .oneDay
        }
        return .oneHour
    }

    private func bucketStartDate(for date: Date, interval: TimeBasedGroupingInterval, fallbackSeconds: TimeInterval) -> Date {
        let calendar = Calendar.current
        switch interval {
        case .oneHour:
            let components = calendar.dateComponents([.year, .month, .day, .hour], from: date)
            return calendar.date(from: components) ?? date
        case .oneDay:
            return calendar.startOfDay(for: date)
        case .oneWeek:
            let components = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
            return calendar.date(from: components) ?? calendar.startOfDay(for: date)
        case .auto:
            // Fallback to fixed-interval bucketing when auto cannot resolve (should be rare).
            let bucketIndex = floor(date.timeIntervalSinceReferenceDate / fallbackSeconds)
            return Date(timeIntervalSinceReferenceDate: bucketIndex * fallbackSeconds)
        }
    }

    private func groupName(for date: Date, interval: TimeBasedGroupingInterval) -> String {
        let calendar = Calendar.current
        let formatter = DateFormatter()
        formatter.locale = Locale.current
        // TODO: Align labels with Capture One localized strings once verified (Today/Yesterday/This Week, etc.).

        switch interval {
        case .oneWeek:
            if calendar.isDate(date, equalTo: Date(), toGranularity: .weekOfYear) {
                return "This Week"
            }
            if let lastWeek = calendar.date(byAdding: .weekOfYear, value: -1, to: Date()),
               calendar.isDate(date, equalTo: lastWeek, toGranularity: .weekOfYear) {
                return "Last Week"
            }
            formatter.dateStyle = .medium
            formatter.timeStyle = .none
            return "Week of \(formatter.string(from: date))"
        case .oneDay:
            if calendar.isDateInToday(date) { return "Today" }
            if calendar.isDateInYesterday(date) { return "Yesterday" }
            formatter.dateStyle = .medium
            formatter.timeStyle = .none
            return formatter.string(from: date)
        case .oneHour:
            formatter.dateStyle = .medium
            formatter.timeStyle = .short
            return formatter.string(from: date)
        case .auto:
            formatter.dateStyle = .medium
            formatter.timeStyle = .short
            return formatter.string(from: date)
        }
    }
}
