import Foundation

/// Records explicit re-addition / restoration timestamps so re-importing, resetting to built-ins,
/// undoing cleanup, or manually restoring a backup cleanly supersedes older remote deletion tombstones
/// (Last-Write-Wins Element Set semantics).
public struct SyncRevivals: Codable, Equatable {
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
}

/// Persisted LWW deletion tombstones & revival records for two-way WebDAV / backup synchronization.
/// Prevents deleted books, sources, subscriptions, purify rules, bookmarks and highlights
/// from being resurrected when merging older cloud snapshots, while ensuring newly re-added
/// or restored items are never silently wiped by older remote tombstones.
public struct SyncTombstones: Codable, Equatable {
    public var books: [String: Date]
    public var bookSources: [String: Date]
    public var subscriptions: [String: Date]
    public var purifyRules: [String: Date]
    public var bookmarks: [String: Date]
    public var highlights: [String: Date]
    public var revivals: SyncRevivals?
    /// Tracks note deletions specifically caused by `removeBookFromShelf` cascade purges
    /// (distinct from explicit individual note deletions) so a two-device delete-vs-read conflict
    /// restores only cascade-deleted notes without resurrecting notes the user individually deleted earlier.
    public var cascadeBookmarks: [String: Date]?
    public var cascadeHighlights: [String: Date]?

    public init(
        books: [String: Date] = [:],
        bookSources: [String: Date] = [:],
        subscriptions: [String: Date] = [:],
        purifyRules: [String: Date] = [:],
        bookmarks: [String: Date] = [:],
        highlights: [String: Date] = [:],
        revivals: SyncRevivals? = nil,
        cascadeBookmarks: [String: Date]? = nil,
        cascadeHighlights: [String: Date]? = nil
    ) {
        self.books = books
        self.bookSources = bookSources
        self.subscriptions = subscriptions
        self.purifyRules = purifyRules
        self.bookmarks = bookmarks
        self.highlights = highlights
        self.revivals = revivals
        self.cascadeBookmarks = cascadeBookmarks
        self.cascadeHighlights = cascadeHighlights
    }

    public var isEmpty: Bool {
        books.isEmpty
            && bookSources.isEmpty
            && subscriptions.isEmpty
            && purifyRules.isEmpty
            && bookmarks.isEmpty
            && highlights.isEmpty
            && (revivals?.isEmpty ?? true)
            && (cascadeBookmarks?.isEmpty ?? true)
            && (cascadeHighlights?.isEmpty ?? true)
    }

    // MARK: - Monotonic Delete / Revive Mutators

    private static func recordDelete(
        _ key: String,
        at date: Date,
        deletes: inout [String: Date],
        revives: [String: Date]
    ) {
        var stamp = max(date, deletes[key] ?? .distantPast)
        if let rev = revives[key], stamp <= rev {
            stamp = rev.addingTimeInterval(0.001)
        }
        deletes[key] = stamp
    }

    private static func recordRevive(
        _ key: String,
        at date: Date,
        deletes: inout [String: Date],
        revives: inout [String: Date]
    ) {
        var stamp = max(date, revives[key] ?? .distantPast)
        if let del = deletes[key], stamp <= del {
            stamp = del.addingTimeInterval(0.001)
        }
        revives[key] = stamp
        if let del = deletes[key], del < stamp {
            deletes.removeValue(forKey: key)
        }
    }

    private mutating func ensureRevivals() -> SyncRevivals {
        if let existing = revivals { return existing }
        let fresh = SyncRevivals()
        revivals = fresh
        return fresh
    }

    public mutating func markDeletedBook(_ key: String, at date: Date = Date()) {
        Self.recordDelete(key, at: date, deletes: &books, revives: revivals?.books ?? [:])
    }

    public mutating func markRevivedBook(_ key: String, at date: Date = Date()) {
        var rev = ensureRevivals()
        Self.recordRevive(key, at: date, deletes: &books, revives: &rev.books)
        revivals = rev.isEmpty ? nil : rev
    }

    public mutating func markDeletedBookSource(_ url: String, at date: Date = Date()) {
        Self.recordDelete(url, at: date, deletes: &bookSources, revives: revivals?.bookSources ?? [:])
    }

    public mutating func markRevivedBookSource(_ url: String, at date: Date = Date()) {
        var rev = ensureRevivals()
        Self.recordRevive(url, at: date, deletes: &bookSources, revives: &rev.bookSources)
        revivals = rev.isEmpty ? nil : rev
    }

    public mutating func markDeletedSubscription(_ url: String, at date: Date = Date()) {
        Self.recordDelete(url, at: date, deletes: &subscriptions, revives: revivals?.subscriptions ?? [:])
    }

    public mutating func markRevivedSubscription(_ url: String, at date: Date = Date()) {
        var rev = ensureRevivals()
        Self.recordRevive(url, at: date, deletes: &subscriptions, revives: &rev.subscriptions)
        revivals = rev.isEmpty ? nil : rev
    }

    public mutating func markDeletedPurifyRule(_ id: String, at date: Date = Date()) {
        Self.recordDelete(id, at: date, deletes: &purifyRules, revives: revivals?.purifyRules ?? [:])
    }

    public mutating func markRevivedPurifyRule(_ id: String, at date: Date = Date()) {
        var rev = ensureRevivals()
        Self.recordRevive(id, at: date, deletes: &purifyRules, revives: &rev.purifyRules)
        revivals = rev.isEmpty ? nil : rev
    }

