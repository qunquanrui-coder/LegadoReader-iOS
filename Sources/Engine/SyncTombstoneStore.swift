import Foundation

/// Persisted deletion tombstones for two-way WebDAV / backup synchronization.
/// Prevents deleted books, sources, subscriptions, purify rules, bookmarks and highlights
/// from being resurrected when merging older cloud snapshots.
public struct SyncTombstones: Codable, Equatable {
    public var books: [String: Date]
    public var bookSources: [String: Date]
    public var subscriptions: [String: Date]
    public var purifyRules: [String: Date]
    public var bookmarks: [String: Date]
    public var highlights: [String: Date]

    public init(
        books: [String: Date] = [:],
        bookSources: [String: Date] = [:],
        subscriptions: [String: Date] = [:],
        purifyRules: [String: Date] = [:],
        bookmarks: [String: Date] = [:],
        highlights: [String: Date] = [:]
    ) {
        self.books = books
        self.bookSources = bookSources
        self.subscriptions = subscriptions
        self.purifyRules = purifyRules
        self.bookmarks = bookmarks
        self.highlights = highlights
    }

    public var isEmpty: Bool {
        books.isEmpty
            && bookSources.isEmpty
            && subscriptions.isEmpty
            && purifyRules.isEmpty
            && bookmarks.isEmpty
            && highlights.isEmpty
    }

    public func merged(with other: SyncTombstones, now: Date = Date(), retentionDays: Int = 180) -> SyncTombstones {
        let cutoff = now.addingTimeInterval(-TimeInterval(max(1, retentionDays)) * 86_400)
        func mergeMap(_ lhs: [String: Date], _ rhs: [String: Date]) -> [String: Date] {
            var out: [String: Date] = [:]
            for (key, date) in lhs where date >= cutoff {
                out[key] = date
            }
            for (key, date) in rhs where date >= cutoff {
                if let existing = out[key] {
                    if date > existing { out[key] = date }
                } else {
                    out[key] = date
                }
            }
            return out
        }
        return SyncTombstones(
            books: mergeMap(books, other.books),
            bookSources: mergeMap(bookSources, other.bookSources),
            subscriptions: mergeMap(subscriptions, other.subscriptions),
            purifyRules: mergeMap(purifyRules, other.purifyRules),
            bookmarks: mergeMap(bookmarks, other.bookmarks),
            highlights: mergeMap(highlights, other.highlights)
        )
    }

    public func pruned(now: Date = Date(), retentionDays: Int = 180) -> SyncTombstones {
        merged(with: SyncTombstones(), now: now, retentionDays: retentionDays)
    }
}

public enum SyncTombstoneStore {
    public static let defaultStorageKey = "LegadoReader_SyncTombstones_v1"
    private static let lock = NSLock()

    public static func read(from defaults: UserDefaults = .standard, key: String = defaultStorageKey) -> SyncTombstones {
        lock.lock(); defer { lock.unlock() }
        return readLocked(from: defaults, key: key)
    }

    public static func write(_ tombstones: SyncTombstones, to defaults: UserDefaults = .standard, key: String = defaultStorageKey) {
        lock.lock(); defer { lock.unlock() }
        writeLocked(tombstones.pruned(), to: defaults, key: key)
    }

    public static func merge(_ incoming: SyncTombstones, into defaults: UserDefaults = .standard, key: String = defaultStorageKey) -> SyncTombstones {
        lock.lock(); defer { lock.unlock() }
        let current = readLocked(from: defaults, key: key)
        let merged = current.merged(with: incoming)
        writeLocked(merged, to: defaults, key: key)
        return merged
    }

    public static func update(
        in defaults: UserDefaults = .standard,
        key: String = defaultStorageKey,
        _ mutate: (inout SyncTombstones) -> Void
    ) {
        lock.lock(); defer { lock.unlock() }
        var current = readLocked(from: defaults, key: key)
        mutate(&current)
        writeLocked(current.pruned(), to: defaults, key: key)
    }

    private static func readLocked(from defaults: UserDefaults, key: String) -> SyncTombstones {
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode(SyncTombstones.self, from: data) else {
            return SyncTombstones()
        }
        return decoded
    }

    private static func writeLocked(_ tombstones: SyncTombstones, to defaults: UserDefaults, key: String) {
        if let data = try? JSONEncoder().encode(tombstones) {
            defaults.set(data, forKey: key)
        }
    }
}
