import XCTest
import CoreFoundation
import Compression
@testable import LegadoReader

final class V5IntelligenceAndReaderTests: XCTestCase {

    // MARK: - 1. Intelligent Theatre TTS & Dialogue Memory
    func testDialogueMemoryRemembersCharactersAndAlternatesUnattributedTurns() {
        let memory = ChapterDialogueMemory()

        // Turn 1: Elder with explicit cue ("白发老祖缓缓开口道：")
        let p1 = "白发老祖缓缓开口道：“年轻人，切勿轻举妄动！”"
        let plan1 = memory.plan(paragraph: p1, primaryVoice: .yunxi, style: .multiRoleDrama)
        XCTAssertEqual(plan1.primaryArchetype, .elder)
        XCTAssertTrue(plan1.speakerLabel.contains("老祖"))

        // Turn 2: Female character named 林婉儿
        let p2 = "林婉儿轻声道：“师兄，我们还是先退吧。”"
        let plan2 = memory.plan(paragraph: p2, primaryVoice: .yunxi, style: .multiRoleDrama)
        XCTAssertEqual(plan2.primaryArchetype, .femaleYoung)
        XCTAssertTrue(plan2.speakerLabel.contains("林婉儿"))

        // Turn 3: Unattributed consecutive dialogue -> alternates away from femaleYoung
        let p3 = "“不行，今日必须分出胜负！”"
        let plan3 = memory.plan(paragraph: p3, primaryVoice: .yunxi, style: .multiRoleDrama)
        XCTAssertNotEqual(plan3.primaryArchetype, .femaleYoung)

        // Turn 4: Mentioning 林婉儿 again without feminine adjective still recalls her femaleYoung archetype
        let p4 = "林婉儿道：“那我陪你一起。”"
        let plan4 = memory.plan(paragraph: p4, primaryVoice: .yunxi, style: .multiRoleDrama)
        XCTAssertEqual(plan4.primaryArchetype, .femaleYoung)
    }

    func testDialogueMemoryStripsAdverbsAndRespectsPerBookVoiceBindings() {
        let memory = ChapterDialogueMemory()
        XCTAssertEqual(memory.extractSpeakerName(preceding: "韩立淡淡说道：", following: ""), "韩立")
        XCTAssertEqual(memory.extractSpeakerName(preceding: "萧炎冷冷笑道：", following: ""), "萧炎")
        XCTAssertEqual(memory.extractSpeakerName(preceding: "白发老祖缓缓开口道：", following: ""), "老祖")

        let globalBinding = BookVoiceBinding(bookTitle: "", characterName: "韩立", actor: .yunyang)
        let bookBinding = BookVoiceBinding(bookTitle: "凡人修仙传", characterName: "韩立", actor: .yunjhe)

        // Book-specific binding must override global binding regardless of array order
        let boundPlan = memory.plan(
            paragraph: "韩立淡淡说道：“此物与我有缘。”",
            primaryVoice: .yunxi,
            style: .multiRoleDrama,
            bookTitle: "凡人修仙传",
            bindings: [globalBinding, bookBinding]
        )
        XCTAssertEqual(boundPlan.turns.last?.voice, .yunjhe)

        let headerPlan = memory.plan(
            paragraph: "第一章 山边小村",
            primaryVoice: .yunxi,
            style: .multiRoleDrama,
            isChapterHeader: true
        )
        XCTAssertEqual(headerPlan.speakerLabel, "章首报幕")
        let ssml = headerPlan.turns.first?.buildSSML(baseRateMultiplier: 1.0) ?? ""
        XCTAssertTrue(ssml.contains("<break time='680ms'/>"))
    }

