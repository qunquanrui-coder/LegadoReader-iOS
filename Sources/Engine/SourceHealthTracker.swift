import Foundation

public struct SourceHealthRecord: Codable, Equatable {
    public var successCount: Int = 0
    public var failureCount: Int = 0
    public var consecutiveFailures: Int = 0
    public var averageLatencyMs: Int = 0
    public var lastOutcomeAt: Date = Date()

    public init(
        successCount: Int = 0,
        failureCount: Int = 0,
        consecutiveFailures: Int = 0,
        averageLatencyMs: Int = 0,
        lastOutcomeAt: Date = Date()
    ) {
        self.successCount = successCount
        self.failureCount = failureCount
        self.consecutiveFailures = consecutiveFailures
        self.averageLatencyMs = averageLatencyMs
        self.lastOutcomeAt = lastOutcomeAt
    }

    public var totalAttempts: Int { successCount + failureCount }

    public var successRate: Double {
        guard totalAttempts > 0 else { return 0.5 }
        return Double(successCount) / Double(totalAttempts)
    }

    /// Higher score means healthier and faster. Untested sources default to 0.
    public var healthScore: Double {
        guard totalAttempts > 0 else { return 0 }
        let rateComponent = (successRate - 0.5) * 60.0 // -30 ... +30
        let latencyBonus: Double
        if averageLatencyMs > 0 {
            if averageLatencyMs < 800 { latencyBonus = 18 }
            else if averageLatencyMs < 1800 { latencyBonus = 10 }
            else if averageLatencyMs < 3500 { latencyBonus = 2 }
            else { latencyBonus = -8 }
        } else {
            latencyBonus = 0
        }
        let streakPenalty = Double(min(consecutiveFailures, 6)) * 22.0
        return rateComponent + latencyBonus - streakPenalty
    }
}

/// Persists lightweight latency & success telemetry per book source to prioritize fast, healthy sources during search.
public final class SourceHealthTracker: @unchecked Sendable {
    public static let shared = SourceHealthTracker()

    private let lock = NSLock()
    private let defaults: UserDefaults
    private let storageKey: String
    private var records: [String: SourceHealthRecord] = [:]

    public init(defaults: UserDefaults = .standard, storageKey: String = "LegadoReader_SourceHealth_v1") {
        self.defaults = defaults
        self.storageKey = storageKey
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([String: SourceHealthRecord].self, from: data) {
            self.records = decoded
        }
    }

    public func record(for sourceURL: String) -> SourceHealthRecord? {
        lock.lock(); defer { lock.unlock() }
        return records[sourceURL]
    }

    public func recordSuccess(sourceURL: String, latencyMs: Int) {
        let clampedMs = max(1, min(30_000, latencyMs))
        lock.lock()
        var current = records[sourceURL] ?? SourceHealthRecord()
        current.successCount += 1
        current.consecutiveFailures = 0
        if current.averageLatencyMs <= 0 {
            current.averageLatencyMs = clampedMs
        } else {
            // Exponential moving average favoring recent responsiveness
            current.averageLatencyMs = Int(Double(current.averageLatencyMs) * 0.65 + Double(clampedMs) * 0.35)
        }
        current.lastOutcomeAt = Date()
        records[sourceURL] = current
        persistLocked()
        lock.unlock()
    }

    public func recordFailure(sourceURL: String) {
        lock.lock()
        var current = records[sourceURL] ?? SourceHealthRecord()
        current.failureCount += 1
        current.consecutiveFailures += 1
        current.lastOutcomeAt = Date()
        records[sourceURL] = current
        persistLocked()
        lock.unlock()
    }

    public func reset() {
        lock.lock()
        records.removeAll()
        defaults.removeObject(forKey: storageKey)
        lock.unlock()
    }

    /// Stable priority sort: fast/healthy & JSON-API sources first, repeatedly failing sources last.
    /// Untested sources with identical scores strictly preserve their original order.
    public func prioritized(_ sources: [BookSource]) -> [BookSource] {
        lock.lock()
        let snapshot = records
        lock.unlock()

        let scored = sources.enumerated().map { index, source -> (Int, Double, BookSource) in
            var score = snapshot[source.bookSourceUrl]?.healthScore ?? 0
            if let respond = source.respondTime {
                if respond < 1200 { score += 14 }
                else if respond < 3000 { score += 7 }
                else if respond >= 90_000 { score -= 35 }
            }
            if let listRule = source.ruleSearch?.bookList, LegadoJSONPath.isJSONRule(listRule) {
                score += 10
            }
            return (index, score, source)
        }

        return scored.sorted { a, b in
            if abs(a.1 - b.1) < 0.001 {
                return a.0 < b.0
            }
            return a.1 > b.1
        }.map { $0.2 }
    }

    private func persistLocked() {
        if let data = try? JSONEncoder().encode(records) {
            defaults.set(data, forKey: storageKey)
        }
    }
}
