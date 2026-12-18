import XCTest
@testable import LegadoReader

private func makeTestSource(
    _ index: Int,
    url: String? = nil,
    list: String = ".books",
    enabled: Bool = true,
    respondTime: Int? = nil,
    header: String? = nil
) -> BookSource {
    var src = BookSource(
        bookSourceName: "测试源\(index)",
        bookSourceUrl: url ?? "https://source\(index).invalid",
        header: header,
        enabled: enabled,
        searchUrl: "/search?q={{key}}",
        ruleSearch: RuleSearch(bookList: list, name: "a@text", author: nil, intro: nil, coverUrl: nil, bookUrl: "a@href", lastChapter: nil),
        ruleToc: RuleToc(chapterList: ".list a", chapterName: "text", chapterUrl: "href"),
        ruleContent: RuleContent(content: "#content@html")
    )
    src.respondTime = respondTime
    return src
}

private func makeTestBook(
    title: String = "诡秘之主",
    author: String = "爱潜水的乌贼",
    sourceIndex: Int = 0,
    latest: String? = nil,
    cover: String? = nil
) -> Book {
    Book(
        title: title,
        author: author,
        coverUrl: cover,
        latestChapter: latest,
        sourceUrl: "https://source\(sourceIndex).invalid",
        sourceName: "测试源\(sourceIndex)",
        bookUrl: "https://source\(sourceIndex).invalid/book/1"
    )
}

private actor GateProbe {
    var continuation: CheckedContinuation<[Book], Never>?
    var bufferedRelease: [Book]?
    func wait() async -> [Book] {
        if let buffered = bufferedRelease {
            bufferedRelease = nil
            return buffered
        }
        return await withCheckedContinuation { continuation = $0 }
    }
    func isWaiting() -> Bool { continuation != nil }
    func release(with books: [Book] = []) {
        if let continuation {
            self.continuation = nil
            continuation.resume(returning: books)
        } else {
            bufferedRelease = books
        }
    }
}