    func testPronunciationDictionaryAndDividerSkipping() {
        let suite = "V5TTSStoreTests_\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = SpeechIntelligenceStore(defaults: defaults)
        let corrected = store.applyPronunciation("他天生重瞳，在秘境剑冢中修炼百年道行。")
        XCTAssertTrue(corrected.contains("虫瞳"))
        XCTAssertTrue(corrected.contains("密境"))
        XCTAssertTrue(corrected.contains("剑肿"))
        XCTAssertTrue(corrected.contains("道恒"))

        store.addPronunciationRule(source: "单雄信", replacement: "善雄信", bookScope: "隋唐")
        XCTAssertEqual(store.applyPronunciation("单雄信出战", bookTitle: "隋唐演义"), "善雄信出战")
        XCTAssertEqual(store.applyPronunciation("单雄信出战", bookTitle: "剑来"), "单雄信出战")

        XCTAssertTrue(store.shouldSkipParagraph("——————————"))
        XCTAssertTrue(store.shouldSkipParagraph("******"))
        XCTAssertTrue(store.shouldSkipParagraph("PS：求月票求推荐票！"))
        XCTAssertFalse(store.shouldSkipParagraph("少年拔出长剑，迎风而立。"))
    }

    @MainActor
    func testSleepTimerFadeOutCurveAndSkipPreviousOverDividers() {
        XCTAssertEqual(SleepTimerMode.fadeOutVolume(remainingSeconds: 60), 1.0, accuracy: 0.001)
        XCTAssertEqual(SleepTimerMode.fadeOutVolume(remainingSeconds: 15), 0.53, accuracy: 0.01)
        XCTAssertEqual(SleepTimerMode.fadeOutVolume(remainingSeconds: 0), 0.06, accuracy: 0.001)

        let suite = "V5SpeechSkipPrevTests_\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("SpeechSkipPrev_\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: tempDir)
        }
        let store = StorageManager(defaults: defaults, cacheDirectoryURL: tempDir, loadDefaults: false)
        let manager = SpeechSynthesizerManager(testing: true, storage: store)
        let paras = [
            "第一段正常剧情正文。",
            "——————————",
            "******",
            "第四段后续剧情正文。"
        ]
        manager.startReading(paragraphs: paras, fromIndex: 3, bookTitle: "测试书", chapterTitle: "第一章")
        XCTAssertEqual(manager.currentParagraphIndex, 3)

        // Skipping backward across divider lines must land on index 0 rather than bouncing back to index 3
        manager.skipPrevious()
        XCTAssertEqual(manager.currentParagraphIndex, 0)
        manager.stop()
    }

    // MARK: - 2. Local TXT & EPUB (STORE + DEFLATE) Importer + LocalBookStorage
    func testTXTImporterSplitsChineseChaptersAndHandlesGB18030() throws {
        let sample = """
        楔子 少年离乡
        北风呼啸，少年背起行囊踏出村口。

        第一章 初入江湖
        官道之上尘土飞扬，客栈灯火摇曳。

        第二章 剑气长存
        一剑破云，山河震动。
        """
        let utf8Data = Data(sample.utf8)
        let parsed = try LocalBookImporter.parseTXT(data: utf8Data, fileName: "江湖行")
        XCTAssertEqual(parsed.title, "江湖行")
        XCTAssertEqual(parsed.chapters.count, 3)
        XCTAssertTrue(parsed.chapters[0].title.contains("楔子"))
        XCTAssertTrue(parsed.chapters[1].title.contains("第一章"))
        XCTAssertTrue(parsed.contents[2].contains("一剑破云"))

        let gbEncoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        let gbData = try XCTUnwrap("第一章 古籍测试\n这是简体中文GB18030编码正文。".data(using: gbEncoding))
        let gbParsed = try LocalBookImporter.parseTXT(data: gbData, fileName: "古籍")
        XCTAssertEqual(gbParsed.chapters.count, 1)
        XCTAssertTrue(gbParsed.contents[0].contains("GB18030编码正文"))
    }

    func testEPUBImporterParsesBothStoredAndDeflateCompressedArchives() throws {
        let containerXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
          <rootfiles>
            <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
          </rootfiles>
        </container>
        """
        let opfXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="2.0">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:title>云卷测试集</dc:title>
            <dc:creator>宋韵作者</dc:creator>
          </metadata>
          <manifest>
            <item id="ch1" href="text/ch1.xhtml" media-type="application/xhtml+xml"/>
            <item id="ch2" href="text/ch2.xhtml" media-type="application/xhtml+xml"/>
          </manifest>
          <spine>
            <itemref idref="ch1"/>
            <itemref idref="ch2"/>
          </spine>
        </package>
        """
        let longBody = String(repeating: "晨光初透窗棂，墨香氤氲满室，案上书卷静静展开。", count: 120)
        let ch1 = "<html><head><title>第一卷 晨雾</title></head><body><h1>第一卷 晨雾</h1><p>\(longBody)</p></body></html>"
        let ch2 = "<html><head><title>第二卷 夜雨</title></head><body><h1>第二卷 夜雨</h1><p>听雨轩外芭蕉声碎。</p></body></html>"

        let entries: [(String, Data)] = [
            ("META-INF/container.xml", Data(containerXML.utf8)),
            ("OEBPS/content.opf", Data(opfXML.utf8)),
            ("OEBPS/text/ch1.xhtml", Data(ch1.utf8)),
            ("OEBPS/text/ch2.xhtml", Data(ch2.utf8))
        ]

        // 1. STORE archive
        let storedZip = Self.makeZip(entries, deflate: false)
        let storedParsed = try LocalBookImporter.parseEPUB(data: storedZip, fileName: "fallback")
        XCTAssertEqual(storedParsed.title, "云卷测试集")
        XCTAssertEqual(storedParsed.author, "宋韵作者")
        XCTAssertEqual(storedParsed.chapters.count, 2)
        XCTAssertEqual(storedParsed.chapters[0].title, "第一卷 晨雾")
        XCTAssertTrue(storedParsed.contents[0].contains("晨光初透窗棂"))
        XCTAssertTrue(storedParsed.contents[1].contains("听雨轩外芭蕉声碎"))

        // 2. DEFLATE archive (>4KB chapter with uncompressedSize=0 to verify streaming inflation)
        let deflateZip = Self.makeZip(entries, deflate: true, zeroUncompressedSize: true)
        let deflateParsed = try LocalBookImporter.parseEPUB(data: deflateZip, fileName: "fallback")
        XCTAssertEqual(deflateParsed.chapters.count, 2)
        XCTAssertGreaterThan(deflateParsed.contents[0].utf8.count, 6000)
        XCTAssertTrue(deflateParsed.contents[1].contains("听雨轩外芭蕉声碎"))
    }

    func testLocalBookStorageRoundTripAndCleanup() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("LocalBookStorageTest_\(UUID().uuidString)", isDirectory: true)
        let suite = "LocalBookStorageTest_\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            try? FileManager.default.removeItem(at: tempDir)
            defaults.removePersistentDomain(forName: suite)
        }

        let localStorage = LocalBookStorage(rootDirectory: tempDir)
        let storage = StorageManager(defaults: defaults, cacheDirectoryURL: tempDir.appendingPathComponent("Cache", isDirectory: true), loadDefaults: false)
        let parsed = try LocalBookImporter.parseTXT(data: Data("第一章 开端\n微风拂过书页。".utf8), fileName: "测试本地书")
        let savedBook = try localStorage.save(imported: parsed, into: storage)

        XCTAssertTrue(LocalBookStorage.isLocalBook(savedBook))
        XCTAssertEqual(localStorage.loadChapters(for: savedBook).count, 1)
        XCTAssertTrue(localStorage.hasChapterContent(bookId: savedBook.id, chapterIndex: 0))
        XCTAssertTrue(localStorage.loadChapterContent(bookId: savedBook.id, chapterIndex: 0)?.contains("微风拂过书页") == true)

        localStorage.deleteBookData(bookId: savedBook.id)
        XCTAssertTrue(localStorage.loadChapters(for: savedBook).isEmpty)
        XCTAssertFalse(localStorage.hasChapterContent(bookId: savedBook.id, chapterIndex: 0))
    }

    // MARK: - 3. Bookmarks, Highlights, In-Book Search & Reading Stats
    @MainActor
    func testReadingNotesStoreBookmarksHighlightsAndInBookSearch() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("V5NotesSearch_\(UUID().uuidString)", isDirectory: true)
        let suite = "V5NotesTest_\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            try? FileManager.default.removeItem(at: tempDir)
            defaults.removePersistentDomain(forName: suite)
        }

        let notes = ReadingNotesStore(defaults: defaults)
        let localStorage = LocalBookStorage(rootDirectory: tempDir.appendingPathComponent("Local", isDirectory: true))
        let storage = StorageManager(defaults: defaults, cacheDirectoryURL: tempDir.appendingPathComponent("Cache", isDirectory: true), loadDefaults: false)

        let parsed = try LocalBookImporter.parseTXT(
            data: Data("第一章 初遇\n夜幕降临，青莲剑意在竹林间流转。\n第二章 问道\n江湖夜雨十年灯。".utf8),
            fileName: "青莲记"
        )
        let book = try localStorage.save(imported: parsed, into: storage)

        let added = notes.toggleBookmark(book: book, chapterIndex: 0, chapterTitle: "第一章 初遇", paragraphIndex: 0, excerpt: "青莲剑意在竹林间流转")
        XCTAssertTrue(added)
        XCTAssertTrue(notes.isBookmarked(book: book, chapterIndex: 0, paragraphIndex: 0))
        XCTAssertEqual(notes.bookmarks(for: book).count, 1)

        notes.saveHighlight(book: book, chapterIndex: 0, chapterTitle: "第一章 初遇", paragraphIndex: 0, quote: "青莲剑意", note: "关键伏笔", tint: .vermilion)
        let hl = notes.highlight(for: book, chapterIndex: 0, paragraphIndex: 0)
        XCTAssertEqual(hl?.tint, .vermilion)
        XCTAssertEqual(hl?.note, "关键伏笔")

        // Full-text search across local book chapters
        let hits = await ReadingNotesStore.searchInBook(
            book: book,
            chapters: parsed.chapters,
            query: "青莲剑意",
            storage: storage,
            localStorage: localStorage
        )
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits[0].chapterIndex, 0)
        XCTAssertTrue(hits[0].snippet.contains("青莲剑意"))

        let removed = notes.toggleBookmark(book: book, chapterIndex: 0, chapterTitle: "第一章 初遇", paragraphIndex: 0, excerpt: "")
        XCTAssertFalse(removed)
        XCTAssertTrue(notes.bookmarks(for: book).isEmpty)
    }

    @MainActor
    func testReadingStatsTracksTodayTotalAndStreakDeterministically() {
        let suite = "V5StatsTest_\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let stats = ReadingStatsStore(defaults: defaults)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .autoupdatingCurrent
        let reference = cal.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 12))!
        let yesterday = cal.date(byAdding: .day, value: -1, to: reference)!

        stats.recordReading(seconds: 600, on: yesterday)
        stats.recordReading(seconds: 300, on: reference)
        stats.recordListening(seconds: 420, on: reference)

        XCTAssertEqual(stats.todayMinutes(on: reference), 12)
        XCTAssertEqual(stats.totalMinutes, 22)
        XCTAssertEqual(stats.totalListeningMinutes, 7)
        XCTAssertEqual(stats.activeStreakDays(asOf: reference), 2)
    }

    // MARK: - 4. WebDAV URL Resolution & Legacy Codable Compatibility
    @MainActor
    func testWebDAVURLResolutionAndNestedDirectorySegments() throws {
        let suite = "V5WebDAVTests_\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let sync = WebDAVSyncManager(defaults: defaults)
        sync.config.serverURL = "https://dav.jianguoyun.com/dav"
        sync.config.remoteDirectory = "/Backups/YunJuan/../Sync/"
        XCTAssertEqual(sync.resolvedDirectorySegments(), ["Backups", "YunJuan", "Sync"])
        let fileURL = try sync.resolvedBackupFileURL()
        XCTAssertEqual(fileURL.absoluteString, "https://dav.jianguoyun.com/dav/Backups/YunJuan/Sync/yunjuan_cloud_backup.json")

        sync.config.serverURL = "https://"
        XCTAssertThrowsError(try sync.resolvedBaseURL())
    }

    func testV5ConfigAndBookDecodeLegacyV4JSON() throws {
        let legacyConfigJSON = """
        {
          "fontSize": 19,
          "lineSpacing": 10,
          "theme": "宣纸白",
          "fontDesign": "书宋衬线"
        }
        """
        let config = try JSONDecoder().decode(ReaderConfig.self, from: Data(legacyConfigJSON.utf8))
        XCTAssertEqual(config.effectivePageTransitionStyle, .slide)
        XCTAssertEqual(config.effectiveAppAppearanceMode, .system)
        XCTAssertNil(config.customFontPostScriptName)

        let legacyBookJSON = """
        {
          "id": "b1",
          "title": "旧版书架",
          "author": "作者",
          "sourceUrl": "https://a.com",
          "sourceName": "A",
          "bookUrl": "https://a.com/1",
          "currentChapterIndex": 1,
          "totalChapters": 10
        }
        """
        let book = try JSONDecoder().decode(Book.self, from: Data(legacyBookJSON.utf8))
        XCTAssertNil(book.shelfGroup)
        XCTAssertNil(book.isPinned)
        XCTAssertEqual(book.currentChapterIndex, 1)
    }

    @MainActor
    func testFullBackupIncludesNotesAndBookRemovalCleansNotes() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("V5BackupNotes_\(UUID().uuidString)", isDirectory: true)
        let suiteA = "V5BackupNotesA_\(UUID().uuidString)"
        let suiteB = "V5BackupNotesB_\(UUID().uuidString)"
        let defaultsA = UserDefaults(suiteName: suiteA)!
        let defaultsB = UserDefaults(suiteName: suiteB)!
        defer {
            try? FileManager.default.removeItem(at: tempDir)
            defaultsA.removePersistentDomain(forName: suiteA)
            defaultsB.removePersistentDomain(forName: suiteB)
        }

        let storageA = StorageManager(defaults: defaultsA, cacheDirectoryURL: tempDir.appendingPathComponent("A", isDirectory: true), loadDefaults: false, onBookRemoval: { _ in })
        let notesA = ReadingNotesStore(defaults: defaultsA)
        let book = Book(title: "云卷笔记测试", author: "作者乙", sourceUrl: "https://ex.com", sourceName: "示例", bookUrl: "https://ex.com/b")
        _ = storageA.addBookToShelf(book)
        _ = notesA.toggleBookmark(book: book, chapterIndex: 1, chapterTitle: "第二章", paragraphIndex: 3, excerpt: "重要伏笔")
        notesA.saveHighlight(book: book, chapterIndex: 1, chapterTitle: "第二章", paragraphIndex: 3, quote: "重要伏笔", note: "同步批注", tint: .amber)

        let json = try XCTUnwrap(storageA.exportFullBackupJSON())

        // Restore into clean device B -> bookmarks & highlights must be synced!
        let storageB = StorageManager(defaults: defaultsB, cacheDirectoryURL: tempDir.appendingPathComponent("B", isDirectory: true), loadDefaults: false, onBookRemoval: { _ in })
        _ = try storageB.restoreFromBackupJSON(json)
        let notesB = ReadingNotesStore(defaults: defaultsB)
        XCTAssertEqual(notesB.bookmarks(for: book).count, 1)
        XCTAssertEqual(notesB.highlights(for: book).count, 1)
        XCTAssertEqual(notesB.highlight(for: book, chapterIndex: 1, paragraphIndex: 3)?.note, "同步批注")

        // Removing book from shelf cleans up its persisted bookmarks & highlights
        storageB.removeBookFromShelf(book)
        notesB.reloadFromDefaults()
        XCTAssertTrue(notesB.bookmarks(for: book).isEmpty)
        XCTAssertTrue(notesB.highlights(for: book).isEmpty)
    }

    // MARK: - Helper: Minimal Valid ZIP Builder (STORE or raw DEFLATE)
    private static func makeZip(_ entries: [(String, Data)], deflate: Bool, zeroUncompressedSize: Bool = false) -> Data {
        var archive = Data()
        var centralDirectory = Data()

        func appendUInt16(_ target: inout Data, _ value: UInt16) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { target.append(contentsOf: $0) }
        }
        func appendUInt32(_ target: inout Data, _ value: UInt32) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { target.append(contentsOf: $0) }
        }

        for (name, content) in entries {
            let nameData = Data(name.utf8)
            let localOffset = UInt32(archive.count)
            let payload: Data
            let method: UInt16
            if deflate, let compressed = rawDeflate(content) {
                payload = compressed
                method = 8
            } else {
                payload = content
                method = 0
            }
            let reportedUncomp = zeroUncompressedSize ? UInt32(0) : UInt32(content.count)

            appendUInt32(&archive, 0x04034B50)
            appendUInt16(&archive, 20)
            appendUInt16(&archive, 0)
            appendUInt16(&archive, method)
            appendUInt16(&archive, 0)
            appendUInt16(&archive, 0)
            appendUInt32(&archive, 0)
            appendUInt32(&archive, UInt32(payload.count))
            appendUInt32(&archive, reportedUncomp)
            appendUInt16(&archive, UInt16(nameData.count))
            appendUInt16(&archive, 0)
            archive.append(nameData)
            archive.append(payload)

            appendUInt32(&centralDirectory, 0x02014B50)
            appendUInt16(&centralDirectory, 20)
            appendUInt16(&centralDirectory, 20)
            appendUInt16(&centralDirectory, 0)
            appendUInt16(&centralDirectory, method)
            appendUInt16(&centralDirectory, 0)
            appendUInt16(&centralDirectory, 0)
            appendUInt32(&centralDirectory, 0)
            appendUInt32(&centralDirectory, UInt32(payload.count))
            appendUInt32(&centralDirectory, reportedUncomp)
            appendUInt16(&centralDirectory, UInt16(nameData.count))
            appendUInt16(&centralDirectory, 0)
            appendUInt16(&centralDirectory, 0)
            appendUInt16(&centralDirectory, 0)
            appendUInt16(&centralDirectory, 0)
            appendUInt32(&centralDirectory, 0)
            appendUInt32(&centralDirectory, localOffset)
            centralDirectory.append(nameData)
        }

        let cdOffset = UInt32(archive.count)
        let cdSize = UInt32(centralDirectory.count)
        archive.append(centralDirectory)

        appendUInt32(&archive, 0x06054B50)
        appendUInt16(&archive, 0)
        appendUInt16(&archive, 0)
        appendUInt16(&archive, UInt16(entries.count))
        appendUInt16(&archive, UInt16(entries.count))
        appendUInt32(&archive, cdSize)
        appendUInt32(&archive, cdOffset)
        appendUInt16(&archive, 0)
        return archive
    }

    private static func rawDeflate(_ source: Data) -> Data? {
        guard !source.isEmpty else { return Data() }
        let cap = max(source.count + 512, 1024)
        var dst = Data(count: cap)
        let encoded: Int = dst.withUnsafeMutableBytes { dstBuf in
            source.withUnsafeBytes { srcBuf in
                guard let d = dstBuf.bindMemory(to: UInt8.self).baseAddress,
                      let s = srcBuf.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_encode_buffer(d, cap, s, source.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard encoded > 0 else { return nil }
        return dst.prefix(encoded)
    }
}
