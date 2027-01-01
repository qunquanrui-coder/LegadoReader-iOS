import XCTest
import Foundation
@testable import LegadoReader

private final class V630WebDAVStubURLProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

final class V630FinalEditionTests: XCTestCase {
    private var tempDirs: [URL] = []
    private var suites: [String] = []

    override func tearDown() {
        V630WebDAVStubURLProtocol.handler = nil
        EdgeNeuralTTS.shared.resetCircuitBreaker()
        for suite in suites {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }
        suites.removeAll()
        for dir in tempDirs {
            try? FileManager.default.removeItem(at: dir)
        }
        tempDirs.removeAll()
        super.tearDown()
    }

    private func makeIsolatedEnvironment(_ label: String) throws -> (defaults: UserDefaults, dir: URL) {
        let suite = "V630FinalEditionTests.\(label).\(UUID().uuidString)"
        suites.append(suite)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("V630_\(label)_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempDirs.append(dir)
        return (defaults, dir)
    }

    @MainActor
    private func waitUntil(timeout: TimeInterval = 5.0, condition: @escaping () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() >= deadline {
                XCTFail("Timed out waiting for condition")
                return
            }
            try await Task.sleep(nanoseconds: 15_000_000)
        }
    }

    // MARK: - 1. Search Auto-Continue Past 120 Sources When Zero Exact Matches

    @MainActor
    func testSearchSessionContinuesPast120SourcesWhenZeroExactMatchesAndMatchesAuthor() async throws {
        let sources = (0..<200).map { i in
            BookSource(
                bookSourceName: "测试源\(i)",
                bookSourceUrl: "https://src\(i).invalid",
                searchUrl: "/search?q={{key}}",
                ruleSearch: RuleSearch(bookList: ".item", name: ".t", bookUrl: ".u")
            )
        }

        let session = SourceSearchSession(batchSize: 40, concurrency: 10, minExactMatches: 3, maxZeroExactBatches: 15) { src, _ in
            let idx = Int(src.bookSourceName.filter(\.isNumber)) ?? 0
            if idx == 150 {
                return [Book(
                    title: "暴风城打工实录",
                    author: "艾泽拉斯打工人",
                    sourceUrl: src.bookSourceUrl,
                    sourceName: src.bookSourceName,
                    bookUrl: "\(src.bookSourceUrl)/book/exact"
                )]
            }
            return [Book(
                title: "天庭打工实录\(idx)",
                author: "杂项作者\(idx)",
                sourceUrl: src.bookSourceUrl,
                sourceName: src.bookSourceName,
                bookUrl: "\(src.bookSourceUrl)/book/fuzzy-\(idx)"
            )]
        }

        session.start(keyword: "暴风城打工实录", sources: sources)
        try await waitUntil { !session.isSearching }

        XCTAssertEqual(session.finished, 160, "Zero-exact-match search must scan past 120 sources until the batch with the exact match completes")
        XCTAssertTrue(session.results.contains(where: { $0.title == "暴风城打工实录" }))
        XCTAssertTrue(session.hasMore)

        // Exact author match also counts as an exact match and stops within normal batch budget.
        let authorSession = SourceSearchSession(batchSize: 2, concurrency: 2, minExactMatches: 1, maxZeroExactBatches: 15) { src, _ in
            let idx = Int(src.bookSourceName.filter(\.isNumber)) ?? 0
            return [Book(
                title: "不同书名\(idx)",
                author: idx == 0 ? "耳根" : "其他作者",
                sourceUrl: src.bookSourceUrl,
                sourceName: src.bookSourceName,
                bookUrl: "\(src.bookSourceUrl)/author/\(idx)"
            )]
        }
        authorSession.start(keyword: "耳根", sources: Array(sources.prefix(8)))
        try await waitUntil { !authorSession.isSearching }
        XCTAssertEqual(authorSession.finished, 2)
    }

