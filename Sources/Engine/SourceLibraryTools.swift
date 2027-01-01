import Foundation
import Combine

// MARK: - 1. Search Result Grouping (same book from many sources -> one card)

public struct SearchResultGroup: Identifiable, Equatable {
    public let id: String
    /// The best-ranked variant, opened by default.
    public let primary: Book
    /// All variants, `primary` first, then in original relevance order.
    public let variants: [Book]
    public var sourceCount: Int { variants.count }
}

public enum SearchResultGrouping {
    private static let unknownAuthors: Set<String> = ["", "佚名", "未知", "未知作者", "暂无"]

    public static func normalizedTitle(_ title: String) -> String {
        ChapterTextFormatter.normalizeTitle(title)
    }

    public static func normalizedAuthor(_ author: String) -> String {
        ChapterTextFormatter.normalizeTitle(
            author.replacingOccurrences(of: "作者：", with: "")
                .replacingOccurrences(of: "作者:", with: "")
        )
    }

    /// Books sharing normalized title + known author collapse together. Unknown authors only
    /// collapse with other unknown-author rows, never with a named author.
    public static func groupKey(for book: Book) -> String {
        let title = normalizedTitle(book.title)
        guard !title.isEmpty else { return "id\u{1F}" + book.searchResultID }
        let author = normalizedAuthor(book.author)
        return title + "\u{1F}" + (unknownAuthors.contains(author) ? "?" : author)
    }

    /// Preserves the order of first appearance (callers pass relevance-sorted books).
    public static func group(_ orderedBooks: [Book], quality: (Book) -> Double) -> [SearchResultGroup] {
        var order: [String] = []
        var buckets: [String: [Book]] = [:]
        for book in orderedBooks {
            let bucketKey = groupKey(for: book)
            if buckets[bucketKey] == nil {
                order.append(bucketKey)
                buckets[bucketKey] = []
            }
            buckets[bucketKey]?.append(book)
        }
        var groups: [SearchResultGroup] = []
        groups.reserveCapacity(order.count)
        for bucketKey in order {
            guard var books = buckets[bucketKey], !books.isEmpty else { continue }
            var bestIndex = 0
            var bestScore = quality(books[0])
            if books.count > 1 {
                for index in 1..<books.count {
                    let score = quality(books[index])
                    if score > bestScore + 0.0001 {
                        bestScore = score
                        bestIndex = index
                    }
                }
            }
            let primary = books.remove(at: bestIndex)
            books.insert(primary, at: 0)
            groups.append(SearchResultGroup(id: bucketKey, primary: primary, variants: books))
        }
        return groups
    }

    /// Source health first, then metadata completeness.
    public static func defaultQuality(healthScores: [String: Double]) -> (Book) -> Double {
        return { book in
            var score = healthScores[book.sourceUrl] ?? 0
            if let latest = book.latestChapter, !latest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { score += 6 }
            if let cover = book.coverUrl, cover.lowercased().hasPrefix("http") { score += 3 }
            if let intro = book.intro, !intro.isEmpty { score += 1 }
            return score
        }
    }
}

// MARK: - 4. Source Library Cleanup

public struct SourceCleanupPlan: Equatable {
    public var unsupportedURLs: [String] = []
    public var failingURLs: [String] = []
    public var duplicateURLs: [String] = []
    public init() {}
    public var isEmpty: Bool { unsupportedURLs.isEmpty && failingURLs.isEmpty && duplicateURLs.isEmpty }
}

public struct SourceCleanupOptions: OptionSet {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let removeUnsupported = SourceCleanupOptions(rawValue: 1 << 0)
    public static let disableFailing = SourceCleanupOptions(rawValue: 1 << 1)
    public static let mergeDuplicates = SourceCleanupOptions(rawValue: 1 << 2)
    public static let all: SourceCleanupOptions = [.removeUnsupported, .disableFailing, .mergeDuplicates]
}

public enum SourceLibraryCleanup {
    public static let defaultFailureThreshold = 3

    /// Same site regardless of scheme, `www.` prefix and trailing slash.
    public static func siteKey(_ source: BookSource) -> String {
        let raw = source.bookSourceUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        let clean = raw.components(separatedBy: "#").first ?? raw
        guard let components = URLComponents(string: clean),
              let host = components.host?.lowercased(), !host.isEmpty else {
            return clean.lowercased()
        }
        let bareHost = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        var path = components.path.lowercased()
        while path.hasSuffix("/") { path.removeLast() }
        let port = components.port.map { ":\($0)" } ?? ""
        return bareHost + port + path
    }

