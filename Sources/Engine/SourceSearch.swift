import Foundation
import Combine

/// Cap concurrent requests, not the number of sources the user can search.
public enum SourceSearchPolicy {
    public static func unsupportedReason(_ source: BookSource) -> String? {
        guard (source.bookSourceType ?? 0) == 0 else { return "暂不支持此书源类型" }
        guard let url = source.searchUrl, !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let list = source.ruleSearch?.bookList, !list.isEmpty else { return "缺少搜索规则" }
        guard !supportedSearchListAlternatives(list).isEmpty else {
            return list.lowercased().contains("@js:") || list.lowercased().contains("<js")
                ? "暂不支持 JavaScript 搜索列表规则（含 CSS/JS 混合列表）" : "暂不支持此搜索列表规则"
        }
        let fields = [source.ruleSearch?.name, source.ruleSearch?.author, source.ruleSearch?.intro,
                      source.ruleSearch?.coverUrl, source.ruleSearch?.bookUrl, source.ruleSearch?.lastChapter]
        for field in fields {
            if let reason = LegadoJSEngine.shared.unsupportedRuleReason(field) { return reason }
        }
        return LegadoJSEngine.shared.unsupportedURLTemplateReason(url)
    }

    /// Only selector alternatives the list parser can actually execute are eligible.
    /// Supports both CSS/Legado DOM selectors and native JSONPath (`$.` / `@json:`) selectors.
    /// A CSS prefix does not make a trailing JavaScript list transform supported.
    public static func supportedSearchListAlternatives(_ rule: String) -> [String] {
        guard rule.utf8.count <= 65_536 else { return [] }
        return rule.components(separatedBy: "||").filter { rawCandidate in
            if LegadoJSONPath.isSupportedListRule(rawCandidate) { return true }
            var candidate = rawCandidate.trimmingCharacters(in: .whitespacesAndNewlines)
            if candidate.lowercased().hasPrefix("@css:") { candidate = String(candidate.dropFirst(5)).trimmingCharacters(in: .whitespaces) }
            if candidate.hasPrefix("@@") { candidate = String(candidate.dropFirst(2)) }
            if candidate.hasPrefix("-") || candidate.hasPrefix("+") { candidate = String(candidate.dropFirst()) }
            let lower = candidate.lowercased()
            guard !candidate.isEmpty, !lower.contains("@js:"), !lower.contains("<js"), !lower.contains("</js"),
                  !candidate.contains(";"), !candidate.contains("{"), !candidate.contains("}"),
                  !lower.hasPrefix("$"), !lower.hasPrefix("@json:"), !lower.hasPrefix("//"),
                  !lower.hasPrefix("@xpath:"), !lower.hasPrefix("java."),
                  !["result", "undefined", "null", "true", "false", "[]", "{}"].contains(lower),
                  let first = candidate.first, first.isLetter || ".#*[:".contains(first) else { return false }
            return true
        }
    }

    private static func normalized(_ text: String) -> String {
        ChapterTextFormatter.normalizeTitle(text.replacingOccurrences(of: "作者：", with: "")
            .replacingOccurrences(of: "作者:", with: ""))
    }

    private static func knownAuthor(_ author: String) -> Bool {
        !["", "佚名", "未知", "未知作者", "暂无"].contains(normalized(author))
    }

    public static func isCandidate(_ candidate: Book, for book: Book) -> Bool {
        guard !normalized(book.title).isEmpty, normalized(candidate.title) == normalized(book.title) else { return false }
        return !knownAuthor(book.author) || !knownAuthor(candidate.author)
            || normalized(book.author) == normalized(candidate.author)
    }

    public static func needsAuthorConfirmation(_ candidate: Book, for book: Book) -> Bool {
        !knownAuthor(book.author) || !knownAuthor(candidate.author)
    }
}

public enum SourceSearchService {
    public static let perSourceTimeoutSeconds: TimeInterval = 12

    public static func search(source: BookSource, keyword: String) async throws -> [Book] {
        if let reason = SourceSearchPolicy.unsupportedReason(source) { throw SourceScriptError.unsupported(reason) }
        return try await withThrowingTaskGroup(of: [Book].self) { group in
            group.addTask {
                try await LegadoJSEngine.shared.withSession(source: source, maxEvaluations: 2048, executionBudget: 2.0) {
                    try Task.checkCancellation()
                    let (html, url) = try await NetworkManager.shared.executeSearch(source: source, keyword: keyword)
                    try Task.checkCancellation()
                    let books = try LegadoParser.shared.parseSearch(html: html, baseUrl: url, source: source)
                    try LegadoJSEngine.shared.throwIfSessionFailed()
                    return books
                }
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(perSourceTimeoutSeconds * 1_000_000_000))
                throw URLError(.timedOut)
            }
            guard let first = try await group.next() else {
                throw URLError(.timedOut)
            }
            group.cancelAll()
            return first
        }
    }
}