    // MARK: - 2. 751-Byte Bundled Source replaceRegex Fix

    func testLongReplaceRegexUpTo2048BytesSucceedsWithoutPoisoningContentParse() throws {
        let longAdAlternation = (0..<35).map { "测试广告站点标记\($0)" }.joined(separator: "|")
        XCTAssertGreaterThan(longAdAlternation.utf8.count, 512)
        XCTAssertLessThan(longAdAlternation.utf8.count, 2048)

        let source = BookSource(
            bookSourceName: "长正则书源",
            bookSourceUrl: "https://longregex.invalid",
            ruleContent: RuleContent(
                content: "#content",
                replaceRegex: "##\(longAdAlternation)##"
            )
        )
        let html = """
        <html><body><div id="content">
        <p>第一段正文内容非常完整。测试广告站点标记12</p>
        <p>第二段继续推进剧情，测试广告站点标记28不应破坏整章解析。</p>
        </div></body></html>
        """

        let baseURL = try XCTUnwrap(URL(string: "https://longregex.invalid/chapter/1.html"))
        let parsed = try LegadoParser.shared.parseContent(
            html: html,
            baseUrl: baseURL,
            source: source,
            bookTitle: "测试书"
        )
        XCTAssertTrue(parsed.contains("第一段正文内容非常完整"))
        XCTAssertTrue(parsed.contains("第二段继续推进剧情"))
        XCTAssertFalse(parsed.contains("测试广告站点标记12"))
        XCTAssertFalse(parsed.contains("测试广告站点标记28"))
    }

    // MARK: - 3. Lightweight ChapterContentCache Sidecar Index & Tamper Detection