    /// Two entries only count as duplicates when they target the same site with the same core rules.
    public static func ruleFingerprint(_ source: BookSource) -> String {
        func norm(_ value: String?) -> String {
            (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                .replacingOccurrences(of: "https://", with: "")
                .replacingOccurrences(of: "http://", with: "")
                .replacingOccurrences(of: "www.", with: "")
        }
        return [
            norm(source.searchUrl),
            norm(source.ruleSearch?.bookList),
            norm(source.ruleSearch?.name),
            norm(source.ruleToc?.chapterList),
            norm(source.ruleContent?.content)
        ].joined(separator: "\u{1F}")
    }

    static func keeperRank(_ source: BookSource, health: [String: SourceHealthRecord]) -> Double {
        var rank = health[source.bookSourceUrl]?.healthScore ?? 0
        if source.enabled ?? true { rank += 100 }
        if let time = source.respondTime { rank += time < 90_000 ? 20 : -20 }
        return rank
    }

    /// `protectedURLs` (sources used by bookshelf books) are never removed.
    public static func plan(for sources: [BookSource],
                            health: [String: SourceHealthRecord],
                            protectedURLs: Set<String> = [],
                            failureThreshold: Int = defaultFailureThreshold) -> SourceCleanupPlan {
        var plan = SourceCleanupPlan()
        var supported: [(index: Int, source: BookSource)] = []
        for (index, source) in sources.enumerated() {
            if SourceSearchPolicy.unsupportedReason(source) != nil {
                if !protectedURLs.contains(source.bookSourceUrl) {
                    plan.unsupportedURLs.append(source.bookSourceUrl)
                }
            } else {
                supported.append((index, source))
            }
        }

        var buckets: [String: [(index: Int, source: BookSource)]] = [:]
        var bucketOrder: [String] = []
        for item in supported {
            let bucketKey = siteKey(item.source) + "\u{1E}" + ruleFingerprint(item.source)
            if buckets[bucketKey] == nil { bucketOrder.append(bucketKey) }
            buckets[bucketKey, default: []].append(item)
        }
        var duplicates = Set<String>()
        for bucketKey in bucketOrder {
            guard let members = buckets[bucketKey], members.count > 1 else { continue }
            let keeper = members.max { a, b in
                let ra = keeperRank(a.source, health: health)
                let rb = keeperRank(b.source, health: health)
                if abs(ra - rb) > 0.0001 { return ra < rb }
                return a.index > b.index // equal rank: the earlier entry wins
            }
            guard let keeperEntry = keeper else { continue }
            for member in members where member.index != keeperEntry.index
                && member.source.bookSourceUrl != keeperEntry.source.bookSourceUrl {
                if !protectedURLs.contains(member.source.bookSourceUrl) {
                    duplicates.insert(member.source.bookSourceUrl)
                }
            }
        }

        let threshold = max(1, failureThreshold)
        for item in supported {
            let url = item.source.bookSourceUrl
            if duplicates.contains(url) {
                plan.duplicateURLs.append(url)
                continue
            }
            guard item.source.enabled ?? true else { continue }
            let streak = health[url]?.consecutiveFailures ?? 0
            let failedValidation = (item.source.respondTime ?? 0) >= 90_000
            if streak >= threshold || failedValidation {
                plan.failingURLs.append(url)
            }
        }
        return plan
    }

    public static func apply(_ plan: SourceCleanupPlan, options: SourceCleanupOptions,
                             to sources: [BookSource]) -> [BookSource] {
        var remove = Set<String>()
        if options.contains(.removeUnsupported) { remove.formUnion(plan.unsupportedURLs) }
        if options.contains(.mergeDuplicates) { remove.formUnion(plan.duplicateURLs) }
        let disable: Set<String> = options.contains(.disableFailing) ? Set(plan.failingURLs) : []
        return sources.compactMap { source in
            guard !remove.contains(source.bookSourceUrl) else { return nil }
            var updated = source
            if disable.contains(source.bookSourceUrl) { updated.enabled = false }
            return updated
        }
    }
}

// MARK: - 5. Three-Stage (Search -> TOC -> Content) Validation

public enum SourceProbeStage: String, Codable, Equatable {
    case search, toc, content

