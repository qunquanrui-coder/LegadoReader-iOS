import XCTest
@testable import LegadoReader

private final class V621StubURLProtocol: URLProtocol {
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
            if !data.isEmpty {
                client?.urlProtocol(self, didLoad: data)
            }
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

final class V621RegressionTests: XCTestCase {
    private func makeIsolatedPaths(_ name: String) throws -> (UserDefaults, URL, URL) {
        let suite = "V621Tests.\(name).\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        let cache = root.appendingPathComponent("cache", isDirectory: true)
        let store = root.appendingPathComponent("store", isDirectory: true)
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        return (defaults, cache, store)
    }

    // MARK: - AUD-30: Exact TOC Page Limit Without Next Page Must Stay Complete

    func testTocExactPageLimitWithoutNextPageIsComplete() async throws {
        let page1 = "https://v621-toc.invalid/book/1.html"
        let page2 = "https://v621-toc.invalid/book/2.html"
        let pages: [String: String] = [
            page1: "<html><body><div id='list'><a href='/c/1.html'>第1章 甲</a></div><a class='next' href='\(page2)'>下一页</a></body></html>",
            page2: "<html><body><div id='list'><a href='/c/2.html'>第2章 乙</a></div></body></html>"
        ]
        let source = BookSource(
            bookSourceName: "ExactLimitSource",
            bookSourceUrl: "https://v621-toc.invalid",
            ruleToc: RuleToc(chapterList: "#list a", chapterName: "text", chapterUrl: "href", nextTocUrl: "a.next@href")
        )
        let result = try await LegadoParser.shared.fetchToc(
            bookUrl: page1,
            source: source,
            maxPages: 2,
            fetchPage: { url, _ in
                guard let html = pages[url], let parsed = URL(string: url) else {
                    throw URLError(.badURL)
                }
                return (html, parsed)
            }
        )
        XCTAssertTrue(result.complete, "A TOC whose final page has no next link must be marked complete even when pagesFetched == maxPages")
        XCTAssertEqual(result.pagesFetched, 2)
        XCTAssertEqual(result.chapters.count, 2)
    }

    // MARK: - AUD-37: Incomplete TOC Snapshot Must Not Overwrite Complete Cache

    func testTocCacheDoesNotDowngradeCompleteSnapshotWithIncompleteFetch() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("V621TocCache_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }

        let cache = TocCache(directory: dir)
        let fullChapters = (0..<5).map { idx in
            Chapter(index: idx, title: "第\(idx + 1)章", url: "https://fixture.invalid/c/\(idx + 1)")
        }
        let partialChapters = Array(fullChapters.prefix(2))

        XCTAssertTrue(cache.save(bookId: "b1", sourceURL: "https://fixture.invalid", bookURL: "https://fixture.invalid/b1", chapters: fullChapters, complete: true))
        XCTAssertFalse(cache.save(bookId: "b1", sourceURL: "https://fixture.invalid", bookURL: "https://fixture.invalid/b1", chapters: partialChapters, complete: false))

        let saved = try XCTUnwrap(cache.read(bookId: "b1", sourceURL: "https://fixture.invalid", bookURL: "https://fixture.invalid/b1"))
        XCTAssertTrue(saved.complete)
        XCTAssertEqual(saved.chapters.count, 5)
    }

    // MARK: - BOM Support, Clear RespondTimes, Write-Lock Guards (AUD-11, AUD-13, AUD-24)

    @MainActor
    func testImportSourcesStripsUTF8BOMAndClearRespondTimesResetsTimings() throws {
        let (defaults, cache, storeDir) = try makeIsolatedPaths("bom_and_respond_time")
        let storage = StorageManager(defaults: defaults, cacheDirectoryURL: cache, storageDirectoryURL: storeDir, bundledSources: [])
        let bomJSON = "\u{FEFF}" + #"[{"bookSourceName":"BOM测试源","bookSourceUrl":"https://bom-src.invalid","searchUrl":"/s?q={{key}}"}]"#

        let report = try storage.importSourcesFromJSON(jsonString: bomJSON)
        XCTAssertEqual(report.added, 1)
        XCTAssertEqual(storage.bookSources.count, 1)

        storage.bookSources[0].respondTime = 99999
        storage.saveBookSources()
        XCTAssertEqual(storage.bookSources[0].respondTime, 99999)

        storage.clearSourceRespondTimes()
        XCTAssertNil(storage.bookSources[0].respondTime)
    }

    @MainActor
    func testApplySourceCleanupThrowsWhenBookSourcesWriteLocked() throws {
        let (defaults, cache, storeDir) = try makeIsolatedPaths("cleanup_write_lock")
        try FileManager.default.createDirectory(at: storeDir, withIntermediateDirectories: true)
        try Data("[corrupt-sources".utf8).write(to: storeDir.appendingPathComponent("book_sources.json"))

        let storage = StorageManager(defaults: defaults, cacheDirectoryURL: cache, storageDirectoryURL: storeDir, bundledSources: [])
        XCTAssertTrue(storage.isBookSourcesWriteLocked)

        var plan = SourceCleanupPlan()
        plan.failingURLs = ["https://dead.invalid"]
        XCTAssertThrowsError(try storage.applySourceCleanup(plan, options: .all))
    }

