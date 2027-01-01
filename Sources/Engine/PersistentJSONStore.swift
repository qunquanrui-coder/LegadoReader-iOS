import CryptoKit
import Foundation
import os

/// Process-wide hash cache of already-validated store files so `save(_:)` skips full JSON
/// re-decoding of the previous file before creating `.bak`.
private enum PersistentJSONVerifiedHashCache {
    private static let lock = NSLock()
    private static var hashes: [String: Data] = [:]

    static func digest(of data: Data) -> Data {
        Data(SHA256.hash(data: data))
    }

    static func record(data: Data, for url: URL) {
        let key = url.standardizedFileURL.path
        let hash = digest(of: data)
        lock.lock()
        if hashes.count >= 64 && hashes[key] == nil {
            hashes.removeAll(keepingCapacity: true)
        }
        hashes[key] = hash
        lock.unlock()
    }

    static func matches(data: Data, for url: URL) -> Bool {
        let key = url.standardizedFileURL.path
        lock.lock()
        let cached = hashes[key]
        lock.unlock()
        guard let cached else { return false }
        return digest(of: data) == cached
    }
}

/// Result of loading a persisted collection from disk (with legacy `UserDefaults` migration).
public enum PersistentLoadResult<T> {
    case loaded(T)
    case empty
    case corrupted(quarantineURL: URL?, reason: String)
}

/// Versioned on-disk JSON envelope for atomic file-backed persistence.
public struct PersistentJSONEnvelope<T: Codable>: Codable {
    public var schemaVersion: Int
    public var updatedAt: Date
    public var payload: T

    public init(schemaVersion: Int = 1, updatedAt: Date = Date(), payload: T) {
        self.schemaVersion = schemaVersion
        self.updatedAt = updatedAt
        self.payload = payload
    }
}

/// Crash-safe, atomic JSON file store with `.bak` fallback, one-time verified migration
/// from legacy `UserDefaults` keys, and corrupted-data quarantine.
public struct PersistentJSONStore<T: Codable> {
    private static var logger: Logger {
        Logger(subsystem: "com.qunquanrui.LegadoReader", category: "PersistentJSONStore")
    }

    public let name: String
    public let directoryURL: URL
    public let defaults: UserDefaults
    public let legacyKeys: [String]
    public let migratedFlagKey: String
    public let schemaVersion: Int

    public var mainURL: URL {
        directoryURL.appendingPathComponent("\(name).json")
    }

    public var backupURL: URL {
        directoryURL.appendingPathComponent("\(name).json.bak")
    }

    public var quarantineDirectoryURL: URL {
        directoryURL.appendingPathComponent("CorruptedBackups", isDirectory: true)
    }

    public init(
        name: String,
        directoryURL: URL,
        defaults: UserDefaults,
        legacyKeys: [String],
        migratedFlagKey: String,
        schemaVersion: Int = 1
    ) {
        self.name = name
        self.directoryURL = directoryURL
        self.defaults = defaults
        self.legacyKeys = legacyKeys
        self.migratedFlagKey = migratedFlagKey
        self.schemaVersion = schemaVersion
    }

    /// Loads data from disk (preferring main file, falling back to `.bak`), or migrates once
    /// from legacy `UserDefaults` keys with read-back verification. Never overwrites corrupted data.
    public func load() -> PersistentLoadResult<T> {
        let fm = FileManager.default
        let isMigrated = defaults.bool(forKey: migratedFlagKey)
        let mainExists = fm.fileExists(atPath: mainURL.path)
        let bakExists = fm.fileExists(atPath: backupURL.path)

        if mainExists || bakExists || isMigrated {
            if mainExists {
                switch readAndDecode(from: mainURL) {
                case .success(let value):
                    if !isMigrated { defaults.set(true, forKey: migratedFlagKey) }
                    return .loaded(value)
                case .failure(let mainErr):
                    Self.logger.error("Failed to decode \(self.name, privacy: .public).json: \(mainErr.localizedDescription, privacy: .public)")
                    let rawMain = try? Data(contentsOf: mainURL)
                    let quarantined = rawMain.flatMap { quarantineRawData($0, tag: "main") }
                    // Attempt automatic recovery from `.bak`
                    if bakExists, case .success(let recovered) = readAndDecode(from: backupURL) {
                        Self.logger.notice("Recovered \(self.name, privacy: .public) from .bak after main file corruption")
                        try? writeEnvelopeAtomically(recovered, to: mainURL)
                        if !isMigrated { defaults.set(true, forKey: migratedFlagKey) }
                        return .loaded(recovered)
                    }
                    return .corrupted(quarantineURL: quarantined, reason: mainErr.localizedDescription)
                }
            }

            if bakExists {
                switch readAndDecode(from: backupURL) {
                case .success(let recovered):
                    try? writeEnvelopeAtomically(recovered, to: mainURL)
                    if !isMigrated { defaults.set(true, forKey: migratedFlagKey) }
                    return .loaded(recovered)
                case .failure(let bakErr):
                    Self.logger.error("Failed to decode \(self.name, privacy: .public).json.bak: \(bakErr.localizedDescription, privacy: .public)")
                    let rawBak = try? Data(contentsOf: backupURL)
                    let quarantined = rawBak.flatMap { quarantineRawData($0, tag: "bak") }
                    return .corrupted(quarantineURL: quarantined, reason: bakErr.localizedDescription)
                }
            }

            // Already marked migrated, and both files are absent.
            return .empty
        }

        // First-time migration from legacy UserDefaults keys (keep legacy keys intact for safety).
        for key in legacyKeys {
            guard let rawData = defaults.data(forKey: key) else { continue }
            let decoded: T
            do {
                decoded = try decodePayload(from: rawData)
            } catch {
                Self.logger.error("Legacy UserDefaults decode failed for \(key, privacy: .public): \(error.localizedDescription, privacy: .public)")
                // Primary present legacy key is corrupted: quarantine immediately instead of
                // silently falling back to an older stale legacy key.
                let quarantined = quarantineRawData(rawData, tag: "legacy")
                return .corrupted(
                    quarantineURL: quarantined,
                    reason: error.localizedDescription
                )
            }

            do {
                try writeEnvelopeAtomically(decoded, to: mainURL)
            } catch {
                // Transient disk write error: data itself is valid, so keep it in memory and
                // leave migratedFlag false so the next launch retries migration.
                Self.logger.error("Transient write failure migrating \(self.name, privacy: .public): \(error.localizedDescription, privacy: .public)")
                try? fm.removeItem(at: mainURL)
                return .loaded(decoded)
            }

            switch readAndDecode(from: mainURL) {
            case .success(let verified):
                defaults.set(true, forKey: migratedFlagKey)
                return .loaded(verified)
            case .failure(let verifyErr):
                Self.logger.error("Read-back verification failed migrating \(self.name, privacy: .public): \(verifyErr.localizedDescription, privacy: .public)")
                // Remove unverifiable file so next launch retries legacy migration cleanly.
                try? fm.removeItem(at: mainURL)
                return .loaded(decoded)
            }
        }

        return .empty
    }