    public var failureLabel: String {
        switch self {
        case .search: return "搜索失败"
        case .toc: return "目录失败"
        case .content: return "正文失败"
        }
    }
}

public struct SourceDeepProbeResult: Equatable {
    public let sourceURL: String
    public let failedStage: SourceProbeStage?
    public let elapsedMs: Int
    public var passed: Bool { failedStage == nil }
}

public enum SourceDeepValidation {
    public typealias Search = (BookSource, String) async throws -> [Book]
    public typealias Toc = (Book, BookSource) async throws -> [Chapter]
    /// (chapter, book, source, nextChapterURL)
    public typealias Content = (Chapter, Book, BookSource, String?) async throws -> String

    private static let probeContentLoader = ChapterContentLoader(maxPages: 5)
    private static let failoverContentLoader = ChapterContentLoader(maxPages: 8)

    public static let liveSearch: Search = { source, keyword in
        try await SourceSearchService.search(source: source, keyword: keyword)
    }
    public static let quickToc: Toc = { book, source in
        try await LegadoParser.shared.fetchToc(bookUrl: book.bookUrl, source: source, maxPages: 2).chapters
    }
    public static let failoverToc: Toc = { book, source in
        try await LegadoParser.shared.fetchToc(bookUrl: book.bookUrl, source: source, maxPages: 12).chapters
    }
    public static let fullToc: Toc = { book, source in
        try await LegadoParser.shared.fetchToc(bookUrl: book.bookUrl, source: source).chapters
    }
    public static let liveContent: Content = { chapter, book, source, nextURL in
        try await probeContentLoader.load(chapter: chapter, source: source,
                                          referer: book.bookUrl, nextChapterURL: nextURL,
                                          bookTitle: book.title).text
    }
    public static let failoverContent: Content = { chapter, book, source, nextURL in
        try await failoverContentLoader.load(chapter: chapter, source: source,
                                             referer: book.bookUrl, nextChapterURL: nextURL,
                                             bookTitle: book.title).text
    }

    public static let minimumContentLength = 50

    internal static func withTimeout<T>(seconds: TimeInterval, operation: @escaping () async throws -> T) async throws -> T {
        let clamped = max(0.05, seconds)
        return try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(clamped * 1_000_000_000))
                throw URLError(.timedOut)
            }
            guard let first = try await group.next() else {
                throw URLError(.timedOut)
            }
            group.cancelAll()
            return first
        }
    }

    public static func probe(source: BookSource, keyword: String,
                             search: @escaping Search, toc: @escaping Toc, content: @escaping Content,
                             timeout: TimeInterval = 25) async -> SourceDeepProbeResult {
        let started = Date()
        let deadline = started.addingTimeInterval(max(0.2, timeout))
        func finish(_ stage: SourceProbeStage?) -> SourceDeepProbeResult {
            SourceDeepProbeResult(sourceURL: source.bookSourceUrl, failedStage: stage,
                                  elapsedMs: max(1, Int(Date().timeIntervalSince(started) * 1000)))
        }
        func remainingBudget() -> TimeInterval {
            deadline.timeIntervalSinceNow
        }
        guard !Task.isCancelled else { return finish(.search) }
        guard SourceSearchPolicy.unsupportedReason(source) == nil else { return finish(.search) }
        let searchBudget = remainingBudget()
        guard searchBudget > 0,
              let books = try? await withTimeout(seconds: searchBudget, operation: { try await search(source, keyword) }),
              !books.isEmpty else { return finish(.search) }
        let target = SearchResultGrouping.normalizedTitle(keyword)
        let book = books.first { SearchResultGrouping.normalizedTitle($0.title) == target } ?? books[0]
        guard !Task.isCancelled else { return finish(.search) }
        let tocBudget = remainingBudget()
        guard tocBudget > 0,
              let chapters = try? await withTimeout(seconds: tocBudget, operation: { try await toc(book, source) }),
              !chapters.isEmpty else { return finish(.toc) }
        guard !Task.isCancelled else { return finish(.toc) }
        let first = chapters[0]
        let nextURL = chapters.count > 1 ? chapters[1].url : nil
        let contentBudget = remainingBudget()
        guard contentBudget > 0,
              let text = try? await withTimeout(seconds: contentBudget, operation: { try await content(first, book, source, nextURL) }),
              text.trimmingCharacters(in: .whitespacesAndNewlines).count >= minimumContentLength else {
            return finish(.content)
        }
        return finish(nil)
    }

    /// Disabled sources are skipped and never requested. Throws `CancellationError` when cancelled.
    public static func validate(sources: [BookSource], keyword: String = "斗罗大陆", concurrency: Int = 6,
                                perSourceTimeout: TimeInterval = 25,
                                search: @escaping Search = liveSearch,
                                toc: @escaping Toc = quickToc,
                                content: @escaping Content = liveContent,
                                progress: @escaping @MainActor (Int, Int) -> Void = { _, _ in }) async throws -> [SourceDeepProbeResult] {
        try Task.checkCancellation()
        let targets = sources.filter { $0.enabled ?? true }
        let width = max(1, concurrency)
        var results: [SourceDeepProbeResult] = []
        results.reserveCapacity(targets.count)
        await withTaskGroup(of: SourceDeepProbeResult.self) { group in
            var iterator = targets.makeIterator()
            var launched = 0
            while launched < width, let next = iterator.next() {
                group.addTask { await SourceDeepValidation.probe(source: next, keyword: keyword, search: search, toc: toc, content: content, timeout: perSourceTimeout) }
                launched += 1
            }
            while let result = await group.next() {
                if Task.isCancelled {
                    group.cancelAll()
                    continue
                }
                results.append(result)
                await progress(results.count, targets.count)
                if Task.isCancelled {
                    group.cancelAll()
                    continue
                }
                if let next = iterator.next() {
                    group.addTask { await SourceDeepValidation.probe(source: next, keyword: keyword, search: search, toc: toc, content: content, timeout: perSourceTimeout) }
                }
            }
        }
        try Task.checkCancellation()
        return results
    }

    /// Converts probe results into timing-annotated sources for `SourceValidationPolicy.applying`.
    public static func timedSources(from results: [SourceDeepProbeResult], original: [BookSource]) -> [BookSource] {
        let byURL = Dictionary(results.map { ($0.sourceURL, $0) }, uniquingKeysWith: { first, _ in first })
        return original.compactMap { source in
            guard let result = byURL[source.bookSourceUrl] else { return nil }
            var timed = source
            timed.respondTime = result.passed ? min(89_999, max(1, result.elapsedMs)) : 99_999
            return timed
        }
    }
}

