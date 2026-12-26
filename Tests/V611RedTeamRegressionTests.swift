import XCTest
@testable import LegadoReader

private final class AuditWebDAVStubURLProtocol: URLProtocol {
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

final class V611RedTeamRegressionTests: XCTestCase {
    private func makeIsolatedPaths(_ name: String) throws -> (UserDefaults, URL, URL) {
        let suite = "V611Tests.\(name).\(UUID().uuidString)"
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

    // MARK: - H-1: LWW Revivals Prevent Cloud Old Tombstones From Deleting Re-Added Items

    @MainActor
    func testReAddedSourceSubscriptionAndPurifyRuleSurviveOlderRemoteTombstones() throws {
        let (defaults, cache, storeDir) = try makeIsolatedPaths("lww_revivals")
        let storage = StorageManager(defaults: defaults, cacheDirectoryURL: cache, storageDirectoryURL: storeDir, bundledSources: [])
        let subs = SourceSubscriptionStore(defaults: defaults)
        let purify = PurifyRuleEngine(defaults: defaults)

        let sourceURL = "https://readd-source.invalid"
        let sourceJSON = #"[{"bookSourceName":"重导测试源","bookSourceUrl":"https://readd-source.invalid","searchUrl":"/s?q={{key}}"}]"#
        _ = try storage.importSourcesFromJSON(jsonString: sourceJSON)
        XCTAssertTrue(subs.add(url: "https://sub-readd.invalid/list.json", name: "重加订阅"))
        let builtInID = try XCTUnwrap(PurifyRuleEngine.builtInRules.first?.id)

        // 1. Delete all three and upload a cloud snapshot carrying T1 deletion tombstones
        storage.removeBookSource(url: sourceURL)
        subs.remove(atOffsets: IndexSet(integer: 0))
        purify.deleteRule(id: builtInID)
        let cloudWithTombstones = try XCTUnwrap(storage.exportFullBackupJSON())

        // 2. Re-add source, re-add subscription, and reset purify rules to built-in (stamps T2 > T1 revivals)
        _ = try storage.importSourcesFromJSON(jsonString: sourceJSON)
        XCTAssertTrue(subs.add(url: "https://sub-readd.invalid/list.json", name: "重加订阅"))
        purify.resetToBuiltIn()

        // 3. Two-way sync (applyTombstones: true) merges older cloud snapshot -> NONE of the re-added items may be wiped
        _ = try storage.restoreFromBackupJSON(cloudWithTombstones, applyTombstones: true)
        subs.reloadFromDefaults()
        purify.reloadFromDefaults()

        XCTAssertTrue(storage.bookSources.contains(where: { $0.bookSourceUrl == sourceURL }), "Re-imported book source must survive older cloud tombstone")
        XCTAssertTrue(subs.subscriptions.contains(where: { $0.url == "https://sub-readd.invalid/list.json" }), "Re-added subscription must survive older cloud tombstone")
        XCTAssertTrue(purify.rules.contains(where: { $0.id == builtInID }), "Restored built-in purify rule must survive older cloud tombstone")
    }

    // MARK: - H-2: Source Reset / LoadDefaults / UndoSnapshot / Manual Restore Consistency

    @MainActor
    func testSourceLoadDefaultsResetUndoAndManualRestoreStayConsistentWithTombstones() throws {
        let (defaults, cache, storeDir) = try makeIsolatedPaths("reset_undo_tombstones")
        let builtIn = BookSource(bookSourceName: "内置源A", bookSourceUrl: "https://builtin-a.invalid", searchUrl: "/s?q={{key}}")
        let custom = BookSource(bookSourceName: "自定义源B", bookSourceUrl: "https://custom-b.invalid", searchUrl: "/s?q={{key}}")
        let storage = StorageManager(
            defaults: defaults,
            cacheDirectoryURL: cache,
            storageDirectoryURL: storeDir,
            bundledSources: [builtIn]
        )
        storage.bookSources = [builtIn, custom]
        storage.saveBookSources()
        let cloudWithBoth = try XCTUnwrap(storage.exportFullBackupJSON())

        // 1. Delete built-in, then replenish via loadDefaultSources() -> smartSync must keep it
        storage.removeBookSource(url: builtIn.bookSourceUrl)
        XCTAssertEqual(storage.loadDefaultSources(), 1)
        _ = try storage.restoreFromBackupJSON(cloudWithBoth, applyTombstones: true)
        XCTAssertTrue(storage.bookSources.contains(where: { $0.bookSourceUrl == builtIn.bookSourceUrl }))

        // 2. Full reset to defaults removes custom source -> smartSync against older cloud must NOT resurrect custom
        _ = try storage.resetSourcesToDefaults()
        let cloudAfterReset = try XCTUnwrap(storage.exportFullBackupJSON())
        _ = try storage.restoreFromBackupJSON(cloudWithBoth, applyTombstones: true)
        XCTAssertFalse(storage.bookSources.contains(where: { $0.bookSourceUrl == custom.bookSourceUrl }), "Reset-removed custom source must not resurrect")
        XCTAssertTrue(storage.bookSources.contains(where: { $0.bookSourceUrl == builtIn.bookSourceUrl }))

        // 3. Undo reset restores custom source -> smartSync against cloudAfterReset (which still holds reset's deletion tombstone) must KEEP restored custom source
        _ = try storage.restoreSourcesFromLastResetSnapshot()
        _ = try storage.restoreFromBackupJSON(cloudAfterReset, applyTombstones: true)
        XCTAssertTrue(storage.bookSources.contains(where: { $0.bookSourceUrl == custom.bookSourceUrl }), "Undo-restored source must survive subsequent smartSync against reset tombstone")
    }

    @MainActor
    func testManualRestoreRevivesAllEntitiesAndDeletedBookNotesStayPurgedOnReAdd() throws {
        let (defaults, cache, storeDir) = try makeIsolatedPaths("manual_restore_revive")
        let storage = StorageManager(defaults: defaults, cacheDirectoryURL: cache, storageDirectoryURL: storeDir, bundledSources: [])
        let subs = SourceSubscriptionStore(defaults: defaults)
        let purify = PurifyRuleEngine(defaults: defaults)
        let notes = ReadingNotesStore(defaults: defaults)

        let book = storage.addBookToShelf(Book(
            title: "手工恢复测试书",
            author: "作者乙",
            sourceUrl: "https://src.invalid",
            sourceName: "源乙",
            bookUrl: "https://src.invalid/b/2",
            lastReadTime: Date(timeIntervalSinceNow: -3600)
        ))
        XCTAssertTrue(subs.add(url: "https://sub-keep.invalid/s.json", name: "测试订阅"))
        XCTAssertTrue(purify.addCustomRule(name: "自定义净化", pattern: "CUSTOM_TOKEN", replacement: "", isRegex: false))
        let customPurifyID = try XCTUnwrap(purify.rules.first(where: { $0.pattern == "CUSTOM_TOKEN" })?.id)
        _ = notes.toggleBookmark(book: book, chapterIndex: 0, chapterTitle: "第一章", paragraphIndex: 0, excerpt: "重要书签")
        let bmID = try XCTUnwrap(notes.bookmarks(for: book).first?.id)

        // Full snapshot before deletion
        let fullBackupJSON = try XCTUnwrap(storage.exportFullBackupJSON())

        // Delete everything and capture a cloud snapshot containing tombstones
        storage.removeBookFromShelf(book)
        subs.remove(atOffsets: IndexSet(integer: 0))
        purify.deleteRule(id: customPurifyID)
        let cloudAfterDeleteJSON = try XCTUnwrap(storage.exportFullBackupJSON())

        // Case A: Re-add the deleted book directly -> syncing older pre-delete backup must NOT resurrect its purged old bookmark
        _ = storage.addBookToShelf(Book(
            title: "手工恢复测试书",
            author: "作者乙",
            sourceUrl: "https://src.invalid",
            sourceName: "源乙",
            bookUrl: "https://src.invalid/b/2",
            lastReadTime: Date()
        ))
        _ = try storage.restoreFromBackupJSON(fullBackupJSON, applyTombstones: true)
        notes.reloadFromDefaults()
        XCTAssertFalse(notes.bookmarks.contains(where: { $0.id == bmID }), "Bookmark purged during book deletion must stay deleted when book is re-added")

        // Case B: Explicit manual backup restore (applyTombstones: false) -> subsequent smartSync against cloudAfterDelete must KEEP all restored entities
        _ = try storage.restoreFromBackupJSON(fullBackupJSON, applyTombstones: false)
        _ = try storage.restoreFromBackupJSON(cloudAfterDeleteJSON, applyTombstones: true)
        subs.reloadFromDefaults()
        purify.reloadFromDefaults()
        notes.reloadFromDefaults()

        XCTAssertTrue(storage.bookshelf.contains(where: { $0.title == "手工恢复测试书" }))
        XCTAssertTrue(subs.subscriptions.contains(where: { $0.url == "https://sub-keep.invalid/s.json" }))
        XCTAssertTrue(purify.rules.contains(where: { $0.id == customPurifyID }))
        XCTAssertTrue(notes.bookmarks.contains(where: { $0.id == bmID }))
    }

    // MARK: - H-3: Strict Origin Authorization & Multi-Label Public Suffix Guard

    func testStrictOriginComparisonAndSharedHostingPrefixGuard() {
        // Strict origin (scheme + exact host + effective port)
        XCTAssertTrue(NetworkManager.isSameOrigin(URL(string: "https://dav.example.com/a"), URL(string: "https://dav.example.com:443/b")))
        XCTAssertTrue(NetworkManager.isSameOrigin(URL(string: "http://nas.local/a"), URL(string: "http://nas.local:80/b")))
        XCTAssertFalse(NetworkManager.isSameOrigin(URL(string: "https://dav.example.com:8443/a"), URL(string: "https://dav.example.com:9000/a")))
        XCTAssertFalse(NetworkManager.isSameOrigin(URL(string: "https://other.example.com/a"), URL(string: "https://www.example.com/a")))
        XCTAssertFalse(NetworkManager.isSameOrigin(URL(string: "http://dav.example.com/a"), URL(string: "https://dav.example.com/a")))

        // www./m. stripping must NOT degrade to shared/public suffixes
        XCTAssertFalse(NetworkManager.isSameCookieDomain(
            requestURL: URL(string: "https://evil.github.io/steal"),
            sourceBaseURL: "https://www.github.io"
        ))
        XCTAssertFalse(NetworkManager.isSameCookieDomain(
            requestURL: URL(string: "https://evil.com.cn/steal"),
            sourceBaseURL: "https://m.com.cn"
        ))
        XCTAssertFalse(NetworkManager.isSameCookieDomain(
            requestURL: URL(string: "https://evil.co.uk/steal"),
            sourceBaseURL: "https://www.co.uk"
        ))
        // Legitimate multi-label site under co.uk still allows www/m sibling alias
        XCTAssertTrue(NetworkManager.isSameCookieDomain(
            requestURL: URL(string: "https://m.example.co.uk/book"),
            sourceBaseURL: "https://www.example.co.uk"
        ))
    }

    // MARK: - M-1: Write-Lock Preserved on Empty Remote Sync & Safe WebDAV File Name

    @MainActor
    func testEmptyRemoteSyncDoesNotUnlockCorruptedStorageAndFileNameStripsTraversal() throws {
        let (defaults, cache, storeDir) = try makeIsolatedPaths("empty_unlock_guard")
        try FileManager.default.createDirectory(at: storeDir, withIntermediateDirectories: true)
        try Data("{broken".utf8).write(to: storeDir.appendingPathComponent("bookshelf.json"))

        let storage = StorageManager(defaults: defaults, cacheDirectoryURL: cache, storageDirectoryURL: storeDir, bundledSources: [])
        XCTAssertTrue(storage.isBookshelfWriteLocked)

        let emptyPayload = StorageManager.FullBackupPayload(
            bookshelf: [],
            bookSources: [],
            readerConfig: .default,
            lastReadBookId: nil,
            positionMap: [:],
            chapterTitleMap: [:]
        )
        let emptyJSON = String(decoding: try JSONEncoder().encode(emptyPayload), as: UTF8.self)
        _ = try storage.restoreFromBackupJSON(emptyJSON, applyTombstones: true)
        XCTAssertTrue(storage.isBookshelfWriteLocked, "An empty remote backup must not unlock a write-locked corrupted bookshelf")

        let sync = WebDAVSyncManager(defaults: defaults, configKey: "TraversalTestConfig")
        sync.config = WebDAVConfig(serverURL: "https://dav.jianguoyun.com/dav/", username: "u", remoteDirectory: "YunJuan", remoteFileName: "../../etc/evil.json")
        let resolved = try sync.resolvedBackupFileURL()
        XCTAssertEqual(resolved.absoluteString, "https://dav.jianguoyun.com/dav/YunJuan/evil.json")
    }

    // MARK: - M-2 & M-3: Sensitive Auth Substrings, Full Rule Ownership Check & Delete Owned Cleanup

    @MainActor
    func testSensitiveAuthDetectionStrictClaimAndSourceRemovalCleansSubscriptionOwnership() throws {
        XCTAssertTrue(SourceImportPolicy.headerContainsSensitiveAuth(#"{"X-Access-Token":"abc"}"#))
        XCTAssertTrue(SourceImportPolicy.headerContainsSensitiveAuth(#"{"SessionId":"sess_1"}"#))
        XCTAssertTrue(SourceImportPolicy.headerContainsSensitiveAuth(#"{"ApiKey":"k123"}"#))
        XCTAssertTrue(SourceImportPolicy.headerContainsSensitiveAuth(#"{"Proxy-Authorization":"Basic x"}"#))
        XCTAssertFalse(SourceImportPolicy.headerContainsSensitiveAuth(#"{"User-Agent":"Safari","Referer":"https://a.invalid"}"#))

        let existing = BookSource(
            bookSourceName: "定制源",
            bookSourceUrl: "https://custom-rule.invalid",
            searchUrl: "/s?q={{key}}",
            ruleContent: RuleContent(content: "#content", nextContentUrl: nil, replaceRegex: "##用户自定义过滤")
        )
        let incomingDifferentReplace = BookSource(
            bookSourceName: "定制源",
            bookSourceUrl: "https://custom-rule.invalid",
            searchUrl: "/s?q={{key}}",
            ruleContent: RuleContent(content: "#content", nextContentUrl: nil, replaceRegex: nil)
        )
        let report = SourceImportPolicy.merge(
            existing: [existing],
            incoming: [incomingDifferentReplace],
            updateExisting: true,
            allowedUpdateURLs: [],
            skipUpdatingSourcesWithHeader: true,
            claimMatchingExisting: true
        )
        XCTAssertTrue(report.touchedURLs.isEmpty, "Source with user-customized replaceRegex must NOT be claimed during migration")
        XCTAssertEqual(report.skippedProtected, 1)

        // Forbidden claim URLs prevent two subscriptions from co-owning the same source
        let identical = existing
        let mutualReport = SourceImportPolicy.merge(
            existing: [existing],
            incoming: [identical],
            updateExisting: true,
            allowedUpdateURLs: [],
            skipUpdatingSourcesWithHeader: true,
            claimMatchingExisting: true,
            forbiddenClaimURLs: [existing.bookSourceUrl]
        )
        XCTAssertTrue(mutualReport.touchedURLs.isEmpty)

        // Deleting a source cleans it out of persisted subscription ownership
        let (defaults, cache, storeDir) = try makeIsolatedPaths("clean_owned")
        let sub = SourceSubscription(
            url: "https://sub.invalid/list.json",
            name: "测试订阅",
            ownedSourceURLs: [existing.bookSourceUrl, "https://other.invalid"],
            ownershipVersion: SourceSubscription.currentOwnershipVersion
        )
        defaults.set(try JSONEncoder().encode([sub]), forKey: SourceSubscriptionStore.defaultStorageKey)
        let storage = StorageManager(defaults: defaults, cacheDirectoryURL: cache, storageDirectoryURL: storeDir, bundledSources: [])
        storage.bookSources = [existing]
        storage.saveBookSources()

        storage.removeBookSource(url: existing.bookSourceUrl)
        let updatedSubs = SourceSubscriptionStore.readPersistedSnapshot(from: defaults)
        XCTAssertEqual(updatedSubs.first?.ownedSourceURLs, ["https://other.invalid"])
    }

    // MARK: - M-4 & M-5: Bounded JS Lexer, Nested Template, Escaped Braces, CRLF Replace & Balanced URL Templates

    func testBoundedJSEngineFixesRegexAfterNewlineEscapedBracesCRLFAndBalancedTemplates() {
        let engine = LegadoJSEngine.shared
        let session = LegadoJSSession(sourceIdentifier: "https://js-edge.invalid")

        // 1. Regex literal at start of a new line after ASI
        let regexAfterNewline = """
        let a = result
        /hello/i.test(a)
        """
        XCTAssertNil(engine.unsupportedReason(script: regexAfterNewline))
        XCTAssertEqual(engine.evaluate(script: regexAfterNewline, result: "Hello World", session: session), "true")

        // 2. Nested template containing an unbalanced `}` inside inner template literal
        let nestedBraceTpl = #"`outer ${`inner } brace`} end`"#
        XCTAssertNil(engine.unsupportedReason(script: nestedBraceTpl))
        XCTAssertEqual(engine.evaluate(script: nestedBraceTpl, session: session), "outer inner } brace end")

        // 3. Escaped braces in regex literal are permitted
        let escapedBrace = #"result.replace(/\{.*?\}/g, "")"#
        XCTAssertNil(engine.unsupportedReason(script: escapedBrace))
        XCTAssertEqual(engine.evaluate(script: escapedBrace, result: "正文{广告}继续", session: session), "正文继续")

        // 4. UTF-16 NSRange replacement across CRLF `\r\n` does not fail with Range == nil
        let crlfReplace = #"result.replace(/\n/g, "")"#
        XCTAssertEqual(engine.evaluate(script: crlfReplace, result: "第一行\r\n第二行", session: session), "第一行\r第二行")

        // 5. Balanced inline {{...}} URL templates with object literals, backtick templates & unclosed template detection
        let urlTpl = "/api/search?q={{JSON.stringify({k:key,p:page})}}"
        XCTAssertNil(engine.unsupportedURLTemplateReason(urlTpl))
        let rendered = engine.renderUrlTemplate(urlTpl, baseUrl: "https://api.invalid", key: "剑来", page: 2)
        XCTAssertEqual(rendered, #"/api/search?q={"k":"剑来","p":2}"#)
        let tplClosingBraces = #"/api/s?q={{`a}}b`}}"#
        XCTAssertNil(engine.unsupportedURLTemplateReason(tplClosingBraces))
        XCTAssertEqual(engine.renderUrlTemplate(tplClosingBraces, baseUrl: "https://api.invalid", key: "k", page: 1), "/api/s?q=a}}b")
        let tplApostrophe = #"/api/s?q={{`don't ${key}`}}"#
        XCTAssertNil(engine.unsupportedURLTemplateReason(tplApostrophe))
        XCTAssertEqual(engine.renderUrlTemplate(tplApostrophe, baseUrl: "https://api.invalid", key: "run", page: 1), "/api/s?q=don't run")
        let tplLoneBrace = #"/api/s?q={{`{${key}`}}"#
        XCTAssertNil(engine.unsupportedURLTemplateReason(tplLoneBrace))
        XCTAssertEqual(engine.renderUrlTemplate(tplLoneBrace, baseUrl: "https://api.invalid", key: "x", page: 1), "/api/s?q={x")
        XCTAssertNotNil(engine.unsupportedURLTemplateReason("/api/search?q={{key"))

        // 6. Unknown property access on native namespace is rejected at pre-check
        XCTAssertNotNil(engine.unsupportedReason(script: "java.unknownProp"))
    }

    // MARK: - M-6: Legacy Backup Restore Immediately Migrates Local Book Notes Without Restart

    @MainActor
    func testRestoringLegacyBackupImmediatelyMigratesLocalBookNotes() throws {
        let (defaults, cache, storeDir) = try makeIsolatedPaths("legacy_local_restore")
        let storage = StorageManager(defaults: defaults, cacheDirectoryURL: cache, storageDirectoryURL: storeDir, bundledSources: [])

        let localBook = Book(
            title: "本地古籍",
            author: "佚名",
            sourceUrl: LocalBookStorage.localSourceURL,
            sourceName: "本地藏书",
            bookUrl: "local://book/guji"
        )
        let legacyBookmark = ReadingBookmark(
            bookKey: "本地古籍_佚名",
            chapterIndex: 3,
            chapterTitle: "第四章",
            paragraphIndex: 2,
            excerpt: "旧版无前缀本地书签"
        )
        let payload = StorageManager.FullBackupPayload(
            bookshelf: [localBook],
            bookSources: [],
            readerConfig: .default,
            lastReadBookId: localBook.id,
            positionMap: ["本地古籍_佚名": [3, 2]],
            chapterTitleMap: ["本地古籍_佚名": "第四章"],
            bookmarks: [legacyBookmark],
            highlights: []
        )
        let json = String(decoding: try JSONEncoder().encode(payload), as: UTF8.self)
        _ = try storage.restoreFromBackupJSON(json)

        // Query immediately without restarting StorageManager
        let notes = ReadingNotesStore(defaults: defaults)
        let matched = notes.bookmarks(for: localBook)
        XCTAssertEqual(matched.count, 1)
        XCTAssertEqual(matched.first?.excerpt, "旧版无前缀本地书签")
    }

    // MARK: - Round 2 Edge Cases: Delete-vs-Read Notes Survival, Empty Purify Rules, Deleted Source Ownership & Shared Suffixes

    @MainActor
    func testTwoDeviceDeleteVsReadPreservesSurvivingBooksLocalNotes() throws {
        let (defaultsA, cacheA, storeA) = try makeIsolatedPaths("devA_del")
        let (defaultsB, cacheB, storeB) = try makeIsolatedPaths("devB_read")
        let storageA = StorageManager(defaults: defaultsA, cacheDirectoryURL: cacheA, storageDirectoryURL: storeA, bundledSources: [])
        let storageB = StorageManager(defaults: defaultsB, cacheDirectoryURL: cacheB, storageDirectoryURL: storeB, bundledSources: [])
        let notesA = ReadingNotesStore(defaults: defaultsA)
        let notesB = ReadingNotesStore(defaults: defaultsB)

        let baseBook = Book(
            title: "双端并发书",
            author: "作者丙",
            sourceUrl: "https://src.invalid",
            sourceName: "源丙",
            bookUrl: "https://src.invalid/b/3",
            lastReadTime: Date(timeIntervalSinceNow: -120)
        )
        let addedA = storageA.addBookToShelf(baseBook)
        _ = notesA.toggleBookmark(book: addedA, chapterIndex: 1, chapterTitle: "第二章", paragraphIndex: 0, excerpt: "重要摘录")
        _ = notesA.toggleBookmark(book: addedA, chapterIndex: 3, chapterTitle: "第四章", paragraphIndex: 0, excerpt: "早前手删书签")
        let initialJSON = try XCTUnwrap(storageA.exportFullBackupJSON())

        // Device B syncs initial state (now both have the book and both bookmarks)
        _ = try storageB.restoreFromBackupJSON(initialJSON)
        notesB.reloadFromDefaults()
        let bmKeepID = try XCTUnwrap(notesB.bookmarks(for: addedA).first(where: { $0.chapterIndex == 1 })?.id)
        let bmExplicitDelID = try XCTUnwrap(notesB.bookmarks(for: addedA).first(where: { $0.chapterIndex == 3 })?.id)

        // T0.5: Device A explicitly deletes bookmark #2 individually (must NOT be resurrected even if the book survives later)
        notesA.deleteBookmark(id: bmExplicitDelID)

        // T1: Device A deletes the book (cascade-tombstoning remaining bookmark #1) and exports C1
        storageA.removeBookFromShelf(addedA)
        let cloudAfterADelete = try XCTUnwrap(storageA.exportFullBackupJSON())

        // T2 > T1: Device B continues reading the book (newer lastReadTime)
        storageB.updateBookProgress(
            bookId: addedA.id,
            bookTitle: addedA.title,
            bookAuthor: addedA.author,
            chapterIndex: 5,
            chapterTitle: "第六章",
            totalChapters: 20,
            paragraphIndex: 2
        )

        // T3: Device B runs two-way sync against C1 -> book wins, cascade-deleted bmKeepID survives,
        // while individually deleted bmExplicitDelID stays deleted.
        _ = try storageB.restoreFromBackupJSON(cloudAfterADelete, applyTombstones: true)
        notesB.reloadFromDefaults()
        XCTAssertTrue(storageB.bookshelf.contains(where: { $0.title == "双端并发书" }))
        XCTAssertTrue(notesB.bookmarks.contains(where: { $0.id == bmKeepID }), "Cascade-deleted bookmark on surviving book must be preserved")
        XCTAssertFalse(notesB.bookmarks.contains(where: { $0.id == bmExplicitDelID }), "Individually deleted bookmark must NOT be resurrected when book survives")
    }

    @MainActor
    func testClearedPurifyRulesDoNotResurrectBuiltInsAndExcludedAddURLsBlockResurrection() throws {
        let (defaults, _, _) = try makeIsolatedPaths("purify_empty_stay_empty")
        let engine = PurifyRuleEngine(defaults: defaults)
        for rule in engine.rules {
            engine.deleteRule(id: rule.id)
        }
        XCTAssertTrue(engine.rules.isEmpty)

        // Restoring a backup containing 1 custom rule (with applyTombstones: false) must NOT resurrect the 6 deleted built-ins
        let custom = PurifyRule(id: "custom.only", name: "唯一自定义", pattern: "FOO", replacement: "", isRegex: false)
        PurifyRuleEngine.mergePersistedBackup([custom], into: defaults)
        engine.reloadFromDefaults()
        XCTAssertEqual(engine.rules.map(\.id), ["custom.only"])

        // Subscription refresh with excludedAddURLs skips user-deleted source URLs
        let src = BookSource(bookSourceName: "已删源", bookSourceUrl: "https://deleted-sub-src.invalid", searchUrl: "/s?q={{key}}")
        let mergeReport = SourceImportPolicy.merge(
            existing: [],
            incoming: [src],
            updateExisting: true,
            excludedAddURLs: [src.bookSourceUrl]
        )
        XCTAssertEqual(mergeReport.added, 0)
        XCTAssertTrue(mergeReport.sources.isEmpty)

        // Extended shared suffixes blocked against www./m. stripping
        XCTAssertFalse(NetworkManager.isSameCookieDomain(
            requestURL: URL(string: "https://evil.blogspot.com/"),
            sourceBaseURL: "https://www.blogspot.com"
        ))
        XCTAssertFalse(NetworkManager.isSameCookieDomain(
            requestURL: URL(string: "https://evil.r2.dev/"),
            sourceBaseURL: "https://m.r2.dev"
        ))
    }

    @MainActor
    func testRedactedBackupStripsSubscriptionTombstonesAndRevivals() throws {
        let (defaults, cache, storeDir) = try makeIsolatedPaths("redacted_sub_tombstones")
        let storage = StorageManager(defaults: defaults, cacheDirectoryURL: cache, storageDirectoryURL: storeDir, bundledSources: [])
        let subs = SourceSubscriptionStore(defaults: defaults)

        XCTAssertTrue(subs.add(url: "https://gw.invalid/SECRET_ACTIVE_TOKEN/s.json", name: "活跃私有订阅"))
        XCTAssertTrue(subs.add(url: "https://gw.invalid/SECRET_DELETED_TOKEN/s.json", name: "已删私有订阅"))
        subs.remove(atOffsets: IndexSet(integer: 1))

        let redacted = try XCTUnwrap(storage.exportFullBackupJSON(includeSensitiveData: false))
        XCTAssertFalse(redacted.contains("SECRET_ACTIVE_TOKEN"), "Redacted backup must strip active subscription revivals")
        XCTAssertFalse(redacted.contains("SECRET_DELETED_TOKEN"), "Redacted backup must strip deleted subscription tombstones")
    }

    // MARK: - Final Audit Fixes: Symmetric Conflict Notes, BOM Restore, WebDAV Reentrancy & Method Downgrade

    @MainActor
    func testTwoDeviceDeleteVsReadPreservesNotesWhenDeletingDeviceSyncsSecond() throws {
        let (defaultsA, cacheA, storeA) = try makeIsolatedPaths("devA_del_second")
        let (defaultsB, cacheB, storeB) = try makeIsolatedPaths("devB_read_first")
        let storageA = StorageManager(defaults: defaultsA, cacheDirectoryURL: cacheA, storageDirectoryURL: storeA, bundledSources: [])
        let storageB = StorageManager(defaults: defaultsB, cacheDirectoryURL: cacheB, storageDirectoryURL: storeB, bundledSources: [])
        let notesA = ReadingNotesStore(defaults: defaultsA)
        let notesB = ReadingNotesStore(defaults: defaultsB)

        let baseBook = Book(
            title: "对称冲突测试书",
            author: "作者丁",
            sourceUrl: "https://src.invalid",
            sourceName: "源丁",
            bookUrl: "https://src.invalid/b/4",
            lastReadTime: Date(timeIntervalSinceNow: -120)
        )
        let addedA = storageA.addBookToShelf(baseBook)
        _ = notesA.toggleBookmark(book: addedA, chapterIndex: 1, chapterTitle: "第二章", paragraphIndex: 0, excerpt: "级联受保护书签")
        _ = notesA.toggleBookmark(book: addedA, chapterIndex: 3, chapterTitle: "第四章", paragraphIndex: 0, excerpt: "单删书签不应复活")
        notesA.saveHighlight(book: addedA, chapterIndex: 1, chapterTitle: "第二章", paragraphIndex: 2, quote: "核心句段", note: "批注内容", tint: .amber)
        let initialJSON = try XCTUnwrap(storageA.exportFullBackupJSON())

        // Both devices start from the same snapshot
        _ = try storageB.restoreFromBackupJSON(initialJSON)
        notesB.reloadFromDefaults()
        let bmKeepID = try XCTUnwrap(notesB.bookmarks(for: addedA).first(where: { $0.chapterIndex == 1 })?.id)
        let bmExplicitDelID = try XCTUnwrap(notesB.bookmarks(for: addedA).first(where: { $0.chapterIndex == 3 })?.id)
        let hlKeepID = try XCTUnwrap(notesB.highlights(for: addedA).first?.id)

        // Device A explicitly deletes bookmark #2, then deletes the book (cascade-tombstoning bmKeepID & hlKeepID)
        notesA.deleteBookmark(id: bmExplicitDelID)
        storageA.removeBookFromShelf(addedA)
        notesA.reloadFromDefaults()
        XCTAssertTrue(notesA.bookmarks.isEmpty)
        XCTAssertTrue(notesA.highlights.isEmpty)

        // Device B continues reading AFTER Device A's deletion and uploads C2 first
        Thread.sleep(forTimeInterval: 0.02)
        storageB.updateBookProgress(
            bookId: addedA.id,
            bookTitle: addedA.title,
            bookAuthor: addedA.author,
            chapterIndex: 8,
            chapterTitle: "第九章",
            totalChapters: 20,
            paragraphIndex: 4
        )
        let cloudAfterBRead = try XCTUnwrap(storageB.exportFullBackupJSON())

        // Now Device A (the deleting device) syncs C2 second -> book wins, cascade-deleted notes from payload survive,
        // while the explicitly deleted bookmark stays deleted.
        _ = try storageA.restoreFromBackupJSON(cloudAfterBRead, applyTombstones: true)
        notesA.reloadFromDefaults()
        XCTAssertTrue(storageA.bookshelf.contains(where: { $0.title == "对称冲突测试书" }))
        XCTAssertTrue(notesA.bookmarks.contains(where: { $0.id == bmKeepID }), "Cascade-deleted bookmark must survive when deleting device syncs second")
        XCTAssertTrue(notesA.highlights.contains(where: { $0.id == hlKeepID }), "Cascade-deleted highlight must survive when deleting device syncs second")
        XCTAssertFalse(notesA.bookmarks.contains(where: { $0.id == bmExplicitDelID }), "Individually deleted bookmark must stay deleted")
    }

    @MainActor
    func testRestoreFromBackupJSONAcceptsUTF8BOM() throws {
        let (defaultsA, cacheA, storeA) = try makeIsolatedPaths("bom_src")
        let (defaultsB, cacheB, storeB) = try makeIsolatedPaths("bom_dst")
        let storageA = StorageManager(defaults: defaultsA, cacheDirectoryURL: cacheA, storageDirectoryURL: storeA, bundledSources: [])
        _ = storageA.addBookToShelf(Book(title: "BOM测试书", author: "作者", sourceUrl: "https://src.invalid", sourceName: "源", bookUrl: "https://src.invalid/bom"))
        let json = try XCTUnwrap(storageA.exportFullBackupJSON())

        let storageB = StorageManager(defaults: defaultsB, cacheDirectoryURL: cacheB, storageDirectoryURL: storeB, bundledSources: [])
        let result = try storageB.restoreFromBackupJSON("\u{FEFF}" + json)
        XCTAssertEqual(result.booksCount, 1)
        XCTAssertEqual(storageB.bookshelf.first?.title, "BOM测试书")
    }

    @MainActor
    func testWebDAVMethodDowngradeRedirectPolicyAndReentrancyLock() async throws {
        // 1. Method-downgrade redirect policy blocks WebDAV/write downgrades while allowing 307/308 and POST->GET search redirects
        XCTAssertTrue(NetworkManager.shouldRefuseMethodDowngradeRedirect(originalMethod: "PUT", nextMethod: "GET"))
        XCTAssertTrue(NetworkManager.shouldRefuseMethodDowngradeRedirect(originalMethod: "PROPFIND", nextMethod: "GET"))
        XCTAssertTrue(NetworkManager.shouldRefuseMethodDowngradeRedirect(originalMethod: "MKCOL", nextMethod: "GET"))
        XCTAssertTrue(NetworkManager.shouldRefuseMethodDowngradeRedirect(originalMethod: "DELETE", nextMethod: "GET"))
        XCTAssertFalse(NetworkManager.shouldRefuseMethodDowngradeRedirect(originalMethod: "PUT", nextMethod: "PUT"))
        XCTAssertFalse(NetworkManager.shouldRefuseMethodDowngradeRedirect(originalMethod: "POST", nextMethod: "GET"))
        XCTAssertFalse(NetworkManager.shouldRefuseMethodDowngradeRedirect(originalMethod: "GET", nextMethod: "GET"))

        // 2. WebDAV upload treats HTTP 302 on PUT as an error (never false success) and rejects concurrent re-entrancy
        let (defaults, cache, storeDir) = try makeIsolatedPaths("webdav_guard")
        let storage = StorageManager(defaults: defaults, cacheDirectoryURL: cache, storageDirectoryURL: storeDir, bundledSources: [])
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AuditWebDAVStubURLProtocol.self]
        let network = NetworkManager(configuration: config, maxResponseBytes: 4 * 1024 * 1024)
        let webdav = WebDAVSyncManager(defaults: defaults, configKey: "AuditWebDAVGuardCfg", network: network)
        webdav.config = WebDAVConfig(serverURL: "https://dav.invalid/root/", username: "u", remoteDirectory: "Dir", remoteFileName: "backup.json")
        defer { AuditWebDAVStubURLProtocol.handler = nil }

        let enteredPut = expectation(description: "entered PUT")
        let releaseGate = DispatchSemaphore(value: 0)
        defer { releaseGate.signal() }

        AuditWebDAVStubURLProtocol.handler = { req in
            let url = try XCTUnwrap(req.url)
            let method = req.httpMethod ?? "GET"
            if method == "PROPFIND" {
                return (HTTPURLResponse(url: url, statusCode: 207, httpVersion: "HTTP/1.1", headerFields: nil)!, Data())
            }
            if method == "PUT" {
                enteredPut.fulfill()
                _ = releaseGate.wait(timeout: .now() + 5)
                return (HTTPURLResponse(url: url, statusCode: 302, httpVersion: "HTTP/1.1", headerFields: nil)!, Data())
            }
            return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!, Data())
        }

        let firstUpload = Task { @MainActor in
            try await webdav.uploadBackup(storage: storage, passwordOverride: "pass")
        }
        await fulfillment(of: [enteredPut], timeout: 5)
        XCTAssertTrue(webdav.isSyncInFlight)

        do {
            _ = try await webdav.downloadAndMerge(storage: storage, passwordOverride: "pass")
            XCTFail("Concurrent WebDAV operation must throw syncInProgress")
        } catch WebDAVSyncError.syncInProgress {
            // Expected
        }

        releaseGate.signal()
        do {
            _ = try await firstUpload.value
            XCTFail("PUT receiving HTTP 302 must fail instead of reporting upload success")
        } catch WebDAVSyncError.serverError(let code) {
            XCTAssertEqual(code, 302)
        }
        XCTAssertFalse(webdav.isSyncInFlight)
    }
}