    /// Atomically saves `value` to `mainURL`, preserving the previous valid file as `.bak`
    /// without ever moving `mainURL` away before the new write completes.
    public func save(_ value: T) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)

        if fm.fileExists(atPath: mainURL.path),
           let previousData = try? Data(contentsOf: mainURL),
           !previousData.isEmpty,
           (PersistentJSONVerifiedHashCache.matches(data: previousData, for: mainURL)
            || (try? decodePayload(from: previousData)) != nil) {
            try? previousData.write(to: backupURL, options: .atomic)
        }

        try writeEnvelopeAtomically(value, to: mainURL)
        defaults.set(true, forKey: migratedFlagKey)
    }

    // MARK: - Private Helpers

    private func writeEnvelopeAtomically(_ value: T, to url: URL) throws {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let envelope = PersistentJSONEnvelope(schemaVersion: schemaVersion, updatedAt: Date(), payload: value)
        let data = try JSONEncoder().encode(envelope)
        try data.write(to: url, options: .atomic)
        PersistentJSONVerifiedHashCache.record(data: data, for: url)
    }

    private func readAndDecode(from url: URL) -> Result<T, Error> {
        do {
            let data = try Data(contentsOf: url)
            let value = try decodePayload(from: data)
            PersistentJSONVerifiedHashCache.record(data: data, for: url)
            return .success(value)
        } catch {
            return .failure(error)
        }
    }

    private func decodePayload(from data: Data) throws -> T {
        let decoder = JSONDecoder()
        if let envelope = try? decoder.decode(PersistentJSONEnvelope<T>.self, from: data) {
            return envelope.payload
        }
        return try decoder.decode(T.self, from: data)
    }

    private func quarantineRawData(_ data: Data, tag: String) -> URL? {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: quarantineDirectoryURL, withIntermediateDirectories: true)
            let digestHex = SHA256.hash(data: data).prefix(6).map { String(format: "%02x", $0) }.joined()
            let existing = (try? fm.contentsOfDirectory(
                at: quarantineDirectoryURL,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
            )) ?? []
            // Deduplicate identical corrupted dumps across repeated cold starts.
            if let duplicate = existing.first(where: { $0.lastPathComponent.hasPrefix("\(name)_\(tag)_") && $0.lastPathComponent.contains("_\(digestHex).") }) {
                return duplicate
            }
            let formatter = DateFormatter()
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd_HHmmss"
            let stamp = formatter.string(from: Date())
            let fileURL = quarantineDirectoryURL.appendingPathComponent("\(name)_\(tag)_\(stamp)_\(digestHex).raw")
            try data.write(to: fileURL, options: .atomic)

            // Cap retained quarantine files to prevent unbounded disk growth.
            let maxFiles = 10
            if existing.count >= maxFiles {
                let sorted = existing.sorted { a, b in
                    let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    return da < db
                }
                for stale in sorted.prefix(max(0, existing.count - maxFiles + 1)) {
                    try? fm.removeItem(at: stale)
                }
            }
            return fileURL
        } catch {
            Self.logger.error("Failed to quarantine corrupted \(self.name, privacy: .public) data: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}
