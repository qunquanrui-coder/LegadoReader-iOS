import Foundation
import Combine

public enum HighlightTint: String, Codable, CaseIterable {
    case amber = "鎏金"
    case vermilion = "朱砂"
    case celadon = "青瓷"
}

public struct ReadingBookmark: Identifiable, Codable, Equatable, Hashable {
    public var id: String
    public var bookKey: String
    public var chapterIndex: Int
    public var chapterTitle: String
    public var paragraphIndex: Int
    public var excerpt: String
    public var createdAt: Date

    public init(
        id: String = UUID().uuidString,
        bookKey: String,
        chapterIndex: Int,
        chapterTitle: String,
        paragraphIndex: Int,
        excerpt: String,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.bookKey = bookKey
        self.chapterIndex = chapterIndex
        self.chapterTitle = chapterTitle
        self.paragraphIndex = paragraphIndex
        self.excerpt = excerpt
        self.createdAt = createdAt
    }
}

public struct ReadingHighlight: Identifiable, Codable, Equatable, Hashable {
    public var id: String
    public var bookKey: String
    public var chapterIndex: Int
    public var chapterTitle: String
    public var paragraphIndex: Int
    public var quote: String
    public var note: String
    public var tint: HighlightTint
    public var createdAt: Date

    public init(
        id: String = UUID().uuidString,
        bookKey: String,
        chapterIndex: Int,
        chapterTitle: String,
        paragraphIndex: Int,
        quote: String,
        note: String = "",
        tint: HighlightTint = .amber,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.bookKey = bookKey
        self.chapterIndex = chapterIndex
        self.chapterTitle = chapterTitle
        self.paragraphIndex = paragraphIndex
        self.quote = quote
        self.note = note
        self.tint = tint
        self.createdAt = createdAt
    }
}

public struct InBookSearchHit: Identifiable, Equatable {
    public let id: String
    public let chapterIndex: Int
    public let chapterTitle: String
    public let paragraphIndex: Int
    public let snippet: String

    public init(chapterIndex: Int, chapterTitle: String, paragraphIndex: Int, snippet: String) {
        self.id = "\(chapterIndex)_\(paragraphIndex)"
        self.chapterIndex = chapterIndex
        self.chapterTitle = chapterTitle
        self.paragraphIndex = paragraphIndex
        self.snippet = snippet
    }
}

/// Manages per-book bookmarks, paragraph highlights/annotations, and cached/local in-book keyword search.
@MainActor
public final class ReadingNotesStore: ObservableObject {
    public static let shared = ReadingNotesStore()
    nonisolated public static let defaultBookmarksKey = "LegadoReader_Bookmarks_v5"
    nonisolated public static let defaultHighlightsKey = "LegadoReader_Highlights_v5"
    nonisolated private static let persistenceLock = NSLock()

    private let defaults: UserDefaults
    private let bookmarksKey: String
    private let highlightsKey: String

    @Published public private(set) var bookmarks: [ReadingBookmark] = []
    @Published public private(set) var highlights: [ReadingHighlight] = []

    public init(
        defaults: UserDefaults = .standard,
        bookmarksKey: String = ReadingNotesStore.defaultBookmarksKey,
        highlightsKey: String = ReadingNotesStore.defaultHighlightsKey
    ) {
        self.defaults = defaults
        self.bookmarksKey = bookmarksKey
        self.highlightsKey = highlightsKey
        reloadFromDefaults()
    }

    public func reloadFromDefaults() {
        let snap = Self.readPersistedSnapshot(from: defaults, bookmarksKey: bookmarksKey, highlightsKey: highlightsKey)
        self.bookmarks = snap.bookmarks
        self.highlights = snap.highlights
    }

    nonisolated public static func readPersistedSnapshot(
        from defaults: UserDefaults = .standard,
        bookmarksKey: String = defaultBookmarksKey,
        highlightsKey: String = defaultHighlightsKey
    ) -> (bookmarks: [ReadingBookmark], highlights: [ReadingHighlight]) {
        persistenceLock.lock()
        defer { persistenceLock.unlock() }
        let bm: [ReadingBookmark]
        if let bData = defaults.data(forKey: bookmarksKey),
           let decoded = try? JSONDecoder().decode([ReadingBookmark].self, from: bData) {
            bm = decoded
        } else {
            bm = []
        }
        let hl: [ReadingHighlight]
        if let hData = defaults.data(forKey: highlightsKey),
           let decoded = try? JSONDecoder().decode([ReadingHighlight].self, from: hData) {
            hl = decoded
        } else {
            hl = []
        }
        return (bm, hl)
    }