    @MainActor
    func testRestoreFromBackupDoesNotMutateLockedBookshelfWhenOnlySourcesUnlock() throws {
        let (defaults, cache, storeDir) = try makeIsolatedPaths("dual_lock_partial_unlock")
        try FileManager.default.createDirectory(at: storeDir, withIntermediateDirectories: true)
        try Data("{corrupt-shelf".utf8).write(to: storeDir.appendingPathComponent("bookshelf.json"))
        try Data("[corrupt-sources".utf8).write(to: storeDir.appendingPathComponent("book_sources.json"))

        let storage = StorageManager(defaults: defaults, cacheDirectoryURL: cache, storageDirectoryURL: storeDir, bundledSources: [])
        XCTAssertTrue(storage.isBookshelfWriteLocked)
        XCTAssertTrue(storage.isBookSourcesWriteLocked)

        let incomingSource = BookSource(bookSourceName: "解锁源", bookSourceUrl: "https://unlock-src.invalid", searchUrl: "/s?q={{key}}")
        let payload = StorageManager.FullBackupPayload(
            bookshelf: [],
            bookSources: [incomingSource],
            readerConfig: .default,
            lastReadBookId: nil,
            positionMap: [:],
            chapterTitleMap: [:]
        )
        let json = String(decoding: try JSONEncoder().encode(payload), as: UTF8.self)
        let outcome = try storage.restoreFromBackupJSON(json, applyTombstones: true)

        XCTAssertEqual(outcome.sourcesCount, 1)
        XCTAssertFalse(storage.isBookSourcesWriteLocked, "Non-empty backup sources should unlock sources store")
        XCTAssertTrue(storage.isBookshelfWriteLocked, "Empty backup bookshelf must leave corrupted bookshelf write-locked")
    }

    // MARK: - AUD-38: LegadoJSONPath Deterministic Dict Wildcard & Bounded Slice

    func testLegadoJSONPathWildcardDictIsDeterministicAndSliceEnforcesCap() throws {
        let dictJSON = #"{"map":{"z":"last","a":"first","m":"middle"}}"#
        let root = try XCTUnwrap(LegadoJSONPath.parseJSON(from: dictJSON))
        let values = LegadoJSONPath.selectNodes(from: root, path: "$.map[*]").compactMap { $0 as? String }
        XCTAssertEqual(values, ["first", "middle", "last"])

        let bigArray = Array(repeating: 1, count: 60_000)
        let sliced = LegadoJSONPath.selectNodes(from: ["items": bigArray], path: "$.items[0:60000]")
        XCTAssertEqual(sliced.count, 50_000)
    }

    // MARK: - AUD-44: ReaderLayoutPolicy Non-Finite Guard

    func testReaderLayoutPolicyGuardsNonFiniteSizes() {
        XCTAssertEqual(
            ReaderLayoutPolicy.presentation(size: CGSize(width: CGFloat.infinity, height: 800), preferred: .duoSpread, autoSpread: true, fontSize: 18, spineWidth: 24),
            .scroll
        )
        XCTAssertEqual(
            ReaderLayoutPolicy.presentation(size: CGSize(width: 900, height: CGFloat.nan), preferred: .horizontalSlide, autoSpread: false, fontSize: 18, spineWidth: 24),
            .scroll
        )
        XCTAssertEqual(
            ReaderLayoutPolicy.presentation(size: CGSize(width: 900, height: 700), preferred: .horizontalSlide, autoSpread: false, fontSize: CGFloat.nan, spineWidth: 24),
            .scroll
        )
    }

    // MARK: - AUD-50: ChapterTextFormatter Matches Chinese & Arabic Numerals for Single-Char Names

    func testChapterTextFormatterMatchesChineseAndArabicNumeralsWithSingleCharName() {
        let chapters = [
            Chapter(index: 0, title: "第1章 始", url: "https://src.invalid/1"),
            Chapter(index: 1, title: "第315章 逃", url: "https://src.invalid/315"),
            Chapter(index: 2, title: "第316章 追", url: "https://src.invalid/316")
        ]
        XCTAssertEqual(ChapterTextFormatter.chapterNumberValue("第三百一十五章 逃"), 315)
        XCTAssertEqual(ChapterTextFormatter.chapterNumberValue("第315章 逃"), 315)
        XCTAssertEqual(ChapterTextFormatter.bestMatchIndex(title: "第三百一十五章 逃", in: chapters, nearIndex: 0), 1)
    }

    // MARK: - AUD-34 & Large Source Preset Download Limit

    func testNetworkManagerDecodeDataFallsBackToGBKWhenUTF8DeclaredMismatches() throws {
        let gbEncoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(0x0632)))
        let sample = "第一章 江湖夜雨十年灯"
        let gbData = try XCTUnwrap(sample.data(using: gbEncoding))
        let url = try XCTUnwrap(URL(string: "https://gbk-mislabelled.invalid/ch1.html"))
        let response = HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "text/html; charset=utf-8"]
        )
        let decoded = try NetworkManager.shared.decodeData(gbData, response: response)
        XCTAssertEqual(decoded, sample)
    }

    func testNetworkManagerFetchStringRespectsCustomMaxBytes() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [V621StubURLProtocol.self]
        let network = NetworkManager(configuration: config, maxResponseBytes: 2048)
        defer { V621StubURLProtocol.handler = nil }

        let payloadText = String(repeating: "A", count: 4096)
        let payloadData = Data(payloadText.utf8)
        V621StubURLProtocol.handler = { req in
            let url = try XCTUnwrap(req.url)
            let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json; charset=utf-8"])!
            return (resp, payloadData)
        }

        // Default instance cap (2048) rejects 4096 bytes
        do {
            _ = try await network.fetchString(from: "https://large-json.invalid/sources.json")
            XCTFail("Expected responseTooLarge when payload exceeds default cap")
        } catch NetworkSafetyError.responseTooLarge(let limit) {
            XCTAssertEqual(limit, 2048)
        }

        // Explicit maxBytes override (8192) allows the 4096-byte response through
        let (fetched, _) = try await network.fetchString(
            from: "https://large-json.invalid/sources.json",
            maxBytes: 8192
        )
        XCTAssertEqual(fetched, payloadText)
    }
}
