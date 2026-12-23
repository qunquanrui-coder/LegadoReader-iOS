import XCTest
@testable import LegadoReader

private final class StubSafetyURLProtocol: URLProtocol {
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
            if (300...399).contains(response.statusCode),
               let location = response.value(forHTTPHeaderField: "Location"),
               let nextURL = URL(string: location) {
                let nextRequest = URLRequest(url: nextURL)
                client?.urlProtocol(self, wasRedirectedTo: nextRequest, redirectResponse: response)
                return
            }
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

final class V520SafetyAndStorageTests: XCTestCase {
    private func makeIsolatedPaths(_ name: String) throws -> (UserDefaults, URL, URL) {
        let suite = "V520SafetyTests.\(name).\(UUID().uuidString)"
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

    private func makeBook(
        title: String = "大道朝天",
        author: String = "猫腻",
        sourceURL: String = "https://src1.invalid",
        bookURL: String = "https://src1.invalid/book/1",
        lastReadTime: Date = Date()
    ) -> Book {
        Book(
            title: title,
            author: author,
            sourceUrl: sourceURL,
            sourceName: sourceURL == LocalBookStorage.localSourceURL ? "本地书库" : "测试源",
            bookUrl: bookURL,
            currentChapterIndex: 3,
            lastReadTime: lastReadTime,
            totalChapters: 20
        )
    }

    // MARK: - 1. v5.1.0 Upgrade Launch Crash Regression

    func testUpgradeWithExistingConfigAndSharedFlagDoesNotDeadlock() throws {
        let (defaults, cache, storeDir) = try makeIsolatedPaths("upgrade_no_deadlock")
        let previousTheme = AppPalette.activeGlassTheme
        defer { AppPalette.setActiveGlassTheme(previousTheme) }

        var legacyConfig = ReaderConfig.default
        legacyConfig.selectGlassTheme(.celadonJade, followSystem: false)
        let data = try JSONEncoder().encode(legacyConfig)
        defaults.set(data, forKey: "LegadoReader_ReaderConfig_v2")

        // Previously, setting `self.readerConfig = savedConfig` during init triggered
        // `didSet -> if self === StorageManager.shared`, deadlocking dispatch_once on upgrade.
        let store = StorageManager(
            defaults: defaults,
            cacheDirectoryURL: cache,
            storageDirectoryURL: storeDir,
            loadDefaults: true,
            bundledSources: [],
            isSharedInstance: true
        )
        XCTAssertEqual(store.readerConfig.effectiveAppGlassTheme, .celadonJade)
        XCTAssertEqual(AppPalette.activeGlassTheme, .celadonJade)
    }

    // MARK: - 2. Corrupted Data Quarantine & Write-Lock Protection (A2)

    func testCorruptedLegacyBookshelfAndSourcesAreQuarantinedAndWriteLocked() throws {
        let (defaults, cache, storeDir) = try makeIsolatedPaths("corrupted_legacy")
        let badShelfBytes = Data("{not valid shelf json".utf8)
        let badSourceBytes = Data("[broken sources".utf8)
        defaults.set(badShelfBytes, forKey: "LegadoReader_Bookshelf_v2")
        defaults.set(badSourceBytes, forKey: "LegadoReader_BookSources_v2_1")

        let bundled = [BookSource(bookSourceName: "内置测试源", bookSourceUrl: "https://bundled.invalid")]
        let store = StorageManager(
            defaults: defaults,
            cacheDirectoryURL: cache,
            storageDirectoryURL: storeDir,
            bundledSources: bundled
        )

        XCTAssertTrue(store.isBookshelfWriteLocked)
        XCTAssertTrue(store.isBookSourcesWriteLocked)
        XCTAssertTrue(store.bookshelf.isEmpty)
        XCTAssertTrue(store.bookSources.isEmpty, "Corrupted sources must not silently reset to bundled defaults")
        XCTAssertNotNil(store.storageWarningMessage)

        // Attempting to save during write-lock must NOT overwrite original UserDefaults or disk files
        store.bookshelf = [makeBook()]
        store.saveBookshelf()
        store.bookSources = bundled
        store.saveBookSources()

        XCTAssertEqual(defaults.data(forKey: "LegadoReader_Bookshelf_v2"), badShelfBytes)
        XCTAssertEqual(defaults.data(forKey: "LegadoReader_BookSources_v2_1"), badSourceBytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: storeDir.appendingPathComponent("bookshelf.json").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: storeDir.appendingPathComponent("book_sources.json").path))

        let quarantineDir = storeDir.appendingPathComponent("CorruptedBackups", isDirectory: true)
        let quarantinedFiles = (try? FileManager.default.contentsOfDirectory(atPath: quarantineDir.path)) ?? []
        XCTAssertEqual(quarantinedFiles.count, 2)

        // Fresh install without any legacy data still loads bundled defaults cleanly
        let (freshDefaults, freshCache, freshStoreDir) = try makeIsolatedPaths("fresh_defaults")
        let fresh = StorageManager(
            defaults: freshDefaults,
            cacheDirectoryURL: freshCache,
            storageDirectoryURL: freshStoreDir,
            bundledSources: bundled
        )
        XCTAssertFalse(fresh.isBookshelfWriteLocked)
        XCTAssertFalse(fresh.isBookSourcesWriteLocked)
        XCTAssertEqual(fresh.bookSources, bundled)
    }