    nonisolated public static func mergePersistedBackup(
        bookmarks incomingBookmarks: [ReadingBookmark],
        highlights incomingHighlights: [ReadingHighlight],
        into defaults: UserDefaults = .standard,
        deletedBookmarkIDs: Set<String> = [],
        deletedHighlightIDs: Set<String> = [],
        deletedBookKeys: Set<String> = [],
        bookmarksKey: String = defaultBookmarksKey,
        highlightsKey: String = defaultHighlightsKey
    ) {
        persistenceLock.lock()
        defer { persistenceLock.unlock() }
        var existingBookmarks: [ReadingBookmark] = []
        if let bData = defaults.data(forKey: bookmarksKey),
           let decoded = try? JSONDecoder().decode([ReadingBookmark].self, from: bData) {
            existingBookmarks = decoded
        }
        var existingHighlights: [ReadingHighlight] = []
        if let hData = defaults.data(forKey: highlightsKey),
           let decoded = try? JSONDecoder().decode([ReadingHighlight].self, from: hData) {
            existingHighlights = decoded
        }
        if !deletedBookmarkIDs.isEmpty || !deletedBookKeys.isEmpty {
            existingBookmarks.removeAll { deletedBookmarkIDs.contains($0.id) || deletedBookKeys.contains($0.bookKey) }
        }
        if !deletedHighlightIDs.isEmpty || !deletedBookKeys.isEmpty {
            existingHighlights.removeAll { deletedHighlightIDs.contains($0.id) || deletedBookKeys.contains($0.bookKey) }
        }
        for item in incomingBookmarks where !deletedBookmarkIDs.contains(item.id) && !deletedBookKeys.contains(item.bookKey) {
            if let idx = existingBookmarks.firstIndex(where: {
                $0.id == item.id || ($0.bookKey == item.bookKey && $0.chapterIndex == item.chapterIndex && abs($0.paragraphIndex - item.paragraphIndex) <= 1)
            }) {
                if item.createdAt > existingBookmarks[idx].createdAt {
                    existingBookmarks[idx] = item
                }
            } else {
                existingBookmarks.append(item)
            }
        }
        for item in incomingHighlights where !deletedHighlightIDs.contains(item.id) && !deletedBookKeys.contains(item.bookKey) {
            if let idx = existingHighlights.firstIndex(where: {
                $0.id == item.id || ($0.bookKey == item.bookKey && $0.chapterIndex == item.chapterIndex && $0.paragraphIndex == item.paragraphIndex)
            }) {
                if item.createdAt > existingHighlights[idx].createdAt {
                    existingHighlights[idx] = item
                }
            } else {
                existingHighlights.append(item)
            }
        }
        if let bData = try? JSONEncoder().encode(existingBookmarks) {
            defaults.set(bData, forKey: bookmarksKey)
        }
        if let hData = try? JSONEncoder().encode(existingHighlights) {
            defaults.set(hData, forKey: highlightsKey)
        }
    }

    @discardableResult
    nonisolated public static func removePersisted(
        bookKeys: Set<String>,
        from defaults: UserDefaults = .standard,
        bookmarksKey: String = defaultBookmarksKey,
        highlightsKey: String = defaultHighlightsKey
    ) -> (removedBookmarkIDs: [String], removedHighlightIDs: [String]) {
        guard !bookKeys.isEmpty else { return ([], []) }
        persistenceLock.lock()
        defer { persistenceLock.unlock() }
        var removedBookmarkIDs: [String] = []
        var removedHighlightIDs: [String] = []
        if let bData = defaults.data(forKey: bookmarksKey),
           var existingBookmarks = try? JSONDecoder().decode([ReadingBookmark].self, from: bData) {
            removedBookmarkIDs = existingBookmarks.filter { bookKeys.contains($0.bookKey) }.map(\.id)
            if !removedBookmarkIDs.isEmpty {
                existingBookmarks.removeAll { bookKeys.contains($0.bookKey) }
                if let encoded = try? JSONEncoder().encode(existingBookmarks) {
                    defaults.set(encoded, forKey: bookmarksKey)
                }
            }
        }
        if let hData = defaults.data(forKey: highlightsKey),
           var existingHighlights = try? JSONDecoder().decode([ReadingHighlight].self, from: hData) {
            removedHighlightIDs = existingHighlights.filter { bookKeys.contains($0.bookKey) }.map(\.id)
            if !removedHighlightIDs.isEmpty {
                existingHighlights.removeAll { bookKeys.contains($0.bookKey) }
                if let encoded = try? JSONEncoder().encode(existingHighlights) {
                    defaults.set(encoded, forKey: highlightsKey)
                }
            }
        }
        return (removedBookmarkIDs, removedHighlightIDs)
    }