private final class CancellableTaskSlot: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<Void, Never>?

    func replace(with newTask: Task<Void, Never>?) {
        lock.lock()
        let old = task
        task = newTask
        lock.unlock()
        old?.cancel()
    }

    func cancel() {
        replace(with: nil)
    }

    deinit {
        cancel()
    }
}

/// A new query, clearing the field, or leaving the screen invalidates all old callbacks.
@MainActor
public final class SourceSearchSession: ObservableObject {
    public typealias Search = (BookSource, String) async throws -> [Book]
    @Published public private(set) var results: [Book] = []
    @Published public private(set) var isSearching = false
    @Published public private(set) var status = ""
    @Published public private(set) var hasMore = false
    @Published public private(set) var finished = 0
    @Published public private(set) var failures = 0
    @Published public private(set) var emptyResults = 0
    @Published public private(set) var unsupported = 0
    @Published public private(set) var totalSearchableSources = 0

    public var diagnosticDetail: String {
        "无匹配 \(emptyResults) · 请求/解析失败 \(failures) · 不支持 \(unsupported)"
    }
    private var generation = UUID()
    private let taskSlot = CancellableTaskSlot()
    private var sources: [BookSource] = []
    private var completedIndices: Set<Int> = []
    private var seenResultIDs: Set<String> = []
    private var keyword = ""
    private var normalizedKeyword = ""
    private var targetBook: Book?
    private let search: Search
    private let onOutcome: ((BookSource, Bool, Int) -> Void)?
    private let batchSize: Int
    private let concurrency: Int
    private let minExactMatches: Int
    private let maxZeroExactBatches: Int

    public init(batchSize: Int = 35, concurrency: Int = 6,
                minExactMatches: Int = 0,
                maxZeroExactBatches: Int = 15,
                onOutcome: ((BookSource, Bool, Int) -> Void)? = nil,
                search: @escaping Search = { try await SourceSearchService.search(source: $0, keyword: $1) }) {
        self.batchSize = max(1, batchSize)
        self.concurrency = max(1, concurrency)
        self.minExactMatches = max(0, minExactMatches)
        self.maxZeroExactBatches = max(3, maxZeroExactBatches)
        self.onOutcome = onOutcome
        self.search = search
    }

    public func start(keyword: String, sources: [BookSource], matching book: Book? = nil) {
        clear()
        self.keyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        self.normalizedKeyword = ChapterTextFormatter.normalizeTitle(self.keyword)
        guard !self.keyword.isEmpty else { return }
        let enabled = sources.filter { $0.enabled ?? true }
        self.sources = enabled.filter { SourceSearchPolicy.unsupportedReason($0) == nil }
        self.totalSearchableSources = self.sources.count
        unsupported = enabled.count - self.sources.count
        targetBook = book
        hasMore = !self.sources.isEmpty
        continueSearch()
    }

    public func clear() {
        cancel()
        results = []; sources = []; completedIndices = []; seenResultIDs = []
        keyword = ""; normalizedKeyword = ""
        finished = 0; failures = 0; emptyResults = 0; unsupported = 0; totalSearchableSources = 0; hasMore = false; status = ""
    }

    public func cancel() {
        generation = UUID()
        taskSlot.cancel()
        isSearching = false
        if !status.isEmpty { updateStatus(prefix: "已停止") }
    }

    private func updateStatus(prefix: String) {
        status = "\(prefix) · 已查 \(finished)/\(sources.count) 源 · \(results.count) 条结果"
    }

    private func exactMatchCount() -> Int {
        if targetBook != nil { return results.count }
        guard !normalizedKeyword.isEmpty else { return results.count }
        return results.reduce(0) { count, book in
            let matchesTitle = ChapterTextFormatter.normalizeTitle(book.title) == normalizedKeyword
            let matchesAuthor = SearchResultGrouping.normalizedAuthor(book.author) == normalizedKeyword
            return count + ((matchesTitle || matchesAuthor) ? 1 : 0)
        }
    }

