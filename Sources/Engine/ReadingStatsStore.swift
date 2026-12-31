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