    nonisolated public static func legacyBookKey(for book: Book) -> String {
        "\(book.title.trimmingCharacters(in: .whitespacesAndNewlines))_\(book.author.trimmingCharacters(in: .whitespacesAndNewlines))"
    }

    nonisolated public static func bookKey(for book: Book) -> String {
        let base = legacyBookKey(for: book)
        return LocalBookStorage.isLocalBook(book) ? "local|\(base)" : base
    }

    /// Migrates legacy unprefixed bookmark/highlight keys for local books that have no same-named online peer.
    nonisolated public static func migrateLocalKeysIfNeeded(
        localBooks: [Book],
        onlineBaseKeys: Set<String>,
        in defaults: UserDefaults = .standard,
        bookmarksKey: String = defaultBookmarksKey,
        highlightsKey: String = defaultHighlightsKey
    ) {
        guard !localBooks.isEmpty else { return }
        var renameMap: [String: String] = [:]
        for book in localBooks {
            let legacy = legacyBookKey(for: book)
            if !onlineBaseKeys.contains(legacy) {
                renameMap[legacy] = bookKey(for: book)
            }
        }
        guard !renameMap.isEmpty else { return }
        persistenceLock.lock()
        defer { persistenceLock.unlock() }
        if let bData = defaults.data(forKey: bookmarksKey),
           var existing = try? JSONDecoder().decode([ReadingBookmark].self, from: bData) {
            var changed = false
            for idx in existing.indices {
                if let newKey = renameMap[existing[idx].bookKey] {
                    existing[idx].bookKey = newKey
                    changed = true
                }
            }
            if changed, let encoded = try? JSONEncoder().encode(existing) {
                defaults.set(encoded, forKey: bookmarksKey)
            }
        }
        if let hData = defaults.data(forKey: highlightsKey),
           var existing = try? JSONDecoder().decode([ReadingHighlight].self, from: hData) {
            var changed = false
            for idx in existing.indices {
                if let newKey = renameMap[existing[idx].bookKey] {
                    existing[idx].bookKey = newKey
                    changed = true
                }
            }
            if changed, let encoded = try? JSONEncoder().encode(existing) {
                defaults.set(encoded, forKey: highlightsKey)
            }
        }
    }

    // MARK: - Bookmarks
    public func bookmarks(for book: Book) -> [ReadingBookmark] {
        let key = Self.bookKey(for: book)
        return bookmarks
            .filter { $0.bookKey == key }
            .sorted { $0.createdAt > $1.createdAt }
    }

    public func isBookmarked(book: Book, chapterIndex: Int, paragraphIndex: Int) -> Bool {
        let key = Self.bookKey(for: book)
        return bookmarks.contains {
            $0.bookKey == key && $0.chapterIndex == chapterIndex && abs($0.paragraphIndex - paragraphIndex) <= 1
        }
    }

