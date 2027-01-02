import Foundation
import Combine

public struct DailyReadingRecord: Codable, Equatable {
    public var readingSeconds: Int = 0
    public var listeningSeconds: Int = 0

    public init(readingSeconds: Int = 0, listeningSeconds: Int = 0) {
        self.readingSeconds = readingSeconds
        self.listeningSeconds = listeningSeconds
    }

    public var totalMinutes: Int {
        (readingSeconds + listeningSeconds) / 60
    }
}

public struct DailyStatPoint: Identifiable, Equatable {
    public let id: String
    public let shortLabel: String
    public let readingMinutes: Int
    public let listeningMinutes: Int
    public let totalMinutes: Int
    public let isToday: Bool

    public init(
        id: String,
        shortLabel: String,
        readingMinutes: Int,
        listeningMinutes: Int,
        totalMinutes: Int? = nil,
        isToday: Bool
    ) {
        self.id = id
        self.shortLabel = shortLabel
        self.readingMinutes = readingMinutes
        self.listeningMinutes = listeningMinutes
        self.totalMinutes = totalMinutes ?? (readingMinutes + listeningMinutes)
        self.isToday = isToday
    }
}

/// Lightweight local reading & listening duration tracker powering the Settings "书房印记" summary card.
@MainActor
public final class ReadingStatsStore: ObservableObject {
    public static let shared = ReadingStatsStore()

    private let defaults: UserDefaults
    private let storageKey: String
    @Published public private(set) var dailyRecords: [String: DailyReadingRecord] = [:]

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .autoupdatingCurrent
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "zh_CN")
        f.timeZone = .autoupdatingCurrent
        f.dateFormat = "M/d"
        return f
    }()

    private static let weekdayLabels = ["日", "一", "二", "三", "四", "五", "六"]

    public init(defaults: UserDefaults = .standard, storageKey: String = "LegadoReader_ReadingStats_v5") {
        self.defaults = defaults
        self.storageKey = storageKey
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([String: DailyReadingRecord].self, from: data) {
            self.dailyRecords = decoded
        }
    }

    public func recordReading(seconds: Int, on date: Date = Date()) {
        guard seconds > 0 else { return }
        let key = Self.dayFormatter.string(from: date)
        var rec = dailyRecords[key] ?? DailyReadingRecord()
        rec.readingSeconds += min(seconds, 7200)
        dailyRecords[key] = rec
        persist()
    }

    public func recordListening(seconds: Int, on date: Date = Date()) {
        guard seconds > 0 else { return }
        let key = Self.dayFormatter.string(from: date)
        var rec = dailyRecords[key] ?? DailyReadingRecord()
        rec.listeningSeconds += min(seconds, 7200)
        dailyRecords[key] = rec
        persist()
    }

    public var todayMinutes: Int {
        todayMinutes(on: Date())
    }

    public func todayMinutes(on date: Date) -> Int {
        let key = Self.dayFormatter.string(from: date)
        return dailyRecords[key]?.totalMinutes ?? 0
    }

    public var totalMinutes: Int {
        dailyRecords.values.reduce(0) { $0 + $1.totalMinutes }
    }

    public var totalListeningMinutes: Int {
        dailyRecords.values.reduce(0) { $0 + ($1.listeningSeconds / 60) }
    }

    public var activeStreakDays: Int {
        activeStreakDays(asOf: Date())
    }

    public func activeStreakDays(asOf referenceDate: Date) -> Int {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .autoupdatingCurrent
        var streak = 0
        var cursor = cal.startOfDay(for: referenceDate)
        let todayKey = Self.dayFormatter.string(from: cursor)
        let todaySecs = (dailyRecords[todayKey]?.readingSeconds ?? 0) + (dailyRecords[todayKey]?.listeningSeconds ?? 0)
        // If user hasn't read 1 minute yet today, still preserve an active streak continuing from yesterday
        if todaySecs < 60, let yesterday = cal.date(byAdding: .day, value: -1, to: cursor) {
            cursor = yesterday
        }
        while true {
            let key = Self.dayFormatter.string(from: cursor)
            let secs = (dailyRecords[key]?.readingSeconds ?? 0) + (dailyRecords[key]?.listeningSeconds ?? 0)
            if secs >= 60 {
                streak += 1
                guard let prev = cal.date(byAdding: .day, value: -1, to: cursor) else { break }
                cursor = prev
            } else {
                break
            }
        }
        return streak
    }

    /// Returns an ordered daily breakdown covering the last `days` days (oldest -> today).
    public func recentDailyBreakdown(days: Int = 7, asOf referenceDate: Date = Date()) -> [DailyStatPoint] {
        let count = max(1, min(30, days))
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .autoupdatingCurrent
        let todayStart = cal.startOfDay(for: referenceDate)
        var points: [DailyStatPoint] = []
        points.reserveCapacity(count)
        for offset in stride(from: count - 1, through: 0, by: -1) {
            guard let day = cal.date(byAdding: .day, value: -offset, to: todayStart) else { continue }
            let key = Self.dayFormatter.string(from: day)
            let rec = dailyRecords[key] ?? DailyReadingRecord()
            let label: String
            if offset == 0 {
                label = "今"
            } else if count <= 7 {
                let wd = cal.component(.weekday, from: day) // 1 = Sunday ... 7 = Saturday
                let idx = max(0, min(Self.weekdayLabels.count - 1, wd - 1))
                label = Self.weekdayLabels[idx]
            } else {
                label = Self.shortDateFormatter.string(from: day)
            }
            points.append(DailyStatPoint(
                id: key,
                shortLabel: label,
                readingMinutes: rec.readingSeconds / 60,
                listeningMinutes: rec.listeningSeconds / 60,
                totalMinutes: rec.totalMinutes,
                isToday: offset == 0
            ))
        }
        return points
    }

    private func persist() {
        // Keep last 120 days to avoid unbounded UserDefaults growth
        if dailyRecords.count > 120 {
            let sortedKeys = dailyRecords.keys.sorted().suffix(120)
            dailyRecords = Dictionary(uniqueKeysWithValues: sortedKeys.compactMap { k in dailyRecords[k].map { (k, $0) } })
        }
        if let data = try? JSONEncoder().encode(dailyRecords) {
            defaults.set(data, forKey: storageKey)
        }
    }
}