    public func continueSearch() {
        guard !isSearching else { return }
        guard completedIndices.count < sources.count else { hasMore = false; updateStatus(prefix: "搜索结束"); return }
        isSearching = true
        let id = generation
        let query = keyword
        let worker = search
        let outcomeCallback = onOutcome
        let target = targetBook
        let minExact = minExactMatches
        let maxAutoBatches = 3
        let zeroExactCap = maxZeroExactBatches
        updateStatus(prefix: "搜索中")
        taskSlot.replace(with: Task { [weak self] in
            var batchesRun = 0
            var activePrefix = "搜索中"
            while true {
                let snapshot: (initialCount: Int, batch: [(Int, BookSource)], step: Int)? = {
                    guard let currentSelf = self, !Task.isCancelled, currentSelf.generation == id else { return nil }
                    let pending = currentSelf.sources.enumerated().filter { !currentSelf.completedIndices.contains($0.offset) }
                    guard !pending.isEmpty else { return nil }
                    return (
                        currentSelf.results.count,
                        Array(pending.prefix(currentSelf.batchSize)),
                        currentSelf.concurrency
                    )
                }()
                guard let (initialCount, batch, step) = snapshot, !batch.isEmpty else { break }
                batchesRun += 1

                // Sliding-window concurrency: whenever any source finishes, commit immediately and launch the next source.
                await withTaskGroup(of: (Int, BookSource, [Book]?, Int).self) { group in
                    var iterator = batch.makeIterator()
                    var launched = 0
                    while launched < step, let (index, source) = iterator.next() {
                        group.addTask {
                            guard !Task.isCancelled else { return (index, source, nil, 0) }
                            let started = Date()
                            let books = try? await worker(source, query)
                            let elapsedMs = max(1, Int(Date().timeIntervalSince(started) * 1000))
                            return (index, source, books, elapsedMs)
                        }
                        launched += 1
                    }

                    while let (sourceIndex, source, response, elapsedMs) = await group.next() {
                        guard let s = self, !Task.isCancelled, s.generation == id else {
                            group.cancelAll()
                            return
                        }
                        if s.completedIndices.insert(sourceIndex).inserted {
                            s.finished = s.completedIndices.count
                            if let response = response {
                                outcomeCallback?(source, true, elapsedMs)
                                let books = response.filter { candidate in
                                    target.map { SourceSearchPolicy.isCandidate(candidate, for: $0) } ?? true
                                }
                                if books.isEmpty { s.emptyResults += 1 }
                                let fresh = books.filter { s.seenResultIDs.insert($0.searchResultID).inserted }
                                if !fresh.isEmpty {
                                    s.results.append(contentsOf: fresh)
                                }
                            } else {
                                outcomeCallback?(source, false, elapsedMs)
                                s.failures += 1
                            }
                            s.hasMore = s.completedIndices.count < s.sources.count
                            s.updateStatus(prefix: activePrefix)
                        }
                        if let (nextIndex, nextSource) = iterator.next() {
                            group.addTask {
                                guard !Task.isCancelled else { return (nextIndex, nextSource, nil, 0) }
                                let started = Date()
                                let books = try? await worker(nextSource, query)
                                let elapsedMs = max(1, Int(Date().timeIntervalSince(started) * 1000))
                                return (nextIndex, nextSource, books, elapsedMs)
                            }
                        }
                    }
                }

                guard let afterSelf = self, !Task.isCancelled, afterSelf.generation == id else { return }
                let remaining = afterSelf.completedIndices.count < afterSelf.sources.count
                guard remaining else { break }
                // Empty/failed batches always fall through; when fuzzy noise returned without a single
                // exact title/author match, keep scanning up to `maxZeroExactBatches` (600 sources at batch 40)
                // instead of stopping at 120 sources while the real match sits further down the source list.
                let foundNothingInBatch = afterSelf.results.count == initialCount
                let exactCount = afterSelf.exactMatchCount()
                let needsFirstExactMatch = minExact > 0
                    && exactCount == 0
                    && batchesRun < zeroExactCap
                let needsMoreExactMatches = minExact > 0
                    && batchesRun < maxAutoBatches
                    && exactCount < minExact
                if !foundNothingInBatch && !needsFirstExactMatch && !needsMoreExactMatches { break }
                if batchesRun >= maxAutoBatches && needsFirstExactMatch {
                    activePrefix = "暂未精确匹配，继续搜索中"
                    afterSelf.updateStatus(prefix: activePrefix)
                }
            }
            guard let finalSelf = self, !Task.isCancelled, finalSelf.generation == id else { return }
            finalSelf.isSearching = false
            finalSelf.hasMore = finalSelf.completedIndices.count < finalSelf.sources.count
            finalSelf.updateStatus(prefix: finalSelf.hasMore ? "本批完成，可继续搜索" : "搜索结束")
            SourceHealthTracker.shared.flushPersistence()
        })
    }
}