final class V501SourceOptimizationTests: XCTestCase {
    private func isolatedDefaults(_ suffix: String) throws -> UserDefaults {
        let suite = "LegadoReader_V501Tests_\(suffix)_\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            throw NSError(domain: "V501Tests", code: 1)
        }
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    @MainActor
    private func waitUntil(_ condition: () async -> Bool) async throws {
        for _ in 0..<400 {
            if await condition() { return }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTFail("Timed out waiting for async condition")
        throw URLError(.timedOut)
    }

    // MARK: - 1. Duplicate Search Result Grouping

    func testSearchResultGroupingMergesSameBookAndPicksHealthiestPrimary() {
        let slow = makeTestBook(sourceIndex: 1, latest: nil)
        let fast = makeTestBook(sourceIndex: 2, latest: "第100章", cover: "https://img.invalid/1.jpg")
        let unknownAuthor = makeTestBook(author: "佚名", sourceIndex: 3)
        let otherBook = makeTestBook(title: "宿命之环", sourceIndex: 4)

        let scores = [
            "https://source1.invalid": -20.0,
            "https://source2.invalid": 38.0
        ]
        let groups = SearchResultGrouping.group(
            [slow, otherBook, fast, unknownAuthor],
            quality: SearchResultGrouping.defaultQuality(healthScores: scores)
        )

        XCTAssertEqual(groups.count, 3)
        XCTAssertEqual(groups[0].primary.sourceUrl, "https://source2.invalid")
        XCTAssertEqual(groups[0].sourceCount, 2)
        XCTAssertEqual(groups[0].variants.map(\.sourceUrl), ["https://source2.invalid", "https://source1.invalid"])
        XCTAssertEqual(groups[1].primary.title, "宿命之环")
        // Unknown author must never collapse into a named author bucket
        XCTAssertEqual(groups[2].primary.author, "佚名")
        XCTAssertEqual(groups[2].sourceCount, 1)
    }

    // MARK: - 2. Sliding-Window Concurrency & Auto-Continue

    @MainActor
    func testSlidingWindowDoesNotStallBehindSlowSource() async throws {
        let slowGate = GateProbe()
        let session = SourceSearchSession(batchSize: 6, concurrency: 2) { src, _ in
            if src.bookSourceUrl == "https://source0.invalid" {
                return await slowGate.wait()
            }
            return [makeTestBook(title: "快速书\(src.bookSourceName)", sourceIndex: Int(src.bookSourceName.filter(\.isNumber)) ?? 1)]
        }

        let sources = (0..<6).map { makeTestSource($0) }
        session.start(keyword: "快速书", sources: sources)

        // While source 0 is still blocked, the second concurrency slot must finish sources 1..5 immediately.
        try await waitUntil { await slowGate.isWaiting() && session.finished >= 5 }
        XCTAssertEqual(session.results.count, 5)
        XCTAssertTrue(session.isSearching)

        await slowGate.release(with: [makeTestBook(title: "慢速书", sourceIndex: 0)])
        try await waitUntil { !session.isSearching }
        XCTAssertEqual(session.finished, 6)
        XCTAssertEqual(session.results.count, 6)
    }

    @MainActor
    func testAutoContinueSearchesUntilMinExactMatchesReached() async throws {
        let session = SourceSearchSession(batchSize: 2, concurrency: 2, minExactMatches: 3) { src, _ in
            let idx = Int(src.bookSourceName.filter(\.isNumber)) ?? 0
            // Sources 0, 2, 3 return exact matches; source 1 returns a non-exact title.
            if idx == 1 { return [makeTestBook(title: "诡秘之主同人", sourceIndex: idx)] }
            return [makeTestBook(title: "诡秘之主", sourceIndex: idx)]
        }

        session.start(keyword: "诡秘之主", sources: (0..<6).map { makeTestSource($0) })
        try await waitUntil { !session.isSearching }

        // Batch 1 (0,1) had 1 exact match -> auto-continued to Batch 2 (2,3) -> hit 3 exact matches and stopped.
        XCTAssertEqual(session.finished, 4)
        XCTAssertTrue(session.hasMore)
        let exactCount = session.results.filter { $0.title == "诡秘之主" }.count
        XCTAssertEqual(exactCount, 3)
    }

    // MARK: - 3. Custom Headers (Self-Use Unlocked + CRLF Safety)

    func testCustomHeadersAllowCookieRefererOriginAndBlockUnsafeHeaders() {
        var request = URLRequest(url: URL(string: "https://example.invalid/toc")!)
        NetworkManager.applyCustomHeaders(
            from: "{'User-Agent':'MyUA/2.0','Cookie':'sid=\"abc\"','Referer':'https://ref.invalid/','Origin':'https://ref.invalid','Host':'evil.invalid','Accept-Language':'zh-CN\\r\\nX-Injected: 1'}",
            to: &request
        )
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "MyUA/2.0")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), "sid=\"abc\"")
        XCTAssertFalse(request.httpShouldHandleCookies)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Referer"), "https://ref.invalid/")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Origin"), "https://ref.invalid")
        XCTAssertNil(request.value(forHTTPHeaderField: "Host"))
        // Allowed header containing CRLF (\r\n extended grapheme cluster) must be rejected
        XCTAssertNil(request.value(forHTTPHeaderField: "Accept-Language"))
    }

    // MARK: - 4. One-Click Source Library Cleanup & Snapshot Undo

    func testSourceLibraryCleanupRemovesUnsupportedMergesDuplicatesDisablesFailingAndProtectsBookshelf() throws {
        let defaults = try isolatedDefaults("cleanup")
        let rootDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("V501Cleanup_\(UUID().uuidString)", isDirectory: true)
        let cacheDir = rootDir.appendingPathComponent("cache", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: rootDir) }

        let unsupported = makeTestSource(1, url: "https://js.invalid", list: "@js:result")
        let protectedUnsupported = makeTestSource(2, url: "https://protected.invalid", list: "@js:result")
        let dupHttp = makeTestSource(3, url: "http://www.same.invalid/", enabled: true, respondTime: 99_999)
        let dupHttps = makeTestSource(4, url: "https://same.invalid", enabled: true, respondTime: 350)
        let failing = makeTestSource(5, url: "https://failing.invalid", enabled: true)
        let healthy = makeTestSource(6, url: "https://healthy.invalid", enabled: true, respondTime: 220)

        let health: [String: SourceHealthRecord] = [
            "https://failing.invalid": SourceHealthRecord(successCount: 0, failureCount: 4, consecutiveFailures: 4, averageLatencyMs: 0),
            "https://healthy.invalid": SourceHealthRecord(successCount: 5, failureCount: 0, consecutiveFailures: 0, averageLatencyMs: 220)
        ]

        let plan = SourceLibraryCleanup.plan(
            for: [unsupported, protectedUnsupported, dupHttp, dupHttps, failing, healthy],
            health: health,
            protectedURLs: ["https://protected.invalid"],
            failureThreshold: 3
        )

        XCTAssertEqual(plan.unsupportedURLs, ["https://js.invalid"])
        XCTAssertEqual(plan.duplicateURLs, ["http://www.same.invalid/"])
        XCTAssertEqual(plan.failingURLs, ["https://failing.invalid"])

        let storage = StorageManager(defaults: defaults, cacheDirectoryURL: cacheDir, loadDefaults: false)
        storage.bookSources = [unsupported, protectedUnsupported, dupHttp, dupHttps, failing, healthy]
        storage.saveBookSources()

        let outcome = try storage.applySourceCleanup(plan, options: .all)
        XCTAssertEqual(outcome.removed, 2)
        XCTAssertEqual(outcome.disabled, 1)
        XCTAssertTrue(storage.hasSourceResetSnapshot)
        XCTAssertTrue(storage.bookSources.contains { $0.bookSourceUrl == "https://protected.invalid" })
        XCTAssertTrue(storage.bookSources.contains { $0.bookSourceUrl == "https://same.invalid" })
        XCTAssertEqual(storage.bookSources.first { $0.bookSourceUrl == "https://failing.invalid" }?.enabled, false)

        // Undo restores the removed sources cleanly
        let restoredCount = try storage.restoreSourcesFromLastResetSnapshot()
        XCTAssertEqual(restoredCount, 6)
    }

    // MARK: - 5. Three-Stage Deep Source Validation

    func testThreeStageValidationClassifiesPassAndEachFailureStage() async throws {
        let sPass = makeTestSource(1)
        let sSearchFail = makeTestSource(2)
        let sTocFail = makeTestSource(3)
        let sContentFail = makeTestSource(4)
        let sDisabled = makeTestSource(5, enabled: false)

        let longText = String(repeating: "正文内容", count: 25)
        let results = try await SourceDeepValidation.validate(
            sources: [sPass, sSearchFail, sTocFail, sContentFail, sDisabled],
            keyword: "斗罗大陆",
            concurrency: 3,
            search: { src, _ in
                if src.bookSourceUrl == sDisabled.bookSourceUrl { XCTFail("Disabled source must be skipped") }
                if src.bookSourceUrl == sSearchFail.bookSourceUrl { return [] }
                return [makeTestBook(title: "斗罗大陆", sourceIndex: 1)]
            },
            toc: { _, src in
                if src.bookSourceUrl == sTocFail.bookSourceUrl { return [] }
                return [Chapter(index: 0, title: "第一章", url: "https://example.invalid/c1")]
            },
            content: { _, _, src, _ in
                if src.bookSourceUrl == sContentFail.bookSourceUrl { return "太短" }
                return longText
            }
        )

        let byURL = Dictionary(uniqueKeysWithValues: results.map { ($0.sourceURL, $0) })
        XCTAssertEqual(results.count, 4)
        XCTAssertNil(byURL[sPass.bookSourceUrl]?.failedStage)
        XCTAssertEqual(byURL[sSearchFail.bookSourceUrl]?.failedStage, .search)
        XCTAssertEqual(byURL[sTocFail.bookSourceUrl]?.failedStage, .toc)
        XCTAssertEqual(byURL[sContentFail.bookSourceUrl]?.failedStage, .content)
        XCTAssertNil(byURL[sDisabled.bookSourceUrl])

        let tracker = SourceHealthTracker(defaults: try isolatedDefaults("probe"), storageKey: "probe_health")
        tracker.recordProbe(sourceURL: sContentFail.bookSourceUrl, failedStage: .content, latencyMs: 500)
        XCTAssertEqual(tracker.record(for: sContentFail.bookSourceUrl)?.lastProbeFailure, SourceProbeStage.content.rawValue)
        tracker.recordProbe(sourceURL: sContentFail.bookSourceUrl, failedStage: nil, latencyMs: 200)
        XCTAssertNil(tracker.record(for: sContentFail.bookSourceUrl)?.lastProbeFailure)
    }

    // MARK: - 6. Private Source Subscriptions & Backup Merge

    @MainActor
    func testSourceSubscriptionStoreLifecycleAndBackupRoundTrip() throws {
        let defaults = try isolatedDefaults("subs")
        let store = SourceSubscriptionStore(defaults: defaults, storageKey: SourceSubscriptionStore.defaultStorageKey)

        XCTAssertFalse(store.add(url: "ftp://invalid.example/sources.json"))
        XCTAssertTrue(store.add(url: "https://gateway.invalid/secret/sources.json", name: "私有书源"))
        XCTAssertFalse(store.add(url: "https://gateway.invalid/secret/sources.json"))
        XCTAssertEqual(store.subscriptions.count, 1)
        XCTAssertTrue(store.isDue(store.subscriptions[0]))

        let freshSub = SourceSubscription(url: "https://gateway.invalid/secret/sources.json", name: "私有书源", lastUpdatedAt: Date())
        XCTAssertFalse(store.isDue(freshSub))

        let backupDefaults = try isolatedDefaults("subs_backup")
        let rootDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("V501SubBackup_\(UUID().uuidString)", isDirectory: true)
        let cacheDir = rootDir.appendingPathComponent("cache", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: rootDir) }

        let storageA = StorageManager(defaults: defaults, cacheDirectoryURL: cacheDir, loadDefaults: false)
        let json = try XCTUnwrap(storageA.exportFullBackupJSON())

        let storageB = StorageManager(defaults: backupDefaults, cacheDirectoryURL: cacheDir, loadDefaults: false)
        _ = try storageB.restoreFromBackupJSON(json)
        let restoredSubs = SourceSubscriptionStore.readPersistedSnapshot(from: backupDefaults)
        XCTAssertEqual(restoredSubs.map(\.url), ["https://gateway.invalid/secret/sources.json"])
    }

    // MARK: - 7. Automatic Chapter Failover

    func testChapterFailoverBorrowsFromTrustedAlternativeSource() async throws {
        let primaryBook = makeTestBook(title: "诡秘之主", author: "爱潜水的乌贼", sourceIndex: 1)
        let brokenSource = makeTestSource(1)
        let wrongAuthorSource = makeTestSource(2)
        let healthySource = makeTestSource(3)
        let chapter = Chapter(index: 10, title: "第11章 真实造物主", url: "https://source1.invalid/c11")
        let fullText = String(repeating: "克莱恩睁开双眼，窗外雾气弥漫。", count: 8)

        let borrowed = try await ChapterFailoverService.borrow(
            book: primaryBook,
            chapter: chapter,
            chapterIndex: 10,
            sources: [brokenSource, wrongAuthorSource, healthySource],
            excluding: brokenSource.bookSourceUrl,
            search: { src, _ in
                if src.bookSourceUrl == brokenSource.bookSourceUrl { XCTFail("Excluded source must not be searched") }
                if src.bookSourceUrl == wrongAuthorSource.bookSourceUrl {
                    return [makeTestBook(title: "诡秘之主", author: "佚名", sourceIndex: 2)]
                }
                return [makeTestBook(title: "诡秘之主", author: "爱潜水的乌贼", sourceIndex: 3)]
            },
            toc: { _, _ in
                [
                    Chapter(index: 0, title: "第1章 绯红", url: "https://source3.invalid/c1"),
                    Chapter(index: 1, title: "第十一章 真实造物主", url: "https://source3.invalid/c11")
                ]
            },
            content: { ch, _, _, _ in
                XCTAssertEqual(ch.url, "https://source3.invalid/c11")
                return fullText
            }
        )

        XCTAssertEqual(borrowed?.sourceURL, healthySource.bookSourceUrl)
        XCTAssertEqual(borrowed?.text, fullText)

        // Reject mismatched chapter numbers with same 2-char chapter name
        let conflictChapters = [
            Chapter(index: 0, title: "第10章 战斗", url: "https://source3.invalid/c10"),
            Chapter(index: 1, title: "第12章 战斗", url: "https://source3.invalid/c12")
        ]
        XCTAssertNil(ChapterFailoverService.matchChapterIndex(title: "第11章 战斗", in: conflictChapters, nearIndex: 1))

        // Unknown author must short-circuit before hitting any source
        let unknownAuthorBook = makeTestBook(title: "诡秘之主", author: "佚名", sourceIndex: 1)
        let skippedBorrow = try await ChapterFailoverService.borrow(
            book: unknownAuthorBook,
            chapter: chapter,
            chapterIndex: 10,
            sources: [healthySource],
            excluding: brokenSource.bookSourceUrl,
            search: { _, _ in
                XCTFail("Unknown-author book must not launch failover searches")
                return []
            }
        )
        XCTAssertNil(skippedBorrow)
    }
}