// MARK: - 6. Private Source Subscriptions

public struct SourceSubscription: Codable, Identifiable, Equatable {
    public static let currentOwnershipVersion = 2

    public var id: String { url }
    public var url: String
    public var name: String
    public var lastUpdatedAt: Date?
    public var lastResult: String?
    /// Tracks bookSourceUrls introduced by this subscription so silent refreshes never overwrite
    /// user-authored sources or sources owned by other subscriptions.
    public var ownedSourceURLs: [String]?
    /// Schema version for `ownedSourceURLs` isolation. Legacy subscriptions lacking version 2
    /// are treated as empty ownership sets (add-only + exact-match claim) on their next refresh.
    public var ownershipVersion: Int?

    public init(
        url: String,
        name: String,
        lastUpdatedAt: Date? = nil,
        lastResult: String? = nil,
        ownedSourceURLs: [String]? = nil,
        ownershipVersion: Int? = SourceSubscription.currentOwnershipVersion
    ) {
        self.url = url
        self.name = name
        self.lastUpdatedAt = lastUpdatedAt
        self.lastResult = lastResult
        self.ownedSourceURLs = ownedSourceURLs
        self.ownershipVersion = ownershipVersion
    }

    public var effectiveAllowedUpdateURLs: Set<String> {
        guard ownershipVersion == Self.currentOwnershipVersion else { return [] }
        return Set(ownedSourceURLs ?? [])
    }

    public var needsOwnershipRebuild: Bool {
        ownershipVersion != Self.currentOwnershipVersion
    }
}

@MainActor
public final class SourceSubscriptionStore: ObservableObject {
    public static let shared = SourceSubscriptionStore()
    public nonisolated static let defaultStorageKey = "LegadoReader_SourceSubscriptions_v1"
    public static let autoRefreshInterval: TimeInterval = 12 * 3600
    private nonisolated static let persistenceLock = NSLock()

    @Published public private(set) var subscriptions: [SourceSubscription] = []
    @Published public private(set) var isRefreshing = false

    private let defaults: UserDefaults
    private let storageKey: String