public enum SourceImportPolicy {
    public struct Result {
        public var sources: [BookSource]
        public var added = 0
        public var updated = 0
        public var skipped = 0
        public var skippedProtected = 0
        public var filteredUnsupported = 0
        public var touchedURLs: [String] = []
    }

    /// Returns true only when `header` carries sensitive authentication credentials (such as Cookie,
    /// Authorization, Token, Session, API Key, or Secret fields), rather than benign headers like User-Agent/Accept/Referer.
    public static func headerContainsSensitiveAuth(_ header: String?) -> Bool {
        guard let raw = header?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return false
        }
        let sensitiveSubstrings = [
            "cookie", "authorization", "token", "session", "apikey", "api-key", "api_key", "secret", "x-auth", "x-sign"
        ]
        func keyIsSensitive(_ rawKey: String) -> Bool {
            let lower = rawKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return sensitiveSubstrings.contains { lower.contains($0) }
        }
        if let data = raw.data(using: .utf8),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return dict.contains { key, value in
                guard keyIsSensitive(key) else { return false }
                let str = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "\(value)"
                return !str.isEmpty
            }
        }
        let normalized = raw.replacingOccurrences(of: "'", with: "\"")
        if let data = normalized.data(using: .utf8),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return dict.contains { key, value in
                guard keyIsSensitive(key) else { return false }
                let str = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "\(value)"
                return !str.isEmpty
            }
        }
        let lower = raw.lowercased()
        return sensitiveSubstrings.contains { lower.contains($0) }
    }

    /// Strict full-rule equality used during one-time legacy subscription ownership rebuild so a subscription
    /// only claims an existing source when the user has not customized any rule or header field.
    private static func hasIdenticalSourceRules(_ lhs: BookSource, _ rhs: BookSource) -> Bool {
        lhs.bookSourceName == rhs.bookSourceName
            && (lhs.bookSourceType ?? 0) == (rhs.bookSourceType ?? 0)
            && (lhs.searchUrl ?? "") == (rhs.searchUrl ?? "")
            && (lhs.exploreUrl ?? "") == (rhs.exploreUrl ?? "")
            && (lhs.header ?? "") == (rhs.header ?? "")
            && lhs.ruleSearch == rhs.ruleSearch
            && lhs.ruleExplore == rhs.ruleExplore
            && lhs.ruleBookInfo == rhs.ruleBookInfo
            && lhs.ruleToc == rhs.ruleToc
            && lhs.ruleContent == rhs.ruleContent
    }

    public static func merge(
        existing: [BookSource],
        incoming: [BookSource],
        updateExisting: Bool,
        onlySupported: Bool = false,
        preserveMissingHeader: Bool = false,
        allowedUpdateURLs: Set<String>? = nil,
        skipUpdatingSourcesWithHeader: Bool = false,
        claimMatchingExisting: Bool = false,
        forbiddenClaimURLs: Set<String> = [],
        excludedAddURLs: Set<String> = []
    ) -> Result {
        var result = Result(sources: existing)
        var indices = Dictionary(existing.enumerated().map { ($0.element.bookSourceUrl, $0.offset) }, uniquingKeysWith: { first, _ in first })
        for source in incoming {
            guard !source.bookSourceUrl.isEmpty, !source.bookSourceName.isEmpty else { result.skipped += 1; continue }
            if onlySupported && SourceSearchPolicy.unsupportedReason(source) != nil {
                result.filteredUnsupported += 1
                result.skipped += 1
                continue
            }
            if let index = indices[source.bookSourceUrl] {
                guard updateExisting else { result.skipped += 1; continue }
                let existingSource = result.sources[index]
                let existingHasSensitiveAuth = headerContainsSensitiveAuth(existingSource.header)
                if skipUpdatingSourcesWithHeader && existingHasSensitiveAuth {
                    result.skipped += 1
                    result.skippedProtected += 1
                    continue
                }
                if let allowedUpdateURLs, !allowedUpdateURLs.contains(source.bookSourceUrl) {
                    // During one-time ownership migration, safely claim an existing source ONLY when
                    // every rule and header field matches the subscription verbatim and no other
                    // subscription already owns it (never overwriting).
                    if claimMatchingExisting,
                       !existingHasSensitiveAuth,
                       !forbiddenClaimURLs.contains(source.bookSourceUrl),
                       hasIdenticalSourceRules(existingSource, source) {
                        result.touchedURLs.append(source.bookSourceUrl)
                    } else {
                        result.skippedProtected += 1
                    }
                    result.skipped += 1
                    continue
                }
                var updated = source
                updated.enabled = existingSource.enabled
                if preserveMissingHeader,
                   (updated.header?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true),
                   let existingHeader = existingSource.header,
                   !existingHeader.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    updated.header = existingHeader
                }
                // Rule changes invalidate previous validation timings, but never the user's enable switch.
                updated.respondTime = nil
                result.sources[index] = updated
                result.updated += 1
                result.touchedURLs.append(updated.bookSourceUrl)
            } else {
                if excludedAddURLs.contains(source.bookSourceUrl) {
                    result.skipped += 1
                    continue
                }
                indices[source.bookSourceUrl] = result.sources.count
                result.sources.append(source)
                result.added += 1
                result.touchedURLs.append(source.bookSourceUrl)
            }
        }
        return result
    }
}

