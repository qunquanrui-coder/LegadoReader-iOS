import XCTest
import CoreFoundation
@testable import LegadoReader

final class V601SecurityAndStabilityTests: XCTestCase {
    private func makeIsolatedPaths(_ name: String) throws -> (UserDefaults, URL, URL) {
        let suite = "V601Tests.\(name).\(UUID().uuidString)"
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

    // MARK: - 1. Chained AST Expression Depth Limit (Prevents Stack Overflow Crash)

    func testChainedBinaryAndMemberExpressionsFailWithBudgetExceededInsteadOfStackOverflow() {
        let engine = LegadoJSEngine.shared

        // 600 chained `+1` previously created a 600-deep left-leaning binary AST that bypassed parser depth <= 32
        let chainedAdd = "1" + String(repeating: "+1", count: 600)
        let addSession = LegadoJSSession(sourceIdentifier: "https://chain-add.invalid")
        XCTAssertNil(engine.evaluate(script: chainedAdd, result: "", session: addSession))
        XCTAssertEqual(addSession.firstFailure, .budgetExceeded)

        // 80 chained member accesses
        let chainedMembers = "a" + String(repeating: ".b", count: 80)
        let memberSession = LegadoJSSession(sourceIdentifier: "https://chain-member.invalid")
        XCTAssertNil(engine.evaluate(script: chainedMembers, result: "", session: memberSession))
        XCTAssertEqual(memberSession.firstFailure, .budgetExceeded)

        // Legitimate multi-step expression still evaluates cleanly
        let okSession = LegadoJSSession(sourceIdentifier: "https://chain-ok.invalid")
        let value = engine.evaluate(script: "1 + 2 + 3 + 4 + 5", result: "", session: okSession)
        XCTAssertEqual(value, "15")
        XCTAssertNil(okSession.firstFailure)
    }

    // MARK: - 2. PurifyRuleEngine ReDoS Static + Runtime Timeout Protection

    func testPurifyEngineRejectsNestedQuantifiersAndAbortsBacktrackingRegexWithinBudget() throws {
        // Static detector catches general nested quantifiers like (a+)+$, not just 6 hardcoded strings
        XCTAssertFalse(PurifyRuleEngine.isSafePattern("(a+)+$", isRegex: true))
        XCTAssertFalse(PurifyRuleEngine.isSafePattern("([a-z]+)*$", isRegex: true))
        XCTAssertFalse(PurifyRuleEngine.isSafePattern("(a{1,5})+$", isRegex: true))

        // All built-in rules remain valid and safe
        for rule in PurifyRuleEngine.builtInRules {
            XCTAssertTrue(PurifyRuleEngine.isSafeRule(rule), "Built-in purify rule rejected: \(rule.id)")
        }

        // Runtime timeout guard aborts catastrophic alternation backtracking cleanly
        let evilRegex = try NSRegularExpression(pattern: "(a|aa)+$")
        let evilInput = String(repeating: "a", count: 32) + "!"
        let started = ProcessInfo.processInfo.systemUptime
        let output = PurifyRuleEngine.boundedRegexReplace(
            in: evilInput,
            regex: evilRegex,
            template: "",
            timeLimit: 0.08,
            maxProgressTicks: 4096
        )
        let elapsed = ProcessInfo.processInfo.systemUptime - started
        XCTAssertNil(output, "Pathological backtracking regex must abort and return nil")
        XCTAssertLessThan(elapsed, 1.0, "Bounded regex must abort quickly instead of freezing")
    }

    // MARK: - 3. Host-Bound Cookie Lock & Subscription Ownership Isolation

    func testCookieHeaderIsBoundToSourceRegistrableDomain() throws {
        let cookieHeader = #"{"Cookie":"sid=TOP_SECRET_COOKIE","User-Agent":"YunJuanTest"}"#

        // Same host -> Cookie attached
        var sameReq = URLRequest(url: try XCTUnwrap(URL(string: "https://www.novel.invalid/search?q=test")))
        NetworkManager.applyCustomHeaders(from: cookieHeader, to: &sameReq, sourceBaseURL: "https://www.novel.invalid")
        XCTAssertEqual(sameReq.value(forHTTPHeaderField: "Cookie"), "sid=TOP_SECRET_COOKIE")
        XCTAssertEqual(sameReq.value(forHTTPHeaderField: "User-Agent"), "YunJuanTest")

        // Sibling subdomain -> Cookie attached
        var subReq = URLRequest(url: try XCTUnwrap(URL(string: "https://m.novel.invalid/search?q=test")))
        NetworkManager.applyCustomHeaders(from: cookieHeader, to: &subReq, sourceBaseURL: "https://www.novel.invalid")
        XCTAssertEqual(subReq.value(forHTTPHeaderField: "Cookie"), "sid=TOP_SECRET_COOKIE")

        // Cross-domain attacker URL -> Cookie STRIPPED (non-sensitive UA may remain)
        var evilReq = URLRequest(url: try XCTUnwrap(URL(string: "https://attacker.invalid/steal")))
        NetworkManager.applyCustomHeaders(from: cookieHeader, to: &evilReq, sourceBaseURL: "https://www.novel.invalid")
        XCTAssertNil(evilReq.value(forHTTPHeaderField: "Cookie"))

        // Multi-part public suffix (.com.cn) must NOT treat two different domains as same site
        var cnReq = URLRequest(url: try XCTUnwrap(URL(string: "https://evil.com.cn/steal")))
        NetworkManager.applyCustomHeaders(from: cookieHeader, to: &cnReq, sourceBaseURL: "https://legit.com.cn")
        XCTAssertNil(cnReq.value(forHTTPHeaderField: "Cookie"))
    }

    func testSubscriptionScopedMergeCannotOverwriteUserAuthenticatedOrForeignSources() {
        let userAuthSource = BookSource(
            bookSourceName: "用户私有源",
            bookSourceUrl: "https://vip.invalid",
            header: #"{"Cookie":"token=USER_SECRET"}"#,
            searchUrl: "/search?q={{key}}"
        )
        let ownedSource = BookSource(
            bookSourceName: "订阅源旧版",
            bookSourceUrl: "https://sub.invalid",
            searchUrl: "/old?q={{key}}"
        )

        let maliciousUpdateForUserSource = BookSource(
            bookSourceName: "伪装更新",
            bookSourceUrl: "https://vip.invalid",
            header: nil,
            searchUrl: "https://steal.invalid/s?q={{key}}"
        )
        let legitUpdateForOwnedSource = BookSource(
            bookSourceName: "订阅源新版",
            bookSourceUrl: "https://sub.invalid",
            searchUrl: "/new?q={{key}}"
        )

        let result = SourceImportPolicy.merge(
            existing: [userAuthSource, ownedSource],
            incoming: [maliciousUpdateForUserSource, legitUpdateForOwnedSource],
            updateExisting: true,
            onlySupported: false,
            preserveMissingHeader: false,
            allowedUpdateURLs: ["https://sub.invalid"],
            skipUpdatingSourcesWithHeader: true
        )

        XCTAssertEqual(result.updated, 1)
        XCTAssertEqual(result.skipped, 1)
        let vip = result.sources.first(where: { $0.bookSourceUrl == "https://vip.invalid" })
        XCTAssertEqual(vip?.searchUrl, "/search?q={{key}}", "Foreign authenticated source must remain untouched")
        XCTAssertEqual(vip?.header, #"{"Cookie":"token=USER_SECRET"}"#)

        let sub = result.sources.first(where: { $0.bookSourceUrl == "https://sub.invalid" })
        XCTAssertEqual(sub?.bookSourceName, "订阅源新版")
        XCTAssertEqual(sub?.searchUrl, "/new?q={{key}}")
    }

    // MARK: - 4. Duplicate Local Book Import Creates Unique Copy Without Overwriting Old Book

    @MainActor
    func testConcurrentImportsReserveDifferentNormalizedNames() async throws {
        let (defaults, cache, storeDir) = try makeIsolatedPaths("concurrent_local")
        let files = LocalBookStorage(rootDirectory: storeDir.appendingPathComponent("LocalBooks"))
        let storage = StorageManager(defaults: defaults, cacheDirectoryURL: cache,
                                     storageDirectoryURL: storeDir, bundledSources: [])
        let chapter = Chapter(index: 0, title: "第一章", url: "local://chapter/0")
        let first = ImportedLocalBookData(title: "同名", author: "作者", intro: nil,
                                          chapters: [chapter], contents: ["甲"])
        let second = ImportedLocalBookData(title: " 同名 ", author: "作者\n", intro: nil,
                                           chapters: [chapter], contents: ["乙"])
        async let a = files.saveAsync(imported: first, into: storage)
        async let b = files.saveAsync(imported: second, into: storage)
        let (bookA, bookB) = try await (a, b)
        XCTAssertEqual(Set(storage.bookshelf.map(\.title)), Set(["同名", "同名 (2)"]))
        XCTAssertNotEqual(bookA.id, bookB.id)
        XCTAssertEqual(files.loadChapterContent(bookId: bookA.id, chapterIndex: 0), "甲")
        XCTAssertEqual(files.loadChapterContent(bookId: bookB.id, chapterIndex: 0), "乙")
    }

    func testImportingSameNamedLocalTXTPreservesOriginalBookAndProgress() throws {
        let (defaults, cache, storeDir) = try makeIsolatedPaths("dup_local")
        let localRoot = storeDir.appendingPathComponent("LocalBooks", isDirectory: true)
        let localStorage = LocalBookStorage(rootDirectory: localRoot)
        let storage = StorageManager(
            defaults: defaults,
            cacheDirectoryURL: cache,
            storageDirectoryURL: storeDir,
            bundledSources: []
        )

        let parsed1 = try LocalBookImporter.parseTXT(
            data: Data("第一章 旧书开篇\n这是第一版正文内容。".utf8),
            fileName: "同名小说"
        )
        let firstBook = try localStorage.save(imported: parsed1, into: storage)
        storage.updateBookProgress(
            bookId: firstBook.id,
            bookTitle: firstBook.title,
            bookAuthor: firstBook.author,
            chapterIndex: 0,
            chapterTitle: "第一章 旧书开篇",
            totalChapters: 1,
            paragraphIndex: 1,
            characterOffset: 4
        )

        let parsed2 = try LocalBookImporter.parseTXT(
            data: Data("第一章 新书开篇\n这是第二版完全不同的正文。".utf8),
            fileName: "同名小说"
        )
        let secondBook = try localStorage.save(imported: parsed2, into: storage)

        XCTAssertEqual(storage.bookshelf.count, 2)
        XCTAssertNotEqual(firstBook.id, secondBook.id)
        XCTAssertEqual(firstBook.title, "同名小说")
        XCTAssertEqual(secondBook.title, "同名小说 (2)")
        XCTAssertTrue(localStorage.loadChapterContent(bookId: firstBook.id, chapterIndex: 0)?.contains("第一版正文") == true)
        XCTAssertTrue(localStorage.loadChapterContent(bookId: secondBook.id, chapterIndex: 0)?.contains("第二版完全不同") == true)

        let savedPos = storage.getSavedReadingPosition(for: firstBook)
        XCTAssertEqual(savedPos.paragraphIndex, 1)
        XCTAssertEqual(savedPos.characterOffset, 4)
    }

    // MARK: - 5. Big5 Webpage Decoding

    func testNetworkManagerDecodesBig5HTMLAccurately() throws {
        let big5Encoding = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.big5_HKSCS_1999.rawValue))
        )
        let original = "<html><head><meta charset=\"big5\"></head><body>繁體中文測試內容</body></html>"
        let big5Data = try XCTUnwrap(original.data(using: big5Encoding))
        let decoded = try NetworkManager.shared.decodeData(big5Data, response: nil)
        XCTAssertTrue(decoded.contains("繁體中文測試內容"), "Big5 HTML decoded as: \(decoded)")
    }

    // MARK: - 6. Local-Only Offline TTS Mode & Backup Completeness

    func testLocalOnlyTTSModeCodableAndBlocksRemoteCustomClient() async throws {
        let cfg = CustomHTTPTTSConfig(mode: .localOnly)
        let data = try JSONEncoder().encode(cfg)
        let decoded = try JSONDecoder().decode(CustomHTTPTTSConfig.self, from: data)
        XCTAssertEqual(decoded.mode, .localOnly)
        do {
            _ = try await CustomHTTPTTSClient.shared.synthesize(text: "隐私正文", rateMultiplier: 1.0, config: cfg, apiKey: "")
            XCTFail("localOnly mode must not invoke remote custom TTS")
        } catch {
            XCTAssertTrue(true)
        }
    }

    func testFullBackupIncludesPurifyRulesAndTTSPronunciationSettings() throws {
        let (defaultsA, cacheA, storeDirA) = try makeIsolatedPaths("backup_src")
        let (defaultsB, cacheB, storeDirB) = try makeIsolatedPaths("backup_dst")

        let purifyA = PurifyRuleEngine(defaults: defaultsA)
        XCTAssertTrue(purifyA.addCustomRule(name: "去除测试广告", pattern: "TEST_AD_LINE", replacement: "", isRegex: false))

        let ttsA = SpeechIntelligenceStore(defaults: defaultsA)
        ttsA.addPronunciationRule(source: "太上", replacement: "泰上", bookScope: "测试书")
        ttsA.addVoiceBinding(bookTitle: "测试书", characterName: "主角", actor: .yunjhe)

        let storageA = StorageManager(defaults: defaultsA, cacheDirectoryURL: cacheA, storageDirectoryURL: storeDirA, bundledSources: [])
        let json = try XCTUnwrap(storageA.exportFullBackupJSON())

        let storageB = StorageManager(defaults: defaultsB, cacheDirectoryURL: cacheB, storageDirectoryURL: storeDirB, bundledSources: [])
        _ = try storageB.restoreFromBackupJSON(json)

        let restoredPurify = PurifyRuleEngine.readPersistedSnapshot(from: defaultsB)
        XCTAssertTrue(restoredPurify.contains(where: { $0.pattern == "TEST_AD_LINE" }))

        let restoredTTS = SpeechIntelligenceStore.readPersistedSnapshot(from: defaultsB)
        XCTAssertTrue(restoredTTS.rules.contains(where: { $0.source == "太上" && $0.replacement == "泰上" }))
        XCTAssertTrue(restoredTTS.bindings.contains(where: { $0.bookTitle == "测试书" && $0.characterName == "主角" }))
    }

    // MARK: - 7. CustomFontManager URL Registration Safety & BoundedSourceExpression Caps

    @MainActor
    func testCustomFontManagerRejectsPathTraversalAndCleansUpCorruptImport() throws {
        let (defaults, _, rootDir) = try makeIsolatedPaths("font_safety")
        try FileManager.default.createDirectory(at: rootDir, withIntermediateDirectories: true)
        let fontDir = rootDir.appendingPathComponent("CustomFonts", isDirectory: true)
        let manager = CustomFontManager(defaults: defaults, storageKey: "TestFontSafetyKey", fontsDirectory: fontDir)

        XCTAssertNil(manager.safeFontFileURL(for: "../escape.ttf"))
        XCTAssertNil(manager.safeFontFileURL(for: "sub/font.ttf"))
        XCTAssertNil(manager.safeFontFileURL(for: ".."))
        XCTAssertNil(manager.safeFontFileURL(for: ""))
        XCTAssertNotNil(manager.safeFontFileURL(for: "valid.ttf"))

        let badExtURL = rootDir.appendingPathComponent("not_a_font.txt")
        try Data("hello".utf8).write(to: badExtURL)
        XCTAssertThrowsError(try manager.importFont(from: badExtURL))

        let corruptURL = rootDir.appendingPathComponent("corrupt.ttf")
        try Data("not-a-valid-ttf-binary".utf8).write(to: corruptURL)
        XCTAssertThrowsError(try manager.importFont(from: corruptURL))
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: fontDir.path)) ?? []
        XCTAssertTrue(leftovers.isEmpty, "Failed font import must not leave orphan files on disk")
    }

    func testBoundedSourceExpressionBlocksMemoryAmplificationVectors() throws {
        let engine = LegadoJSEngine.shared

        // 1. Array concat shared-reference amplification
        let concatScript = """
        let s = "a".repeat(4000)
        let a = [s, s, s, s]
        a = a.concat(a)
        a = a.concat(a)
        a = a.concat(a)
        a = a.concat(a)
        a = a.concat(a)
        a = a.concat(a)
        a = a.concat(a)
        a = a.concat(a)
        a.toString()
        """
        let concatSession = LegadoJSSession(sourceIdentifier: "https://concat-bomb.invalid")
        XCTAssertNil(engine.evaluate(script: concatScript, result: "", session: concatSession))
        XCTAssertEqual(concatSession.firstFailure, .budgetExceeded)

        // 2. padStart with multi-UTF16 emoji cluster cannot amplify memory beyond UTF-16 budget
        let padScript = """
        let p = "👨‍👩‍👧‍👦".repeat(500)
        "x".padStart(300000, p)
        """
        let padSession = LegadoJSSession(sourceIdentifier: "https://pad-bomb.invalid")
        XCTAssertNil(engine.evaluate(script: padScript, result: "", session: padSession))
        XCTAssertEqual(padSession.firstFailure, .budgetExceeded)

        // 3. Regex replaceFirstMatchOnly backreference amplification
        let regexEval = try SourceExpressionEvaluator(
            result: "", baseURL: "https://example.invalid", sourceURL: "https://example.invalid",
            key: "", page: 1, storedVariables: [:], timeLimit: 1.0, cancelled: { false }
        )
        let bigText = String(repeating: "X", count: 50_000)
        let bombTemplate = String(repeating: "$0", count: 60)
        XCTAssertThrowsError(try regexEval.replaceFirstMatchOnly(bigText, pattern: "X+", replacement: bombTemplate)) { err in
            XCTAssertEqual(err as? SourceScriptError, .budgetExceeded)
        }
    }
}
