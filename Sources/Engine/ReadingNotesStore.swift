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

private final class ReadingNotesGenerationBox: @unchecked Sendable {
    var value: UInt64 = 0
}

/// Manages per-book bookmarks, paragraph highlights/annotations, and cached/local in-book keyword search.
@MainActor
public final class ReadingNotesStore: ObservableObject {
    public static let shared = ReadingNotesStore()
    nonisolated public static let defaultBookmarksKey = "LegadoReader_Bookmarks_v5"
    nonisolated public static let defaultHighlightsKey = "LegadoReader_Highlights_v5"
    nonisolated private static let persistenceLock = NSLock()
    nonisolated private static let persistenceGenerationBox = ReadingNotesGenerationBox()

    private let defaults: UserDefaults
    private let bookmarksKey: String
    private let highlightsKey: String
    private let directoryURL: URL?
    private var loadedGeneration: UInt64 = 0

    @Published public private(set) var bookmarks: [ReadingBookmark] = []
    @Published public private(set) var highlights: [ReadingHighlight] = []

    nonisolated public static func defaultStorageDirectory() -> URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory
        let dir = base.appendingPathComponent("YunJuanData_v1", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    /// Uses dedicated crash-safe file storage for production (`UserDefaults.standard`) or explicit
    /// `directoryURL`, while preserving isolated `UserDefaults` storage for unit-test suites that
    /// pass an ephemeral `UserDefaults` without a directory.
    nonisolated public static func resolvedDirectoryURL(for defaults: UserDefaults, directoryURL: URL?) -> URL? {
        if let directoryURL { return directoryURL }
        if defaults === UserDefaults.standard { return defaultStorageDirectory() }
        return nil
    }

    nonisolated private static func bookmarksFileStore(
        directoryURL: URL,
        defaults: UserDefaults,
        bookmarksKey: String
    ) -> PersistentJSONStore<[ReadingBookmark]> {
        PersistentJSONStore(
            name: "reading_bookmarks",
            directoryURL: directoryURL,
            defaults: defaults,
            legacyKeys: [bookmarksKey],
            migratedFlagKey: "\(bookmarksKey)_MigratedToFile_v1"
        )
    }

    nonisolated private static func highlightsFileStore(
        directoryURL: URL,
        defaults: UserDefaults,
        highlightsKey: String
    ) -> PersistentJSONStore<[ReadingHighlight]> {
        PersistentJSONStore(
            name: "reading_highlights",
            directoryURL: directoryURL,
            defaults: defaults,
            legacyKeys: [highlightsKey],
            migratedFlagKey: "\(highlightsKey)_MigratedToFile_v1"
        )
    }

    nonisolated private static func loadBookmarksLocked(
        from defaults: UserDefaults,
        bookmarksKey: String,
        directoryURL: URL?
    ) -> [ReadingBookmark] {
        if let dir = resolvedDirectoryURL(for: defaults, directoryURL: directoryURL) {
            let store = bookmarksFileStore(directoryURL: dir, defaults: defaults, bookmarksKey: bookmarksKey)
            switch store.load() {
            case .loaded(let items):
                if defaults.bool(forKey: store.migratedFlagKey),
                   FileManager.default.fileExists(atPath: store.mainURL.path),
                   defaults.object(forKey: bookmarksKey) != nil {
                    defaults.removeObject(forKey: bookmarksKey)
                }
                return items
            case .empty, .corrupted:
                return []
            }
        }
        if let bData = defaults.data(forKey: bookmarksKey),
           let decoded = try? JSONDecoder().decode([ReadingBookmark].self, from: bData) {
            return decoded
        }
        return []
    }

    nonisolated private static func loadHighlightsLocked(
        from defaults: UserDefaults,
        highlightsKey: String,
        directoryURL: URL?
    ) -> [ReadingHighlight] {
        if let dir = resolvedDirectoryURL(for: defaults, directoryURL: directoryURL) {
            let store = highlightsFileStore(directoryURL: dir, defaults: defaults, highlightsKey: highlightsKey)
            switch store.load() {
            case .loaded(let items):
                if defaults.bool(forKey: store.migratedFlagKey),
                   FileManager.default.fileExists(atPath: store.mainURL.path),
                   defaults.object(forKey: highlightsKey) != nil {
                    defaults.removeObject(forKey: highlightsKey)
                }
                return items
            case .empty, .corrupted:
                return []
            }
        }
        if let hData = defaults.data(forKey: highlightsKey),
           let decoded = try? JSONDecoder().decode([ReadingHighlight].self, from: hData) {
            return decoded
        }
        return []
    }

    nonisolated private static func saveBookmarksLocked(
        _ items: [ReadingBookmark],
        to defaults: UserDefaults,
        bookmarksKey: String,
        directoryURL: URL?
    ) {
        if let dir = resolvedDirectoryURL(for: defaults, directoryURL: directoryURL) {
            let store = bookmarksFileStore(directoryURL: dir, defaults: defaults, bookmarksKey: bookmarksKey)
            if (try? store.save(items)) != nil {
                if defaults.object(forKey: bookmarksKey) != nil {
                    defaults.removeObject(forKey: bookmarksKey)
                }
            }
        } else if let encoded = try? JSONEncoder().encode(items) {
            defaults.set(encoded, forKey: bookmarksKey)
        }
        persistenceGenerationBox.value &+= 1
    }

    nonisolated private static func saveHighlightsLocked(
        _ items: [ReadingHighlight],
        to defaults: UserDefaults,
        highlightsKey: String,
        directoryURL: URL?
    ) {
        if let dir = resolvedDirectoryURL(for: defaults, directoryURL: directoryURL) {
            let store = highlightsFileStore(directoryURL: dir, defaults: defaults, highlightsKey: highlightsKey)
            if (try? store.save(items)) != nil {
                if defaults.object(forKey: highlightsKey) != nil {
                    defaults.removeObject(forKey: highlightsKey)
                }
            }
        } else if let encoded = try? JSONEncoder().encode(items) {
            defaults.set(encoded, forKey: highlightsKey)
        }
        persistenceGenerationBox.value &+= 1
    }

    nonisolated private static func currentPersistenceGeneration() -> UInt64 {
        persistenceLock.lock(); defer { persistenceLock.unlock() }
        return persistenceGenerationBox.value
    }

    public init(
        defaults: UserDefaults = .standard,
        bookmarksKey: String = ReadingNotesStore.defaultBookmarksKey,
        highlightsKey: String = ReadingNotesStore.defaultHighlightsKey,
        directoryURL: URL? = nil
    ) {
        self.defaults = defaults
        self.bookmarksKey = bookmarksKey
        self.highlightsKey = highlightsKey
        self.directoryURL = directoryURL
        reloadFromDefaults()
    }

    public func reloadFromDefaults() {
        Self.persistenceLock.lock()
        let bm = Self.loadBookmarksLocked(from: defaults, bookmarksKey: bookmarksKey, directoryURL: directoryURL)
        let hl = Self.loadHighlightsLocked(from: defaults, highlightsKey: highlightsKey, directoryURL: directoryURL)
        let gen = Self.persistenceGenerationBox.value
        Self.persistenceLock.unlock()
        self.bookmarks = bm
        self.highlights = hl
        self.loadedGeneration = gen
    }

    private func syncIfStaleBeforeMutation() {
        if Self.currentPersistenceGeneration() != loadedGeneration {
            reloadFromDefaults()
        }
    }

    nonisolated public static func readPersistedSnapshot(
        from defaults: UserDefaults = .standard,
        bookmarksKey: String = defaultBookmarksKey,
        highlightsKey: String = defaultHighlightsKey,
        directoryURL: URL? = nil
    ) -> (bookmarks: [ReadingBookmark], highlights: [ReadingHighlight]) {
        persistenceLock.lock()
        defer { persistenceLock.unlock() }
        let bm = loadBookmarksLocked(from: defaults, bookmarksKey: bookmarksKey, directoryURL: directoryURL)
        let hl = loadHighlightsLocked(from: defaults, highlightsKey: highlightsKey, directoryURL: directoryURL)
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
        highlightsKey: String = defaultHighlightsKey,
        directoryURL: URL? = nil
    ) {
        persistenceLock.lock()
        var existingBookmarks = loadBookmarksLocked(from: defaults, bookmarksKey: bookmarksKey, directoryURL: directoryURL)
        var existingHighlights = loadHighlightsLocked(from: defaults, highlightsKey: highlightsKey, directoryURL: directoryURL)
        if !deletedBookmarkIDs.isEmpty || !deletedBookKeys.isEmpty {
            existingBookmarks.removeAll { deletedBookmarkIDs.contains($0.id) || deletedBookKeys.contains($0.bookKey) }
        }
        if !deletedHighlightIDs.isEmpty || !deletedBookKeys.isEmpty {
            existingHighlights.removeAll { deletedHighlightIDs.contains($0.id) || deletedBookKeys.contains($0.bookKey) }
        }
        var supersededBookmarkIDs: [String] = []
        var supersededHighlightIDs: [String] = []
        for item in incomingBookmarks where !deletedBookmarkIDs.contains(item.id) && !deletedBookKeys.contains(item.bookKey) {
            if let idx = existingBookmarks.firstIndex(where: {
                $0.id == item.id || ($0.bookKey == item.bookKey && $0.chapterIndex == item.chapterIndex && abs($0.paragraphIndex - item.paragraphIndex) <= 1)
            }) {
                let current = existingBookmarks[idx]
                let incomingWins = item.createdAt > current.createdAt
                    || (item.createdAt == current.createdAt && item.id > current.id)
                if incomingWins {
                    if current.id != item.id { supersededBookmarkIDs.append(current.id) }
                    existingBookmarks[idx] = item
                } else if current.id != item.id {
                    supersededBookmarkIDs.append(item.id)
                }
            } else {
                existingBookmarks.append(item)
            }
        }
        for item in incomingHighlights where !deletedHighlightIDs.contains(item.id) && !deletedBookKeys.contains(item.bookKey) {
            if let idx = existingHighlights.firstIndex(where: {
                $0.id == item.id || ($0.bookKey == item.bookKey && $0.chapterIndex == item.chapterIndex && $0.paragraphIndex == item.paragraphIndex)
            }) {
                let current = existingHighlights[idx]
                let incomingWins = item.createdAt > current.createdAt
                    || (item.createdAt == current.createdAt && item.id > current.id)
                if incomingWins {
                    if current.id != item.id { supersededHighlightIDs.append(current.id) }
                    existingHighlights[idx] = item
                } else if current.id != item.id {
                    supersededHighlightIDs.append(item.id)
                }
            } else {
                existingHighlights.append(item)
            }
        }
        saveBookmarksLocked(existingBookmarks, to: defaults, bookmarksKey: bookmarksKey, directoryURL: directoryURL)
        saveHighlightsLocked(existingHighlights, to: defaults, highlightsKey: highlightsKey, directoryURL: directoryURL)
        persistenceLock.unlock()

        if !supersededBookmarkIDs.isEmpty || !supersededHighlightIDs.isEmpty {
            let now = Date()
            SyncTombstoneStore.update(in: defaults) { tombstones in
                for id in supersededBookmarkIDs { tombstones.markDeletedBookmark(id, at: now) }
                for id in supersededHighlightIDs { tombstones.markDeletedHighlight(id, at: now) }
            }
        }
    }

    @discardableResult
    nonisolated public static func removePersisted(
        bookKeys: Set<String>,
        from defaults: UserDefaults = .standard,
        bookmarksKey: String = defaultBookmarksKey,
        highlightsKey: String = defaultHighlightsKey,
        directoryURL: URL? = nil
    ) -> (removedBookmarkIDs: [String], removedHighlightIDs: [String]) {
        guard !bookKeys.isEmpty else { return ([], []) }
        persistenceLock.lock()
        defer { persistenceLock.unlock() }
        var existingBookmarks = loadBookmarksLocked(from: defaults, bookmarksKey: bookmarksKey, directoryURL: directoryURL)
        let removedBookmarkIDs = existingBookmarks.filter { bookKeys.contains($0.bookKey) }.map(\.id)
        if !removedBookmarkIDs.isEmpty {
            existingBookmarks.removeAll { bookKeys.contains($0.bookKey) }
            saveBookmarksLocked(existingBookmarks, to: defaults, bookmarksKey: bookmarksKey, directoryURL: directoryURL)
        }
        var existingHighlights = loadHighlightsLocked(from: defaults, highlightsKey: highlightsKey, directoryURL: directoryURL)
        let removedHighlightIDs = existingHighlights.filter { bookKeys.contains($0.bookKey) }.map(\.id)
        if !removedHighlightIDs.isEmpty {
            existingHighlights.removeAll { bookKeys.contains($0.bookKey) }
            saveHighlightsLocked(existingHighlights, to: defaults, highlightsKey: highlightsKey, directoryURL: directoryURL)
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
        highlightsKey: String = defaultHighlightsKey,
        directoryURL: URL? = nil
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
        var existingBookmarks = loadBookmarksLocked(from: defaults, bookmarksKey: bookmarksKey, directoryURL: directoryURL)
        var bookmarksChanged = false
        for idx in existingBookmarks.indices {
            if let newKey = renameMap[existingBookmarks[idx].bookKey] {
                existingBookmarks[idx].bookKey = newKey
                bookmarksChanged = true
            }
        }
        if bookmarksChanged {
            saveBookmarksLocked(existingBookmarks, to: defaults, bookmarksKey: bookmarksKey, directoryURL: directoryURL)
        }
        var existingHighlights = loadHighlightsLocked(from: defaults, highlightsKey: highlightsKey, directoryURL: directoryURL)
        var highlightsChanged = false
        for idx in existingHighlights.indices {
            if let newKey = renameMap[existingHighlights[idx].bookKey] {
                existingHighlights[idx].bookKey = newKey
                highlightsChanged = true
            }
        }
        if highlightsChanged {
            saveHighlightsLocked(existingHighlights, to: defaults, highlightsKey: highlightsKey, directoryURL: directoryURL)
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
        syncIfStaleBeforeMutation()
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
        syncIfStaleBeforeMutation()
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
        syncIfStaleBeforeMutation()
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
        syncIfStaleBeforeMutation()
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

    public var totalNotesCount: Int {
        bookmarks.count + highlights.count
    }

    public struct BookNotesGroup: Identifiable, Equatable {
        public let id: String
        public let title: String
        public let author: String
        public let isLocal: Bool
        public let bookmarks: [ReadingBookmark]
        public let highlights: [ReadingHighlight]
        public let latestDate: Date

        public var totalCount: Int { bookmarks.count + highlights.count }
    }

    public static func displayMetadata(forBookKey key: String, bookshelf: [Book]) -> (title: String, author: String, isLocal: Bool) {
        if let matched = bookshelf.first(where: { Self.bookKey(for: $0) == key }) {
            return (matched.title, matched.author, LocalBookStorage.isLocalBook(matched))
        }
        let isLocal = key.hasPrefix("local|")
        let body = isLocal ? String(key.dropFirst("local|".count)) : key
        if let sep = body.lastIndex(of: "_") {
            let title = String(body[..<sep]).trimmingCharacters(in: .whitespacesAndNewlines)
            let author = String(body[body.index(after: sep)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            let fallbackTitle = body.trimmingCharacters(in: CharacterSet(charactersIn: "_").union(.whitespacesAndNewlines))
            return (title.isEmpty ? (fallbackTitle.isEmpty ? "未命名书籍" : fallbackTitle) : title, author, isLocal)
        }
        let cleanedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        return (cleanedBody.isEmpty ? "未命名书籍" : cleanedBody, "", isLocal)
    }

    public func groupedNotes(bookshelf: [Book]) -> [BookNotesGroup] {
        var bmByKey: [String: [ReadingBookmark]] = [:]
        var hlByKey: [String: [ReadingHighlight]] = [:]
        for bm in bookmarks { bmByKey[bm.bookKey, default: []].append(bm) }
        for hl in highlights { hlByKey[hl.bookKey, default: []].append(hl) }
        let allKeys = Set(bmByKey.keys).union(hlByKey.keys)
        return allKeys.map { key in
            let meta = Self.displayMetadata(forBookKey: key, bookshelf: bookshelf)
            let bms = (bmByKey[key] ?? []).sorted { $0.createdAt > $1.createdAt }
            let hls = (hlByKey[key] ?? []).sorted { $0.createdAt > $1.createdAt }
            let latest = max(bms.first?.createdAt ?? .distantPast, hls.first?.createdAt ?? .distantPast)
            return BookNotesGroup(
                id: key,
                title: meta.title,
                author: meta.author,
                isLocal: meta.isLocal,
                bookmarks: bms,
                highlights: hls,
                latestDate: latest
            )
        }
        .sorted { $0.latestDate > $1.latestDate }
    }

    nonisolated private static func makeExportDateFormatter() -> DateFormatter {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "zh_CN")
        f.timeZone = .autoupdatingCurrent
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }

    nonisolated private static func sanitizeInlineMarkdown(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated public static func exportMarkdown(
        bookTitle: String,
        author: String?,
        bookmarks: [ReadingBookmark],
        highlights: [ReadingHighlight],
        exportedAt: Date = Date()
    ) -> String {
        let formatter = makeExportDateFormatter()
        var lines: [String] = []
        let cleanTitle = sanitizeInlineMarkdown(bookTitle)
        lines.append("# 《\(cleanTitle.isEmpty ? "未命名书籍" : cleanTitle)》阅读笔记")
        if let author = author.map(sanitizeInlineMarkdown), !author.isEmpty {
            lines.append("- 作者：\(author)")
        }
        lines.append("- 导出时间：\(formatter.string(from: exportedAt))")
        lines.append("- 共计：\(highlights.count) 条划线批注，\(bookmarks.count) 个书签")
        lines.append("")

        if !highlights.isEmpty {
            lines.append("## 划线与批注")
            lines.append("")
            let sortedHighlights = highlights.sorted {
                if $0.chapterIndex != $1.chapterIndex { return $0.chapterIndex < $1.chapterIndex }
                if $0.paragraphIndex != $1.paragraphIndex { return $0.paragraphIndex < $1.paragraphIndex }
                return $0.createdAt < $1.createdAt
            }
            for item in sortedHighlights {
                let cleanChapter = sanitizeInlineMarkdown(item.chapterTitle)
                lines.append("### \(cleanChapter)（\(item.tint.rawValue) · \(formatter.string(from: item.createdAt))）")
                let cleanQuote = item.quote
                    .replacingOccurrences(of: "\r\n", with: "\n")
                    .replacingOccurrences(of: "\r", with: "\n")
                    .replacingOccurrences(of: "\n", with: "\n> ")
                lines.append("> \(cleanQuote)")
                let cleanNote = item.note.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleanNote.isEmpty {
                    lines.append("")
                    lines.append("**批注**：\(cleanNote)")
                }
                lines.append("")
            }
        }

        if !bookmarks.isEmpty {
            lines.append("## 书签")
            lines.append("")
            let sortedBookmarks = bookmarks.sorted {
                if $0.chapterIndex != $1.chapterIndex { return $0.chapterIndex < $1.chapterIndex }
                if $0.paragraphIndex != $1.paragraphIndex { return $0.paragraphIndex < $1.paragraphIndex }
                return $0.createdAt < $1.createdAt
            }
            for bm in sortedBookmarks {
                let cleanChapter = sanitizeInlineMarkdown(bm.chapterTitle)
                let cleanExcerpt = sanitizeInlineMarkdown(bm.excerpt)
                lines.append("- **\(cleanChapter)**（\(formatter.string(from: bm.createdAt))）：\(cleanExcerpt)")
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    nonisolated public static func exportPlainText(
        bookTitle: String,
        author: String?,
        bookmarks: [ReadingBookmark],
        highlights: [ReadingHighlight],
        exportedAt: Date = Date()
    ) -> String {
        let formatter = makeExportDateFormatter()
        var lines: [String] = []
        let cleanTitle = sanitizeInlineMarkdown(bookTitle)
        lines.append("《\(cleanTitle.isEmpty ? "未命名书籍" : cleanTitle)》阅读笔记")
        if let author = author.map(sanitizeInlineMarkdown), !author.isEmpty {
            lines.append("作者：\(author)")
        }
        lines.append("导出时间：\(formatter.string(from: exportedAt))")
        lines.append("----------------------------------------")
        if !highlights.isEmpty {
            lines.append("【划线与批注（\(highlights.count)）】")
            let sortedHighlights = highlights.sorted {
                if $0.chapterIndex != $1.chapterIndex { return $0.chapterIndex < $1.chapterIndex }
                if $0.paragraphIndex != $1.paragraphIndex { return $0.paragraphIndex < $1.paragraphIndex }
                return $0.createdAt < $1.createdAt
            }
            for item in sortedHighlights {
                lines.append("[\(sanitizeInlineMarkdown(item.chapterTitle)) · \(item.tint.rawValue)] \(formatter.string(from: item.createdAt))")
                lines.append("“\(item.quote)”")
                let cleanNote = item.note.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleanNote.isEmpty {
                    lines.append("批注：\(cleanNote)")
                }
                lines.append("")
            }
        }
        if !bookmarks.isEmpty {
            lines.append("【书签（\(bookmarks.count)）】")
            let sortedBookmarks = bookmarks.sorted {
                if $0.chapterIndex != $1.chapterIndex { return $0.chapterIndex < $1.chapterIndex }
                if $0.paragraphIndex != $1.paragraphIndex { return $0.paragraphIndex < $1.paragraphIndex }
                return $0.createdAt < $1.createdAt
            }
            for bm in sortedBookmarks {
                lines.append("- [\(sanitizeInlineMarkdown(bm.chapterTitle))] \(sanitizeInlineMarkdown(bm.excerpt))（\(formatter.string(from: bm.createdAt))）")
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    public func exportAllMarkdown(bookshelf: [Book], exportedAt: Date = Date()) -> String {
        let groups = groupedNotes(bookshelf: bookshelf)
        guard !groups.isEmpty else { return "# 云卷阅读笔记\n\n暂无书签与划线批注。\n" }
        let formatter = Self.makeExportDateFormatter()
        var sections: [String] = [
            "# 云卷全部书签与批注",
            "- 导出时间：\(formatter.string(from: exportedAt))",
            "- 涵盖书籍：\(groups.count) 册（共 \(highlights.count) 条批注，\(bookmarks.count) 个书签）",
            ""
        ]
        for group in groups {
            sections.append(Self.exportMarkdown(
                bookTitle: group.title,
                author: group.author,
                bookmarks: group.bookmarks,
                highlights: group.highlights,
                exportedAt: exportedAt
            ))
            sections.append("---")
            sections.append("")
        }
        return sections.joined(separator: "\n")
    }

    public func exportAllPlainText(bookshelf: [Book], exportedAt: Date = Date()) -> String {
        let groups = groupedNotes(bookshelf: bookshelf)
        guard !groups.isEmpty else { return "云卷阅读笔记\n\n暂无书签与划线批注。\n" }
        return groups.map { group in
            Self.exportPlainText(
                bookTitle: group.title,
                author: group.author,
                bookmarks: group.bookmarks,
                highlights: group.highlights,
                exportedAt: exportedAt
            )
        }.joined(separator: "\n========================================\n\n")
    }

    nonisolated public static func writeExportFile(
        content: String,
        suggestedFileName: String,
        fileExtension: String,
        directory: URL = FileManager.default.temporaryDirectory
    ) throws -> URL {
        let invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>.\n\r\t")
        let safeStem = suggestedFileName
            .components(separatedBy: invalid)
            .joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let stem = safeStem.isEmpty ? "阅读笔记" : String(safeStem.prefix(40))
        let ext = fileExtension.lowercased() == "txt" ? "txt" : "md"
        let url = directory.appendingPathComponent("云卷笔记导出_\(stem)_\(UUID().uuidString.prefix(8)).\(ext)")
        try Data(content.utf8).write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    private func persistBookmarks() {
        Self.persistenceLock.lock()
        Self.saveBookmarksLocked(bookmarks, to: defaults, bookmarksKey: bookmarksKey, directoryURL: directoryURL)
        loadedGeneration = Self.persistenceGenerationBox.value
        Self.persistenceLock.unlock()
    }

    private func persistHighlights() {
        Self.persistenceLock.lock()
        Self.saveHighlightsLocked(highlights, to: defaults, highlightsKey: highlightsKey, directoryURL: directoryURL)
        loadedGeneration = Self.persistenceGenerationBox.value
        Self.persistenceLock.unlock()
    }
}