    // MARK: - 3. Atomic File Storage Migration & .bak Self-Healing (T7)

    func testFileMigrationBakRecoveryAndNoRollbackToStaleDefaults() throws {
        let (defaults, cache, storeDir) = try makeIsolatedPaths("file_migration")
        let initialBook = makeBook(title: "旧书架书", author: "作者甲")
        let initialSource = BookSource(bookSourceName: "旧书源", bookSourceUrl: "https://old.invalid")
        defaults.set(try JSONEncoder().encode([initialBook]), forKey: "LegadoReader_Bookshelf_v2")
        defaults.set(try JSONEncoder().encode([initialSource]), forKey: "LegadoReader_BookSources_v2_1")

        // First launch migrates from UserDefaults -> JSON files while keeping legacy keys untouched
        let migrated = StorageManager(
            defaults: defaults,
            cacheDirectoryURL: cache,
            storageDirectoryURL: storeDir,
            bundledSources: []
        )
        XCTAssertEqual(migrated.bookshelf.map(\.title), ["旧书架书"])
        XCTAssertEqual(migrated.bookSources.map(\.bookSourceName), ["旧书源"])
        let shelfFile = storeDir.appendingPathComponent("bookshelf.json")
        let shelfBak = storeDir.appendingPathComponent("bookshelf.json.bak")
        XCTAssertTrue(FileManager.default.fileExists(atPath: shelfFile.path))
        XCTAssertNotNil(defaults.data(forKey: "LegadoReader_Bookshelf_v2"), "Legacy key retained for safety")

        // Add a second book so main file updates and previous valid snapshot is written to .bak
        _ = migrated.addBookToShelf(makeBook(title: "第二本书", author: "作者乙", bookURL: "https://src1.invalid/book/2"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: shelfBak.path))

        // Corrupt main bookshelf.json -> relaunch recovers cleanly from .bak
        try Data("corrupted-main".utf8).write(to: shelfFile, options: .atomic)
        let recovered = StorageManager(
            defaults: defaults,
            cacheDirectoryURL: cache,
            storageDirectoryURL: storeDir,
            bundledSources: []
        )
        XCTAssertFalse(recovered.isBookshelfWriteLocked)
        XCTAssertEqual(recovered.bookshelf.map(\.title), ["旧书架书"])

        // Corrupt BOTH main and .bak -> must NOT silently fall back to stale UserDefaults
        try Data("corrupted-main-2".utf8).write(to: shelfFile, options: .atomic)
        try Data("corrupted-bak-2".utf8).write(to: shelfBak, options: .atomic)
        let doubleCorrupt = StorageManager(
            defaults: defaults,
            cacheDirectoryURL: cache,
            storageDirectoryURL: storeDir,
            bundledSources: []
        )
        XCTAssertTrue(doubleCorrupt.isBookshelfWriteLocked)
        XCTAssertTrue(doubleCorrupt.bookshelf.isEmpty)
        XCTAssertNotNil(doubleCorrupt.storageWarningMessage)
    }