    @discardableResult
    public func toggleBookmark(book: Book, chapterIndex: Int, chapterTitle: String, paragraphIndex: Int, excerpt: String) -> Bool {
        let key = Self.bookKey(for: book)
        if let existingIdx = bookmarks.firstIndex(where: {
            $0.bookKey == key && $0.chapterIndex == chapterIndex && abs($0.paragraphIndex - paragraphIndex) <= 1
        }) {
            let removedId = bookmarks[existingIdx].id
            bookmarks.remove(at: existingIdx)
            SyncTombstoneStore.update(in: defaults) { tombstones in
                tombstones.markDeletedBookmark(removedId)
            }
            persistBookmarks()
            return false
        }
        let cleanExcerpt = String(
            excerpt.replacingOccurrences(of: "　", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .prefix(80)
        )
        let created = ReadingBookmark(
            bookKey: key,
            chapterIndex: chapterIndex,
            chapterTitle: chapterTitle,
            paragraphIndex: max(0, paragraphIndex),
            excerpt: cleanExcerpt.isEmpty ? chapterTitle : cleanExcerpt
        )
        bookmarks.insert(created, at: 0)
        SyncTombstoneStore.update(in: defaults) { tombstones in
            tombstones.markRevivedBookmark(created.id)
        }
        persistBookmarks()
        return true
    }

    public func deleteBookmark(id: String) {
        bookmarks.removeAll { $0.id == id }
        SyncTombstoneStore.update(in: defaults) { tombstones in
            tombstones.markDeletedBookmark(id)
        }
        persistBookmarks()
    }

    // MARK: - Highlights & Annotations
    public func highlights(for book: Book) -> [ReadingHighlight] {
        let key = Self.bookKey(for: book)
        return highlights
            .filter { $0.bookKey == key }
            .sorted { $0.createdAt > $1.createdAt }
    }

    public func highlight(for book: Book, chapterIndex: Int, paragraphIndex: Int) -> ReadingHighlight? {
        let key = Self.bookKey(for: book)
        return highlights.first {
            $0.bookKey == key && $0.chapterIndex == chapterIndex && $0.paragraphIndex == paragraphIndex
        }
    }

    public func saveHighlight(
        book: Book,
        chapterIndex: Int,
        chapterTitle: String,
        paragraphIndex: Int,
        quote: String,
        note: String,
        tint: HighlightTint
    ) {
        let key = Self.bookKey(for: book)
        let cleanQuote = String(
            quote.replacingOccurrences(of: "　", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .prefix(240)
        )
        let cleanNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if let idx = highlights.firstIndex(where: {
            $0.bookKey == key && $0.chapterIndex == chapterIndex && $0.paragraphIndex == paragraphIndex
        }) {
            highlights[idx].note = cleanNote
            highlights[idx].tint = tint
            highlights[idx].quote = cleanQuote
            highlights[idx].createdAt = Date()
            let updatedID = highlights[idx].id
            SyncTombstoneStore.update(in: defaults) { tombstones in
                tombstones.markRevivedHighlight(updatedID)
            }
        } else {
            let created = ReadingHighlight(
                bookKey: key,
                chapterIndex: chapterIndex,
                chapterTitle: chapterTitle,
                paragraphIndex: max(0, paragraphIndex),
                quote: cleanQuote,
                note: cleanNote,
                tint: tint
            )
            highlights.insert(created, at: 0)
            SyncTombstoneStore.update(in: defaults) { tombstones in
                tombstones.markRevivedHighlight(created.id)
            }
        }
        persistHighlights()
    }

    public func deleteHighlight(id: String) {
        highlights.removeAll { $0.id == id }
        SyncTombstoneStore.update(in: defaults) { tombstones in
            tombstones.markDeletedHighlight(id)
        }
        persistHighlights()
    }

    // MARK: - In-Book Full-Text Search (Across Cached / Local Chapters)
    public static func searchInBook(
        book: Book,
        chapters: [Chapter],
        query: String,
        storage: StorageManager = .shared,
        localStorage: LocalBookStorage = .shared,
        limit: Int = 150
    ) async -> [InBookSearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !chapters.isEmpty else { return [] }
        let bookId = book.id
        let sourceURL = book.sourceUrl
        let config = storage.readerConfig
        let cacheDir = storage.cacheDirectoryURL
        let isLocal = (sourceURL == LocalBookStorage.localSourceURL)
        let usesConversion = (config.effectiveChineseConversion != .original)

        return await Task.detached(priority: .userInitiated) {
            var hits: [InBookSearchHit] = []
            let cache = ChapterContentCache(directory: cacheDir)
            for chapter in chapters {
                if Task.isCancelled || hits.count >= limit { break }
                let content: String?
                if isLocal {
                    content = localStorage.loadChapterContent(bookId: bookId, chapterIndex: chapter.index)
                } else {
                    content = cache.read(
                        bookId: bookId,
                        chapterIndex: chapter.index,
                        chapterURL: chapter.url,
                        sourceURL: sourceURL
                    )
                }
                guard let content, !content.isEmpty else { continue }
                if !usesConversion && !content.localizedCaseInsensitiveContains(trimmed) {
                    continue
                }
                let paras = ChapterTextFormatter.paragraphs(from: content, config: config)
                for (pIdx, para) in paras.enumerated() {
                    if let range = para.range(of: trimmed, options: .caseInsensitive) {
                        let start = para.index(range.lowerBound, offsetBy: -22, limitedBy: para.startIndex) ?? para.startIndex
                        let end = para.index(range.upperBound, offsetBy: 42, limitedBy: para.endIndex) ?? para.endIndex
                        let rawSnippet = String(para[start..<end])
                            .replacingOccurrences(of: "　", with: "")
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        let snippet = (start > para.startIndex ? "…" : "") + rawSnippet + (end < para.endIndex ? "…" : "")
                        hits.append(
                            InBookSearchHit(
                                chapterIndex: chapter.index,
                                chapterTitle: chapter.title,
                                paragraphIndex: pIdx,
                                snippet: snippet
                            )
                        )
                        if hits.count >= limit { break }
                    }
                }
            }
            return hits
        }.value
    }

    private func persistBookmarks() {
        Self.persistenceLock.lock()
        defer { Self.persistenceLock.unlock() }
        if let data = try? JSONEncoder().encode(bookmarks) {
            defaults.set(data, forKey: bookmarksKey)
        }
    }

    private func persistHighlights() {
        Self.persistenceLock.lock()
        defer { Self.persistenceLock.unlock() }
        if let data = try? JSONEncoder().encode(highlights) {
            defaults.set(data, forKey: highlightsKey)
        }
    }
}