    public init(defaults: UserDefaults = .standard, storageKey: String = SourceSubscriptionStore.defaultStorageKey) {
        self.defaults = defaults
        self.storageKey = storageKey
        self.subscriptions = Self.readPersistedSnapshot(from: defaults, storageKey: storageKey)
    }

    public nonisolated static func readPersistedSnapshot(
        from defaults: UserDefaults,
        storageKey: String = defaultStorageKey
    ) -> [SourceSubscription] {
        persistenceLock.lock(); defer { persistenceLock.unlock() }
        return readLocked(from: defaults, storageKey: storageKey)
    }

    private nonisolated static func readLocked(
        from defaults: UserDefaults,
        storageKey: String
    ) -> [SourceSubscription] {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([SourceSubscription].self, from: data) else {
            return []
        }
        return decoded
    }

    public nonisolated static func mergePersistedBackup(
        _ incoming: [SourceSubscription],
        into defaults: UserDefaults,
        deletedURLs: Set<String> = [],
        storageKey: String = defaultStorageKey
    ) {
        persistenceLock.lock(); defer { persistenceLock.unlock() }
        var existing = readLocked(from: defaults, storageKey: storageKey)
        var changed = false
        if !deletedURLs.isEmpty {
            let before = existing.count
            existing.removeAll { deletedURLs.contains($0.url) }
            if existing.count != before { changed = true }
        }
        var seen = Set(existing.map(\.url))
        for item in incoming {
            guard let cleanURL = normalizedURL(item.url),
                  !deletedURLs.contains(cleanURL),
                  seen.insert(cleanURL).inserted else { continue }
            var copy = item
            copy.url = cleanURL
            existing.append(copy)
            changed = true
        }
        if changed, let data = try? JSONEncoder().encode(existing) {
            defaults.set(data, forKey: storageKey)
        }
    }

    /// Removes deleted book-source URLs from every subscription's `ownedSourceURLs` list so a user's
    /// later hand-crafted source at the same URL is not silently overwritten by an old subscription.
    public nonisolated static func removeOwnedSourceURLs(
        _ urls: Set<String>,
        in defaults: UserDefaults = .standard,
        storageKey: String = defaultStorageKey
    ) {
        guard !urls.isEmpty else { return }
        persistenceLock.lock(); defer { persistenceLock.unlock() }
        var existing = readLocked(from: defaults, storageKey: storageKey)
        var changed = false
        for idx in existing.indices {
            guard let owned = existing[idx].ownedSourceURLs, !owned.isEmpty else { continue }
            let filtered = owned.filter { !urls.contains($0) }
            if filtered.count != owned.count {
                existing[idx].ownedSourceURLs = filtered
                changed = true
            }
        }
        if changed, let data = try? JSONEncoder().encode(existing) {
            defaults.set(data, forKey: storageKey)
        }
    }

    public func reloadFromDefaults() {
        subscriptions = Self.readPersistedSnapshot(from: defaults, storageKey: storageKey)
    }

    public nonisolated static func normalizedURL(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host, !host.isEmpty else { return nil }
        return trimmed
    }

    @discardableResult
    public func add(url raw: String, name: String? = nil) -> Bool {
        guard let url = Self.normalizedURL(raw) else { return false }
        guard !subscriptions.contains(where: { $0.url == url }) else { return false }
        let label = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsedURL = URL(string: url)
        let lastComponent = parsedURL?.lastPathComponent ?? ""
        let fallback = (!lastComponent.isEmpty && lastComponent != "/")
            ? lastComponent
            : (parsedURL?.host ?? "书源订阅")
        subscriptions.append(SourceSubscription(
            url: url,
            name: (label?.isEmpty == false ? label! : fallback),
            ownedSourceURLs: [],
            ownershipVersion: SourceSubscription.currentOwnershipVersion
        ))
        SyncTombstoneStore.update(in: defaults) { tombstones in
            tombstones.markRevivedSubscription(url)
        }
        persist()
        return true
    }

    public func remove(atOffsets offsets: IndexSet) {
        let valid = offsets.filter { subscriptions.indices.contains($0) }
        let removedURLs = valid.map { subscriptions[$0].url }
        for index in valid.sorted(by: >) { subscriptions.remove(at: index) }
        if !removedURLs.isEmpty {
            let now = Date()
            SyncTombstoneStore.update(in: defaults) { tombstones in
                for url in removedURLs { tombstones.markDeletedSubscription(url, at: now) }
            }
        }
        persist()
    }

