import Foundation
import Combine
import os

public class StorageManager: ObservableObject {
    private static let logger = Logger(subsystem: "com.qunquanrui.LegadoReader", category: "Storage")
    private static let embeddedStoreDirectoryName = ".yunjuan_store"
    public static let shared: StorageManager = {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--ui-testing") || args.contains("--ui-testing-full") {
            let isFullFlow = args.contains("--ui-testing-full")
            let suite = isFullFlow ? "LegadoReader_UITests_Full_v6_1" : "LegadoReader_UITests_v3_8"
            guard let testDefaults = UserDefaults(suiteName: suite) else {
                fatalError("UI tests require an isolated defaults suite")
            }
            testDefaults.removePersistentDomain(forName: suite)
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("LegadoReaderUITests_\(UUID().uuidString)", isDirectory: true)
                .appendingPathComponent("cache", isDirectory: true)
            let store = StorageManager(defaults: testDefaults, cacheDirectoryURL: directory, loadDefaults: false, isSharedInstance: true)
            store.bookSources = [BookSource(bookSourceName: "UI测试自定义源", bookSourceUrl: "https://fixture.invalid/custom")]
            store.saveBookSources()
            if isFullFlow {
                let sampleTXT = """
                第一章 初入云卷
                青石古道蜿蜒向前，山风卷起松涛阵阵。少年整理行囊，打开随身携带的旧书卷，纸页间透着淡淡的墨香。
                窗外天色渐明，远山如黛，云雾在山谷间缓缓流动，仿佛一幅徐徐展开的宣纸长卷。

                第二章 藏经问道
                走过石桥，迎面便是一座飞檐翘角的藏书阁。阁内木架林立，典籍整齐排列，阳光从花窗斜射进来。
                阁中长老微笑点头，抬手指向第二层古籍区，道出修行讲究循序渐进、动静相宜的道理。

                第三章 归途微光
                暮色四合时分，少年合上书卷步出山门。回顾来路，心中已然澄明，前方的夜色也显得格外宁静。
                """
                if let parsed = try? LocalBookImporter.parseTXT(data: Data(sampleTXT.utf8), fileName: "云卷回归测试传") {
                    _ = try? LocalBookStorage.shared.save(imported: parsed, into: store)
                }
            }
            return store
        }
        #endif
        return StorageManager(isSharedInstance: true)
    }()
    
    @Published public var bookshelf: [Book] = []
    @Published public var bookSources: [BookSource] = []
    @Published public var readerConfig: ReaderConfig = .default {
        didSet {
            if isSharedInstance {
                AppPalette.setActiveGlassTheme(readerConfig.effectiveAppGlassTheme)
            }
        }
    }
    @Published public var searchHistory: [String] = []
    @Published public var lastReadBookId: String? = nil
    @Published public var storageWarningMessage: String? = nil
    public private(set) var readerConfigUpdatedAt: Date?
    public private(set) var isBookshelfWriteLocked = false
    public private(set) var isBookSourcesWriteLocked = false
    
    private let bookshelfKey = "LegadoReader_Bookshelf_v2"
    private let sourcesKey = "LegadoReader_BookSources_v2_1"
    private let bookshelfMigratedKey = "LegadoReader_BookshelfMigratedToFile_v1"
    private let sourcesMigratedKey = "LegadoReader_BookSourcesMigratedToFile_v1"
    private let seenBundledSourceURLsKey = "LegadoReader_SeenBundledSourceURLs_v1"
    private let configKey = "LegadoReader_ReaderConfig_v2"
    private let historyKey = "LegadoReader_SearchHistory_v2"
    private let positionMapKey = "LegadoReader_PositionMap_v3_1"
    private let chapterTitleMapKey = "LegadoReader_ChapterTitleMap_v3_2"
    private let lastReadBookIdKey = "LegadoReader_LastReadBookId_v3_2"
    private let pendingRelocationKey = "LegadoReader_PendingRelocation_v3_2_1"
    private let configUpdatedAtKey = "LegadoReader_ReaderConfigUpdatedAt_v3_8"
    private let defaults: UserDefaults

    func selectReaderPaper(_ paper: ReaderBackgroundTheme) {
        readerConfig.selectPaper(paper, defaults: defaults)
        saveConfig()
    }

    func toggleReaderPaper() {
        readerConfig.togglePaper(defaults: defaults)
        saveConfig()
    }

    private let bundledSources: [BookSource]
    private let onBookRemoval: ((Book) -> Void)?
    private let isSharedInstance: Bool
    private let writeLock = NSRecursiveLock()
    private var bookGenerations: [String: UUID] = [:]
    private var deletedBookIDs: Set<String> = []
    private var deletedBookKeys: Set<String> = []
    private var bookKeysByID: [String: String] = [:]
    
    private let fileManager = FileManager.default
    
    /// Chapter cache lives in Library/Application Support (excluded from iCloud backup),
    /// instead of Documents which would silently consume the user's iCloud storage.
    private static func defaultCacheDirectory() -> URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var dir = base.appendingPathComponent("NovelCache_v4_complete", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dir.setResourceValues(values)
        return dir
    }
    private static func defaultStorageDirectory() -> URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("YunJuanData_v1", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    public let cacheDirectoryURL: URL
    public let storageDirectoryURL: URL

    private var notesStorageDirectoryURL: URL? {
        defaults === UserDefaults.standard ? storageDirectoryURL : nil
    }

    private var bookshelfFileStore: PersistentJSONStore<[Book]> {
        PersistentJSONStore(
            name: "bookshelf",
            directoryURL: storageDirectoryURL,
            defaults: defaults,
            legacyKeys: [bookshelfKey, "LegadoReader_Bookshelf"],
            migratedFlagKey: bookshelfMigratedKey
        )
    }

    private var bookSourcesFileStore: PersistentJSONStore<[BookSource]> {
        PersistentJSONStore(
            name: "book_sources",
            directoryURL: storageDirectoryURL,
            defaults: defaults,
            legacyKeys: [sourcesKey],
            migratedFlagKey: sourcesMigratedKey
        )
    }
    
    private var cacheDirectory: URL {
        if !fileManager.fileExists(atPath: cacheDirectoryURL.path) {
            try? fileManager.createDirectory(at: cacheDirectoryURL, withIntermediateDirectories: true)
        }
        return cacheDirectoryURL
    }
    
    /// Legacy caches have no completeness metadata and must be downloaded again.
    private func migrateLegacyCacheIfNeeded() {
        let docs = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let legacyDirectories = [docs.appendingPathComponent("NovelCache_v2_1"),
                                 docs.appendingPathComponent("NovelCache"),
                                 support.appendingPathComponent("NovelCache_v3")]
        ChapterContentCache(directory: cacheDirectory).quarantineLegacyCaches(at: legacyDirectories)
    }
    
    /// Calculates directory size in bytes without touching actor-isolated state so callers can run it off the main thread.
    public static func directorySizeBytes(at directoryURL: URL) -> Int64 {
        var total: Int64 = 0
        if let enumerator = FileManager.default.enumerator(at: directoryURL, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let fileURL as URL in enumerator {
                let name = fileURL.lastPathComponent
                if name == embeddedStoreDirectoryName || name.hasPrefix(".yunjuan_trash_") {
                    enumerator.skipDescendants()
                    continue
                }
                if let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                    total += Int64(size)
                }
            }
        }
        return total
    }

    /// Total size of all cached chapters in bytes
    public func chapterCacheSizeBytes() -> Int64 {
        Self.directorySizeBytes(at: cacheDirectoryURL)
    }

    private func moveToTrashAsync(_ url: URL) {
        guard fileManager.fileExists(atPath: url.path) else { return }
        let trashParent = cacheDirectoryURL.deletingLastPathComponent()
        let trashURL = trashParent.appendingPathComponent(".yunjuan_trash_\(UUID().uuidString)", isDirectory: true)
        if (try? fileManager.moveItem(at: url, to: trashURL)) != nil {
            DispatchQueue.global(qos: .utility).async {
                try? FileManager.default.removeItem(at: trashURL)
            }
        } else {
            try? fileManager.removeItem(at: url)
        }
    }
    
    /// Removes every cached chapter (bookshelf & reading progress are kept)
    public func clearAllChapterCache() {
        var movedURLs: [URL] = []
        writeLock.lock()
        for book in bookshelf {
            bookGenerations[Self.bookKey(for: book)] = UUID()
        }
        ChapterContentCache.invalidateMemoryIndex(for: cacheDirectoryURL)
        if let items = try? fileManager.contentsOfDirectory(at: cacheDirectoryURL, includingPropertiesForKeys: nil) {
            let trashParent = cacheDirectoryURL.deletingLastPathComponent()
            for item in items where item.lastPathComponent != Self.embeddedStoreDirectoryName {
                let trashURL = trashParent.appendingPathComponent(".yunjuan_trash_\(UUID().uuidString)", isDirectory: true)
                if (try? fileManager.moveItem(at: item, to: trashURL)) != nil {
                    movedURLs.append(trashURL)
                } else {
                    try? fileManager.removeItem(at: item)
                }
            }
        }
        writeLock.unlock()
        if !movedURLs.isEmpty {
            DispatchQueue.global(qos: .utility).async {
                let fm = FileManager.default
                for url in movedURLs {
                    try? fm.removeItem(at: url)
                }
            }
        }
    }
    
    /// Removes cached chapters of a single book (used after switching book source)
    public func clearChapterCache(bookId: String) {
        writeLock.lock()
        let safeComponent = CachePathSafety.directoryComponent(for: bookId)
        let targetDir = cacheDirectoryURL.appendingPathComponent(safeComponent, isDirectory: true)
        ChapterContentCache.invalidateMemoryIndex(for: targetDir)
        writeLock.unlock()
        moveToTrashAsync(targetDir)
    }
    
    static func bookKey(title: String, author: String) -> String {
        "\(title.trimmingCharacters(in: .whitespacesAndNewlines))_\(author.trimmingCharacters(in: .whitespacesAndNewlines))"
    }

    static func bookKey(title: String, author: String, isLocal: Bool) -> String {
        let base = bookKey(title: title, author: author)
        return isLocal ? "local|\(base)" : base
    }

    static func bookKey(for book: Book) -> String {
        bookKey(title: book.title, author: book.author, isLocal: LocalBookStorage.isLocalBook(book))
    }

    private func hasSameNamedOnlineBook(for localBook: Book) -> Bool {
        let legacy = Self.bookKey(title: localBook.title, author: localBook.author)
        return bookshelf.contains {
            !LocalBookStorage.isLocalBook($0) && Self.bookKey(title: $0.title, author: $0.author) == legacy
        }
    }
    
    /// Returns the last saved chapter title of a book (if any)
    public func savedChapterTitle(for book: Book) -> String? {
        let key = Self.bookKey(for: book)
        if let map = defaults.dictionary(forKey: chapterTitleMapKey) as? [String: String] {
            if let t = map[key], !t.isEmpty { return t }
            if LocalBookStorage.isLocalBook(book), !hasSameNamedOnlineBook(for: book) {
                let legacy = Self.bookKey(title: book.title, author: book.author)
                if let t = map[legacy], !t.isEmpty { return t }
            }
        }
        let isLocal = LocalBookStorage.isLocalBook(book)
        if let shelfBook = bookshelf.first(where: {
            $0.id == book.id || ($0.title == book.title && $0.author == book.author && LocalBookStorage.isLocalBook($0) == isLocal)
        }),
           let t = shelfBook.currentChapterTitle, !t.isEmpty {
            return t
        }
        return book.currentChapterTitle
    }
    
    /// Read the saved title without losing it if the new source fails to load the text.
    func pendingRelocation(for book: Book, consume: Bool = false) -> String? {
        writeLock.lock(); defer { writeLock.unlock() }
        guard var map = defaults.dictionary(forKey: pendingRelocationKey) as? [String: String],
              !map.isEmpty else { return nil }
        var key = Self.bookKey(for: book)
        if map[key] == nil, LocalBookStorage.isLocalBook(book), !hasSameNamedOnlineBook(for: book) {
            key = Self.bookKey(title: book.title, author: book.author)
        }
        guard let title = map[key] else { return nil }
        if consume {
            map.removeValue(forKey: key)
            defaults.set(map, forKey: pendingRelocationKey)
        }
        return title
    }

    public func consumePendingRelocation(for book: Book) -> String? {
        pendingRelocation(for: book, consume: true)
    }

    private func setPendingRelocation(for book: Book, chapterTitle: String) {
        let key = Self.bookKey(for: book)
        var map = (defaults.dictionary(forKey: pendingRelocationKey) as? [String: String]) ?? [:]
        map[key] = chapterTitle
        defaults.set(map, forKey: pendingRelocationKey)
    }
    
    /// Returns the most recently read book for the top "最近阅读" card on the bookshelf
    public var mostRecentBook: Book? {
        if let lastId = lastReadBookId,
           let matched = bookshelf.first(where: { $0.id == lastId }) {
            return matched
        }
        return bookshelf.max(by: { $0.lastReadTime < $1.lastReadTime }) ?? bookshelf.first
    }
    
    private convenience init(isSharedInstance: Bool) {
        self.init(
            defaults: .standard,
            cacheDirectoryURL: Self.defaultCacheDirectory(),
            storageDirectoryURL: Self.defaultStorageDirectory(),
            loadDefaults: false,
            isSharedInstance: isSharedInstance
        )
        migrateLegacyCacheIfNeeded()
        loadData()
    }

    /// Isolated storage for regression tests and previews; never migrates production caches.
    init(defaults: UserDefaults, cacheDirectoryURL: URL, storageDirectoryURL: URL? = nil, loadDefaults: Bool = true,
         onBookRemoval: ((Book) -> Void)? = nil, bundledSources: [BookSource]? = nil,
         isSharedInstance: Bool = false) {
        self.defaults = defaults
        self.cacheDirectoryURL = cacheDirectoryURL
        self.storageDirectoryURL = storageDirectoryURL
            ?? cacheDirectoryURL.appendingPathComponent(Self.embeddedStoreDirectoryName, isDirectory: true)
        self.onBookRemoval = onBookRemoval
        self.bundledSources = bundledSources ?? Self.readBundledSources()
        self.isSharedInstance = isSharedInstance
        try? fileManager.createDirectory(at: cacheDirectoryURL, withIntermediateDirectories: true)
        try? fileManager.createDirectory(at: self.storageDirectoryURL, withIntermediateDirectories: true)
        if loadDefaults { loadData() }
    }

    public func bookWriteToken(for book: Book) -> BookWriteToken {
        writeLock.lock(); defer { writeLock.unlock() }
        let key = Self.bookKey(for: book)
        bookKeysByID[book.id] = key
        let generation = bookGenerations[key] ?? UUID()
        bookGenerations[key] = generation
        return BookWriteToken(bookID: book.id, logicalKey: key, generation: generation,
                              sourceURL: book.sourceUrl, bookURL: book.bookUrl)
    }

    public func acceptsBookWrite(_ token: BookWriteToken) -> Bool {
        writeLock.lock(); defer { writeLock.unlock() }
        guard !deletedBookIDs.contains(token.bookID), !deletedBookKeys.contains(token.logicalKey),
              bookGenerations[token.logicalKey] == token.generation else { return false }
        let isLocalToken = token.sourceURL == LocalBookStorage.localSourceURL
        if let current = bookshelf.first(where: { $0.id == token.bookID })
            ?? bookshelf.first(where: {
                Self.bookKey(for: $0) == token.logicalKey
                    && LocalBookStorage.isLocalBook($0) == isLocalToken
            }) {
            return current.sourceUrl == token.sourceURL && current.bookUrl == token.bookURL
        }
        return true
    }

    private func permitsWrite(bookId: String, logicalKey: String? = nil, token: BookWriteToken?) -> Bool {
        if let token { return acceptsBookWrite(token) && token.bookID == bookId }
        let key = logicalKey ?? bookKeysByID[bookId]
        return !deletedBookIDs.contains(bookId) && !(key.map { deletedBookKeys.contains($0) } ?? false)
    }

    private func activateBook(_ book: Book) {
        let key = Self.bookKey(for: book)
        bookKeysByID[book.id] = key
        if deletedBookKeys.remove(key) != nil {
            bookGenerations[key] = UUID()
            deletedBookIDs = deletedBookIDs.filter { bookKeysByID[$0] != key }
        }
        deletedBookIDs.remove(book.id)
    }
    
    private func appendStorageWarning(_ message: String) {
        let apply = {
            if let existing = self.storageWarningMessage, !existing.isEmpty {
                if !existing.contains(message) {
                    self.storageWarningMessage = existing + "\n" + message
                }
            } else {
                self.storageWarningMessage = message
            }
        }
        if Thread.isMainThread {
            apply()
        } else {
            DispatchQueue.main.async(execute: apply)
        }
    }

    public func loadData() {
        readerConfigUpdatedAt = defaults.object(forKey: configUpdatedAtKey) as? Date
        if let configData = defaults.data(forKey: configKey) {
            do {
                self.readerConfig = try JSONDecoder().decode(ReaderConfig.self, from: configData)
            } catch {
                Self.logger.error("Failed to decode ReaderConfig: \(error.localizedDescription, privacy: .public)")
            }
        }
        if isSharedInstance {
            AppPalette.setActiveGlassTheme(readerConfig.effectiveAppGlassTheme)
        }
        
        self.lastReadBookId = defaults.string(forKey: lastReadBookIdKey)
        
        switch bookshelfFileStore.load() {
        case .loaded(let savedShelf):
            self.bookshelf = savedShelf
            self.isBookshelfWriteLocked = false
        case .empty:
            self.bookshelf = []
            self.isBookshelfWriteLocked = false
        case .corrupted(let quarantineURL, _):
            self.bookshelf = []
            self.isBookshelfWriteLocked = true
            let backupNote = quarantineURL.map { "原始文件已备份至 \($0.lastPathComponent)。" } ?? ""
            appendStorageWarning("检测到书架数据异常，为防止覆盖原数据，本次运行已暂停自动写入书架。\(backupNote)请在「我的 · 书房」从备份恢复。")
        }
        
        // Sort bookshelf so the most recently read book is at the top on launch
        if bookshelf.count > 1 {
            bookshelf.sort { a, b in
                if a.id == lastReadBookId { return true }
                if b.id == lastReadBookId { return false }
                return a.lastReadTime > b.lastReadTime
            }
        }
        
        if let hist = defaults.stringArray(forKey: historyKey) {
            self.searchHistory = hist
        }

        migrateLocalBookKeysIfNeeded()
        if isSharedInstance {
            if Thread.isMainThread {
                MainActor.assumeIsolated { ReadingNotesStore.shared.reloadFromDefaults() }
            } else {
                Task { @MainActor in ReadingNotesStore.shared.reloadFromDefaults() }
            }
        }
        loadBookSources()
    }

    /// One-time idempotent migration moving unprefixed reading positions, chapter titles, and notes
    /// for local books to their `local|` prefixed key when no same-named online book exists.
    private func migrateLocalBookKeysIfNeeded() {
        let localBooks = bookshelf.filter { LocalBookStorage.isLocalBook($0) }
        guard !localBooks.isEmpty else { return }
        let onlineBaseKeys = Set(
            bookshelf
                .filter { !LocalBookStorage.isLocalBook($0) }
                .map { Self.bookKey(title: $0.title, author: $0.author) }
        )
        let posStore = ReadingPositionStore(defaults: defaults, key: positionMapKey)
        var titleMap = (defaults.dictionary(forKey: chapterTitleMapKey) as? [String: String]) ?? [:]
        var titleChanged = false
        for book in localBooks {
            let legacy = Self.bookKey(title: book.title, author: book.author)
            guard !onlineBaseKeys.contains(legacy) else { continue }
            let scoped = Self.bookKey(for: book)
            if posStore.position(for: scoped) == nil, let legacyPos = posStore.position(for: legacy) {
                posStore.set(legacyPos, for: scoped)
            }
            if titleMap[scoped] == nil, let legacyTitle = titleMap[legacy], !legacyTitle.isEmpty {
                titleMap[scoped] = legacyTitle
                titleChanged = true
            }
        }
        if titleChanged {
            defaults.set(titleMap, forKey: chapterTitleMapKey)
        }
        ReadingNotesStore.migrateLocalKeysIfNeeded(
            localBooks: localBooks,
            onlineBaseKeys: onlineBaseKeys,
            in: defaults,
            directoryURL: notesStorageDirectoryURL
        )
    }
    
    public func addSearchHistory(_ keyword: String) {
        let clean = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        searchHistory.removeAll(where: { $0 == clean })
        searchHistory.insert(clean, at: 0)
        if searchHistory.count > 12 {
            searchHistory = Array(searchHistory.prefix(12))
        }
        defaults.set(searchHistory, forKey: historyKey)
    }
    
    public func clearSearchHistory() {
        searchHistory.removeAll()
        defaults.removeObject(forKey: historyKey)
    }
    
    /// Prefers exact `id` match first, falling back to `(title, author)` only within the same local/online class.
    private func matchingShelfIndex(for book: Book) -> Int? {
        if let exact = bookshelf.firstIndex(where: { $0.id == book.id }) {
            return exact
        }
        let isLocal = LocalBookStorage.isLocalBook(book)
        return bookshelf.firstIndex(where: {
            $0.title == book.title
                && $0.author == book.author
                && LocalBookStorage.isLocalBook($0) == isLocal
        })
    }

    /// Use the same identity lookup for the confirmation prompt and the actual replacement.
    func shelfBook(matching book: Book) -> Book? {
        writeLock.lock(); defer { writeLock.unlock() }
        guard let index = matchingShelfIndex(for: book) else { return nil }
        return bookshelf[index]
    }

    // MARK: - BookShelf Operations
    /// Return the shelf's canonical identity so TOC and text downloads use the same cache directory.
    @discardableResult
    public func addBookToShelf(_ book: Book) -> Book {
        writeLock.lock(); defer { writeLock.unlock() }
        activateBook(book)
        let bookKey = Self.bookKey(for: book)
        SyncTombstoneStore.update(in: defaults) { tombstones in
            tombstones.markRevivedBook(bookKey)
        }
        if let existingIdx = matchingShelfIndex(for: book) {
            return replaceBookSource(for: bookshelf[existingIdx], with: book)
        }
        if lastReadBookId == nil {
            lastReadBookId = book.id
            defaults.set(book.id, forKey: lastReadBookIdKey)
        }
        bookshelf.append(book)
        saveBookshelf()
        return book
    }

    /// Keep shelf identity and reading state when the same work is found on a different site.
    static func bookByReplacingSource(of existing: Book, with incoming: Book) -> Book {
        var updated = existing
        if existing.sourceUrl != incoming.sourceUrl || existing.bookUrl != incoming.bookUrl {
            // Character offsets and chapter counts belong to the old site's catalogue and text.
            updated.currentCharacterOffset = 0
            updated.totalChapters = LocalBookStorage.isLocalBook(incoming) ? incoming.totalChapters : 0
            updated.hasUnreadUpdate = nil
        }
        updated.sourceUrl = incoming.sourceUrl
        updated.sourceName = incoming.sourceName
        updated.bookUrl = incoming.bookUrl
        if let latest = incoming.latestChapter, !latest.isEmpty { updated.latestChapter = latest }
        if let cover = incoming.coverUrl, !cover.isEmpty { updated.coverUrl = cover }
        if let intro = incoming.intro, !intro.isEmpty, LocalBookStorage.isLocalBook(incoming) { updated.intro = intro }
        if let group = incoming.shelfGroup, !group.isEmpty, updated.shelfGroup == nil { updated.shelfGroup = group }
        return updated
    }

    /// ReaderView treats a missing book as deletion. Publish a reorder as one complete shelf.
    private func moveUpdatedBookToFront(_ updated: Book, from index: Int) {
        if index == 0 {
            bookshelf[0] = updated
            return
        }
        var reordered = bookshelf
        reordered.remove(at: index)
        reordered.insert(updated, at: 0)
        bookshelf = reordered
    }

    /// Marks a book as the actively read book right now, moving it to index 0 and updating `lastReadBookId`
    public func markBookAsRecentlyRead(_ book: Book) {
        writeLock.lock(); defer { writeLock.unlock() }
        activateBook(book)
        let bookKey = Self.bookKey(for: book)
        SyncTombstoneStore.update(in: defaults) { tombstones in
            tombstones.markRevivedBook(bookKey)
        }
        let now = Date()
        if let idx = matchingShelfIndex(for: book) {
            var updated = bookshelf[idx]
            updated.lastReadTime = now
            updated.hasUnreadUpdate = nil
            if let cover = book.coverUrl, !cover.isEmpty, (updated.coverUrl == nil || updated.coverUrl!.isEmpty) {
                updated.coverUrl = cover
            }
            lastReadBookId = updated.id
            defaults.set(updated.id, forKey: lastReadBookIdKey)
            moveUpdatedBookToFront(updated, from: idx)
            saveBookshelf()
        } else {
            var newBook = book
            newBook.lastReadTime = now
            lastReadBookId = newBook.id
            defaults.set(newBook.id, forKey: lastReadBookIdKey)
            bookshelf.insert(newBook, at: 0)
            saveBookshelf()
        }
    }
    
    public func replaceBookSource(for book: Book, with newBook: Book) -> Book {
        writeLock.lock(); defer { writeLock.unlock() }
        let shelfIndex = matchingShelfIndex(for: book)
        let original = shelfIndex.map { bookshelf[$0] } ?? book
        let sourceChanged = (original.sourceUrl != newBook.sourceUrl) || (original.bookUrl != newBook.bookUrl)
        let updated = Self.bookByReplacingSource(of: original, with: newBook)
        if sourceChanged {
            bookGenerations[Self.bookKey(for: original)] = UUID()
            let savedPosition = getSavedReadingPosition(for: original)
            savePositionEntry(title: original.title, author: original.author,
                              isLocal: LocalBookStorage.isLocalBook(original),
                              chapterIndex: savedPosition.chapterIndex, paragraphIndex: savedPosition.paragraphIndex,
                              characterOffset: 0)
            // Always invalidate the canonical shelf cache, including switches initiated from a search result.
            clearChapterCache(bookId: original.id)
            if book.id != original.id { clearChapterCache(bookId: book.id) }
            if let chapterTitle = savedChapterTitle(for: original), !chapterTitle.isEmpty {
                setPendingRelocation(for: original, chapterTitle: chapterTitle)
            }
        }
        if let index = shelfIndex {
            bookshelf[index] = updated
            saveBookshelf()
        }
        return updated
    }

    public func removeBookFromShelf(_ book: Book) {
        var localIdsToDelete = Set<String>()
        writeLock.lock()
        let isLocalTarget = LocalBookStorage.isLocalBook(book)
        let matchesTarget: (Book) -> Bool = { candidate in
            candidate.id == book.id
                || (candidate.title == book.title
                    && candidate.author == book.author
                    && LocalBookStorage.isLocalBook(candidate) == isLocalTarget)
        }
        let removedBooks = bookshelf.filter(matchesTarget)
        let removedIds = removedBooks.map { $0.id }
        let removedKeys = Set((removedBooks + [book]).map { Self.bookKey(for: $0) })
        let now = Date()
        for record in removedBooks + [book] {
            let key = Self.bookKey(for: record)
            bookKeysByID[record.id] = key
            deletedBookIDs.insert(record.id)
            let hasSurvivingPeer = bookshelf.contains(where: {
                !matchesTarget($0) && Self.bookKey(for: $0) == key
            })
            if !hasSurvivingPeer {
                deletedBookKeys.insert(key)
                bookGenerations[key] = UUID()
            }
            if LocalBookStorage.isLocalBook(record) {
                localIdsToDelete.insert(record.id)
            }
        }
        if let onBookRemoval { onBookRemoval(book) }
        bookshelf.removeAll(where: matchesTarget)
        if let last = lastReadBookId, removedIds.contains(last) || last == book.id {
            lastReadBookId = bookshelf.max(by: { $0.lastReadTime < $1.lastReadTime })?.id
            defaults.set(lastReadBookId, forKey: lastReadBookIdKey)
        }
        saveBookshelf()
        let remainingKeys = Set(bookshelf.map { Self.bookKey(for: $0) })
        let keysToPurge = removedKeys.subtracting(remainingKeys)
        if !keysToPurge.isEmpty {
            SyncTombstoneStore.update(in: defaults) { tombstones in
                for key in keysToPurge {
                    tombstones.markDeletedBook(key, at: now)
                }
            }
        }
        let posStore = ReadingPositionStore(defaults: defaults, key: positionMapKey)
        var titleMap = (defaults.dictionary(forKey: chapterTitleMapKey) as? [String: String]) ?? [:]
        var relocationMap = (defaults.dictionary(forKey: pendingRelocationKey) as? [String: String]) ?? [:]
        for key in keysToPurge {
            posStore.remove(for: key)
            titleMap.removeValue(forKey: key)
            relocationMap.removeValue(forKey: key)
        }
        defaults.set(titleMap, forKey: chapterTitleMapKey)
        defaults.set(relocationMap, forKey: pendingRelocationKey)
        let idsToClearCache = Set(removedIds + [book.id])
        if !keysToPurge.isEmpty {
            let purgedNotes = ReadingNotesStore.removePersisted(
                bookKeys: keysToPurge,
                from: defaults,
                directoryURL: notesStorageDirectoryURL
            )
            if !purgedNotes.removedBookmarkIDs.isEmpty || !purgedNotes.removedHighlightIDs.isEmpty {
                SyncTombstoneStore.update(in: defaults) { tombstones in
                    for id in purgedNotes.removedBookmarkIDs { tombstones.markDeletedBookmark(id, at: now, fromBookCascade: true) }
                    for id in purgedNotes.removedHighlightIDs { tombstones.markDeletedHighlight(id, at: now, fromBookCascade: true) }
                }
            }
        }
        writeLock.unlock()

        if onBookRemoval == nil {
            SpeechSynthesizerManager.shared.stopIfReading(book: book)
        }
        for id in idsToClearCache {
            clearChapterCache(bookId: id)
        }

        if isSharedInstance {
            if Thread.isMainThread {
                MainActor.assumeIsolated { ReadingNotesStore.shared.reloadFromDefaults() }
            } else {
                Task { @MainActor in ReadingNotesStore.shared.reloadFromDefaults() }
            }
        }

        // Delete local book files AFTER releasing writeLock to prevent AB-BA lock inversion with LocalBookStorage.lock
        for id in localIdsToDelete {
            LocalBookStorage.shared.deleteBookData(bookId: id)
        }
    }

    public func togglePin(for book: Book) {
        writeLock.lock(); defer { writeLock.unlock() }
        guard let idx = bookshelf.firstIndex(where: { $0.id == book.id }) else { return }
        bookshelf[idx].isPinned = !(bookshelf[idx].isPinned ?? false)
        saveBookshelf()
    }

    public func setShelfGroup(_ group: String?, for book: Book) {
        writeLock.lock(); defer { writeLock.unlock() }
        guard let idx = bookshelf.firstIndex(where: { $0.id == book.id }) else { return }
        let cleaned = group?.trimmingCharacters(in: .whitespacesAndNewlines)
        bookshelf[idx].shelfGroup = (cleaned?.isEmpty == false) ? cleaned : nil
        saveBookshelf()
    }

    public func setPinned(_ pinned: Bool, forBooks books: [Book]) {
        guard !books.isEmpty else { return }
        let ids = Set(books.map(\.id))
        writeLock.lock(); defer { writeLock.unlock() }
        var changed = false
        for idx in bookshelf.indices where ids.contains(bookshelf[idx].id) {
            if (bookshelf[idx].isPinned ?? false) != pinned {
                bookshelf[idx].isPinned = pinned
                changed = true
            }
        }
        if changed {
            saveBookshelf()
        }
    }

    public func setShelfGroup(_ group: String?, forBooks books: [Book]) {
        guard !books.isEmpty else { return }
        let ids = Set(books.map(\.id))
        let cleaned = group?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolved: String? = (cleaned?.isEmpty == false) ? cleaned : nil
        writeLock.lock(); defer { writeLock.unlock() }
        var changed = false
        for idx in bookshelf.indices where ids.contains(bookshelf[idx].id) {
            if bookshelf[idx].shelfGroup != resolved {
                bookshelf[idx].shelfGroup = resolved
                changed = true
            }
        }
        if changed {
            saveBookshelf()
        }
    }

    public func removeBooksFromShelf(_ books: [Book]) {
        guard !books.isEmpty else { return }
        if books.count == 1, let single = books.first {
            removeBookFromShelf(single)
            return
        }
        var localIdsToDelete = Set<String>()
        var idsToClearCache = Set<String>()
        var removedBookRecords: [Book] = []

        writeLock.lock()
        let matchesAnyTarget: (Book) -> Bool = { candidate in
            let candidateIsLocal = LocalBookStorage.isLocalBook(candidate)
            return books.contains { target in
                candidate.id == target.id
                    || (candidate.title == target.title
                        && candidate.author == target.author
                        && candidateIsLocal == LocalBookStorage.isLocalBook(target))
            }
        }
        let removedBooks = bookshelf.filter(matchesAnyTarget)
        removedBookRecords = removedBooks
        let removedIds = Set(removedBooks.map(\.id))
        let allAffected = removedBooks + books
        let removedKeys = Set(allAffected.map { Self.bookKey(for: $0) })
        let now = Date()

        for record in allAffected {
            let key = Self.bookKey(for: record)
            bookKeysByID[record.id] = key
            deletedBookIDs.insert(record.id)
            idsToClearCache.insert(record.id)
            if LocalBookStorage.isLocalBook(record) {
                localIdsToDelete.insert(record.id)
            }
        }
        for book in books {
            if let onBookRemoval { onBookRemoval(book) }
        }
        bookshelf.removeAll(where: matchesAnyTarget)
        let remainingKeys = Set(bookshelf.map { Self.bookKey(for: $0) })
        let keysToPurge = removedKeys.subtracting(remainingKeys)
        for key in keysToPurge {
            deletedBookKeys.insert(key)
            bookGenerations[key] = UUID()
        }
        if let last = lastReadBookId, removedIds.contains(last) || books.contains(where: { $0.id == last }) {
            lastReadBookId = bookshelf.max(by: { $0.lastReadTime < $1.lastReadTime })?.id
            defaults.set(lastReadBookId, forKey: lastReadBookIdKey)
        }
        saveBookshelf()
        if !keysToPurge.isEmpty {
            SyncTombstoneStore.update(in: defaults) { tombstones in
                for key in keysToPurge {
                    tombstones.markDeletedBook(key, at: now)
                }
            }
            let posStore = ReadingPositionStore(defaults: defaults, key: positionMapKey)
            var titleMap = (defaults.dictionary(forKey: chapterTitleMapKey) as? [String: String]) ?? [:]
            var relocationMap = (defaults.dictionary(forKey: pendingRelocationKey) as? [String: String]) ?? [:]
            for key in keysToPurge {
                posStore.remove(for: key)
                titleMap.removeValue(forKey: key)
                relocationMap.removeValue(forKey: key)
            }
            defaults.set(titleMap, forKey: chapterTitleMapKey)
            defaults.set(relocationMap, forKey: pendingRelocationKey)
            let purgedNotes = ReadingNotesStore.removePersisted(
                bookKeys: keysToPurge,
                from: defaults,
                directoryURL: notesStorageDirectoryURL
            )
            if !purgedNotes.removedBookmarkIDs.isEmpty || !purgedNotes.removedHighlightIDs.isEmpty {
                SyncTombstoneStore.update(in: defaults) { tombstones in
                    for id in purgedNotes.removedBookmarkIDs { tombstones.markDeletedBookmark(id, at: now, fromBookCascade: true) }
                    for id in purgedNotes.removedHighlightIDs { tombstones.markDeletedHighlight(id, at: now, fromBookCascade: true) }
                }
            }
        }
        writeLock.unlock()

        if onBookRemoval == nil {
            for target in removedBookRecords.isEmpty ? books : removedBookRecords {
                SpeechSynthesizerManager.shared.stopIfReading(book: target)
            }
        }
        for id in idsToClearCache {
            clearChapterCache(bookId: id)
        }
        if isSharedInstance {
            if Thread.isMainThread {
                MainActor.assumeIsolated { ReadingNotesStore.shared.reloadFromDefaults() }
            } else {
                Task { @MainActor in ReadingNotesStore.shared.reloadFromDefaults() }
            }
        }
        for id in localIdsToDelete {
            LocalBookStorage.shared.deleteBookData(bookId: id)
        }
    }
    
    public func updateBookProgress(
        bookId: String,
        bookTitle: String? = nil,
        bookAuthor: String? = nil,
        chapterIndex: Int,
        chapterTitle: String,
        totalChapters: Int,
        paragraphIndex: Int = 0,
        characterOffset: Int = 0,
        writeToken: BookWriteToken? = nil
    ) {
        writeLock.lock(); defer { writeLock.unlock() }
        let matchedIndex: Int? = bookshelf.firstIndex(where: { $0.id == bookId })
            ?? bookshelf.firstIndex(where: { candidate in
                guard let t = bookTitle, let a = bookAuthor, candidate.title == t, candidate.author == a else {
                    return false
                }
                if let token = writeToken {
                    return LocalBookStorage.isLocalBook(candidate) == (token.sourceURL == LocalBookStorage.localSourceURL)
                }
                return true
            })
        let inferredIsLocal = matchedIndex.map { LocalBookStorage.isLocalBook(bookshelf[$0]) }
            ?? (writeToken?.sourceURL == LocalBookStorage.localSourceURL)
        let key = bookTitle.flatMap { title in bookAuthor.map { Self.bookKey(title: title, author: $0, isLocal: inferredIsLocal) } }
        guard permitsWrite(bookId: bookId, logicalKey: key, token: writeToken) else { return }
        let now = Date()
        let clampedOffset = max(0, characterOffset)
        if let index = matchedIndex {
            let existing = bookshelf[index]
            let nextTotalChapters = max(existing.totalChapters, totalChapters)
            let isUnchangedRecentWrite = index == 0
                && lastReadBookId == existing.id
                && existing.currentChapterIndex == chapterIndex
                && existing.currentChapterTitle == chapterTitle
                && (existing.currentParagraphIndex ?? 0) == paragraphIndex
                && max(0, existing.currentCharacterOffset ?? 0) == clampedOffset
                && existing.totalChapters == nextTotalChapters
                && existing.hasUnreadUpdate == nil
                && abs(now.timeIntervalSince(existing.lastReadTime)) < 2.0
                && pendingRelocation(for: existing, consume: false) == nil
            if isUnchangedRecentWrite {
                return
            }

            var updated = existing
            updated.currentChapterIndex = chapterIndex
            updated.currentChapterTitle = chapterTitle
            updated.currentParagraphIndex = paragraphIndex
            updated.currentCharacterOffset = clampedOffset
            updated.totalChapters = nextTotalChapters
            updated.lastReadTime = now
            updated.hasUnreadUpdate = nil
            
            let t = updated.title
            let a = updated.author
            let isLocal = LocalBookStorage.isLocalBook(updated)
            if lastReadBookId != updated.id {
                lastReadBookId = updated.id
                defaults.set(updated.id, forKey: lastReadBookIdKey)
            }
            
            moveUpdatedBookToFront(updated, from: index)
            
            savePositionEntry(title: t, author: a, isLocal: isLocal, chapterIndex: chapterIndex, paragraphIndex: paragraphIndex,
                              characterOffset: clampedOffset, chapterTitle: chapterTitle)
            // Only a valid write against the current source may retire its recovery title.
            _ = consumePendingRelocation(for: updated)
            saveBookshelf()
        } else if let t = bookTitle, let a = bookAuthor {
            savePositionEntry(title: t, author: a, isLocal: inferredIsLocal, chapterIndex: chapterIndex, paragraphIndex: paragraphIndex,
                              characterOffset: clampedOffset, chapterTitle: chapterTitle)
        }
    }
    
    private func savePositionEntry(title: String, author: String, isLocal: Bool = false, chapterIndex: Int, paragraphIndex: Int,
                                   characterOffset: Int = 0, chapterTitle: String? = nil) {
        let key = Self.bookKey(title: title, author: author, isLocal: isLocal)
        ReadingPositionStore(defaults: defaults, key: positionMapKey).set(
            StoredReadingPosition(chapterIndex: chapterIndex, paragraphIndex: paragraphIndex, characterOffset: characterOffset),
            for: key)
        
        if let chTitle = chapterTitle, !chTitle.isEmpty {
            var titleMap = (defaults.dictionary(forKey: chapterTitleMapKey) as? [String: String]) ?? [:]
            titleMap[key] = chTitle
            defaults.set(titleMap, forKey: chapterTitleMapKey)
        }
    }
    
    public func getSavedReadingPosition(for book: Book) -> (chapterIndex: Int, paragraphIndex: Int, characterOffset: Int) {
        let key = Self.bookKey(for: book)
        let store = ReadingPositionStore(defaults: defaults, key: positionMapKey)
        if let saved = store.position(for: key) {
            return (saved.chapterIndex, saved.paragraphIndex, saved.characterOffset)
        }
        if LocalBookStorage.isLocalBook(book), !hasSameNamedOnlineBook(for: book) {
            let legacy = Self.bookKey(title: book.title, author: book.author)
            if let saved = store.position(for: legacy) {
                return (saved.chapterIndex, saved.paragraphIndex, saved.characterOffset)
            }
        }
        let isLocal = LocalBookStorage.isLocalBook(book)
        if let shelfBook = bookshelf.first(where: {
            $0.id == book.id || ($0.title == book.title && $0.author == book.author && LocalBookStorage.isLocalBook($0) == isLocal)
        }) {
            return (shelfBook.currentChapterIndex, shelfBook.currentParagraphIndex ?? 0, max(0, shelfBook.currentCharacterOffset ?? 0))
        }
        return (book.currentChapterIndex, book.currentParagraphIndex ?? 0, max(0, book.currentCharacterOffset ?? 0))
    }
    
    public func saveBookshelf() {
        writeLock.lock(); defer { writeLock.unlock() }
        guard !isBookshelfWriteLocked else {
            Self.logger.warning("Skipped saveBookshelf because bookshelf is write-locked after corruption detection")
            return
        }
        do {
            try bookshelfFileStore.save(bookshelf)
        } catch {
            Self.logger.error("Failed to save bookshelf: \(error.localizedDescription, privacy: .public)")
            appendStorageWarning("保存书架失败：\(error.localizedDescription)")
        }
    }

    /// Applies a fetched TOC result to a shelf book and flags `hasUnreadUpdate` when new chapters arrived.
    @discardableResult
    public func applyShelfUpdateResult(
        bookId: String,
        chapters: [Chapter],
        complete: Bool,
        writeToken: BookWriteToken
    ) -> Bool {
        applyShelfUpdateOutcome(bookId: bookId, chapters: chapters, complete: complete, writeToken: writeToken).updated
    }

    private func applyShelfUpdateOutcome(
        bookId: String,
        chapters: [Chapter],
        complete: Bool,
        writeToken: BookWriteToken
    ) -> (accepted: Bool, updated: Bool) {
        writeLock.lock(); defer { writeLock.unlock() }
        guard !chapters.isEmpty, acceptsBookWrite(writeToken),
              let idx = bookshelf.firstIndex(where: { $0.id == bookId }) else { return (false, false) }
        var current = bookshelf[idx]
        guard TocUpdatePolicy.shouldAcceptRefresh(resultComplete: complete, localChapterCount: current.totalChapters) else {
            return (false, false)
        }
        let previousCount = current.totalChapters
        let newLatestTitle = chapters.last?.title
        let hasMoreChapters = previousCount > 0 && chapters.count > previousCount
        let normalizedOldLatest = current.latestChapter.map { ChapterTextFormatter.normalizeTitle($0) }
        let normalizedNewLatest = newLatestTitle.map { ChapterTextFormatter.normalizeTitle($0) }
        let hasNewLatestTitle = previousCount == 0
            && normalizedOldLatest != nil
            && normalizedNewLatest != nil
            && !(normalizedOldLatest ?? "").isEmpty
            && !(normalizedNewLatest ?? "").isEmpty
            && normalizedOldLatest != normalizedNewLatest
        let foundUpdate = hasMoreChapters || hasNewLatestTitle

        current.totalChapters = complete ? chapters.count : max(current.totalChapters, chapters.count)
        if let latest = newLatestTitle, !latest.isEmpty {
            current.latestChapter = latest
        }
        if foundUpdate {
            current.hasUnreadUpdate = true
        }
        bookshelf[idx] = current
        saveBookshelf()
        _ = TocCache(directory: cacheDirectory).save(
            bookId: current.id,
            sourceURL: current.sourceUrl,
            bookURL: current.bookUrl,
            chapters: chapters,
            complete: complete
        )
        return (true, foundUpdate)
    }

    /// Checks serialized updates across all books on the shelf with bounded concurrency (max 4).
    public func checkBookshelfUpdates(
        fetchToc: @escaping (String, BookSource) async throws -> LegadoParser.TocLoadResult = {
            try await LegadoParser.shared.fetchToc(bookUrl: $0, source: $1, maxPages: 30)
        }
    ) async -> (checked: Int, updated: Int) {
        let snapshot: [(Book, BookSource, BookWriteToken)] = await MainActor.run {
            self.bookshelf.compactMap { book in
                guard !LocalBookStorage.isLocalBook(book) else { return nil }
                let src = self.bookSources.first(where: { $0.bookSourceUrl == book.sourceUrl })
                    ?? BookSource(bookSourceName: book.sourceName, bookSourceUrl: book.sourceUrl)
                return (book, src, self.bookWriteToken(for: book))
            }
        }
        guard !snapshot.isEmpty else { return (0, 0) }

        var checkedCount = 0
        var updatedCount = 0
        let batchSize = 4
        for start in stride(from: 0, to: snapshot.count, by: batchSize) {
            if Task.isCancelled { break }
            let slice = Array(snapshot[start..<min(start + batchSize, snapshot.count)])
            let outcomes = await withTaskGroup(of: (Bool, [Chapter], Bool, Book, BookWriteToken).self) { group in
                for (book, src, token) in slice {
                    group.addTask {
                        guard !Task.isCancelled else { return (false, [], false, book, token) }
                        if let res = try? await fetchToc(book.bookUrl, src), !res.chapters.isEmpty {
                            return (true, res.chapters, res.complete, book, token)
                        }
                        return (false, [], false, book, token)
                    }
                }
                var batchResults: [(Bool, [Chapter], Bool, Book, BookWriteToken)] = []
                for await item in group { batchResults.append(item) }
                return batchResults
            }
            if Task.isCancelled { break }
            for (ok, chapters, complete, book, token) in outcomes where ok {
                if Task.isCancelled { break }
                let outcome = await MainActor.run {
                    self.applyShelfUpdateOutcome(bookId: book.id, chapters: chapters, complete: complete, writeToken: token)
                }
                if outcome.accepted {
                    checkedCount += 1
                    if outcome.updated { updatedCount += 1 }
                }
            }
        }
        return (checkedCount, updatedCount)
    }
    
    // MARK: - BookSource Operations
    /// These were bundled before the seen-URL record existed. Missing ones may have been removed by the reader.
    private static let legacyBundledSourceURLs = [
        "http://www.shukuge.com", "http://www.qsyz.net", "https://www.haogushi88.cc",
        "https://www.biquge78.cc", "https://www.conglianhao.com", "https://www.qbtr.cc",
        "https://www.deqixs.co", "https://m.jhsssd.com", "https://m.douxsw.com",
        "http://www.qudushu.com", "https://www.bimidu.com", "http://www.x23us.us",
        "http://wenxuebank.com", "https://www.wtzw.com", "https://www.sjks88.com",
        "http://www.jpxs123.com", "http://www.qbtr.cc", "http://m.qudushu.com",
        "https://www.wanwx.com", "https://www.luoxia123.com"
    ]

    private func loadBookSources() {
        let bundledURLs = Set(bundledSources.map(\.bookSourceUrl))
        switch bookSourcesFileStore.load() {
        case .loaded(let saved):
            bookSources = saved
            isBookSourcesWriteLocked = false
            guard !bundledSources.isEmpty else { return }
            let seen = defaults.stringArray(forKey: seenBundledSourceURLsKey)
            let knownURLs = Set(seen ?? Self.legacyBundledSourceURLs)
            let newSources = bundledSources.filter { !knownURLs.contains($0.bookSourceUrl) }
            if !newSources.isEmpty {
                _ = appendSources(newSources)
            }
            if seen == nil || !newSources.isEmpty {
                // Retain removed catalog URLs as well, in case a future bundle includes them again.
                defaults.set(knownURLs.union(bundledURLs).sorted(), forKey: seenBundledSourceURLsKey)
            }
        case .empty:
            bookSources = []
            isBookSourcesWriteLocked = false
            if loadDefaultSources() > 0 {
                defaults.set(bundledURLs.sorted(), forKey: seenBundledSourceURLsKey)
            }
        case .corrupted(let quarantineURL, _):
            bookSources = []
            isBookSourcesWriteLocked = true
            let backupNote = quarantineURL.map { "原始文件已备份至 \($0.lastPathComponent)。" } ?? ""
            appendStorageWarning("检测到书源数据异常，为防止覆盖原书源，本次运行已暂停自动写入书源。\(backupNote)请在「我的 · 书房」从备份恢复，或主动重置书源。")
        }
    }

    public func saveBookSources() {
        writeLock.lock(); defer { writeLock.unlock() }
        guard !isBookSourcesWriteLocked else {
            Self.logger.warning("Skipped saveBookSources because bookSources is write-locked after corruption detection")
            return
        }
        do {
            try bookSourcesFileStore.save(bookSources)
        } catch {
            Self.logger.error("Failed to save bookSources: \(error.localizedDescription, privacy: .public)")
            appendStorageWarning("保存书源失败：\(error.localizedDescription)")
        }
    }
    
    public func removeBookSource(url: String) {
        writeLock.lock(); defer { writeLock.unlock() }
        let before = bookSources.count
        bookSources.removeAll { $0.bookSourceUrl == url }
        guard bookSources.count != before else { return }
        SyncTombstoneStore.update(in: defaults) { tombstones in
            tombstones.markDeletedBookSource(url)
        }
        SourceSubscriptionStore.removeOwnedSourceURLs([url], in: defaults)
        if isSharedInstance {
            if Thread.isMainThread {
                MainActor.assumeIsolated { SourceSubscriptionStore.shared.reloadFromDefaults() }
            } else {
                Task { @MainActor in SourceSubscriptionStore.shared.reloadFromDefaults() }
            }
        }
        saveBookSources()
    }

    public func importSourcesFromJSON(
        jsonString: String,
        updateExisting: Bool = false,
        onlySupported: Bool = false,
        preserveMissingHeader: Bool = true,
        allowedUpdateURLs: Set<String>? = nil,
        skipUpdatingSourcesWithHeader: Bool = false,
        claimMatchingExisting: Bool = false,
        forbiddenClaimURLs: Set<String> = [],
        excludedAddURLs: Set<String> = [],
        saveSnapshotBeforeChange: Bool = false
    ) throws -> SourceImportPolicy.Result {
        writeLock.lock(); defer { writeLock.unlock() }
        guard !isBookSourcesWriteLocked else {
            throw NSError(
                domain: "LegadoReader",
                code: -30,
                userInfo: [NSLocalizedDescriptionKey: "当前书源处于损坏保护锁定状态，无法直接导入。请先在「我的 · 书房」从备份恢复，或主动重置书源后再导入。"]
            )
        }
        var cleanJSON = jsonString
        if cleanJSON.hasPrefix("\u{FEFF}") {
            cleanJSON.removeFirst()
        }
        guard let data = cleanJSON.data(using: .utf8) else {
            throw NSError(domain: "LegadoReader", code: -1, userInfo: [NSLocalizedDescriptionKey: "无效的文本编码"])
        }
        
        let decoder = JSONDecoder()
        var newSources: [BookSource] = []
        
        if let single = try? decoder.decode(BookSource.self, from: data) {
            newSources = [single]
        } else if let lossyList = try? decoder.decode(LossyCodableList<BookSource>.self, from: data),
                  !lossyList.elements.isEmpty {
            newSources = lossyList.elements
        } else {
            throw NSError(domain: "LegadoReader", code: -2, userInfo: [NSLocalizedDescriptionKey: "书源 JSON 格式不符合 Legado 规范"])
        }
        
        let result = SourceImportPolicy.merge(
            existing: bookSources,
            incoming: newSources,
            updateExisting: updateExisting,
            onlySupported: onlySupported,
            preserveMissingHeader: preserveMissingHeader,
            allowedUpdateURLs: allowedUpdateURLs,
            skipUpdatingSourcesWithHeader: skipUpdatingSourcesWithHeader,
            claimMatchingExisting: claimMatchingExisting,
            forbiddenClaimURLs: forbiddenClaimURLs,
            excludedAddURLs: excludedAddURLs
        )
        let didMutateSources = (result.added > 0 || result.updated > 0)
        if saveSnapshotBeforeChange && didMutateSources && !bookSources.isEmpty {
            _ = try? saveSourceSnapshot()
        }
        if !result.touchedURLs.isEmpty {
            let now = Date()
            SyncTombstoneStore.update(in: defaults) { tombstones in
                for url in result.touchedURLs {
                    tombstones.markRevivedBookSource(url, at: now)
                }
            }
        }
        if didMutateSources {
            bookSources = result.sources
            saveBookSources()
        }
        return result
    }
    
    private static func readBundledSources() -> [BookSource] {
        guard let url = Bundle.main.url(forResource: "default_sources", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode(LossyCodableList<BookSource>.self, from: data) else { return [] }
        return list.elements
    }

    public var bundledSourceCount: Int { bundledSources.count }

    /// Replenish missing built-ins without overwriting imported rules, custom edits or enable switches.
    @discardableResult
    public func loadDefaultSources() -> Int {
        writeLock.lock(); defer { writeLock.unlock() }
        guard !isBookSourcesWriteLocked else {
            appendStorageWarning("当前书源处于损坏保护锁定状态，无法补充内置源。请先恢复备份或重置书源。")
            return 0
        }
        return appendSources(bundledSources)
    }

    private func appendSources(_ sources: [BookSource]) -> Int {
        guard !isBookSourcesWriteLocked else { return 0 }
        let result = SourceImportPolicy.merge(existing: bookSources, incoming: sources, updateExisting: false)
        guard result.added > 0 else { return 0 }
        if !result.touchedURLs.isEmpty {
            let now = Date()
            SyncTombstoneStore.update(in: defaults) { tombstones in
                for url in result.touchedURLs {
                    tombstones.markRevivedBookSource(url, at: now)
                }
            }
        }
        bookSources = result.sources
        saveBookSources()
        return result.added
    }

    private var sourceResetSnapshotURL: URL {
        cacheDirectoryURL.deletingLastPathComponent().appendingPathComponent("BookSourceResetSnapshot_v1.json")
    }

    public var hasSourceResetSnapshot: Bool { fileManager.fileExists(atPath: sourceResetSnapshotURL.path) }

    /// Saves a rollback snapshot of current `bookSources` before destructive cleanup or reset.
    @discardableResult
    public func saveSourceSnapshot() throws -> URL {
        let snapshot = sourceResetSnapshotURL
        try fileManager.createDirectory(at: snapshot.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(bookSources).write(to: snapshot, options: .atomic)
        return snapshot
    }

    /// Clears persisted `respondTime` probe timings on all sources (called when resetting health records).
    public func clearSourceRespondTimes() {
        writeLock.lock(); defer { writeLock.unlock() }
        guard !isBookSourcesWriteLocked else { return }
        var changed = false
        for idx in bookSources.indices where bookSources[idx].respondTime != nil {
            bookSources[idx].respondTime = nil
            changed = true
        }
        if changed {
            saveBookSources()
        }
    }

    /// Applies one-click library cleanup after persisting a rollback snapshot (O(N), skips snapshot on no-op).
    @discardableResult
    public func applySourceCleanup(_ plan: SourceCleanupPlan, options: SourceCleanupOptions) throws -> (removed: Int, disabled: Int) {
        writeLock.lock(); defer { writeLock.unlock() }
        guard !isBookSourcesWriteLocked else {
            throw NSError(
                domain: "LegadoReader",
                code: -30,
                userInfo: [NSLocalizedDescriptionKey: "当前书源处于损坏保护锁定状态，无法整理。请先在「我的 · 书房」从备份恢复，或主动重置书源后再操作。"]
            )
        }
        guard !plan.isEmpty, !options.isEmpty else { return (0, 0) }
        let cleaned = SourceLibraryCleanup.apply(plan, options: options, to: bookSources)
        let cleanedURLs = Set(cleaned.map(\.bookSourceUrl))
        let removed = max(0, bookSources.count - cleaned.count)
        let beforeEnabledRemaining = bookSources.reduce(0) { count, src in
            count + ((src.enabled ?? true) && cleanedURLs.contains(src.bookSourceUrl) ? 1 : 0)
        }
        let afterEnabled = cleaned.reduce(0) { count, src in
            count + ((src.enabled ?? true) ? 1 : 0)
        }
        let disabled = max(0, beforeEnabledRemaining - afterEnabled)
        guard removed > 0 || disabled > 0 else { return (0, 0) }
        try saveSourceSnapshot()
        let removedURLs = bookSources.map(\.bookSourceUrl).filter { !cleanedURLs.contains($0) }
        if !removedURLs.isEmpty {
            let now = Date()
            SyncTombstoneStore.update(in: defaults) { tombstones in
                for url in removedURLs { tombstones.markDeletedBookSource(url, at: now) }
            }
            SourceSubscriptionStore.removeOwnedSourceURLs(Set(removedURLs), in: defaults)
            if isSharedInstance {
                if Thread.isMainThread {
                    MainActor.assumeIsolated { SourceSubscriptionStore.shared.reloadFromDefaults() }
                } else {
                    Task { @MainActor in SourceSubscriptionStore.shared.reloadFromDefaults() }
                }
            }
        }
        bookSources = cleaned
        saveBookSources()
        return (removed, disabled)
    }

    /// Exports current (or enabled-only) book sources as a Legado-compatible JSON file for private subscription hosting.
    public func exportBookSourcesFileURL(enabledOnly: Bool = false) -> URL? {
        let target = enabledOnly ? bookSources.filter { $0.enabled ?? true } : bookSources
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let fileName = enabledOnly ? "custom_sources_enabled.json" : "custom_sources.json"
        let fileURL = fileManager.temporaryDirectory.appendingPathComponent(fileName)
        do {
            let data = try encoder.encode(target)
            try data.write(to: fileURL, options: [.atomic, .completeFileProtection])
            return fileURL
        } catch {
            Self.logger.error("Failed to export book sources JSON: \(error.localizedDescription, privacy: .public)")
            appendStorageWarning("导出书源失败：\(error.localizedDescription)")
            return nil
        }
    }

    /// The caller must present a destructive-action confirmation. A failed snapshot never resets rules.
    @discardableResult
    public func resetSourcesToDefaults() throws -> URL {
        writeLock.lock(); defer { writeLock.unlock() }
        let builtIns = bundledSources
        guard !builtIns.isEmpty else { throw NSError(domain: "LegadoReader", code: -20,
            userInfo: [NSLocalizedDescriptionKey: "内置书源未能读取，已保留当前书源"] ) }
        let snapshot: URL
        if isBookSourcesWriteLocked && bookSources.isEmpty && hasSourceResetSnapshot {
            snapshot = sourceResetSnapshotURL
        } else {
            snapshot = try saveSourceSnapshot()
        }
        let builtInURLs = Set(builtIns.map(\.bookSourceUrl))
        let removedURLs = bookSources.map(\.bookSourceUrl).filter { !builtInURLs.contains($0) }
        let now = Date()
        SyncTombstoneStore.update(in: defaults) { tombstones in
            for url in removedURLs { tombstones.markDeletedBookSource(url, at: now) }
            for url in builtInURLs { tombstones.markRevivedBookSource(url, at: now) }
        }
        if !removedURLs.isEmpty {
            SourceSubscriptionStore.removeOwnedSourceURLs(Set(removedURLs), in: defaults)
            if isSharedInstance {
                if Thread.isMainThread {
                    MainActor.assumeIsolated { SourceSubscriptionStore.shared.reloadFromDefaults() }
                } else {
                    Task { @MainActor in SourceSubscriptionStore.shared.reloadFromDefaults() }
                }
            }
        }
        isBookSourcesWriteLocked = false
        if !isBookshelfWriteLocked {
            storageWarningMessage = nil
        }
        bookSources = builtIns
        saveBookSources()
        return snapshot
    }

    @discardableResult
    public func restoreSourcesFromLastResetSnapshot() throws -> Int {
        writeLock.lock(); defer { writeLock.unlock() }
        let restored = try JSONDecoder().decode([BookSource].self, from: Data(contentsOf: sourceResetSnapshotURL))
        // Restoring the pre-reset rules must not erase sources imported after that reset.
        isBookSourcesWriteLocked = false
        let merged = SourceImportPolicy.merge(existing: restored, incoming: bookSources, updateExisting: false).sources
        let now = Date()
        SyncTombstoneStore.update(in: defaults) { tombstones in
            for src in merged { tombstones.markRevivedBookSource(src.bookSourceUrl, at: now) }
        }
        bookSources = merged
        saveBookSources()
        return bookSources.count
    }
    
    // MARK: - Chapter Cache Operations
    public func getCachedChapter(bookId: String, chapterIndex: Int, chapterURL: String, sourceURL: String) -> String? {
        if sourceURL == LocalBookStorage.localSourceURL {
            return LocalBookStorage.shared.loadChapterContent(bookId: bookId, chapterIndex: chapterIndex)
        }
        return ChapterContentCache(directory: cacheDirectory).read(bookId: bookId, chapterIndex: chapterIndex,
                                                                   chapterURL: chapterURL, sourceURL: sourceURL)
    }
    
    public func isChapterCached(bookId: String, chapterIndex: Int, chapterURL: String? = nil, sourceURL: String? = nil) -> Bool {
        if sourceURL == LocalBookStorage.localSourceURL {
            return LocalBookStorage.shared.hasChapterContent(bookId: bookId, chapterIndex: chapterIndex)
        }
        return ChapterContentCache(directory: cacheDirectory).isCached(bookId: bookId, chapterIndex: chapterIndex,
                                                                       chapterURL: chapterURL, sourceURL: sourceURL)
    }

    public func cachedChapterIndices(bookId: String, sourceURL: String? = nil, chapters: [Chapter]? = nil) -> Set<Int> {
        if sourceURL == LocalBookStorage.localSourceURL, let chapters {
            return Set(chapters.map(\.index))
        }
        return ChapterContentCache(directory: cacheDirectory).cachedChapterIndices(bookId: bookId, sourceURL: sourceURL, chapters: chapters)
    }
    
    // MARK: - TOC Persistence (offline catalogue)
    /// Persisted chapter list for a book — without it even fully cached chapters cannot be opened offline.
    public func loadCachedToc(for book: Book) -> TocSnapshot? {
        if LocalBookStorage.isLocalBook(book) {
            let localChapters = LocalBookStorage.shared.loadChapters(for: book)
            if !localChapters.isEmpty {
                return TocSnapshot(bookId: book.id, sourceURL: book.sourceUrl, bookURL: book.bookUrl, complete: true, chapters: localChapters)
            }
        }
        return TocCache(directory: cacheDirectory).read(bookId: book.id, sourceURL: book.sourceUrl, bookURL: book.bookUrl)
    }
    
    @discardableResult
    public func saveCachedToc(for book: Book, chapters: [Chapter], complete: Bool, writeToken: BookWriteToken? = nil) -> Bool {
        guard !chapters.isEmpty else { return false }
        let logicalKey = Self.bookKey(for: book)
        let targetDir: URL? = {
            writeLock.lock(); defer { writeLock.unlock() }
            guard permitsWrite(bookId: book.id, logicalKey: logicalKey, token: writeToken) else { return nil }
            if let current = bookshelf.first(where: { $0.id == book.id }),
               current.sourceUrl != book.sourceUrl || current.bookUrl != book.bookUrl { return nil }
            return cacheDirectory
        }()
        guard let targetDir else { return false }
        let tocCache = TocCache(directory: targetDir)
        let saved = tocCache.save(bookId: book.id, sourceURL: book.sourceUrl,
                                  bookURL: book.bookUrl, chapters: chapters, complete: complete)
        guard saved else { return false }
        let stillValid: Bool = {
            writeLock.lock(); defer { writeLock.unlock() }
            guard permitsWrite(bookId: book.id, logicalKey: logicalKey, token: writeToken) else { return false }
            if let current = bookshelf.first(where: { $0.id == book.id }),
               current.sourceUrl != book.sourceUrl || current.bookUrl != book.bookUrl { return false }
            return true
        }()
        if !stillValid {
            tocCache.remove(bookId: book.id)
            return false
        }
        return true
    }
    
    public func removeCachedToc(bookId: String) {
        TocCache(directory: cacheDirectory).remove(bookId: bookId)
    }
    
    @discardableResult
    public func saveChapterCache(bookId: String, chapterIndex: Int, content: CompleteChapterContent, writeToken: BookWriteToken? = nil) -> Bool {
        let targetDir: URL? = {
            writeLock.lock(); defer { writeLock.unlock() }
            guard permitsWrite(bookId: bookId, token: writeToken) else { return nil }
            if let shelfBook = bookshelf.first(where: { $0.id == bookId }), shelfBook.sourceUrl != content.sourceURL {
                return nil
            }
            return cacheDirectory
        }()
        guard let targetDir else { return false }
        let cache = ChapterContentCache(directory: targetDir)
        let saved = cache.save(content, bookId: bookId, chapterIndex: chapterIndex)
        guard saved else { return false }
        let stillValid: Bool = {
            writeLock.lock(); defer { writeLock.unlock() }
            guard permitsWrite(bookId: bookId, token: writeToken) else { return false }
            if let shelfBook = bookshelf.first(where: { $0.id == bookId }), shelfBook.sourceUrl != content.sourceURL {
                return false
            }
            return true
        }()
        if !stillValid {
            cache.removeChapter(bookId: bookId, chapterIndex: chapterIndex)
            return false
        }
        return true
    }
    
    public func saveConfig(updatedAt: Date = Date()) {
        if isSharedInstance {
            AppPalette.setActiveGlassTheme(readerConfig.effectiveAppGlassTheme)
        }
        do {
            let data = try JSONEncoder().encode(readerConfig)
            defaults.set(data, forKey: configKey)
            readerConfigUpdatedAt = updatedAt
            defaults.set(updatedAt, forKey: configUpdatedAtKey)
        } catch {
            Self.logger.error("Failed to save ReaderConfig: \(error.localizedDescription, privacy: .public)")
            appendStorageWarning("保存阅读设置失败：\(error.localizedDescription)")
        }
    }
    
    // MARK: - Full Data Backup & Restore (Bookshelf + Progress + Sources + Config + Notes)
    public struct FullBackupPayload: Codable {
        public var version: String = "6.4.0"
        public var exportedAt: Date = Date()
        public var bookshelf: [Book]
        public var bookSources: [BookSource]
        public var readerConfig: ReaderConfig
        public var lastReadBookId: String?
        public var positionMap: [String: [Int]]
        public var chapterTitleMap: [String: String]
        public var readerConfigUpdatedAt: Date? = nil
        public var bookmarks: [ReadingBookmark]? = nil
        public var highlights: [ReadingHighlight]? = nil
        public var sourceSubscriptions: [SourceSubscription]? = nil
        public var containsSensitiveData: Bool? = nil
        public var purifyRules: [PurifyRule]? = nil
        public var ttsPronunciationRules: [TTSPronunciationRule]? = nil
        public var ttsVoiceBindings: [BookVoiceBinding]? = nil
        public var tombstones: SyncTombstones? = nil
    }
    
    /// Capture value state on the caller's UI actor; encoding and writing can then run elsewhere.
    /// Pass `includeSensitiveData: false` to redact source `header` (Cookie/Token) and private subscription URLs.
    public func makeFullBackupPayload(includeSensitiveData: Bool = true) -> FullBackupPayload {
        writeLock.lock(); defer { writeLock.unlock() }
        let posMap = (defaults.dictionary(forKey: positionMapKey) as? [String: [Int]]) ?? [:]
        let titleMap = (defaults.dictionary(forKey: chapterTitleMapKey) as? [String: String]) ?? [:]
        let notesSnap = ReadingNotesStore.readPersistedSnapshot(from: defaults, directoryURL: notesStorageDirectoryURL)
        let purifySnap = PurifyRuleEngine.readPersistedSnapshot(from: defaults)
        let ttsSnap = SpeechIntelligenceStore.readPersistedSnapshot(from: defaults)
        let rawTombstones = SyncTombstoneStore.read(from: defaults).pruned()
        let tombstonesSnap = includeSensitiveData
            ? rawTombstones
            : rawTombstones.redactingSensitiveSubscriptions()
        let subscriptionsSnap: [SourceSubscription]? = includeSensitiveData
            ? SourceSubscriptionStore.readPersistedSnapshot(from: defaults)
            : nil
        let exportedSources: [BookSource] = includeSensitiveData
            ? bookSources
            : bookSources.map { src in
                var redacted = src
                redacted.header = nil
                return redacted
            }
        return FullBackupPayload(
            bookshelf: bookshelf,
            bookSources: exportedSources,
            readerConfig: readerConfig,
            lastReadBookId: lastReadBookId,
            positionMap: posMap,
            chapterTitleMap: titleMap,
            readerConfigUpdatedAt: readerConfigUpdatedAt,
            bookmarks: notesSnap.bookmarks,
            highlights: notesSnap.highlights,
            sourceSubscriptions: subscriptionsSnap,
            containsSensitiveData: includeSensitiveData,
            purifyRules: purifySnap.isEmpty ? nil : purifySnap,
            ttsPronunciationRules: ttsSnap.rules.isEmpty ? nil : ttsSnap.rules,
            ttsVoiceBindings: ttsSnap.bindings.isEmpty ? nil : ttsSnap.bindings,
            tombstones: tombstonesSnap.isEmpty ? nil : tombstonesSnap
        )
    }

    public func exportFullBackupJSONData(includeSensitiveData: Bool = true) throws -> Data {
        let payload = makeFullBackupPayload(includeSensitiveData: includeSensitiveData)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(payload)
    }

    public func exportFullBackupJSON(includeSensitiveData: Bool = true) -> String? {
        guard let data = try? exportFullBackupJSONData(includeSensitiveData: includeSensitiveData) else { return nil }
        return String(data: data, encoding: .utf8)
    }
    
    public func exportFullBackupFileURL(includeSensitiveData: Bool = true) -> URL? {
        guard let json = exportFullBackupJSON(includeSensitiveData: includeSensitiveData) else { return nil }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmm"
        let filename = "云卷全量备份_\(formatter.string(from: Date())).json"
        let fileURL = fileManager.temporaryDirectory.appendingPathComponent(filename)
        do {
            try Data(json.utf8).write(to: fileURL, options: [.atomic, .completeFileProtection])
            return fileURL
        } catch {
            Self.logger.error("Failed to export full backup file: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
    
    // MARK: - Backup Merge Rules
    /// Single "who is further along" rule: the newer read wins, and on a tie the higher
    /// chapter index wins. The shelf, the position map and the reader all consume this one
    /// decision, so a stale backup can never half-roll-back a newer reading position.
    static func isNewerReadingState(_ incoming: Book, than local: Book) -> Bool {
        if incoming.lastReadTime != local.lastReadTime {
            return incoming.lastReadTime > local.lastReadTime
        }
        return incoming.currentChapterIndex > local.currentChapterIndex
    }

    /// Merges a backup into the current shelf, then rebuilds the position/title maps from
    /// the merged shelf so all three stores always agree.
    static func mergeBackupState(
        localBooks: [Book],
        localPositions: [String: [Int]],
        localTitles: [String: String],
        backupBooks: [Book],
        backupPositions: [String: [Int]],
        backupTitles: [String: String],
        sourcePolicy: BackupSourcePolicy = .keepLocal,
        bookTombstones: [String: Date] = [:]
    ) -> (bookshelf: [Book], positions: [String: [Int]], titles: [String: String], relocations: [String: String]) {
        func isDeletedByTombstone(_ book: Book) -> Bool {
            let key = bookKey(for: book)
            guard let deletedAt = bookTombstones[key] else { return false }
            return deletedAt > book.lastReadTime
        }
        var merged = localBooks.filter { !isDeletedByTombstone($0) }
        var relocations: [String: String] = [:]
        for incoming in backupBooks {
            if isDeletedByTombstone(incoming) { continue }
            if let index = merged.firstIndex(where: {
                $0.id == incoming.id
                    || ($0.title == incoming.title
                        && $0.author == incoming.author
                        && LocalBookStorage.isLocalBook($0) == LocalBookStorage.isLocalBook(incoming))
            }) {
                if isNewerReadingState(incoming, than: merged[index]) {
                    var updated = incoming
                    updated.id = merged[index].id
                    if updated.isPinned == nil { updated.isPinned = merged[index].isPinned }
                    if updated.shelfGroup == nil { updated.shelfGroup = merged[index].shelfGroup }
                    if LocalBookStorage.isLocalBook(incoming) && LocalBookStorage.isLocalBook(merged[index]) {
                        // Two devices holding the same local TXT/EPUB book: keep local bookUrl/id while adopting the newer reading progress
                        updated.bookUrl = merged[index].bookUrl
                        if updated.totalChapters == 0 { updated.totalChapters = merged[index].totalChapters }
                    } else if sourcePolicy == .keepLocal,
                       incoming.sourceUrl != merged[index].sourceUrl || incoming.bookUrl != merged[index].bookUrl {
                        // Chapter numbers and text offsets are source-specific. Keep usable local
                        // downloads, and resolve the incoming chapter title against the local TOC.
                        updated = merged[index]
                        updated.lastReadTime = incoming.lastReadTime
                        if let title = incoming.currentChapterTitle, !title.isEmpty {
                            relocations[bookKey(for: incoming)] = title
                        }
                    }
                    merged[index] = updated
                }
            } else {
                merged.append(incoming)
            }
        }

        var positions = localPositions
        var titles = localTitles
        let shelfKeys = Set(merged.map { bookKey(for: $0) })

        // Drop deleted book position/title entries when tombstones apply.
        for (deletedKey, _) in bookTombstones where !shelfKeys.contains(deletedKey) {
            positions.removeValue(forKey: deletedKey)
            titles.removeValue(forKey: deletedKey)
        }

        // Keep legacy map-only entries from the backup when no shelf record exists for them.
        for (key, pair) in backupPositions where !shelfKeys.contains(key) && bookTombstones[key] == nil {
            if positions[key] == nil { positions[key] = pair }
        }
        for (key, title) in backupTitles where !shelfKeys.contains(key) && bookTombstones[key] == nil {
            if titles[key] == nil { titles[key] = title }
        }

        // The merged shelf is the single source of truth; rewrite every entry so the
        // bookshelf card, the reader's getSavedReadingPosition() and the title cache agree.
        for book in merged {
            let key = bookKey(for: book)
            positions[key] = StoredReadingPosition(chapterIndex: book.currentChapterIndex,
                                                   paragraphIndex: book.currentParagraphIndex ?? 0,
                                                   characterOffset: book.currentCharacterOffset ?? 0).values
            if let chapterTitle = book.currentChapterTitle, !chapterTitle.isEmpty {
                titles[key] = chapterTitle
            }
        }
        return (merged, positions, titles, relocations)
    }

    /// A configuration is one user-authored snapshot. Mixing older rules or nil/default
    /// values back in can resurrect preferences the user deliberately removed.
    static func mergeReaderConfig(local: ReaderConfig, backup: ReaderConfig, preferLocal: Bool = false) -> ReaderConfig {
        preferLocal ? local : backup
    }

    /// Selects the most recently read book ID between local and backup so an older backup
    /// does not point the top "最近阅读" card at a stale book.
    static func resolveLastReadBookId(
        localLastReadId: String?,
        backupLastReadId: String?,
        mergedShelf: [Book],
        backupBooks: [Book] = []
    ) -> String? {
        let localBook = localLastReadId.flatMap { id in
            mergedShelf.first(where: { $0.id == id })
        }
        let backupBook: Book? = backupLastReadId.flatMap { id in
            if let direct = mergedShelf.first(where: { $0.id == id }) { return direct }
            if let orig = backupBooks.first(where: { $0.id == id }) {
                let isLocal = LocalBookStorage.isLocalBook(orig)
                return mergedShelf.first(where: {
                    $0.title == orig.title && $0.author == orig.author && LocalBookStorage.isLocalBook($0) == isLocal
                })
            }
            return nil
        }
        if let l = localBook, let b = backupBook {
            return isNewerReadingState(b, than: l) ? b.id : l.id
        }
        if let b = backupBook { return b.id }
        if let l = localBook { return l.id }
        return mergedShelf.max(by: { isNewerReadingState($1, than: $0) })?.id
    }

    public func restoreFromBackupJSON(_ jsonString: String, sourcePolicy: BackupSourcePolicy = .keepLocal,
                                      configPolicy: BackupConfigPolicy = .newest,
                                      applyTombstones: Bool = false) throws -> (booksCount: Int, sourcesCount: Int) {
        let cleanJSON = jsonString.hasPrefix("\u{FEFF}") ? String(jsonString.dropFirst()) : jsonString
        guard let data = cleanJSON.data(using: .utf8) else {
            throw NSError(domain: "LegadoReader", code: -10, userInfo: [NSLocalizedDescriptionKey: "备份文本编码无效"])
        }
        let decoder = JSONDecoder()
        let payload = try decoder.decode(FullBackupPayload.self, from: data)
        return try restoreFromBackupPayload(
            payload,
            sourcePolicy: sourcePolicy,
            configPolicy: configPolicy,
            applyTombstones: applyTombstones
        )
    }

    internal func restoreFromBackupPayload(
        _ payload: FullBackupPayload,
        sourcePolicy: BackupSourcePolicy = .keepLocal,
        configPolicy: BackupConfigPolicy = .newest,
        applyTombstones: Bool = false
    ) throws -> (booksCount: Int, sourcesCount: Int) {
        writeLock.lock(); defer { writeLock.unlock() }

        // Compute merged tombstones & preview bookshelf/sources in memory BEFORE mutating UserDefaults
        // so an empty remote backup cannot corrupt UserDefaults or erase notes when local storage is write-locked.
        var effectiveTombstones = applyTombstones
            ? SyncTombstoneStore.read(from: defaults).merged(with: payload.tombstones ?? SyncTombstones())
            : SyncTombstones()
        let activeBookTombstones = applyTombstones ? effectiveTombstones.activeBookTombstones : [:]
        let currentPositions = (defaults.dictionary(forKey: positionMapKey) as? [String: [Int]]) ?? [:]
        let currentTitles = (defaults.dictionary(forKey: chapterTitleMapKey) as? [String: String]) ?? [:]
        let mergedState = Self.mergeBackupState(
            localBooks: bookshelf,
            localPositions: currentPositions,
            localTitles: currentTitles,
            backupBooks: payload.bookshelf,
            backupPositions: payload.positionMap,
            backupTitles: payload.chapterTitleMap,
            sourcePolicy: sourcePolicy,
            bookTombstones: activeBookTombstones
        )
        let canUnlockBookshelf = !isBookshelfWriteLocked || !applyTombstones || !mergedState.bookshelf.isEmpty

        let isRedactedBackup = (payload.containsSensitiveData == false)
        let deletedSourceURLs = applyTombstones ? effectiveTombstones.activeDeletedBookSourceURLs : Set<String>()
        let filteredExistingSources = deletedSourceURLs.isEmpty
            ? bookSources
            : bookSources.filter { !deletedSourceURLs.contains($0.bookSourceUrl) }
        let filteredIncomingSources = deletedSourceURLs.isEmpty
            ? payload.bookSources
            : payload.bookSources.filter { !deletedSourceURLs.contains($0.bookSourceUrl) }
        let mergedSources = SourceImportPolicy.merge(
            existing: filteredExistingSources,
            incoming: filteredIncomingSources,
            updateExisting: sourcePolicy == .useBackup,
            preserveMissingHeader: isRedactedBackup
        ).sources
        let canUnlockSources = !isBookSourcesWriteLocked || !applyTombstones || !mergedSources.isEmpty

        // If local data is write-locked after corruption and this two-way sync payload cannot unlock
        // ANY locked store, abort without mutating UserDefaults, notes, or config.
        if applyTombstones
            && ((isBookshelfWriteLocked && !canUnlockBookshelf && !isBookSourcesWriteLocked)
                || (isBookSourcesWriteLocked && !canUnlockSources && !isBookshelfWriteLocked)
                || (isBookshelfWriteLocked && isBookSourcesWriteLocked && !canUnlockBookshelf && !canUnlockSources)) {
            return (0, 0)
        }

        let keepLocalConfig: Bool
        switch configPolicy {
        case .keepLocal: keepLocalConfig = true
        case .useBackup: keepLocalConfig = false
        case .newest:
            if defaults.data(forKey: configKey) == nil { keepLocalConfig = false }
            else if let localDate = readerConfigUpdatedAt, let backupDate = payload.readerConfigUpdatedAt {
                keepLocalConfig = localDate >= backupDate
            } else {
                // Legacy backups do not prove that their preferences are newer. Preserve the
                // current install unless the user explicitly requests the backup's settings.
                keepLocalConfig = true
            }
        }
        switch configPolicy {
        case .keepLocal: break
        case .useBackup: self.readerConfig = payload.readerConfig
        case .newest:
            self.readerConfig = Self.mergeReaderConfig(local: readerConfig, backup: payload.readerConfig,
                                                       preferLocal: keepLocalConfig)
        }
        saveConfig(updatedAt: (keepLocalConfig ? readerConfigUpdatedAt : payload.readerConfigUpdatedAt) ?? Date())
        
        // 2. Merge the shelf and rebuild the position maps from the merged result in one go.
        //    A stale backup must not keep the newer shelf row while rolling the position map back.
        let previousLocalIDs = Set(bookshelf.map(\.id))
        var restoredBooks = mergedState.bookshelf
        var restoredPositions = mergedState.positions
        var restoredTitles = mergedState.titles
        var localIdsToCleanup = Set<String>()
        var revivedOverDeletionCutoffs: [String: Date] = [:]
        if canUnlockBookshelf {
            for index in restoredBooks.indices {
                var record = restoredBooks[index]
                let key = Self.bookKey(for: record)
                if applyTombstones, let bookDeletedAt = activeBookTombstones[key] {
                    // Surviving book won a delete-vs-read conflict (newer lastReadTime than remote deletion);
                    // record revival and protect its local notes from the losing deletion's cascade tombstones.
                    revivedOverDeletionCutoffs[key] = bookDeletedAt
                    effectiveTombstones.markRevivedBook(key, at: max(record.lastReadTime, Date()))
                }
                if isSharedInstance,
                   !previousLocalIDs.contains(record.id),
                   LocalBookStorage.isLocalBook(record),
                   LocalBookStorage.shared.loadChapters(for: record).isEmpty {
                    let note = "需在本机重新导入文件"
                    if record.latestChapter?.contains(note) != true {
                        record.latestChapter = note
                        restoredBooks[index] = record
                    }
                }
                if let targetTitle = mergedState.relocations[key] {
                    if let toc = loadCachedToc(for: record),
                       let match = ChapterTextFormatter.bestMatchIndex(title: targetTitle, in: toc.chapters, nearIndex: record.currentChapterIndex),
                       toc.chapters.indices.contains(match) {
                        restoredBooks[index].currentChapterIndex = match
                        restoredBooks[index].currentChapterTitle = toc.chapters[match].title
                        restoredBooks[index].currentParagraphIndex = 0
                        restoredBooks[index].currentCharacterOffset = 0
                        restoredPositions[key] = [match, 0]
                        restoredTitles[key] = toc.chapters[match].title
                    } else { setPendingRelocation(for: record, chapterTitle: targetTitle) }
                }
                if let local = bookshelf.first(where: { $0.id == record.id }),
                   local.sourceUrl != record.sourceUrl || local.bookUrl != record.bookUrl {
                    writeLock.lock()
                    bookGenerations[key] = UUID()
                    if let onBookRemoval { onBookRemoval(local) }
                    else { SpeechSynthesizerManager.shared.stopIfReading(book: local) }
                    clearChapterCache(bookId: local.id)
                    if LocalBookStorage.isLocalBook(local) && !LocalBookStorage.isLocalBook(record) {
                        localIdsToCleanup.insert(local.id)
                    }
                    writeLock.unlock()
                }
                // Importing a backup is an explicit restoration; stale pre-delete requests remain
                // invalid because activation changes their generation.
                writeLock.lock(); activateBook(record); writeLock.unlock()
            }
            if !localIdsToCleanup.isEmpty {
                DispatchQueue.global(qos: .utility).async {
                    for id in localIdsToCleanup {
                        LocalBookStorage.shared.deleteBookData(bookId: id)
                    }
                }
            }
        }
        // Protect ONLY notes cascade-deleted by the losing book deletion (never resurrect individually deleted notes).
        // Scan both local and incoming payload notes so the conflict resolves symmetrically regardless of which device syncs first.
        if applyTombstones && !revivedOverDeletionCutoffs.isEmpty {
            let localNotes = ReadingNotesStore.readPersistedSnapshot(from: defaults, directoryURL: notesStorageDirectoryURL)
            let now = Date()
            var candidateBookmarksByID: [String: ReadingBookmark] = [:]
            for bm in localNotes.bookmarks { candidateBookmarksByID[bm.id] = bm }
            for bm in payload.bookmarks ?? [] {
                if candidateBookmarksByID[bm.id] == nil { candidateBookmarksByID[bm.id] = bm }
            }
            for bm in candidateBookmarksByID.values {
                if let delAt = revivedOverDeletionCutoffs[bm.bookKey],
                   let cascadeAt = effectiveTombstones.cascadeBookmarks?[bm.id],
                   abs(cascadeAt.timeIntervalSince(delAt)) <= 1.0,
                   let bmDelAt = effectiveTombstones.bookmarks[bm.id],
                   bmDelAt <= cascadeAt.addingTimeInterval(0.002) {
                    effectiveTombstones.markRevivedBookmark(bm.id, at: now)
                }
            }
            var candidateHighlightsByID: [String: ReadingHighlight] = [:]
            for hl in localNotes.highlights { candidateHighlightsByID[hl.id] = hl }
            for hl in payload.highlights ?? [] {
                if candidateHighlightsByID[hl.id] == nil { candidateHighlightsByID[hl.id] = hl }
            }
            for hl in candidateHighlightsByID.values {
                if let delAt = revivedOverDeletionCutoffs[hl.bookKey],
                   let cascadeAt = effectiveTombstones.cascadeHighlights?[hl.id],
                   abs(cascadeAt.timeIntervalSince(delAt)) <= 1.0,
                   let hlDelAt = effectiveTombstones.highlights[hl.id],
                   hlDelAt <= cascadeAt.addingTimeInterval(0.002) {
                    effectiveTombstones.markRevivedHighlight(hl.id, at: now)
                }
            }
        }
        let survivingBookKeys = Set(restoredBooks.map { Self.bookKey(for: $0) })
        var activeDeletedBookKeys = (applyTombstones && canUnlockBookshelf)
            ? Set(activeBookTombstones.keys).subtracting(survivingBookKeys)
            : Set<String>()
        // Also block legacy unprefixed notes belonging to eliminated local books from older backups
        // without touching any surviving same-named online book.
        if applyTombstones && canUnlockBookshelf {
            for incoming in payload.bookshelf where LocalBookStorage.isLocalBook(incoming) {
                let scopedKey = Self.bookKey(for: incoming)
                guard activeDeletedBookKeys.contains(scopedKey) else { continue }
                let legacyKey = Self.bookKey(title: incoming.title, author: incoming.author)
                if !survivingBookKeys.contains(legacyKey) {
                    activeDeletedBookKeys.insert(legacyKey)
                }
            }
        }
        let deletedBookmarkIDs = applyTombstones ? effectiveTombstones.activeDeletedBookmarkIDs : Set<String>()
        let deletedHighlightIDs = applyTombstones ? effectiveTombstones.activeDeletedHighlightIDs : Set<String>()
        if canUnlockBookshelf && (payload.bookmarks != nil || payload.highlights != nil || (applyTombstones && (!deletedBookmarkIDs.isEmpty || !deletedHighlightIDs.isEmpty || !activeDeletedBookKeys.isEmpty))) {
            ReadingNotesStore.mergePersistedBackup(
                bookmarks: payload.bookmarks ?? [],
                highlights: payload.highlights ?? [],
                into: defaults,
                deletedBookmarkIDs: deletedBookmarkIDs,
                deletedHighlightIDs: deletedHighlightIDs,
                deletedBookKeys: activeDeletedBookKeys,
                directoryURL: notesStorageDirectoryURL
            )
            if isSharedInstance {
                if Thread.isMainThread {
                    MainActor.assumeIsolated { ReadingNotesStore.shared.reloadFromDefaults() }
                } else {
                    Task { @MainActor in ReadingNotesStore.shared.reloadFromDefaults() }
                }
            }
        }
        var sortedShelf = restoredBooks
        if canUnlockBookshelf {
            let resolvedLastId = Self.resolveLastReadBookId(
                localLastReadId: lastReadBookId,
                backupLastReadId: payload.lastReadBookId,
                mergedShelf: restoredBooks,
                backupBooks: payload.bookshelf
            )
            self.lastReadBookId = resolvedLastId
            defaults.set(resolvedLastId, forKey: lastReadBookIdKey)

            if sortedShelf.count > 1 {
                sortedShelf.sort { a, b in
                    if a.id == resolvedLastId { return true }
                    if b.id == resolvedLastId { return false }
                    return Self.isNewerReadingState(a, than: b)
                }
            }
            self.isBookshelfWriteLocked = false
            self.bookshelf = sortedShelf
            saveBookshelf()
            defaults.set(restoredPositions, forKey: positionMapKey)
            defaults.set(restoredTitles, forKey: chapterTitleMapKey)

            // Immediately migrate legacy unprefixed local book positions/notes imported from older backups
            migrateLocalBookKeysIfNeeded()
            if isSharedInstance {
                if Thread.isMainThread {
                    MainActor.assumeIsolated { ReadingNotesStore.shared.reloadFromDefaults() }
                } else {
                    Task { @MainActor in ReadingNotesStore.shared.reloadFromDefaults() }
                }
            }
        }
        
        let deletedSubURLs = applyTombstones ? effectiveTombstones.activeDeletedSubscriptionURLs : Set<String>()
        if let incomingSubs = payload.sourceSubscriptions, !incomingSubs.isEmpty || (applyTombstones && !deletedSubURLs.isEmpty) {
            SourceSubscriptionStore.mergePersistedBackup(
                incomingSubs,
                into: defaults,
                deletedURLs: deletedSubURLs
            )
            if isSharedInstance {
                if Thread.isMainThread {
                    MainActor.assumeIsolated { SourceSubscriptionStore.shared.reloadFromDefaults() }
                } else {
                    Task { @MainActor in SourceSubscriptionStore.shared.reloadFromDefaults() }
                }
            }
        } else if applyTombstones && !deletedSubURLs.isEmpty {
            SourceSubscriptionStore.mergePersistedBackup(
                [],
                into: defaults,
                deletedURLs: deletedSubURLs
            )
            if isSharedInstance {
                if Thread.isMainThread {
                    MainActor.assumeIsolated { SourceSubscriptionStore.shared.reloadFromDefaults() }
                } else {
                    Task { @MainActor in SourceSubscriptionStore.shared.reloadFromDefaults() }
                }
            }
        }
        let deletedPurifyIDs = applyTombstones ? effectiveTombstones.activeDeletedPurifyRuleIDs : Set<String>()
        if let incomingPurify = payload.purifyRules, !incomingPurify.isEmpty {
            PurifyRuleEngine.mergePersistedBackup(
                incomingPurify,
                into: defaults,
                deletedRuleIDs: deletedPurifyIDs
            )
            if isSharedInstance {
                if Thread.isMainThread {
                    PurifyRuleEngine.shared.reloadFromDefaults()
                } else {
                    Task { @MainActor in PurifyRuleEngine.shared.reloadFromDefaults() }
                }
            }
        } else if applyTombstones && !deletedPurifyIDs.isEmpty {
            PurifyRuleEngine.mergePersistedBackup(
                [],
                into: defaults,
                deletedRuleIDs: deletedPurifyIDs
            )
            if isSharedInstance {
                if Thread.isMainThread {
                    PurifyRuleEngine.shared.reloadFromDefaults()
                } else {
                    Task { @MainActor in PurifyRuleEngine.shared.reloadFromDefaults() }
                }
            }
        }
        if (payload.ttsPronunciationRules?.isEmpty == false) || (payload.ttsVoiceBindings?.isEmpty == false) {
            SpeechIntelligenceStore.mergePersistedBackup(
                rules: payload.ttsPronunciationRules ?? [],
                bindings: payload.ttsVoiceBindings ?? [],
                into: defaults
            )
            if isSharedInstance {
                if Thread.isMainThread {
                    SpeechIntelligenceStore.shared.reloadFromDefaults()
                } else {
                    Task { @MainActor in SpeechIntelligenceStore.shared.reloadFromDefaults() }
                }
            }
        }
        // 3. Merge book sources honoring the selected backup source policy.
        // Only overwrite the rollback snapshot when bookSources actually changes, so a no-op
        // sync never destroys an earlier user reset/cleanup rollback snapshot.
        if canUnlockSources {
            let sourcesChanged = (mergedSources != bookSources)
            if sourcesChanged && !bookSources.isEmpty {
                _ = try? saveSourceSnapshot()
            }
            let wasWriteLocked = isBookSourcesWriteLocked
            self.isBookSourcesWriteLocked = false
            if sourcesChanged || wasWriteLocked {
                bookSources = mergedSources
                saveBookSources()
            }
            if !deletedSourceURLs.isEmpty {
                SourceSubscriptionStore.removeOwnedSourceURLs(deletedSourceURLs, in: defaults)
                if isSharedInstance {
                    if Thread.isMainThread {
                        MainActor.assumeIsolated { SourceSubscriptionStore.shared.reloadFromDefaults() }
                    } else {
                        Task { @MainActor in SourceSubscriptionStore.shared.reloadFromDefaults() }
                    }
                }
            }
        }
        if !isBookshelfWriteLocked && !isBookSourcesWriteLocked {
            storageWarningMessage = nil
        }
        if applyTombstones {
            // Merge (never overwrite) so concurrent tombstones/revivals written during restore are preserved.
            _ = SyncTombstoneStore.merge(effectiveTombstones, into: defaults)
        } else {
            // Manual backup restore brings items back intentionally; stamp revivals across every entity class
            // so a subsequent two-way smartSync never wipes manually restored books, sources, subs, rules, or notes.
            let now = Date()
            let restoredBookKeys = Set(sortedShelf.map { Self.bookKey(for: $0) })
            let restoredSourceURLs = Set(bookSources.map(\.bookSourceUrl))
            let restoredSubURLs = Set(SourceSubscriptionStore.readPersistedSnapshot(from: defaults).map(\.url))
            let restoredPurifyIDs = Set(PurifyRuleEngine.readPersistedSnapshot(from: defaults).map(\.id))
            let restoredNotes = ReadingNotesStore.readPersistedSnapshot(from: defaults, directoryURL: notesStorageDirectoryURL)
            SyncTombstoneStore.update(in: defaults) { tombstones in
                for key in restoredBookKeys { tombstones.markRevivedBook(key, at: now) }
                for url in restoredSourceURLs { tombstones.markRevivedBookSource(url, at: now) }
                for url in restoredSubURLs { tombstones.markRevivedSubscription(url, at: now) }
                for id in restoredPurifyIDs { tombstones.markRevivedPurifyRule(id, at: now) }
                for bm in restoredNotes.bookmarks { tombstones.markRevivedBookmark(bm.id, at: now) }
                for hl in restoredNotes.highlights { tombstones.markRevivedHighlight(hl.id, at: now) }
            }
        }
        
        return (payload.bookshelf.count, payload.bookSources.count)
    }
}