    // MARK: - 4. Local Book Protection on Add & Backup Restore

    func testLocalBookIsProtectedAgainstOnlineOverwriteAndBackupRestore() throws {
        let (defaults, cache, storeDir) = try makeIsolatedPaths("local_book_guard")
        let store = StorageManager(
            defaults: defaults,
            cacheDirectoryURL: cache,
            storageDirectoryURL: storeDir,
            bundledSources: []
        )
        let localBook = makeBook(
            title: "剑来",
            author: "烽火戏诸侯",
            sourceURL: LocalBookStorage.localSourceURL,
            bookURL: "local://book/local-id-1",
            lastReadTime: Date(timeIntervalSince1970: 1000)
        )
        _ = store.addBookToShelf(localBook)

        // Adding an online book with same title/author must NOT replace the local book
        let onlineBook = makeBook(
            title: "剑来",
            author: "烽火戏诸侯",
            sourceURL: "https://online.invalid",
            bookURL: "https://online.invalid/jianlai",
            lastReadTime: Date(timeIntervalSince1970: 2000)
        )
        _ = store.addBookToShelf(onlineBook)
        XCTAssertEqual(store.bookshelf.count, 2)
        XCTAssertTrue(store.bookshelf.contains(where: { LocalBookStorage.isLocalBook($0) }))
        XCTAssertTrue(store.bookshelf.contains(where: { $0.sourceUrl == "https://online.invalid" }))

        // Backup restore containing only a newer online copy must keep the local book intact
        let backupStore = StorageManager(
            defaults: try makeIsolatedPaths("local_book_backup_src").0,
            cacheDirectoryURL: cache.appendingPathComponent("b2", isDirectory: true),
            bundledSources: []
        )
        _ = backupStore.addBookToShelf(makeBook(
            title: "剑来",
            author: "烽火戏诸侯",
            sourceURL: "https://online2.invalid",
            bookURL: "https://online2.invalid/jianlai",
            lastReadTime: Date(timeIntervalSince1970: 9000)
        ))
        let backupJSON = try XCTUnwrap(backupStore.exportFullBackupJSON())
        _ = try store.restoreFromBackupJSON(backupJSON, sourcePolicy: .useBackup, configPolicy: .keepLocal)
        XCTAssertTrue(store.bookshelf.contains(where: { LocalBookStorage.isLocalBook($0) && $0.bookUrl == "local://book/local-id-1" }))
    }

    // MARK: - 5. Listening Duration Tracking in SpeechSynthesizerManager (T3)

    func testListeningDurationTrackedAcrossPauseStopAndLongSessions() throws {
        let (defaults, cache, storeDir) = try makeIsolatedPaths("tts_stats")
        let store = StorageManager(
            defaults: defaults,
            cacheDirectoryURL: cache,
            storageDirectoryURL: storeDir,
            bundledSources: []
        )
        var fakeNow = Date(timeIntervalSince1970: 1_700_000_000)
        var recordedChunks: [(seconds: Int, date: Date)] = []

        let manager = SpeechSynthesizerManager(
            testing: true,
            storage: store,
            nowProvider: { fakeNow },
            onRecordListeningSeconds: { seconds, date in
                recordedChunks.append((seconds, date))
            }
        )

        manager.startReading(paragraphs: ["第一段测试文本。", "第二段测试文本。"], fromIndex: 0)
        fakeNow = fakeNow.addingTimeInterval(300) // 5 minutes
        XCTAssertTrue(manager.pauseByUser())
        XCTAssertEqual(recordedChunks.reduce(0) { $0 + $1.seconds }, 300)

        // Time elapsed while paused must NOT be counted
        fakeNow = fakeNow.addingTimeInterval(600)
        manager.checkpointListeningDuration()
        XCTAssertEqual(recordedChunks.reduce(0) { $0 + $1.seconds }, 300)

        // Resume and listen for 70 minutes (4200s) -> chunked into <= 3600s slices on stop
        XCTAssertTrue(manager.resumeOrPause())
        fakeNow = fakeNow.addingTimeInterval(4200)
        manager.stop()

        let totalSeconds = recordedChunks.reduce(0) { $0 + $1.seconds }
        XCTAssertEqual(totalSeconds, 4500)
        XCTAssertTrue(recordedChunks.allSatisfy { $0.seconds <= 3600 })
    }