public enum SourceValidationPolicy {
    public static func validate(sources: [BookSource], keyword: String = "斗罗大陆",
                                concurrency: Int = 8,
                                search: @escaping SourceSearchSession.Search = { try await SourceSearchService.search(source: $0, keyword: $1) },
                                progress: @escaping @MainActor (Int, Int) -> Void = { _, _ in }) async throws -> [BookSource] {
        try Task.checkCancellation()
        let width = max(1, concurrency)
        var tested: [BookSource] = []
        tested.reserveCapacity(sources.count)
        await withTaskGroup(of: BookSource.self) { group in
            var iterator = sources.makeIterator()
            var launched = 0
            while launched < width, let source = iterator.next() {
                group.addTask {
                    var result = source
                    guard source.enabled ?? true else { return result }
                    guard !Task.isCancelled, SourceSearchPolicy.unsupportedReason(source) == nil else {
                        result.respondTime = 99999
                        return result
                    }
                    let started = Date()
                    if let books = try? await search(source, keyword), !books.isEmpty {
                        result.respondTime = min(89999, max(1, Int(Date().timeIntervalSince(started) * 1000)))
                    } else { result.respondTime = 99999 }
                    return result
                }
                launched += 1
            }

            while let result = await group.next() {
                if Task.isCancelled {
                    group.cancelAll()
                    continue
                }
                tested.append(result)
                await progress(tested.count, sources.count)
                if Task.isCancelled {
                    group.cancelAll()
                    continue
                }
                if let source = iterator.next() {
                    group.addTask {
                        var result = source
                        guard source.enabled ?? true else { return result }
                        guard !Task.isCancelled, SourceSearchPolicy.unsupportedReason(source) == nil else {
                            result.respondTime = 99999
                            return result
                        }
                        let started = Date()
                        if let books = try? await search(source, keyword), !books.isEmpty {
                            result.respondTime = min(89999, max(1, Int(Date().timeIntervalSince(started) * 1000)))
                        } else { result.respondTime = 99999 }
                        return result
                    }
                }
            }
        }
        try Task.checkCancellation()
        return tested
    }

    /// Merge into the live list: don't resurrect deleted sources, discard imports, or change enable switches.
    public static func applying(_ tested: [BookSource], original: [BookSource], to current: [BookSource]) -> [BookSource] {
        let originals = Dictionary(original.map { ($0.bookSourceUrl, $0) }, uniquingKeysWith: { first, _ in first })
        let timings = Dictionary(
            tested.compactMap { source -> (String, Int)? in
                guard (source.enabled ?? true), let time = source.respondTime else { return nil }
                return (source.bookSourceUrl, time)
            },
            uniquingKeysWith: { first, _ in first }
        )
        return current.enumerated().map { index, source -> (Int, BookSource) in
            var updated = source
            if var old = originals[source.bookSourceUrl] {
                old.enabled = source.enabled; old.respondTime = source.respondTime
                if old == source, let time = timings[source.bookSourceUrl] { updated.respondTime = time }
            }
            return (index, updated)
        }.sorted { a, b in
            let at = (a.1.enabled ?? true) ? (a.1.respondTime ?? 99999) : 99999
            let bt = (b.1.enabled ?? true) ? (b.1.respondTime ?? 99999) : 99999
            return at == bt ? a.0 < b.0 : at < bt
        }.map { $0.1 }
    }
}