    public func isDue(_ subscription: SourceSubscription, now: Date = Date()) -> Bool {
        guard let last = subscription.lastUpdatedAt else { return true }
        return now.timeIntervalSince(last) >= Self.autoRefreshInterval
    }

    /// Silent background refresh on launch.
    public func refreshIfDue(storage: StorageManager) async {
        guard subscriptions.contains(where: { isDue($0) }) else { return }
        _ = await refresh(storage: storage, force: false)
    }

    /// Imports every (due) subscription with `updateExisting` + supported-only filtering.
    /// User enable switches are preserved by `SourceImportPolicy.merge`.
    @discardableResult
    public func refresh(storage: StorageManager, force: Bool) async -> String {
        guard !isRefreshing else { return "订阅正在更新中…" }
        let targets = subscriptions.filter { force || isDue($0) }
        guard !targets.isEmpty else { return "暂无需要更新的订阅" }
        isRefreshing = true
        defer { isRefreshing = false }
        var added = 0, updated = 0, skippedProtected = 0, failed = 0
        var savedSnapshotThisRun = false
        for target in targets {
            if Task.isCancelled { break }
            let outcome: String
            var updatedOwnedURLs: [String]? = nil
            var didSucceed = false
            do {
                let (jsonText, _) = try await NetworkManager.shared.fetchString(
                    from: target.url,
                    maxBytes: 25 * 1024 * 1024,
                    disallowHTTPSDowngrade: true
                )
                // Re-read live subscription state after suspension (prevents TOCTOU if user deleted/edited source or subscription mid-fetch)
                guard let liveIndex = subscriptions.firstIndex(where: { $0.url == target.url }) else {
                    continue
                }
                let liveTarget = subscriptions[liveIndex]
                let needsRebuild = liveTarget.needsOwnershipRebuild
                // Ensure subscriptions cannot co-own or steal sources owned by earlier/other subscriptions.
                let claimedByEarlier = Set(
                    subscriptions.prefix(liveIndex).flatMap { $0.effectiveAllowedUpdateURLs }
                )
                let claimedByOthers = Set(
                    subscriptions
                        .filter { $0.url != liveTarget.url }
                        .flatMap { $0.effectiveAllowedUpdateURLs }
                )
                let allowedSet = liveTarget.effectiveAllowedUpdateURLs.subtracting(claimedByEarlier)
                let deletedSourceURLs = SyncTombstoneStore.read(from: defaults).activeDeletedBookSourceURLs
                let report = try storage.importSourcesFromJSON(
                    jsonString: jsonText,
                    updateExisting: true,
                    onlySupported: true,
                    preserveMissingHeader: false,
                    allowedUpdateURLs: allowedSet,
                    skipUpdatingSourcesWithHeader: true,
                    claimMatchingExisting: needsRebuild,
                    forbiddenClaimURLs: claimedByOthers,
                    excludedAddURLs: deletedSourceURLs,
                    saveSnapshotBeforeChange: !savedSnapshotThisRun
                )
                if report.added > 0 || report.updated > 0 {
                    savedSnapshotThisRun = true
                }
                var mergedOwned = needsRebuild ? Set<String>() : allowedSet
                for touched in report.touchedURLs {
                    mergedOwned.insert(touched)
                }
                updatedOwnedURLs = mergedOwned.sorted()
                added += report.added
                updated += report.updated
                skippedProtected += report.skippedProtected
                didSucceed = true
                if report.skippedProtected > 0 {
                    outcome = "新增 \(report.added) · 更新 \(report.updated) · 保护跳过 \(report.skippedProtected)"
                } else {
                    outcome = "新增 \(report.added) · 更新 \(report.updated)"
                }
            } catch is CancellationError {
                break
            } catch {
                if Task.isCancelled || (error as? URLError)?.code == .cancelled { break }
                failed += 1
                outcome = "失败：\(error.localizedDescription)"
            }
            if let index = subscriptions.firstIndex(where: { $0.url == target.url }) {
                subscriptions[index].lastResult = outcome
                if didSucceed, let updatedOwnedURLs {
                    subscriptions[index].ownedSourceURLs = updatedOwnedURLs
                    subscriptions[index].ownershipVersion = SourceSubscription.currentOwnershipVersion
                    subscriptions[index].lastUpdatedAt = Date()
                }
            }
        }
        persist()
        var summary = "订阅更新完成：新增 \(added)，更新 \(updated)"
        if skippedProtected > 0 { summary += "，保护跳过 \(skippedProtected)" }
        if failed > 0 { summary += "，\(failed) 个订阅失败" }
        return summary
    }