    // MARK: - 6. Network Scheme, Redirect & Size Cap Enforcement (T4)

    func testNetworkManagerRejectsNonHTTPSchemesRedirectsAndOversizedResponses() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubSafetyURLProtocol.self]
        let manager = NetworkManager(configuration: config, maxResponseBytes: 4096)
        defer { StubSafetyURLProtocol.handler = nil }

        // 1. Direct file:// rejected
        do {
            _ = try await manager.fetchString(from: "file:///etc/passwd")
            XCTFail("Expected unsupportedScheme error for file://")
        } catch let err as NetworkSafetyError {
            XCTAssertEqual(err, .unsupportedScheme("file"))
        }

        // 2. HTTP redirect to file:// rejected
        StubSafetyURLProtocol.handler = { req in
            let url = try XCTUnwrap(req.url)
            switch url.path {
            case "/redirect-file":
                let resp = HTTPURLResponse(
                    url: url,
                    statusCode: 302,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Location": "file:///etc/passwd"]
                )!
                return (resp, Data())
            case "/too-big":
                let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
                return (resp, Data(repeating: 0x41, count: 8192))
            default:
                let resp = HTTPURLResponse(
                    url: url,
                    statusCode: 200,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "text/plain; charset=utf-8"]
                )!
                return (resp, Data("hello 云卷".utf8))
            }
        }

        do {
            _ = try await manager.fetchString(from: "https://stub.invalid/redirect-file")
            XCTFail("Expected unsupportedScheme error on redirect to file://")
        } catch let err as NetworkSafetyError {
            XCTAssertEqual(err, .unsupportedScheme("file"))
        }

        // 3. Oversized response (> 4096 bytes) rejected
        do {
            _ = try await manager.fetchString(from: "https://stub.invalid/too-big")
            XCTFail("Expected responseTooLarge error")
        } catch let err as NetworkSafetyError {
            XCTAssertEqual(err, .responseTooLarge(limitBytes: 4096))
        }

        // 4. Normal HTTPS request succeeds
        let (body, finalURL) = try await manager.fetchString(from: "https://stub.invalid/ok")
        XCTAssertEqual(body, "hello 云卷")
        XCTAssertEqual(finalURL.absoluteString, "https://stub.invalid/ok")
    }

    // MARK: - 7. Redacted Backup Export & Plaintext HTTP Detection (T5)

    @MainActor
    func testRedactedBackupStripsSecretsAndRestorePreservesLocalSecrets() throws {
        let (defaults, cache, storeDir) = try makeIsolatedPaths("redacted_backup")
        let store = StorageManager(
            defaults: defaults,
            cacheDirectoryURL: cache,
            storageDirectoryURL: storeDir,
            bundledSources: []
        )

        let secretSource = BookSource(
            bookSourceName: "私密源",
            bookSourceUrl: "https://secret.invalid",
            header: "{\"Cookie\":\"session=SECRET_COOKIE_123\"}"
        )
        store.bookSources = [secretSource]
        store.saveBookSources()

        let subStore = SourceSubscriptionStore(defaults: defaults)
        XCTAssertTrue(subStore.add(url: "https://worker.invalid/SECRET_ACCESS_KEY_999/sources.json", name: "私有源"))

        let redactedJSON = try XCTUnwrap(store.exportFullBackupJSON(includeSensitiveData: false))
        XCTAssertFalse(redactedJSON.contains("SECRET_COOKIE_123"))
        XCTAssertFalse(redactedJSON.contains("SECRET_ACCESS_KEY_999"))

        // Restoring the redacted backup with `.useBackup` must NOT wipe local header or subscriptions
        _ = try store.restoreFromBackupJSON(redactedJSON, sourcePolicy: .useBackup, configPolicy: .keepLocal)
        XCTAssertEqual(store.bookSources.first?.header, "{\"Cookie\":\"session=SECRET_COOKIE_123\"}")
        let remainingSubs = SourceSubscriptionStore.readPersistedSnapshot(from: defaults)
        XCTAssertEqual(remainingSubs.map(\.url), ["https://worker.invalid/SECRET_ACCESS_KEY_999/sources.json"])

        // WebDAV plaintext HTTP detection & sensitive data toggle persistence
        let webdav = WebDAVSyncManager(defaults: defaults)
        webdav.config.serverURL = "http://192.168.1.10:5244/dav/"
        XCTAssertTrue(webdav.isPlaintextHTTP)
        webdav.config.serverURL = "https://dav.jianguoyun.com/dav/"
        XCTAssertFalse(webdav.isPlaintextHTTP)

        XCTAssertTrue(webdav.config.effectiveIncludeSensitiveData)
        webdav.config.includeSensitiveData = false
        let reloadedWebDAV = WebDAVSyncManager(defaults: defaults)
        XCTAssertFalse(reloadedWebDAV.config.effectiveIncludeSensitiveData)
    }

    // MARK: - 8. Coexisting Local/Online Removal Isolation & Anti-Downgrade Redirect

    func testRemovingOnlineCopyPreservesCoexistingLocalBookAndMetadata() throws {
        let (defaults, cache, storeDir) = try makeIsolatedPaths("coexisting_remove")
        let store = StorageManager(
            defaults: defaults,
            cacheDirectoryURL: cache,
            storageDirectoryURL: storeDir,
            bundledSources: []
        )
        let localBook = makeBook(
            title: "雪中悍刀行",
            author: "烽火戏诸侯",
            sourceURL: LocalBookStorage.localSourceURL,
            bookURL: "local://book/xuezhong-1"
        )
        let onlineBook = makeBook(
            title: "雪中悍刀行",
            author: "烽火戏诸侯",
            sourceURL: "https://online.invalid",
            bookURL: "https://online.invalid/book/xuezhong"
        )
        let addedLocal = store.addBookToShelf(localBook)
        let addedOnline = store.addBookToShelf(onlineBook)
        XCTAssertEqual(store.bookshelf.count, 2)

        // Switching source on the online copy must NOT overwrite the coexisting local copy ahead of it
        let onlineCopy2 = makeBook(
            title: "雪中悍刀行",
            author: "烽火戏诸侯",
            sourceURL: "https://online2.invalid",
            bookURL: "https://online2.invalid/book/xuezhong"
        )
        _ = store.addBookToShelf(onlineCopy2)
        XCTAssertEqual(store.bookshelf.count, 2)
        XCTAssertTrue(store.bookshelf.contains(where: { $0.id == addedLocal.id && LocalBookStorage.isLocalBook($0) }))

        // Local book's write token must remain valid even after the coexisting online copy is removed
        let localToken = store.bookWriteToken(for: addedLocal)
        store.removeBookFromShelf(addedOnline)
        XCTAssertEqual(store.bookshelf.count, 1)
        XCTAssertTrue(LocalBookStorage.isLocalBook(store.bookshelf[0]))
        XCTAssertEqual(store.bookshelf[0].bookUrl, "local://book/xuezhong-1")
        XCTAssertTrue(store.acceptsBookWrite(localToken))
    }

    func testNetworkManagerBlocksHTTPSDowngradeRedirectWhenRequested() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubSafetyURLProtocol.self]
        let manager = NetworkManager(configuration: config, maxResponseBytes: 4096)
        defer { StubSafetyURLProtocol.handler = nil }

        StubSafetyURLProtocol.handler = { req in
            let url = try XCTUnwrap(req.url)
            let resp = HTTPURLResponse(
                url: url,
                statusCode: 302,
                httpVersion: "HTTP/1.1",
                headerFields: ["Location": "http://stub.invalid/plaintext"]
            )!
            return (resp, Data())
        }

        let request = URLRequest(url: URL(string: "https://stub.invalid/secure")!)
        do {
            _ = try await manager.performDataRequest(request, maxBytes: 4096, disallowHTTPSDowngrade: true)
            XCTFail("Expected unsupportedScheme error on HTTPS->HTTP downgrade")
        } catch let err as NetworkSafetyError {
            XCTAssertEqual(err, .unsupportedScheme("http (https downgrade)"))
        }
    }
}