    func testChapterContentCacheSidecarIndexAndTamperVerification() throws {
        let (_, dir) = try makeIsolatedEnvironment("cache_index")
        let cache = ChapterContentCache(directory: dir)
        let bookId = "book_v630_cache"
        let sourceURL = "https://cache.invalid"

        for i in 0..<3 {
            let content = CompleteChapterContent(
                text: "第\(i + 1)章正文内容，完整无缺。",
                chapterURL: "https://cache.invalid/c/\(i)",
                sourceURL: sourceURL,
                pageCount: 1
            )
            XCTAssertTrue(cache.save(content, bookId: bookId, chapterIndex: i))
        }

        XCTAssertTrue(cache.isCached(bookId: bookId, chapterIndex: 0, chapterURL: "https://cache.invalid/c/0", sourceURL: sourceURL))
        XCTAssertFalse(cache.isCached(bookId: bookId, chapterIndex: 0, chapterURL: "https://cache.invalid/c/wrong", sourceURL: sourceURL))

        let chapters = (0..<3).map { Chapter(index: $0, title: "第\($0 + 1)章", url: "https://cache.invalid/c/\($0)") }
        XCTAssertEqual(cache.cachedChapterIndices(bookId: bookId, sourceURL: sourceURL, chapters: chapters), Set([0, 1, 2]))

        let indexURL = dir
            .appendingPathComponent(CachePathSafety.directoryComponent(for: bookId), isDirectory: true)
            .appendingPathComponent("cache_index.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: indexURL.path))

        // Externally corrupt chapter 1 on disk; stat mismatch must invalidate the sidecar entry.
        let ch1URL = dir
            .appendingPathComponent(CachePathSafety.directoryComponent(for: bookId), isDirectory: true)
            .appendingPathComponent("1.json")
        try Data("{\"corrupt\":true}".utf8).write(to: ch1URL, options: .atomic)
        ChapterContentCache.invalidateMemoryIndex(for: dir)

        XCTAssertFalse(cache.isCached(bookId: bookId, chapterIndex: 1, chapterURL: "https://cache.invalid/c/1", sourceURL: sourceURL))
        XCTAssertEqual(cache.cachedChapterIndices(bookId: bookId, sourceURL: sourceURL, chapters: chapters), Set([0, 2]))

        cache.removeChapter(bookId: bookId, chapterIndex: 2)
        XCTAssertFalse(cache.isCached(bookId: bookId, chapterIndex: 2, chapterURL: "https://cache.invalid/c/2", sourceURL: sourceURL))
    }

    // MARK: - 4. Cooperative @MainActor Pagination Matches Sync & Caches Heights

    @MainActor
    func testCooperativeAsyncPaginationMatchesSyncPaginatorAndCachesMeasuredHeights() async throws {
        let style = ReaderPageStyle(config: .default)
        let viewport = CGSize(width: CGFloat(340), height: CGFloat(520))
        let paragraphs = (0..<12).map { idx in
            "第\(idx + 1)段：青石古道蜿蜒向前，山风卷起松涛阵阵。👩🏽‍💻 " + String(repeating: "纸页间透着淡淡的墨香。", count: 14)
        }

        let syncPages = ReaderPaginator.paginate(paragraphs: paragraphs, chapterTitle: "第一章 分片测试", style: style, viewport: viewport)
        let asyncPages = try await ReaderPaginator.paginateAsync(paragraphs: paragraphs, chapterTitle: "第一章 分片测试", style: style, viewport: viewport)

        XCTAssertEqual(asyncPages, syncPages)
        XCTAssertGreaterThan(asyncPages.count, 1)
        XCTAssertNotNil(asyncPages.first?.titleHeight)
        for page in asyncPages {
            for item in page.items {
                XCTAssertNotNil(item.measuredHeight)
                XCTAssertGreaterThan(item.measuredHeight ?? 0, 0)
            }
        }
    }

    // MARK: - 5. EdgeNeuralTTS Circuit Breaker, XML C0 Filtering & <break> Toggle

    func testEdgeNeuralTTSControlCharFilterBreakToggleAndCircuitBreaker() {
        let dirty = "开场\u{0000}\u{0007}\u{000B}\u{001F}正文&<测试>\n第二行"
        let escaped = ExpressiveVoiceTurn.escapeXML(dirty)
        XCTAssertEqual(escaped, "开场正文&amp;&lt;测试&gt;\n第二行")

        let turn = ExpressiveVoiceTurn(voice: .yunxi, segments: [
            ExpressiveProsodySegment(
                text: "第一章 开卷",
                role: .narration,
                emotion: .neutral,
                pitchHz: 0,
                rateDeltaPercent: 0,
                volumeDeltaPercent: 0,
                pauseAfterMs: 680
            )
        ])
        XCTAssertTrue(turn.buildSSML(baseRateMultiplier: 1.0, includeBreakTags: true).contains("<break time='680ms'/>"))
        XCTAssertFalse(turn.buildSSML(baseRateMultiplier: 1.0, includeBreakTags: false).contains("<break"))
        XCTAssertTrue(turn.buildSSML(baseRateMultiplier: Float.nan, includeBreakTags: false).contains("rate='+0%'"))

        let tts = EdgeNeuralTTS.shared
        tts.resetCircuitBreaker()
        XCTAssertFalse(tts.isCircuitOpen())
        let now = Date()
        tts.recordFailure(error: URLError(.notConnectedToInternet), now: now)
        XCTAssertTrue(tts.isCircuitOpen(now: now.addingTimeInterval(5)))
        XCTAssertFalse(tts.isCircuitOpen(now: now.addingTimeInterval(35)))
        tts.recordSuccess()
        XCTAssertFalse(tts.isCircuitOpen(now: now))
    }

    // MARK: - 6. WebDAV Strong ETag, 412 Retry & URL/Response Hardening

    @MainActor
    func testWebDAVStrongETagIfMatch412RetryAndHardenedValidation() async throws {
        let url = try XCTUnwrap(URL(string: "https://dav.invalid/root/backup.json"))
        let strongResp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["ETag": "\"v1-strong\""])!
        let weakResp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["ETag": "W/\"v1-weak\""])!
        XCTAssertEqual(WebDAVSyncManager.strongETag(from: strongResp), "\"v1-strong\"")
        XCTAssertNil(WebDAVSyncManager.strongETag(from: weakResp))

