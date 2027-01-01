import Foundation

public struct SourceHealthRecord: Codable, Equatable {
    public var successCount: Int = 0
    public var failureCount: Int = 0
    public var consecutiveFailures: Int = 0
    public var averageLatencyMs: Int = 0
    public var lastOutcomeAt: Date = Date()
    /// Stage that failed in the last three-stage validation (`search` / `toc` / `content`); nil when passed or never probed.
    public var lastProbeFailure: String? = nil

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
    public static let maxStoredRecords = 1000

    private let lock = NSLock()
    private let persistQueue = DispatchQueue(label: "com.qunquanrui.LegadoReader.SourceHealthPersist", qos: .utility)
    private let defaults: UserDefaults
    private let storageKey: String
    private var records: [String: SourceHealthRecord] = [:]
    private var pendingPersistWorkItem: DispatchWorkItem?
    private var resetGeneration: UInt64 = 0

    public init(defaults: UserDefaults = .standard, storageKey: String = "LegadoReader_SourceHealth_v1") {
        self.defaults = defaults
        self.storageKey = storageKey
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([String: SourceHealthRecord].self, from: data) {
            self.records = decoded
            pruneLocked()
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
        current.lastProbeFailure = nil
        if current.averageLatencyMs <= 0 {
            current.averageLatencyMs = clampedMs
        } else {
            // Exponential moving average favoring recent responsiveness
            current.averageLatencyMs = Int(Double(current.averageLatencyMs) * 0.65 + Double(clampedMs) * 0.35)
        }
        current.lastOutcomeAt = Date()
        records[sourceURL] = current
        pruneLocked()
        schedulePersistLocked()
        lock.unlock()
    }

    public func recordFailure(sourceURL: String, failedStage: SourceProbeStage? = nil) {
        lock.lock()
        var current = records[sourceURL] ?? SourceHealthRecord()
        current.failureCount += 1
        current.consecutiveFailures += 1
        if let failedStage {
            current.lastProbeFailure = failedStage.rawValue
        }
        current.lastOutcomeAt = Date()
        records[sourceURL] = current
        pruneLocked()
        schedulePersistLocked()
        lock.unlock()
    }

    public func reset() {
        lock.lock()
        pendingPersistWorkItem?.cancel()
        pendingPersistWorkItem = nil
        resetGeneration &+= 1
        records.removeAll()
        defaults.removeObject(forKey: storageKey)
        lock.unlock()
    }

    /// Flushes any pending debounced health telemetry to `UserDefaults` (safe to call off or on main thread).
    public func flushPersistence() {
        lock.lock()
        pendingPersistWorkItem?.cancel()
        pendingPersistWorkItem = nil
        let snapshot = records
        let gen = resetGeneration
        lock.unlock()
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        lock.lock()
        if resetGeneration == gen {
            defaults.set(data, forKey: storageKey)
        }
        lock.unlock()
    }

    /// Snapshot of every record (used by library cleanup).
    public func allRecords() -> [String: SourceHealthRecord] {
        lock.lock(); defer { lock.unlock() }
        return records
    }

    /// Health score per source URL (used to choose the best variant of a grouped search result).
    public func healthScores() -> [String: Double] {
        lock.lock(); defer { lock.unlock() }
        return records.mapValues { $0.healthScore }
    }

    /// Records the outcome of a three-stage validation run for one source.
    public func recordProbe(sourceURL: String, failedStage: SourceProbeStage?, latencyMs: Int) {
        recordProbes([SourceDeepProbeResult(sourceURL: sourceURL, failedStage: failedStage, elapsedMs: latencyMs)])
    }

    /// Batch-records a full three-stage validation pass with a single persistence write.
    public func recordProbes(_ results: [SourceDeepProbeResult]) {
        guard !results.isEmpty else { return }
        let now = Date()
        lock.lock()
        for item in results {
            let clampedMs = max(1, min(30_000, item.elapsedMs))
            var current = records[item.sourceURL] ?? SourceHealthRecord()
            if let failedStage = item.failedStage {
                current.failureCount += 1
                current.consecutiveFailures += 1
                current.lastProbeFailure = failedStage.rawValue
            } else {
                current.successCount += 1
                current.consecutiveFailures = 0
                current.lastProbeFailure = nil
                current.averageLatencyMs = current.averageLatencyMs <= 0
                    ? clampedMs
                    : Int(Double(current.averageLatencyMs) * 0.65 + Double(clampedMs) * 0.35)
            }
            current.lastOutcomeAt = now
            records[item.sourceURL] = current
        }
        pruneLocked()
        schedulePersistLocked()
        lock.unlock()
    }

    /// Stable priority sort: fast/healthy & JSON-API sources first, repeatedly failing sources last.
    /// Untested sources with identical scores strictly preserve their original order.
    public func prioritized(_ sources: [BookSource]) -> [BookSource] {
        lock.lock()
        let snapshot = records
        lock.unlock()

        let scored = sources.enumerated().map { index, source -> (Int, Int, BookSource) in
            var score = snapshot[source.bookSourceUrl]?.healthScore ?? 0
            if let respond = source.respondTime {
                if respond < 1200 { score += 14 }
                else if respond < 3000 { score += 7 }
                else if respond >= 90_000 { score -= 35 }
            }
            if let listRule = source.ruleSearch?.bookList, LegadoJSONPath.isJSONRule(listRule) {
                score += 10
            }
            // Quantize finite scores to milli-points so sorting forms a strict weak order
            // (avoiding transitivity violations from floating-point epsilon thresholds).
            let clamped = min(max(score, -1_000_000.0), 1_000_000.0)
            let bucket = score.isFinite ? Int((clamped * 1000.0).rounded()) : Int.min
            return (index, bucket, source)
        }

        return scored.sorted { a, b in
            if a.1 != b.1 { return a.1 > b.1 }
            return a.0 < b.0
        }.map { $0.2 }
    }

    private func pruneLocked() {
        guard records.count > Self.maxStoredRecords else { return }
        let targetCount = max(1, Self.maxStoredRecords - 100)
        let sortedOldest = records.sorted { $0.value.lastOutcomeAt < $1.value.lastOutcomeAt }
        for (url, _) in sortedOldest.prefix(max(0, records.count - targetCount)) {
            records.removeValue(forKey: url)
        }
    }

    private func schedulePersistLocked() {
        pendingPersistWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let snapshot = self.records
            let gen = self.resetGeneration
            self.pendingPersistWorkItem = nil
            self.lock.unlock()
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            self.lock.lock()
            if self.resetGeneration == gen {
                self.defaults.set(data, forKey: self.storageKey)
            }
            self.lock.unlock()
        }
        pendingPersistWorkItem = work
        persistQueue.asyncAfter(deadline: .now() + 0.75, execute: work)
    }
}