    private func persist() {
        Self.persistenceLock.lock()
        defer { Self.persistenceLock.unlock() }
        if let data = try? JSONEncoder().encode(subscriptions) {
            defaults.set(data, forKey: storageKey)
        }
    }
}

// MARK: - 7. Automatic Chapter Failover (borrow one chapter from another source)

public struct BorrowedChapter: Equatable {
    public let text: String
    public let sourceName: String
    public let sourceURL: String
}

public enum ChapterFailoverService {
    /// Strict chapter matching: exact normalized title, or same chapter name (>= 2 chars) near the index
    /// without conflicting numeric chapter numbers.
    public static func matchChapterIndex(title: String, in chapters: [Chapter], nearIndex: Int,
                                         maxDistance: Int = 80) -> Int? {
        let target = ChapterTextFormatter.normalizeTitle(title)
        guard !target.isEmpty, !chapters.isEmpty else { return nil }
        func closest(_ indices: [Int]) -> Int? {
            indices.min { abs($0 - nearIndex) < abs($1 - nearIndex) }
        }
        let exact = chapters.indices.filter { ChapterTextFormatter.normalizeTitle(chapters[$0].title) == target }
        if let hit = closest(exact) { return hit }
        let targetNum = parseChapterNumber(title)
        guard targetNum != nil || ChapterTextFormatter.chapterNumberToken(title) != nil else { return nil }
        let name = ChapterTextFormatter.chapterNamePart(title)
        guard name.count >= 2 else { return nil }
        let byName = chapters.indices.filter { idx in
            guard ChapterTextFormatter.chapterNamePart(chapters[idx].title) == name else { return false }
            if let expectedNum = targetNum, let candidateNum = parseChapterNumber(chapters[idx].title) {
                return candidateNum == expectedNum
            }
            return true
        }
        guard let hit = closest(byName), abs(hit - nearIndex) <= maxDistance else { return nil }
        return hit
    }

