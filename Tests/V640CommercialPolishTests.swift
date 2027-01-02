import XCTest
import Foundation
import UIKit
@testable import LegadoReader

private final class V640StubURLProtocol: URLProtocol {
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

final class V640CommercialPolishTests: XCTestCase {
    private var tempDirs: [URL] = []
    private var suites: [String] = []

    override func tearDown() {
        V640StubURLProtocol.handler = nil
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

    private func makeIsolatedEnv(_ label: String) throws -> (defaults: UserDefaults, dir: URL) {
        let suite = "V640CommercialPolishTests.\(label).\(UUID().uuidString)"
        suites.append(suite)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("V640_\(label)_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempDirs.append(dir)
        return (defaults, dir)
    }

    // MARK: - 1. Typography, Margins, Alignment, First-Line Indent & Brightness Config

    func testReaderConfigCommercialTypographyAndBrightnessClamping() {
        var config = ReaderConfig.default
        // Defaults remain 100% backwards-compatible with existing layout tests.
        XCTAssertEqual(config.effectiveHorizontalMargin, 18)
        XCTAssertEqual(config.effectiveParagraphSpacing(forLineSpacing: config.lineSpacing), config.lineSpacing + 11)
        XCTAssertTrue(config.effectiveFirstLineIndent)
        XCTAssertFalse(config.effectiveJustifiedAlignment)
        XCTAssertTrue(config.effectiveFollowSystemBrightness)
        XCTAssertEqual(config.effectiveNightDimLevel, 0.0, accuracy: 0.0001)

        let defaultStyle = ReaderPageStyle(config: config)
        XCTAssertEqual(defaultStyle.horizontalInset, 18)
        XCTAssertEqual(defaultStyle.textAlignment, .natural)

        // Custom commercial typography & safety clamping.
        config.effectiveHorizontalMargin = 28
        config.paragraphSpacing = 26
        config.effectiveJustifiedAlignment = true
        config.effectiveFirstLineIndent = false
        config.effectiveFollowSystemBrightness = false
        config.effectiveCustomBrightness = Double.nan
        config.effectiveNightDimLevel = 0.95

        XCTAssertEqual(config.effectiveHorizontalMargin, 28)
        XCTAssertEqual(config.effectiveParagraphSpacing(forLineSpacing: config.lineSpacing), 26)
        XCTAssertEqual(config.effectiveCustomBrightness, 0.55, accuracy: 0.0001)
        XCTAssertEqual(config.effectiveNightDimLevel, 0.65, accuracy: 0.0001)

        let customStyle = ReaderPageStyle(config: config)
        XCTAssertEqual(customStyle.horizontalInset, 28)
        XCTAssertEqual(customStyle.paragraphSpacing, 26)
        XCTAssertEqual(customStyle.textAlignment, .justified)

        let bodyAttr = customStyle.attributedBody("青石古道蜿蜒向前。")
        let bodyPara = bodyAttr.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertEqual(bodyPara?.alignment, .justified)

        let titleAttr = customStyle.attributedTitle("第一章")
        let titlePara = titleAttr.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertEqual(titlePara?.alignment, .natural)

        // First-line indent toggle updates ChapterTextFormatter and invalidates ReaderParagraphCache.
        var cache = ReaderParagraphCache()
        let raw = "第一段文字。\n第二段文字。"
        let indented = cache.paragraphs(from: raw, config: ReaderConfig.default)
        XCTAssertEqual(indented.first?.hasPrefix("　　"), true)
        XCTAssertEqual(cache.formattingCount, 1)

        let flush = cache.paragraphs(from: raw, config: config)
        XCTAssertEqual(flush.first?.hasPrefix("　　"), false)
        XCTAssertEqual(cache.formattingCount, 2)

        // Justified pagination at fractional Duo column widths must paginate cleanly without collapsing.
        let longParagraphs = (0..<6).map { i in
            "第\(i + 1)段：青石古道蜿蜒向前，山风卷起松涛阵阵，" + String(repeating: "纸页间透着淡淡的墨香与松烟气息。", count: 10)
        }
        for duoWidth in [CGFloat(333.5), CGFloat(444.5)] {
            let pages = ReaderPaginator.paginate(
                paragraphs: longParagraphs,
                chapterTitle: "第一章 两端对齐测试",
                style: customStyle,
                viewport: CGSize(width: duoWidth, height: CGFloat(520))
            )
            XCTAssertGreaterThan(pages.count, 1, "Justified pagination must not collapse at fractional width \(duoWidth)")
            let renderedText = pages.flatMap { $0.items.map(\.text) }.joined()
            XCTAssertEqual(renderedText, longParagraphs.joined())
        }
    }

    // MARK: - 2. ReadingStatsStore 7-Day & 14-Day Breakdown

    @MainActor
    func testReadingStatsDailyBreakdownOrderingAndTotals() throws {
        let (defaults, _) = try makeIsolatedEnv("stats_chart")
        let store = ReadingStatsStore(defaults: defaults, storageKey: "V640Stats")
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .autoupdatingCurrent
        let reference = cal.date(from: DateComponents(year: 2027, month: 1, day: 10, hour: 15))!
        let twoDaysAgo = cal.date(byAdding: .day, value: -2, to: reference)!

        store.recordReading(seconds: 900, on: reference)     // 15 min reading today
        store.recordListening(seconds: 600, on: reference)   // 10 min listening today
        store.recordReading(seconds: 1800, on: twoDaysAgo)   // 30 min reading 2 days ago

        let week = store.recentDailyBreakdown(days: 7, asOf: reference)
        XCTAssertEqual(week.count, 7)
        XCTAssertTrue(week.last?.isToday == true)
        XCTAssertEqual(week.last?.shortLabel, "今")
        XCTAssertEqual(week.last?.readingMinutes, 15)
        XCTAssertEqual(week.last?.listeningMinutes, 10)
        XCTAssertEqual(week.last?.totalMinutes, 25)
        XCTAssertEqual(week[4].readingMinutes, 30)

        let fortnight = store.recentDailyBreakdown(days: 14, asOf: reference)
        XCTAssertEqual(fortnight.count, 14)
        XCTAssertEqual(fortnight.reduce(0) { $0 + $1.totalMinutes }, 55)
    }

    // MARK: - 3. Global Reading Notes Grouping, Markdown/TXT Export & Stale Temp Cleanup

    @MainActor
    func testReadingNotesGlobalGroupingExportAndCleanup() throws {
        let (defaults, dir) = try makeIsolatedEnv("notes_export")
        let store = ReadingNotesStore(defaults: defaults, bookmarksKey: "bm", highlightsKey: "hl", directoryURL: dir)
        let bookA = Book(title: "凡人修仙传", author: "忘语", sourceUrl: "https://a.invalid", sourceName: "A", bookUrl: "https://a.invalid/1")
        let bookB = Book(title: "离线笔记书", author: "佚名", sourceUrl: LocalBookStorage.localSourceURL, sourceName: "本地", bookUrl: "local://b")

        store.toggleBookmark(book: bookA, chapterIndex: 0, chapterTitle: "第一章 山边小村", paragraphIndex: 2, excerpt: "韩立走出七玄门。")
        store.saveHighlight(book: bookA, chapterIndex: 1, chapterTitle: "第二章 墨大夫", paragraphIndex: 4, quote: "大道无情，唯有谨小慎微。", note: "经典名句", tint: .amber)
        store.saveHighlight(book: bookB, chapterIndex: 0, chapterTitle: "序言", paragraphIndex: 0, quote: "纸墨生香。", note: "", tint: .celadon)

        // Even when bookB is removed from shelf, groupedNotes still displays its clean parsed title.
        let groups = store.groupedNotes(bookshelf: [bookA])
        XCTAssertEqual(groups.count, 2)
        XCTAssertTrue(groups.contains(where: { $0.title == "凡人修仙传" && $0.bookmarks.count == 1 && $0.highlights.count == 1 }))
        XCTAssertTrue(groups.contains(where: { $0.title == "离线笔记书" && $0.isLocal && $0.highlights.count == 1 }))

        let md = store.exportAllMarkdown(bookshelf: [bookA])
        XCTAssertTrue(md.contains("# 云卷全部书签与批注"))
        XCTAssertTrue(md.contains("《凡人修仙传》"))
        XCTAssertTrue(md.contains("> 大道无情，唯有谨小慎微。"))
        XCTAssertTrue(md.contains("**批注**：经典名句"))
        XCTAssertTrue(md.contains("韩立走出七玄门。"))

        let txt = store.exportAllPlainText(bookshelf: [bookA])
        XCTAssertTrue(txt.contains("《凡人修仙传》阅读笔记"))
        XCTAssertTrue(txt.contains("批注：经典名句"))

        let fileURL = try ReadingNotesStore.writeExportFile(
            content: md,
            suggestedFileName: "凡人/修仙:传?",
            fileExtension: "md",
            directory: dir
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))
        XCTAssertEqual(fileURL.pathExtension, "md")
        XCTAssertFalse(fileURL.lastPathComponent.contains("/"))

        BackupFileExporter.cleanupStaleExports(in: dir, olderThan: 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
    }

    // MARK: - 4. WebDAV Silent Auto-Sync Cooldown & Execution

    @MainActor
    func testWebDAVAutoSyncRespectsOptInAndCooldown() async throws {
        let (defaults, dir) = try makeIsolatedEnv("webdav_autosync")
        let storage = StorageManager(
            defaults: defaults,
            cacheDirectoryURL: dir.appendingPathComponent("cache", isDirectory: true),
            storageDirectoryURL: dir.appendingPathComponent("store", isDirectory: true),
            onBookRemoval: { _ in },
            bundledSources: []
        )
        storage.addBookToShelf(Book(title: "自动同步书", author: "作者", sourceUrl: "https://s.invalid", sourceName: "S", bookUrl: "https://s.invalid/1"))

        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [V640StubURLProtocol.self]
        let network = NetworkManager(configuration: cfg, maxResponseBytes: 4 * 1024 * 1024)
        let webdav = WebDAVSyncManager(defaults: defaults, configKey: "V640AutoDAV", network: network)
        webdav.config = WebDAVConfig(
            serverURL: "https://dav.invalid/dav/",
            username: "tester",
            remoteDirectory: "Sync",
            remoteFileName: "backup.json",
            autoSyncEnabled: false
        )

        let counterLock = NSLock()
        var putCount = 0
        V640StubURLProtocol.handler = { req in
            let reqURL = try XCTUnwrap(req.url)
            let method = req.httpMethod ?? "GET"
            if method == "PROPFIND" {
                let xml = Data("<?xml version=\"1.0\"?><multistatus><response><status>HTTP/1.1 200 OK</status></response></multistatus>".utf8)
                return (HTTPURLResponse(url: reqURL, statusCode: 207, httpVersion: "HTTP/1.1", headerFields: nil)!, xml)
            }
            if method == "GET" {
                return (HTTPURLResponse(url: reqURL, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: nil)!, Data())
            }
            if method == "PUT" {
                counterLock.lock()
                putCount += 1
                counterLock.unlock()
                return (HTTPURLResponse(url: reqURL, statusCode: 201, httpVersion: "HTTP/1.1", headerFields: nil)!, Data())
            }
            return (HTTPURLResponse(url: reqURL, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!, Data())
        }

        // Disabled by default: must NOT schedule sync.
        XCTAssertFalse(webdav.scheduleAutoSync(storage: storage, minInterval: 60, passwordOverride: "secret"))

        // Plaintext http:// must NEVER silently auto-sync.
        webdav.config.effectiveAutoSyncEnabled = true
        webdav.config.serverURL = "http://192.168.1.10:5005/dav/"
        XCTAssertFalse(webdav.scheduleAutoSync(storage: storage, minInterval: 0, passwordOverride: "secret"))
        XCTAssertTrue(webdav.lastAutoSyncNotice?.contains("http://") == true)

        // Restore HTTPS: first schedule runs and uploads, immediate second call is throttled by cooldown.
        webdav.config.serverURL = "https://dav.invalid/dav/"
        XCTAssertTrue(webdav.scheduleAutoSync(storage: storage, minInterval: 180, passwordOverride: "secret"))
        await webdav.waitForAutoSyncIfRunning()
        counterLock.lock()
        let finalPutCount = putCount
        counterLock.unlock()
        XCTAssertEqual(finalPutCount, 1)
        XCTAssertFalse(webdav.scheduleAutoSync(storage: storage, minInterval: 180, passwordOverride: "secret"))
    }

    // MARK: - 5. AUD-53: Explore Engine {page} Single-Brace & POST Options

    func testExploreSupportsSingleBracePageAndPostJSONOptions() async throws {
        let source = BookSource(
            bookSourceName: "发现POST源",
            bookSourceUrl: "https://explore.invalid",
            exploreUrl: "玄幻::/api/rank?p={page},{\"method\":\"POST\",\"body\":\"{\\\"cat\\\":1,\\\"page\\\":{page}}\",\"headers\":{\"X-Requested-With\":\"XMLHttpRequest\",\"X-Explore\":\"blocked\"}}",
            ruleExplore: RuleSearch(bookList: "$.books[*]", name: "$.title", author: "$.author", bookUrl: "$.url")
        )

        // 1. Custom fetchPage path substitutes single-brace `{page}`.
        let categories = SourceExploreEngine.categories(for: source)
        XCTAssertEqual(categories.count, 1)
        var capturedURL = ""
        let fetched = try await SourceExploreEngine.fetchBooks(
            source: source,
            category: categories[0],
            page: 3,
            fetchPage: { url, _ in
                capturedURL = url
                let json = #"{"books":[{"title":"雪中悍刀行","author":"烽火戏诸侯","url":"/b/1"}]}"#
                return (json, URL(string: url)!)
            }
        )
        XCTAssertEqual(capturedURL, "https://explore.invalid/api/rank?p=3")
        XCTAssertEqual(fetched.first?.title, "雪中悍刀行")

        // 2. NetworkManager.executeExplore sends real POST method, JSON body with page, and allowlisted headers only.
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [V640StubURLProtocol.self]
        let network = NetworkManager(configuration: cfg, maxResponseBytes: 2 * 1024 * 1024)
        let lock = NSLock()
        var capturedMethod = ""
        var capturedContentType = ""
        var capturedRequestedWith = ""
        var capturedBlockedHeader: String? = nil
        var capturedBody = ""
        V640StubURLProtocol.handler = { req in
            let reqURL = try XCTUnwrap(req.url)
            var bodyStr = ""
            if let stream = req.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var data = Data()
                var buffer = [UInt8](repeating: 0, count: 1024)
                while stream.hasBytesAvailable {
                    let read = stream.read(&buffer, maxLength: buffer.count)
                    if read <= 0 { break }
                    data.append(buffer, count: read)
                }
                bodyStr = String(data: data, encoding: .utf8) ?? ""
            } else if let body = req.httpBody {
                bodyStr = String(data: body, encoding: .utf8) ?? ""
            }
            lock.lock()
            capturedMethod = req.httpMethod ?? ""
            capturedContentType = req.value(forHTTPHeaderField: "Content-Type") ?? ""
            capturedRequestedWith = req.value(forHTTPHeaderField: "X-Requested-With") ?? ""
            capturedBlockedHeader = req.value(forHTTPHeaderField: "X-Explore")
            capturedBody = bodyStr
            lock.unlock()
            return (
                HTTPURLResponse(url: reqURL, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!,
                Data(#"{"books":[{"title":"剑来","author":"烽火戏诸侯","url":"/b/2"}]}"#.utf8)
            )
        }
        let (body, finalURL) = try await network.executeExplore(source: source, urlTemplate: categories[0].urlTemplate, page: 4)
        lock.lock()
        let method = capturedMethod
        let contentType = capturedContentType
        let reqWith = capturedRequestedWith
        let blockedHdr = capturedBlockedHeader
        let sentBody = capturedBody
        lock.unlock()
        XCTAssertEqual(method, "POST")
        XCTAssertTrue(contentType.contains("application/json"))
        XCTAssertEqual(reqWith, "XMLHttpRequest")
        XCTAssertNil(blockedHdr, "Non-allowlisted custom headers must remain stripped")
        XCTAssertTrue(sentBody.contains("\"page\":4"))
        XCTAssertTrue(finalURL.absoluteString.contains("p=4"))
        let books = try LegadoParser.shared.parseExplore(html: body, baseUrl: finalURL, source: source)
        XCTAssertEqual(books.first?.title, "剑来")

        // 3. Unquoted Legado JS-style option object (`{method:'POST',body:'cat=1&p={page}'}`) also parses body.
        _ = try await network.executeExplore(
            source: source,
            urlTemplate: "/api/form,{method:'POST',body:'cat=1&p={page}'}",
            page: 5
        )
        lock.lock()
        let formMethod = capturedMethod
        let formBody = capturedBody
        lock.unlock()
        XCTAssertEqual(formMethod, "POST")
        XCTAssertEqual(formBody, "cat=1&p=5")
    }

    // MARK: - 6. TTS Voice Audition Does Not Corrupt Active Session

    @MainActor
    func testVoiceAuditionTogglesCleanlyWithoutAlteringSessionStopCount() throws {
        let (defaults, dir) = try makeIsolatedEnv("tts_audition")
        let storage = StorageManager(
            defaults: defaults,
            cacheDirectoryURL: dir.appendingPathComponent("cache", isDirectory: true),
            storageDirectoryURL: dir.appendingPathComponent("store", isDirectory: true),
            onBookRemoval: { _ in },
            bundledSources: []
        )
        let manager = SpeechSynthesizerManager(testing: true, storage: storage)
        let stopsBefore = manager.sessionStopCount

        manager.auditionVoice(.xiaoxiao)
        XCTAssertEqual(manager.auditioningVoice, .xiaoxiao)
        XCTAssertEqual(manager.sessionStopCount, stopsBefore)

        // Calling again with same actor stops audition.
        manager.auditionVoice(.xiaoxiao)
        XCTAssertNil(manager.auditioningVoice)

        // Starting reading cancels any in-flight audition.
        manager.auditionVoice(.yunxi)
        XCTAssertEqual(manager.auditioningVoice, .yunxi)
        manager.startReading(paragraphs: ["第一段测试正文。"], fromIndex: 0)
        XCTAssertNil(manager.auditioningVoice)
        manager.stop()
    }

    // MARK: - 7. Bookshelf Batch Pin, Group & Remove

    func testBookshelfBatchPinGroupAndRemove() throws {
        let (defaults, dir) = try makeIsolatedEnv("shelf_batch")
        let storage = StorageManager(
            defaults: defaults,
            cacheDirectoryURL: dir.appendingPathComponent("cache", isDirectory: true),
            storageDirectoryURL: dir.appendingPathComponent("store", isDirectory: true),
            onBookRemoval: { _ in },
            bundledSources: []
        )
        let b1 = storage.addBookToShelf(Book(title: "批量书一", author: "甲", sourceUrl: "https://s.invalid", sourceName: "S", bookUrl: "https://s.invalid/1"))
        let b2 = storage.addBookToShelf(Book(title: "批量书二", author: "乙", sourceUrl: "https://s.invalid", sourceName: "S", bookUrl: "https://s.invalid/2"))
        let b3 = storage.addBookToShelf(Book(title: "批量书三", author: "丙", sourceUrl: "https://s.invalid", sourceName: "S", bookUrl: "https://s.invalid/3"))

        storage.setPinned(true, forBooks: [b1, b2])
        XCTAssertEqual(storage.bookshelf.first(where: { $0.id == b1.id })?.isPinned, true)
        XCTAssertEqual(storage.bookshelf.first(where: { $0.id == b2.id })?.isPinned, true)
        XCTAssertNotEqual(storage.bookshelf.first(where: { $0.id == b3.id })?.isPinned, true)

        storage.setShelfGroup("完本", forBooks: [b1, b2])
        XCTAssertEqual(storage.bookshelf.first(where: { $0.id == b1.id })?.shelfGroup, "完本")
        XCTAssertEqual(storage.bookshelf.first(where: { $0.id == b2.id })?.shelfGroup, "完本")
        XCTAssertNil(storage.bookshelf.first(where: { $0.id == b3.id })?.shelfGroup)

        storage.removeBooksFromShelf([b1, b2])
        XCTAssertEqual(storage.bookshelf.map(\.id), [b3.id])
    }

    // MARK: - 8. System Open-In Document Types Registered in App Info.plist

    func testInfoPlistRegistersTXTAndEPUBDocumentTypes() throws {
        let docTypes = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]])
        let contentTypes = Set(docTypes.flatMap { ($0["LSItemContentTypes"] as? [String]) ?? [] })
        XCTAssertTrue(contentTypes.contains("public.plain-text"))
        XCTAssertTrue(contentTypes.contains("org.idpf.epub-container"))
    }
}
