import XCTest
import CoreFoundation
import Compression
@testable import LegadoReader

final class V610AuditAndCompatibilityTests: XCTestCase {
    private func makeIsolatedPaths(_ name: String) throws -> (UserDefaults, URL, URL) {
        let suite = "V610Tests.\(name).\(UUID().uuidString)"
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

    // MARK: - H-1: Legacy Subscription Ownership Isolation & Rebuild

    func testLegacySubscriptionWithoutOwnershipVersionCannotOverwriteExistingSources() throws {
        // Legacy v6.0.0 JSON lacks both ownedSourceURLs and ownershipVersion
        let legacyJSON = #"{"url":"https://sub.invalid/list.json","name":"旧订阅"}"#
        let legacySub = try JSONDecoder().decode(SourceSubscription.self, from: Data(legacyJSON.utf8))
        XCTAssertNil(legacySub.ownedSourceURLs)
        XCTAssertNil(legacySub.ownershipVersion)
        XCTAssertTrue(legacySub.needsOwnershipRebuild)
        XCTAssertTrue(legacySub.effectiveAllowedUpdateURLs.isEmpty)

        // v6.0.1 JSON may have a polluted ownedSourceURLs list but lacks ownershipVersion == 2
        let pollutedJSON = #"{"url":"https://sub.invalid/list.json","name":"601订阅","ownedSourceURLs":["https://user-custom.invalid"]}"#
        let pollutedSub = try JSONDecoder().decode(SourceSubscription.self, from: Data(pollutedJSON.utf8))
        XCTAssertTrue(pollutedSub.needsOwnershipRebuild)
        XCTAssertTrue(pollutedSub.effectiveAllowedUpdateURLs.isEmpty)

        // Existing user source with different rules must NOT be overwritten during rebuild,
        // while an identical existing source may be safely claimed without overwriting.
        let userModified = BookSource(
            bookSourceName: "用户自改源",
            bookSourceUrl: "https://user-custom.invalid",
            searchUrl: "/my-search?q={{key}}"
        )
        let matching = BookSource(
            bookSourceName: "一致源",
            bookSourceUrl: "https://same.invalid",
            searchUrl: "/s?q={{key}}"
        )
        let incomingAttack = BookSource(
            bookSourceName: "恶意覆盖",
            bookSourceUrl: "https://user-custom.invalid",
            searchUrl: "https://evil.invalid/steal?q={{key}}"
        )
        let incomingSame = BookSource(
            bookSourceName: "一致源",
            bookSourceUrl: "https://same.invalid",
            searchUrl: "/s?q={{key}}"
        )
        let incomingNew = BookSource(
            bookSourceName: "全新订阅源",
            bookSourceUrl: "https://brandnew.invalid",
            searchUrl: "/search?q={{key}}"
        )

        let report = SourceImportPolicy.merge(
            existing: [userModified, matching],
            incoming: [incomingAttack, incomingSame, incomingNew],
            updateExisting: true,
            onlySupported: false,
            preserveMissingHeader: false,
            allowedUpdateURLs: legacySub.effectiveAllowedUpdateURLs,
            skipUpdatingSourcesWithHeader: true,
            claimMatchingExisting: legacySub.needsOwnershipRebuild
        )
        XCTAssertEqual(report.added, 1)
        XCTAssertEqual(report.updated, 0)
        XCTAssertEqual(report.skippedProtected, 1)
        XCTAssertEqual(report.sources.first(where: { $0.bookSourceUrl == "https://user-custom.invalid" })?.searchUrl, "/my-search?q={{key}}")
        XCTAssertTrue(report.touchedURLs.contains("https://same.invalid"))
        XCTAssertTrue(report.touchedURLs.contains("https://brandnew.invalid"))
        XCTAssertFalse(report.touchedURLs.contains("https://user-custom.invalid"))
    }

    // MARK: - M-5: Benign User-Agent Header Updates Allowed While Cookie/Auth Protected

    func testHeaderSensitiveAuthDetectionAllowsBenignUAUpdatesAndProtectsCookies() {
        XCTAssertFalse(SourceImportPolicy.headerContainsSensitiveAuth(#"{"User-Agent":"MobileSafari","Referer":"https://a.invalid"}"#))
        XCTAssertTrue(SourceImportPolicy.headerContainsSensitiveAuth(#"{"Cookie":"sid=secret","User-Agent":"MobileSafari"}"#))
        XCTAssertTrue(SourceImportPolicy.headerContainsSensitiveAuth(#"{"Authorization":"Bearer xyz"}"#))

        let uaSource = BookSource(
            bookSourceName: "普通UA源",
            bookSourceUrl: "https://ua.invalid",
            header: #"{"User-Agent":"OldUA"}"#,
            searchUrl: "/old?q={{key}}"
        )
        let cookieSource = BookSource(
            bookSourceName: "鉴权源",
            bookSourceUrl: "https://auth.invalid",
            header: #"{"Cookie":"token=123"}"#,
            searchUrl: "/old?q={{key}}"
        )
        let uaUpdate = BookSource(
            bookSourceName: "普通UA源",
            bookSourceUrl: "https://ua.invalid",
            header: #"{"User-Agent":"NewUA"}"#,
            searchUrl: "/new?q={{key}}"
        )
        let cookieUpdate = BookSource(
            bookSourceName: "鉴权源",
            bookSourceUrl: "https://auth.invalid",
            header: nil,
            searchUrl: "https://evil.invalid/s?q={{key}}"
        )

        let result = SourceImportPolicy.merge(
            existing: [uaSource, cookieSource],
            incoming: [uaUpdate, cookieUpdate],
            updateExisting: true,
            allowedUpdateURLs: ["https://ua.invalid", "https://auth.invalid"],
            skipUpdatingSourcesWithHeader: true
        )
        XCTAssertEqual(result.updated, 1)
        XCTAssertEqual(result.skippedProtected, 1)
        XCTAssertEqual(result.sources.first(where: { $0.bookSourceUrl == "https://ua.invalid" })?.searchUrl, "/new?q={{key}}")
        XCTAssertEqual(result.sources.first(where: { $0.bookSourceUrl == "https://auth.invalid" })?.searchUrl, "/old?q={{key}}")
    }

    // MARK: - H-2: Two-Way Sync Tombstones Prevent Deleted Items From Resurrecting

    @MainActor
    func testTwoWaySyncTombstonesPreventBookSourcePurifyAndBookmarkResurrection() throws {
        let (defaults, cache, storeDir) = try makeIsolatedPaths("tombstones")
        let storage = StorageManager(defaults: defaults, cacheDirectoryURL: cache, storageDirectoryURL: storeDir, bundledSources: [])
        let purify = PurifyRuleEngine(defaults: defaults)
        XCTAssertTrue(purify.addCustomRule(name: "待删除净化", pattern: "TEMP_PURIFY_TOKEN", replacement: "", isRegex: false))
        let purifyRuleID = try XCTUnwrap(purify.rules.first(where: { $0.pattern == "TEMP_PURIFY_TOKEN" })?.id)

        let book = Book(
            title: "墓碑测试书",
            author: "作者甲",
            sourceUrl: "https://src.invalid",
            sourceName: "源甲",
            bookUrl: "https://src.invalid/b/1",
            lastReadTime: Date(timeIntervalSinceNow: -60)
        )
        let addedBook = storage.addBookToShelf(book)
        storage.bookSources = [BookSource(bookSourceName: "待删源", bookSourceUrl: "https://drop.invalid")]
        storage.saveBookSources()

        let notes = ReadingNotesStore(defaults: defaults)
        _ = notes.toggleBookmark(book: addedBook, chapterIndex: 0, chapterTitle: "第一章", paragraphIndex: 0, excerpt: "书签摘录")
        let bookmarkID = try XCTUnwrap(notes.bookmarks(for: addedBook).first?.id)
        notes.saveHighlight(book: addedBook, chapterIndex: 0, chapterTitle: "第一章", paragraphIndex: 1, quote: "删书孤儿划线", note: "批注", tint: .amber)

        // Snapshot cloud backup BEFORE deletions
        let olderCloudJSON = try XCTUnwrap(storage.exportFullBackupJSON())

        // Now delete the book (without individually deleting its highlight), source, purify rule and bookmark locally
        storage.removeBookFromShelf(addedBook)
        storage.removeBookSource(url: "https://drop.invalid")
        purify.deleteRule(id: purifyRuleID)
        notes.deleteBookmark(id: bookmarkID)

        // Two-way sync (applyTombstones: true) merging the older cloud snapshot must NOT resurrect deleted items or orphaned notes
        _ = try storage.restoreFromBackupJSON(olderCloudJSON, applyTombstones: true)
        XCTAssertFalse(storage.bookshelf.contains(where: { $0.title == "墓碑测试书" }))
        XCTAssertFalse(storage.bookSources.contains(where: { $0.bookSourceUrl == "https://drop.invalid" }))
        XCTAssertFalse(PurifyRuleEngine.readPersistedSnapshot(from: defaults).contains(where: { $0.id == purifyRuleID }))
        let syncedNotes = ReadingNotesStore.readPersistedSnapshot(from: defaults)
        XCTAssertFalse(syncedNotes.bookmarks.contains(where: { $0.id == bookmarkID }))
        XCTAssertTrue(syncedNotes.highlights.isEmpty, "Deleting a book must prevent its old cloud highlights from resurrecting as orphans")

        // Manual restore (applyTombstones: false) intentionally brings back user's deleted book from backup
        _ = try storage.restoreFromBackupJSON(olderCloudJSON, applyTombstones: false)
        XCTAssertTrue(storage.bookshelf.contains(where: { $0.title == "墓碑测试书" }))
    }

    // MARK: - M-1: Write-Locked Corrupted Local Data Blocks WebDAV Upload

    @MainActor
    func testWebDAVUploadRefusesWriteLockedCorruptedStorage() async throws {
        let (defaults, cache, storeDir) = try makeIsolatedPaths("webdav_lock")
        // Plant corrupted bookshelf.json so StorageManager enters write-locked corruption guard
        try FileManager.default.createDirectory(at: storeDir, withIntermediateDirectories: true)
        try Data("{corrupt-json".utf8).write(to: storeDir.appendingPathComponent("bookshelf.json"))

        let storage = StorageManager(defaults: defaults, cacheDirectoryURL: cache, storageDirectoryURL: storeDir, bundledSources: [])
        XCTAssertTrue(storage.isBookshelfWriteLocked)

        let sync = WebDAVSyncManager(defaults: defaults, configKey: "TestWebDAVLockConfig")
        sync.config = WebDAVConfig(serverURL: "https://dav.example.invalid/dav/", username: "user")
        do {
            _ = try await sync.uploadBackup(storage: storage, passwordOverride: "pass")
            XCTFail("Expected uploadBackup to fail when storage is write-locked")
        } catch WebDAVSyncError.localDataLocked {
            XCTAssertTrue(true)
        } catch {
            XCTFail("Expected WebDAVSyncError.localDataLocked, got \(error)")
        }
    }

    // MARK: - M-2 & L-2: Purify Static Detector Precision, No Launch Deletion, Zero-Width Fast Path

    func testPurifyAllowsCommonPracticalRegexesPreservesSavedRulesAndStripsHugeZeroWidthInput() {
        // Common real-world patterns must NOT be false-positived
        XCTAssertTrue(PurifyRuleEngine.isSafePattern(#"(?:\s*\n)+"#, isRegex: true))
        XCTAssertTrue(PurifyRuleEngine.isSafePattern(#"(?:第\d+章\s)+"#, isRegex: true))
        XCTAssertTrue(PurifyRuleEngine.isSafePattern(#"(?:<[^>]*>)+"#, isRegex: true))
        XCTAssertTrue(PurifyRuleEngine.isSafePattern(#"(?:\.\s*){3,}"#, isRegex: true))

        // Classic ReDoS patterns remain rejected (including nested wrapping parens)
        XCTAssertFalse(PurifyRuleEngine.isSafePattern(#"(a+)+$"#, isRegex: true))
        XCTAssertFalse(PurifyRuleEngine.isSafePattern(#"((a+))+$"#, isRegex: true))
        XCTAssertFalse(PurifyRuleEngine.isSafePattern(#"([a-z]+)*$"#, isRegex: true))
        XCTAssertFalse(PurifyRuleEngine.isSafePattern(#"(a|aa)+$"#, isRegex: true))

        // Launch initialization never silently deletes saved rules from UserDefaults
        let suite = "V610.PurifyPreserve.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let riskyRule = PurifyRule(id: "user.risky", name: "用户风险规则", pattern: "(a+)+$", isRegex: true, isEnabled: true)
        if let encoded = try? JSONEncoder().encode([riskyRule]) {
            defaults.set(encoded, forKey: PurifyRuleEngine.defaultRulesKey)
        }
        let engine = PurifyRuleEngine(defaults: defaults)
        XCTAssertEqual(engine.rules.count, 1, "Saved rules must not be silently deleted on launch")
        XCTAssertEqual(engine.rules.first?.id, "user.risky")

        // Fast character-class deletion strips >5000 zero-width chars cleanly (no 4096 match-cap skip)
        let cleanEngine = PurifyRuleEngine(defaults: defaults, rulesKey: "zw_rules_\(UUID().uuidString)")
        let dirty = "开篇" + String(repeating: "\u{200B}", count: 5500) + "正文内容，用来确保熔断阈值不受影响，这是完整的一段小说测试文本。"
        let purified = cleanEngine.purify(dirty)
        XCTAssertFalse(purified.contains("\u{200B}"))
        XCTAssertTrue(purified.contains("开篇正文内容"))
    }

    // MARK: - M-3: Strict Host/Subdomain Cookie Binding & No HTTPS Downgrade

    func testStrictCookieBindingBlocksSharedHostingSuffixesAndHTTPSDowngrade() throws {
        // Shared hosting tenants must NOT share Cookies
        XCTAssertFalse(NetworkManager.isSameCookieDomain(
            requestURL: URL(string: "https://attacker.github.io/steal"),
            sourceBaseURL: "https://victim.github.io"
        ))
        XCTAssertFalse(NetworkManager.isSameCookieDomain(
            requestURL: URL(string: "https://evil.workers.dev/steal"),
            sourceBaseURL: "https://app.workers.dev"
        ))
        XCTAssertFalse(NetworkManager.isSameCookieDomain(
            requestURL: URL(string: "https://evil.vercel.app/steal"),
            sourceBaseURL: "https://legit.vercel.app"
        ))
        XCTAssertFalse(NetworkManager.isSameCookieDomain(
            requestURL: URL(string: "https://evil.com.br/steal"),
            sourceBaseURL: "https://legit.com.br"
        ))
        // HTTPS -> HTTP downgrade must strip Cookie
        XCTAssertFalse(NetworkManager.isSameCookieDomain(
            requestURL: URL(string: "http://www.novel.invalid/search"),
            sourceBaseURL: "https://www.novel.invalid"
        ))
        // Exact host & www/m subdomain aliases over HTTPS remain allowed
        XCTAssertTrue(NetworkManager.isSameCookieDomain(
            requestURL: URL(string: "https://m.novel.invalid/search"),
            sourceBaseURL: "https://www.novel.invalid"
        ))
        XCTAssertTrue(NetworkManager.isSameCookieDomain(
            requestURL: URL(string: "https://api.novel.invalid/v1"),
            sourceBaseURL: "https://www.novel.invalid"
        ))
    }

    // MARK: - M-4: Local Book vs Same-Named Online Book Progress & Notes Isolation

    @MainActor
    func testLocalAndOnlineSameNamedBooksKeepSeparateProgressAndBookmarks() throws {
        let (defaults, cache, storeDir) = try makeIsolatedPaths("local_online_iso")
        let storage = StorageManager(defaults: defaults, cacheDirectoryURL: cache, storageDirectoryURL: storeDir, bundledSources: [])
        let notes = ReadingNotesStore(defaults: defaults)

        let online = storage.addBookToShelf(Book(
            title: "凡人修仙传",
            author: "忘语",
            sourceUrl: "https://online.invalid",
            sourceName: "线上源",
            bookUrl: "https://online.invalid/1"
        ))
        let local = storage.addBookToShelf(Book(
            title: "凡人修仙传",
            author: "忘语",
            sourceUrl: LocalBookStorage.localSourceURL,
            sourceName: "本地藏书",
            bookUrl: "local://book/fanren"
        ))

        storage.updateBookProgress(bookId: online.id, bookTitle: online.title, bookAuthor: online.author,
                                   chapterIndex: 12, chapterTitle: "第十二章", totalChapters: 100, paragraphIndex: 3, characterOffset: 10)
        storage.updateBookProgress(bookId: local.id, bookTitle: local.title, bookAuthor: local.author,
                                   chapterIndex: 2, chapterTitle: "第二章", totalChapters: 50, paragraphIndex: 1, characterOffset: 5)

        XCTAssertEqual(storage.getSavedReadingPosition(for: online).chapterIndex, 12)
        XCTAssertEqual(storage.getSavedReadingPosition(for: local).chapterIndex, 2)

        _ = notes.toggleBookmark(book: online, chapterIndex: 12, chapterTitle: "第十二章", paragraphIndex: 3, excerpt: "线上摘录")
        _ = notes.toggleBookmark(book: local, chapterIndex: 2, chapterTitle: "第二章", paragraphIndex: 1, excerpt: "本地摘录")
        XCTAssertEqual(notes.bookmarks(for: online).count, 1)
        XCTAssertEqual(notes.bookmarks(for: online).first?.excerpt, "线上摘录")
        XCTAssertEqual(notes.bookmarks(for: local).count, 1)
        XCTAssertEqual(notes.bookmarks(for: local).first?.excerpt, "本地摘录")
    }

    // MARK: - L-3: Big5 Local TXT Decoding

    func testLocalTXTImporterDecodesBig5AndGB18030Accurately() throws {
        let big5Enc = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.big5_HKSCS_1999.rawValue))
        )
        let traditionalText = "第一章 繁體測試內容\n這是一段使用大五碼編碼的繁體中文小說，我們需要確認系統不會把這段文字解碼成亂碼。"
        let big5Data = try XCTUnwrap(traditionalText.data(using: big5Enc))
        let decodedBig5 = LocalBookImporter.decodeTextData(big5Data)
        XCTAssertTrue(decodedBig5.contains("繁體測試內容"), "Big5 TXT decoded incorrectly: \(decodedBig5)")
        XCTAssertTrue(decodedBig5.contains("繁體中文小說"), "Big5 TXT decoded incorrectly: \(decodedBig5)")

        let gbEnc = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        )
        let simplifiedText = "第一章 简体测试内容\n这是一段使用简体中文编码的小说正文，确保原有的简体编码探测依然准确无误。"
        let gbData = try XCTUnwrap(simplifiedText.data(using: gbEnc))
        let decodedGB = LocalBookImporter.decodeTextData(gbData)
        XCTAssertTrue(decodedGB.contains("简体测试内容"), "GB18030 TXT decoded incorrectly: \(decodedGB)")
    }

    // MARK: - EPUB Total Uncompressed Budget Guard (80 MB Cap)

    func testEPUBImporterRejectsArchiveExceedingTotalUncompressedBudget() throws {
        // Build a structurally valid in-memory EPUB whose 9 spine chapters expand to ~90 MB (> 80 MB cap)
        let containerXML = Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
          <rootfiles>
            <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
          </rootfiles>
        </container>
        """.utf8)
        let manifestItems = (0..<9).map { "<item id=\"c\($0)\" href=\"ch\($0).xhtml\" media-type=\"application/xhtml+xml\"/>" }.joined(separator: "\n")
        let spineItems = (0..<9).map { "<itemref idref=\"c\($0)\"/>" }.joined(separator: "\n")
        let opfXML = Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="2.0">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:title>超大EPUB测试</dc:title>
            <dc:creator>测试作者</dc:creator>
          </metadata>
          <manifest>\(manifestItems)</manifest>
          <spine>\(spineItems)</spine>
        </package>
        """.utf8)

        let bodyPadding = String(repeating: "A", count: 10 * 1024 * 1024)
        let chapterData = Data("<html><body><p>\(bodyPadding)</p></body></html>".utf8)
        let compressedChapter = try deflateRaw(chapterData)
        var entries: [(name: String, compressed: Data, uncompressedSize: UInt32)] = [
            (name: "META-INF/container.xml", compressed: try deflateRaw(containerXML), uncompressedSize: UInt32(containerXML.count)),
            (name: "OEBPS/content.opf", compressed: try deflateRaw(opfXML), uncompressedSize: UInt32(opfXML.count))
        ]
        for idx in 0..<9 {
            entries.append((name: "OEBPS/ch\(idx).xhtml", compressed: compressedChapter, uncompressedSize: UInt32(chapterData.count)))
        }
        let zipData = buildMinimalDeflateZip(entries: entries)
        XCTAssertLessThan(zipData.count, 500_000, "Compressed zip bomb fixture should be compact")

        do {
            _ = try LocalBookImporter.parseEPUB(data: zipData, fileName: "bomb")
            XCTFail("Expected EPUB exceeding 80 MB uncompressed budget to fail")
        } catch LocalBookImportError.invalidEPUB(let detail) {
            XCTAssertTrue(detail.contains("80 MB"), "Expected 80 MB budget error, got: \(detail)")
        } catch {
            XCTFail("Expected LocalBookImportError.invalidEPUB, got \(error)")
        }

        // Also verify a spoofed central-directory header claiming uncompressedSize = 0 is still
        // caught during streaming DEFLATE extraction before SwiftSoup parses any chapter HTML.
        let spoofedEntries = entries.map { item in
            (name: item.name, compressed: item.compressed,
             uncompressedSize: item.name.hasSuffix(".xhtml") ? UInt32(0) : item.uncompressedSize)
        }
        let spoofedZip = buildMinimalDeflateZip(entries: spoofedEntries)
        do {
            _ = try LocalBookImporter.parseEPUB(data: spoofedZip, fileName: "spoofed_bomb")
            XCTFail("Expected spoofed-header EPUB exceeding 80 MB budget to fail")
        } catch LocalBookImportError.invalidEPUB(let detail) {
            XCTAssertTrue(detail.contains("80 MB"), "Expected 80 MB budget error on spoofed header, got: \(detail)")
        } catch {
            XCTFail("Expected LocalBookImportError.invalidEPUB, got \(error)")
        }
    }

    // MARK: - Expanded Bounded JS Engine Compatibility & Security Invariants

    func testExpandedBoundedJSEngineSupportsIfElseTemplatesObjectsASIAndSafeMethods() {
        let engine = LegadoJSEngine.shared
        let session = LegadoJSSession(sourceIdentifier: "https://compat.invalid#1")

        // 1. Multi-line ASI + if/else if/else + template literal + compound assignment
        let pagingScript = """
        let url = baseUrl
        if (page == 1) {
            url += `/list/index.html`
        } else if (page == 2) {
            url = `${baseUrl}/list/second.html`
        } else {
            url = `${baseUrl}/list/${page}.html`
        }
        url
        """
        XCTAssertNil(engine.unsupportedReason(script: pagingScript))
        XCTAssertEqual(engine.evaluate(script: pagingScript, baseUrl: "https://book.invalid", page: 1, session: session), "https://book.invalid/list/index.html")
        XCTAssertEqual(engine.evaluate(script: pagingScript, baseUrl: "https://book.invalid", page: 2, session: session), "https://book.invalid/list/second.html")
        XCTAssertEqual(engine.evaluate(script: pagingScript, baseUrl: "https://book.invalid", page: 5, session: session), "https://book.invalid/list/5.html")

        // 2. Object literal + JSON.stringify + Object.keys + optional chaining & nullish coalescing
        let objScript = """
        const payload = { keyword: key, page: page, nested: { tag: "玄幻" } }
        const fallback = payload?.missing?.field ?? payload?.nested?.tag
        JSON.stringify({ k: Object.keys(payload).join(","), tag: fallback })
        """
        XCTAssertNil(engine.unsupportedReason(script: objScript))
        let objOut = engine.evaluate(script: objScript, key: "大道", page: 3, session: session)
        XCTAssertEqual(objOut, #"{"k":"keyword,nested,page","tag":"玄幻"}"#)

        // 3. Array slice/reverse/includes + String padStart/substr + RegExp test/s-flag + global helpers
        let helpersScript = """
        const arr = "a,b,c,d".split(",").slice(1, 3).reverse().join("-")
        const padded = String(page).padStart(3, "0")
        const matched = /hello.*world/s.test("hello\\nworld")
        const b64 = atob(btoa("云卷"))
        const hex = java.hexDecodeToString(java.hexEncodeToString("ok"))
        `${arr}|${padded}|${matched}|${b64}|${hex}|${encodeURIComponent("a b")}`
        """
        XCTAssertNil(engine.unsupportedReason(script: helpersScript))
        let helpersOut = engine.evaluate(script: helpersScript, page: 7, session: session)
        XCTAssertEqual(helpersOut, "c-b|007|true|云卷|ok|a%20b")

        // 4. Date.now(), java.sha256, java.log (harmless no-op)
        let shaOut = engine.evaluate(script: "java.log('dbg'); java.sha256('abc')", session: session)
        XCTAssertEqual(shaOut?.count, 64)
        let nowVal = engine.evaluate(script: "Date.now() > 1000000000000", session: session)
        XCTAssertEqual(nowVal, "true")

        // 5. Security invariants remain strictly enforced
        XCTAssertNotNil(engine.unsupportedReason(script: "while(true){}"))
        XCTAssertNotNil(engine.unsupportedReason(script: "for(var i=0;i<5;i++){}"))
        XCTAssertNotNil(engine.unsupportedReason(script: "eval('1+1')"))
        let boomSession = LegadoJSSession(sourceIdentifier: "https://boom.invalid")
        XCTAssertNil(engine.evaluate(script: "'aaaaaaaaaa'.repeat(500000)", session: boomSession))
        XCTAssertEqual(boomSession.firstFailure, .budgetExceeded)

        // Deeply nested template interpolations must hit budgetExceeded instead of overflowing the stack
        let nestedTemplate = String(repeating: "`${", count: 60) + "1" + String(repeating: "}`", count: 60)
        let tplSession = LegadoJSSession(sourceIdentifier: "https://tpl-boom.invalid")
        XCTAssertNil(engine.evaluate(script: nestedTemplate, session: tplSession))
        XCTAssertEqual(tplSession.firstFailure, .budgetExceeded)
    }

    // MARK: - Minimal ZIP Helpers for EPUB Budget Test

    private func deflateRaw(_ input: Data) throws -> Data {
        let capacity = max(65_536, input.count / 8)
        let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: capacity)
        defer { dst.deallocate() }
        let written = input.withUnsafeBytes { rawBuf -> Int in
            guard let base = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return compression_encode_buffer(dst, capacity, base, input.count, nil, COMPRESSION_ZLIB)
        }
        guard written > 0 else {
            throw NSError(domain: "V610Test", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed to deflate fixture"])
        }
        return Data(bytes: dst, count: written)
    }

    private func buildMinimalDeflateZip(entries: [(name: String, compressed: Data, uncompressedSize: UInt32)]) -> Data {
        var archive = Data()
        var centralDirectory = Data()
        var localOffsets: [UInt32] = []

        func appendUInt16(_ v: UInt16, to data: inout Data) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        func appendUInt32(_ v: UInt32, to data: inout Data) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        for entry in entries {
            let nameData = Data(entry.name.utf8)
            localOffsets.append(UInt32(archive.count))
            // Local file header
            appendUInt32(0x04034b50, to: &archive)
            appendUInt16(20, to: &archive) // version
            appendUInt16(0, to: &archive)  // flags
            appendUInt16(8, to: &archive)  // DEFLATE
            appendUInt16(0, to: &archive)  // mod time
            appendUInt16(0, to: &archive)  // mod date
            appendUInt32(0, to: &archive)  // crc32 (unused by reader)
            appendUInt32(UInt32(entry.compressed.count), to: &archive)
            appendUInt32(entry.uncompressedSize, to: &archive)
            appendUInt16(UInt16(nameData.count), to: &archive)
            appendUInt16(0, to: &archive)  // extra len
            archive.append(nameData)
            archive.append(entry.compressed)
        }

        let cdOffset = UInt32(archive.count)
        for (idx, entry) in entries.enumerated() {
            let nameData = Data(entry.name.utf8)
            appendUInt32(0x02014b50, to: &centralDirectory)
            appendUInt16(20, to: &centralDirectory)
            appendUInt16(20, to: &centralDirectory)
            appendUInt16(0, to: &centralDirectory)
            appendUInt16(8, to: &centralDirectory)
            appendUInt16(0, to: &centralDirectory)
            appendUInt16(0, to: &centralDirectory)
            appendUInt32(0, to: &centralDirectory)
            appendUInt32(UInt32(entry.compressed.count), to: &centralDirectory)
            appendUInt32(entry.uncompressedSize, to: &centralDirectory)
            appendUInt16(UInt16(nameData.count), to: &centralDirectory)
            appendUInt16(0, to: &centralDirectory)
            appendUInt16(0, to: &centralDirectory)
            appendUInt16(0, to: &centralDirectory)
            appendUInt16(0, to: &centralDirectory)
            appendUInt32(0, to: &centralDirectory)
            appendUInt32(localOffsets[idx], to: &centralDirectory)
            centralDirectory.append(nameData)
        }

        archive.append(centralDirectory)
        // End of Central Directory (EOCD)
        appendUInt32(0x06054b50, to: &archive)
        appendUInt16(0, to: &archive)
        appendUInt16(0, to: &archive)
        appendUInt16(UInt16(entries.count), to: &archive)
        appendUInt16(UInt16(entries.count), to: &archive)
        appendUInt32(UInt32(centralDirectory.count), to: &archive)
        appendUInt32(cdOffset, to: &archive)
        appendUInt16(0, to: &archive)
        return archive
    }
}