    private static func parseChapterNumber(_ title: String) -> Int? {
        guard let token = ChapterTextFormatter.chapterNumberToken(title) else { return nil }
        if let number = Int(token) { return number }
        let digits: [Character: Int] = ["零": 0, "〇": 0, "一": 1, "二": 2, "两": 2, "三": 3,
                                        "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
        let units: [Character: Int] = ["十": 10, "百": 100, "千": 1000]
        if token.allSatisfy({ digits[$0] != nil }) {
            var direct = 0
            for ch in token {
                let (mul, o1) = direct.multipliedReportingOverflow(by: 10)
                if o1 { return nil }
                let (sum, o2) = mul.addingReportingOverflow(digits[ch] ?? 0)
                if o2 { return nil }
                direct = sum
            }
            return direct
        }
        var total = 0, section = 0, digit = 0
        for ch in token {
            if let value = digits[ch] { digit = value }
            else if let unit = units[ch] {
                let mult = (digit == 0 && unit == 10) ? 1 : digit
                let (term, o1) = mult.multipliedReportingOverflow(by: unit)
                if o1 { return nil }
                let (sum, o2) = section.addingReportingOverflow(term)
                if o2 { return nil }
                section = sum
                digit = 0
            } else if ch == "万" {
                let (secSum, o1) = section.addingReportingOverflow(digit)
                if o1 { return nil }
                let (mul, o2) = secSum.multipliedReportingOverflow(by: 10_000)
                if o2 { return nil }
                let (totSum, o3) = total.addingReportingOverflow(mul)
                if o3 { return nil }
                total = totSum; section = 0; digit = 0
            } else {
                return nil
            }
        }
        let (s1, o1) = total.addingReportingOverflow(section)
        if o1 { return nil }
        let (res, o2) = s1.addingReportingOverflow(digit)
        return o2 ? nil : res
    }

    /// Only candidates with the same title AND the same known author are trusted automatically.
    public static func isTrustedCandidate(_ candidate: Book, for book: Book) -> Bool {
        SourceSearchPolicy.isCandidate(candidate, for: book)
            && !SourceSearchPolicy.needsAuthorConfirmation(candidate, for: book)
    }

    /// `sources` should already be health-prioritized. Returns nil when no other source can serve the chapter.
    public static func borrow(book: Book, chapter: Chapter, chapterIndex: Int,
                              sources: [BookSource], excluding excludedSourceURL: String,
                              maxCandidates: Int = 4, searchPoolSize: Int = 48, concurrency: Int = 8,
                              timeBudget: TimeInterval = 45,
                              search: @escaping SourceDeepValidation.Search = SourceDeepValidation.liveSearch,
                              toc: @escaping SourceDeepValidation.Toc = SourceDeepValidation.failoverToc,
                              content: @escaping SourceDeepValidation.Content = SourceDeepValidation.failoverContent,
                              progress: (@MainActor (String) -> Void)? = nil) async throws -> BorrowedChapter? {
        try Task.checkCancellation()
        guard !SearchResultGrouping.normalizedTitle(book.title).isEmpty,
              !SourceSearchPolicy.needsAuthorConfirmation(book, for: book) else {
            return nil
        }
        let deadline = Date().addingTimeInterval(max(0.2, timeBudget))
        let pool = Array(sources.filter { source in
            (source.enabled ?? true)
                && source.bookSourceUrl != excludedSourceURL
                && SourceSearchPolicy.unsupportedReason(source) == nil
        }.prefix(max(1, searchPoolSize)))
        guard !pool.isEmpty else { return nil }
        if let progress { await progress("当前书源加载失败，正在其他书源中寻找《\(book.title)》…") }

        let keyword = book.title
        let width = max(1, concurrency)
        let wanted = max(1, maxCandidates)
        var found: [(book: Book, source: BookSource, order: Int)] = []
        await withTaskGroup(of: (Int, BookSource, [Book]).self) { group in
            var iterator = pool.enumerated().makeIterator()
            var launched = 0
            while launched < width, let next = iterator.next() {
                let (order, source) = next
                let stepBudget = min(12.0, max(0.05, deadline.timeIntervalSinceNow))
                group.addTask {
                    let books = (try? await SourceDeepValidation.withTimeout(seconds: stepBudget) {
                        try await search(source, keyword)
                    }) ?? []
                    return (order, source, books)
                }
                launched += 1
            }
            while let response = await group.next() {
                let (order, source, books) = response
                if let match = books.first(where: { ChapterFailoverService.isTrustedCandidate($0, for: book) }) {
                    found.append((match, source, order))
                }
                if Task.isCancelled || found.count >= wanted || Date() > deadline {
                    group.cancelAll()
                    continue
                }
                if let next = iterator.next() {
                    let (nextOrder, nextSource) = next
                    let stepBudget = min(12.0, max(0.05, deadline.timeIntervalSinceNow))
                    group.addTask {
                        let books = (try? await SourceDeepValidation.withTimeout(seconds: stepBudget) {
                            try await search(nextSource, keyword)
                        }) ?? []
                        return (nextOrder, nextSource, books)
                    }
                }
            }
        }
        try Task.checkCancellation()
        found.sort { $0.order < $1.order }

        for candidate in found.prefix(wanted) {
            try Task.checkCancellation()
            let tocRemaining = deadline.timeIntervalSinceNow
            guard tocRemaining > 0 else { break }
            if let progress { await progress("正在从「\(candidate.source.bookSourceName)」获取本章正文…") }
            guard let chapters = try? await SourceDeepValidation.withTimeout(seconds: min(12.0, tocRemaining), operation: {
                try await toc(candidate.book, candidate.source)
            }), !chapters.isEmpty,
                  let index = matchChapterIndex(title: chapter.title, in: chapters, nearIndex: chapterIndex) else { continue }
            try Task.checkCancellation()
            let contentRemaining = deadline.timeIntervalSinceNow
            guard contentRemaining > 0 else { break }
            let nextURL = index + 1 < chapters.count ? chapters[index + 1].url : nil
            guard let text = try? await SourceDeepValidation.withTimeout(seconds: min(10.0, contentRemaining), operation: {
                try await content(chapters[index], candidate.book, candidate.source, nextURL)
            }),
                  text.trimmingCharacters(in: .whitespacesAndNewlines).count >= SourceDeepValidation.minimumContentLength else { continue }
            try Task.checkCancellation()
            return BorrowedChapter(text: text, sourceName: candidate.source.bookSourceName,
                                   sourceURL: candidate.source.bookSourceUrl)
        }
        return nil
    }
}