        let (defaults, dir) = try makeIsolatedEnvironment("webdav_etag")
        let storage = StorageManager(
            defaults: defaults,
            cacheDirectoryURL: dir.appendingPathComponent("cache", isDirectory: true),
            storageDirectoryURL: dir.appendingPathComponent("store", isDirectory: true),
            bundledSources: []
        )
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [V630WebDAVStubURLProtocol.self]
        let network = NetworkManager(configuration: config, maxResponseBytes: 4 * 1024 * 1024)
        let webdav = WebDAVSyncManager(defaults: defaults, configKey: "V630WebDAVCfg", network: network)

        // Reject embedded credentials, query strings, and fragments in serverURL.
        for badURL in ["https://user:pass@dav.invalid/dav/", "https://dav.invalid/dav/?x=1", "https://dav.invalid/dav/#frag"] {
            webdav.config.serverURL = badURL
            XCTAssertThrowsError(try webdav.resolvedBaseURL(), "Must reject \(badURL)")
        }

        webdav.config = WebDAVConfig(serverURL: "https://dav.invalid/dav/", username: "u", remoteDirectory: "Sync", remoteFileName: "backup.json")

        // testConnection rejects HTML 200 portal page.
        V630WebDAVStubURLProtocol.handler = { req in
            let reqURL = try XCTUnwrap(req.url)
            return (HTTPURLResponse(url: reqURL, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "text/html; charset=utf-8"])!, Data("<html>login</html>".utf8))
        }
        do {
            _ = try await webdav.testConnection(passwordOverride: "secret")
            XCTFail("HTML 200 must not pass WebDAV testConnection")
        } catch WebDAVSyncError.serverError(200) {
            // Expected
        }

        // Seed local Book C; remote initially has Book A (etag-1), then another device adds Book B (etag-2) causing 412 on first PUT.
        let bookC = Book(title: "本地新书C", author: "作者C", sourceUrl: "https://s.invalid", sourceName: "S", bookUrl: "https://s.invalid/c")
        storage.addBookToShelf(bookC)

        let bookA = Book(title: "云端书A", author: "作者A", sourceUrl: "https://s.invalid", sourceName: "S", bookUrl: "https://s.invalid/a")
        let bookB = Book(title: "并发书B", author: "作者B", sourceUrl: "https://s.invalid", sourceName: "S", bookUrl: "https://s.invalid/b")
        let remotePayload1 = StorageManager.FullBackupPayload(
            bookshelf: [bookA],
            bookSources: [],
            readerConfig: .default,
            lastReadBookId: bookA.id,
            positionMap: [:],
            chapterTitleMap: [:]
        )
        let remotePayload2 = StorageManager.FullBackupPayload(
            bookshelf: [bookA, bookB],
            bookSources: [],
            readerConfig: .default,
            lastReadBookId: bookB.id,
            positionMap: [:],
            chapterTitleMap: [:]
        )
        let remoteData1 = try JSONEncoder().encode(remotePayload1)
        let remoteData2 = try JSONEncoder().encode(remotePayload2)

        var getCount = 0
        var seenIfMatches: [String] = []
        V630WebDAVStubURLProtocol.handler = { req in
            let reqURL = try XCTUnwrap(req.url)
            let method = req.httpMethod ?? "GET"
            if method == "PROPFIND" {
                let xml = Data("<?xml version=\"1.0\"?><multistatus><response><status>HTTP/1.1 200 OK</status></response></multistatus>".utf8)
                return (HTTPURLResponse(url: reqURL, statusCode: 207, httpVersion: "HTTP/1.1", headerFields: nil)!, xml)
            }
            if method == "GET" {
                getCount += 1
                if getCount == 1 {
                    return (HTTPURLResponse(url: reqURL, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["ETag": "\"etag-1\""])!, remoteData1)
                }
                return (HTTPURLResponse(url: reqURL, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["ETag": "\"etag-2\""])!, remoteData2)
            }
            if method == "PUT" {
                let ifMatch = req.value(forHTTPHeaderField: "If-Match") ?? ""
                seenIfMatches.append(ifMatch)
                if ifMatch == "\"etag-1\"" {
                    return (HTTPURLResponse(url: reqURL, statusCode: 412, httpVersion: "HTTP/1.1", headerFields: nil)!, Data())
                }
                return (HTTPURLResponse(url: reqURL, statusCode: 201, httpVersion: "HTTP/1.1", headerFields: ["ETag": "\"etag-3\""])!, Data())
            }
            return (HTTPURLResponse(url: reqURL, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!, Data())
        }

        _ = try await webdav.smartSync(storage: storage, passwordOverride: "secret")
        XCTAssertEqual(seenIfMatches, ["\"etag-1\"", "\"etag-2\""])
        let titles = Set(storage.bookshelf.map(\.title))
        XCTAssertEqual(titles, Set(["云端书A", "并发书B", "本地新书C"]))
    }

    // MARK: - 7. ReadingNotesStore File Migration & Deterministic Dedup Tombstones

    @MainActor
    func testReadingNotesStoreFileMigrationAndSupersededDedupTombstone() throws {
        let (defaults, dir) = try makeIsolatedEnvironment("notes_file")
        let bmKey = "V630_BM_Key"
        let hlKey = "V630_HL_Key"
        let bookKey = "仙逆_耳根"
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        let legacyBM = ReadingBookmark(id: "bm-a", bookKey: bookKey, chapterIndex: 2, chapterTitle: "第三章", paragraphIndex: 5, excerpt: "旧书签", createdAt: t0)
        let legacyHL = ReadingHighlight(id: "hl-a", bookKey: bookKey, chapterIndex: 2, chapterTitle: "第三章", paragraphIndex: 5, quote: "原文", note: "批注", tint: .amber, createdAt: t0)
        defaults.set(try JSONEncoder().encode([legacyBM]), forKey: bmKey)
        defaults.set(try JSONEncoder().encode([legacyHL]), forKey: hlKey)

        let store = ReadingNotesStore(defaults: defaults, bookmarksKey: bmKey, highlightsKey: hlKey, directoryURL: dir)
        XCTAssertEqual(store.bookmarks.count, 1)
        XCTAssertEqual(store.highlights.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("reading_bookmarks.json").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("reading_highlights.json").path))
        XCTAssertNil(defaults.object(forKey: bmKey), "Legacy UserDefaults bookmark key must be removed after verified file migration")
        XCTAssertNil(defaults.object(forKey: hlKey), "Legacy UserDefaults highlight key must be removed after verified file migration")

        // Incoming ±1 bookmark with identical timestamp and higher ID wins deterministically and tombstones loser.
        let incomingBM = ReadingBookmark(id: "bm-z", bookKey: bookKey, chapterIndex: 2, chapterTitle: "第三章", paragraphIndex: 6, excerpt: "新书签", createdAt: t0)
        ReadingNotesStore.mergePersistedBackup(
            bookmarks: [incomingBM],
            highlights: [],
            into: defaults,
            bookmarksKey: bmKey,
            highlightsKey: hlKey,
            directoryURL: dir
        )
        store.reloadFromDefaults()
        XCTAssertEqual(store.bookmarks.map(\.id), ["bm-z"])
        let tombstones = SyncTombstoneStore.read(from: defaults)
        XCTAssertTrue(tombstones.activeDeletedBookmarkIDs.contains("bm-a"))
    }

    // MARK: - 8. SSRF Guard Allows LAN NAS & Blocks Loopback/Metadata

    func testNetworkSafetyBlocksLoopbackAndMetadataWhileAllowingRFC1918LAN() throws {
        let blocked = [
            "http://127.0.0.1/dav",
            "http://localhost:8080/dav",
            "http://169.254.169.254/latest/meta-data/",
            "http://0.0.0.0/secret",
            "http://[::1]/dav",
            "http://[::ffff:127.0.0.1]/dav",
            "http://2130706433/dav",
            "http://100.100.100.200/latest/meta-data/"
        ]
        for raw in blocked {
            let url = try XCTUnwrap(URL(string: raw))
            XCTAssertThrowsError(try NetworkManager.validateHTTPURL(url), "Must block \(raw)")
        }

        let allowed = [
            "http://192.168.1.10:5005/dav/",
            "http://10.0.0.2/dav/",
            "https://synology.local/dav/",
            "https://dav.jianguoyun.com/dav/"
        ]
        for raw in allowed {
            let url = try XCTUnwrap(URL(string: raw))
            XCTAssertNoThrow(try NetworkManager.validateHTTPURL(url), "Must allow \(raw)")
        }
    }

    // MARK: - 9. Single-Chapter Progress, Legacy Theme Matching & Book-Scoped Purify

    func testSingleChapterProgressLegacyThemeToneAndBookScopedPurify() throws {
        XCTAssertEqual(ReaderView.readingProgressPercent(chapterIndex: 0, totalChapters: 1, intraChapterFraction: 0.25), 25.0, accuracy: 0.01)
        XCTAssertEqual(ReaderView.readingProgressPercent(chapterIndex: 0, totalChapters: 1, intraChapterFraction: 1.0), 100.0, accuracy: 0.01)
        XCTAssertEqual(ReaderView.readingProgressPercent(chapterIndex: 9, totalChapters: 10, intraChapterFraction: 0.5), 95.0, accuracy: 0.01)

        XCTAssertEqual(AppGlassTheme.celadonJade.matchingTone(isDark: true), .cinnabarInk)
        XCTAssertEqual(AppGlassTheme.cinnabarInk.matchingTone(isDark: false), .celadonJade)
        XCTAssertEqual(AppGlassTheme.xuanPaperGold.matchingTone(isDark: false), .xuanPaperGold)

        let (defaults, _) = try makeIsolatedEnvironment("purify_scope")
        let engine = PurifyRuleEngine(defaults: defaults, rulesKey: "r", enabledKey: "e")
        engine.rules = [
            PurifyRule(name: "专属广告", pattern: "专属水印", replacement: "", isRegex: false, scope: "测试小说"),
            PurifyRule(name: "膨胀炸弹", pattern: "(.+)", replacement: String(repeating: "$0", count: 8), isRegex: true)
        ]
        let prose = "青石古道蜿蜒向前，山风卷起松涛阵阵，远山如黛，云雾在山谷间缓缓流动。专属水印这一段正文足够长用于验证防膨胀熔断。"
        let expectedCleaned = "青石古道蜿蜒向前，山风卷起松涛阵阵，远山如黛，云雾在山谷间缓缓流动。这一段正文足够长用于验证防膨胀熔断。"
        let cleanedTarget = engine.purify(prose, bookTitle: "测试小说")
        XCTAssertEqual(cleanedTarget, expectedCleaned)
        let untouchedOther = engine.purify(prose, bookTitle: "另一本书")
        XCTAssertEqual(untouchedOther, prose)

        // Direct boundedRegexReplace $0-expansion overflow guard.
        let boomRegex = try NSRegularExpression(pattern: "(.+)")
        let boomInput = String(repeating: "甲", count: 1000)
        let boomOut = PurifyRuleEngine.boundedRegexReplace(
            in: boomInput,
            regex: boomRegex,
            template: String(repeating: "$0", count: 8),
            maxOutputUTF16Length: 5_000
        )
        XCTAssertNil(boomOut, "Excessive $0 backreference expansion must abort and return nil")
    }
}