    public mutating func markDeletedBookmark(_ id: String, at date: Date = Date(), fromBookCascade: Bool = false) {
        Self.recordDelete(id, at: date, deletes: &bookmarks, revives: revivals?.bookmarks ?? [:])
        if fromBookCascade {
            var map = cascadeBookmarks ?? [:]
            map[id] = bookmarks[id] ?? date
            cascadeBookmarks = map
        } else if var map = cascadeBookmarks {
            map.removeValue(forKey: id)
            cascadeBookmarks = map.isEmpty ? nil : map
        }
    }

    public mutating func markRevivedBookmark(_ id: String, at date: Date = Date()) {
        var rev = ensureRevivals()
        Self.recordRevive(id, at: date, deletes: &bookmarks, revives: &rev.bookmarks)
        revivals = rev.isEmpty ? nil : rev
        if var map = cascadeBookmarks {
            map.removeValue(forKey: id)
            cascadeBookmarks = map.isEmpty ? nil : map
        }
    }

    public mutating func markDeletedHighlight(_ id: String, at date: Date = Date(), fromBookCascade: Bool = false) {
        Self.recordDelete(id, at: date, deletes: &highlights, revives: revivals?.highlights ?? [:])
        if fromBookCascade {
            var map = cascadeHighlights ?? [:]
            map[id] = highlights[id] ?? date
            cascadeHighlights = map
        } else if var map = cascadeHighlights {
            map.removeValue(forKey: id)
            cascadeHighlights = map.isEmpty ? nil : map
        }
    }

    public mutating func markRevivedHighlight(_ id: String, at date: Date = Date()) {
        var rev = ensureRevivals()
        Self.recordRevive(id, at: date, deletes: &highlights, revives: &rev.highlights)
        revivals = rev.isEmpty ? nil : rev
        if var map = cascadeHighlights {
            map.removeValue(forKey: id)
            cascadeHighlights = map.isEmpty ? nil : map
        }
    }

    // MARK: - Active Tombstone Queries (Suppressed by Newer Revivals)

    private static func activeDeletedKeys(deletes: [String: Date], revives: [String: Date]) -> Set<String> {
        var out = Set<String>()
        for (key, deletedAt) in deletes {
            if let revivedAt = revives[key], revivedAt >= deletedAt {
                continue
            }
            out.insert(key)
        }
        return out
    }

    public var activeBookTombstones: [String: Date] {
        let rev = revivals?.books ?? [:]
        var out: [String: Date] = [:]
        for (key, deletedAt) in books {
            if let revivedAt = rev[key], revivedAt >= deletedAt { continue }
            out[key] = deletedAt
        }
        return out
    }

    public var activeDeletedBookSourceURLs: Set<String> {
        Self.activeDeletedKeys(deletes: bookSources, revives: revivals?.bookSources ?? [:])
    }

    public var activeDeletedSubscriptionURLs: Set<String> {
        Self.activeDeletedKeys(deletes: subscriptions, revives: revivals?.subscriptions ?? [:])
    }

    public var activeDeletedPurifyRuleIDs: Set<String> {
        Self.activeDeletedKeys(deletes: purifyRules, revives: revivals?.purifyRules ?? [:])
    }

    public var activeDeletedBookmarkIDs: Set<String> {
        Self.activeDeletedKeys(deletes: bookmarks, revives: revivals?.bookmarks ?? [:])
    }

    public var activeDeletedHighlightIDs: Set<String> {
        Self.activeDeletedKeys(deletes: highlights, revives: revivals?.highlights ?? [:])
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
        let lhsRev = revivals ?? SyncRevivals()
        let rhsRev = other.revivals ?? SyncRevivals()
        let mergedRev = SyncRevivals(
            books: mergeMap(lhsRev.books, rhsRev.books),
            bookSources: mergeMap(lhsRev.bookSources, rhsRev.bookSources),
            subscriptions: mergeMap(lhsRev.subscriptions, rhsRev.subscriptions),
            purifyRules: mergeMap(lhsRev.purifyRules, rhsRev.purifyRules),
            bookmarks: mergeMap(lhsRev.bookmarks, rhsRev.bookmarks),
            highlights: mergeMap(lhsRev.highlights, rhsRev.highlights)
        )
        let mergedCascadeBM = mergeMap(cascadeBookmarks ?? [:], other.cascadeBookmarks ?? [:])
        let mergedCascadeHL = mergeMap(cascadeHighlights ?? [:], other.cascadeHighlights ?? [:])
        return SyncTombstones(
            books: mergeMap(books, other.books),
            bookSources: mergeMap(bookSources, other.bookSources),
            subscriptions: mergeMap(subscriptions, other.subscriptions),
            purifyRules: mergeMap(purifyRules, other.purifyRules),
            bookmarks: mergeMap(bookmarks, other.bookmarks),
            highlights: mergeMap(highlights, other.highlights),
            revivals: mergedRev.isEmpty ? nil : mergedRev,
            cascadeBookmarks: mergedCascadeBM.isEmpty ? nil : mergedCascadeBM,
            cascadeHighlights: mergedCascadeHL.isEmpty ? nil : mergedCascadeHL
        )
    }

    public func pruned(now: Date = Date(), retentionDays: Int = 180) -> SyncTombstones {
        merged(with: SyncTombstones(), now: now, retentionDays: retentionDays)
    }

    /// Strips private subscription URLs (both deletion tombstones and revival timestamps)
    /// when exporting a redacted backup (`includeSensitiveData: false`) so gateway tokens
    /// embedded in subscription URLs are never leaked.
    public func redactingSensitiveSubscriptions() -> SyncTombstones {
        var copy = self
        copy.subscriptions = [:]
        if var rev = copy.revivals {
            rev.subscriptions = [:]
            copy.revivals = rev.isEmpty ? nil : rev
        }
        return copy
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
