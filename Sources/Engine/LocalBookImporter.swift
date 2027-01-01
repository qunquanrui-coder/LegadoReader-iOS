import Foundation
import CoreFoundation
import Compression
import SwiftSoup

public struct ImportedLocalBookData {
    public let title: String
    public let author: String
    public let intro: String?
    public let chapters: [Chapter]
    public let contents: [String]
}

public enum LocalBookImportError: LocalizedError {
    case unreadableFile
    case fileTooLarge
    case unsupportedFormat
    case emptyContent
    case invalidEPUB(String)

    public var errorDescription: String? {
        switch self {
        case .unreadableFile: return "无法读取该本地文件，请确认文件权限与完整性。"
        case .fileTooLarge: return "文件超过 120 MB，请拆分后再导入。"
        case .unsupportedFormat: return "暂仅支持导入 .txt 与 .epub 格式电子书。"
        case .emptyContent: return "未能从文件中解析出有效正文内容。"
        case .invalidEPUB(let detail): return "EPUB 解析失败：\(detail)"
        }
    }
}

/// Persistent offline storage for user-imported local TXT / EPUB books (stored outside Caches so cache clearing never deletes them).
public final class LocalBookStorage: @unchecked Sendable {
    public static let shared: LocalBookStorage = {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--ui-testing") || args.contains("--ui-testing-full") {
            let dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("LegadoReaderUITests_LocalBooks_\(UUID().uuidString)", isDirectory: true)
            return LocalBookStorage(rootDirectory: dir)
        }
        #endif
        return LocalBookStorage()
    }()
    public static let localSourceURL = "local://library"

    private let fileManager = FileManager.default
    private let rootDirectory: URL
    private let lock = NSLock()
    @MainActor private var pendingImports: [Book] = []

    public init(rootDirectory: URL? = nil) {
        if let rootDirectory {
            self.rootDirectory = rootDirectory
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.rootDirectory = base.appendingPathComponent("LocalBooks", isDirectory: true)
        }
        try? fileManager.createDirectory(at: self.rootDirectory, withIntermediateDirectories: true)
    }

    public static func isLocalBook(_ book: Book) -> Bool {
        book.sourceUrl == localSourceURL
    }

    public static func stableBookKey(title: String, author: String) -> String {
        let raw = "\(title.trimmingCharacters(in: .whitespacesAndNewlines))_\(author.trimmingCharacters(in: .whitespacesAndNewlines))"
        return CachePathSafety.directoryComponent(for: raw)
    }

    private func bookDirectory(for bookId: String) -> URL {
        let safe = CachePathSafety.directoryComponent(for: bookId)
        return rootDirectory.appendingPathComponent(safe, isDirectory: true)
    }

    /// Builds a unique `Book` record for a local import so importing another TXT/EPUB with the same
    /// title & author never silently overwrites an existing local book's disk files or reading progress.
    public static func makeUniqueLocalBook(from imported: ImportedLocalBookData, existingShelf: [Book]) -> Book {
        // Match Book.init normalization before comparing names or allocating a disk path.
        let title = imported.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseTitle = title.isEmpty ? "本地文档" : title
        let author = imported.author.trimmingCharacters(in: .whitespacesAndNewlines)
        let localSameAuthorTitles = Set(
            existingShelf
                .filter { isLocalBook($0) && $0.author == author }
                .map(\.title)
        )
        var resolvedTitle = baseTitle
        var isDuplicateCopy = false
        if localSameAuthorTitles.contains(resolvedTitle) {
            isDuplicateCopy = true
            var suffix = 2
            while localSameAuthorTitles.contains("\(baseTitle) (\(suffix))") {
                suffix += 1
            }
            resolvedTitle = "\(baseTitle) (\(suffix))"
        }
        let baseKey = stableBookKey(title: resolvedTitle, author: author)
        let bookUrl = isDuplicateCopy
            ? "local://book/\(baseKey)_\(UUID().uuidString.prefix(8).lowercased())"
            : "local://book/\(baseKey)"
        return Book(
            title: resolvedTitle,
            author: author,
            intro: imported.intro,
            latestChapter: imported.chapters.last?.title,
            sourceUrl: Self.localSourceURL,
            sourceName: "本地藏书",
            bookUrl: bookUrl,
            currentChapterIndex: 0,
            currentChapterTitle: imported.chapters.first?.title,
            lastReadTime: Date(),
            totalChapters: imported.chapters.count,
            shelfGroup: "本地"
        )
    }

    public func save(imported: ImportedLocalBookData, into storage: StorageManager = .shared) throws -> Book {
        guard !imported.chapters.isEmpty, imported.chapters.count == imported.contents.count else {
            throw LocalBookImportError.emptyContent
        }
        let book = Self.makeUniqueLocalBook(from: imported, existingShelf: storage.bookshelf)
        try writeBookFiles(bookId: book.id, imported: imported)
        let saved = storage.addBookToShelf(book)
        if saved.id != book.id {
            try writeBookFiles(bookId: saved.id, imported: imported)
        }
        _ = storage.saveCachedToc(for: saved, chapters: imported.chapters, complete: true)
        return saved
    }

    /// Async UI entry point that parses/writes book files off the main thread while reusing the exact
    /// same unique-copy naming and storage registration logic as `save(imported:into:)`.
    @MainActor
    public func saveAsync(imported: ImportedLocalBookData, into storage: StorageManager = .shared) async throws -> Book {
        guard !imported.chapters.isEmpty, imported.chapters.count == imported.contents.count else {
            throw LocalBookImportError.emptyContent
        }
        // Another window may start an import while this one awaits its disk write.
        let initialBook = Self.makeUniqueLocalBook(from: imported, existingShelf: storage.bookshelf + pendingImports)
        pendingImports.append(initialBook)
        var reservedIDs: Set<String> = [initialBook.id]
        defer { pendingImports.removeAll { reservedIDs.contains($0.id) } }
        try await Task.detached(priority: .userInitiated) {
            try self.writeBookFiles(bookId: initialBook.id, imported: imported)
        }.value

        // Re-check after awaiting disk I/O in case a synchronous `save(...)` or backup restore
        // added a same-title/author local book concurrently.
        var finalBook = initialBook
        if storage.shelfBook(matching: finalBook) != nil {
            let reallocated = Self.makeUniqueLocalBook(from: imported, existingShelf: storage.bookshelf + pendingImports)
            pendingImports.append(reallocated)
            reservedIDs.insert(reallocated.id)
            let fromId = finalBook.id
            let toId = reallocated.id
            try await Task.detached(priority: .userInitiated) {
                try self.relocateBookFiles(from: fromId, to: toId, imported: imported)
            }.value
            finalBook = reallocated
        }

        let saved = storage.addBookToShelf(finalBook)
        if saved.id != finalBook.id {
            let fromId = finalBook.id
            let toId = saved.id
            try await Task.detached(priority: .userInitiated) {
                try self.relocateBookFiles(from: fromId, to: toId, imported: imported)
            }.value
        }
        // `LocalBookStorage` already wrote `LocalBooks/<id>/toc.json` and `loadCachedToc` reads it first;
        // mirror into `TocCache` off the main thread so large local books do not block UI completion.
        let chaptersSnapshot = imported.chapters
        Task.detached(priority: .utility) {
            _ = storage.saveCachedToc(for: saved, chapters: chaptersSnapshot, complete: true)
        }
        return saved
    }

    private func relocateBookFiles(from oldId: String, to newId: String, imported: ImportedLocalBookData) throws {
        guard oldId != newId else { return }
        let sourceDir = bookDirectory(for: oldId)
        let destDir = bookDirectory(for: newId)
        var moved = false
        lock.lock()
        if fileManager.fileExists(atPath: sourceDir.path) && !fileManager.fileExists(atPath: destDir.path) {
            try? fileManager.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
            if (try? fileManager.moveItem(at: sourceDir, to: destDir)) != nil {
                moved = true
            }
        }
        lock.unlock()
        if !moved {
            try writeBookFiles(bookId: newId, imported: imported)
            deleteBookData(bookId: oldId)
        }
    }

    public func writeBookFiles(bookId: String, imported: ImportedLocalBookData) throws {
        guard !imported.chapters.isEmpty, imported.chapters.count == imported.contents.count else {
            throw LocalBookImportError.emptyContent
        }
        let dir = bookDirectory(for: bookId)
        let stagingDir = rootDirectory.appendingPathComponent(".staging_\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        do {
            let tocData = try JSONEncoder().encode(imported.chapters)
            try tocData.write(to: stagingDir.appendingPathComponent("toc.json"), options: .atomic)
            for (idx, body) in imported.contents.enumerated() {
                try body.write(to: stagingDir.appendingPathComponent("ch_\(idx).txt"), atomically: true, encoding: .utf8)
            }
            lock.lock()
            defer { lock.unlock() }
            try fileManager.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
            if fileManager.fileExists(atPath: dir.path) {
                _ = try fileManager.replaceItemAt(dir, withItemAt: stagingDir)
            } else {
                try fileManager.moveItem(at: stagingDir, to: dir)
            }
        } catch {
            try? fileManager.removeItem(at: stagingDir)
            throw error
        }
    }

    public func hasChapterContent(bookId: String, chapterIndex: Int) -> Bool {
        let file = bookDirectory(for: bookId).appendingPathComponent("ch_\(chapterIndex).txt")
        lock.lock()
        defer { lock.unlock() }
        return fileManager.fileExists(atPath: file.path)
    }

    public func loadChapters(for book: Book) -> [Chapter] {
        lock.lock(); defer { lock.unlock() }
        let url = bookDirectory(for: book.id).appendingPathComponent("toc.json")
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([Chapter].self, from: data) else {
            return []
        }
        return decoded
    }

    public func loadChapterContent(bookId: String, chapterIndex: Int) -> String? {
        lock.lock(); defer { lock.unlock() }
        let url = bookDirectory(for: bookId).appendingPathComponent("ch_\(chapterIndex).txt")
        return try? String(contentsOf: url, encoding: .utf8)
    }

    public func deleteBookData(bookId: String) {
        let targetDir = bookDirectory(for: bookId)
        let trashDir = rootDirectory.appendingPathComponent(".trash_\(UUID().uuidString)", isDirectory: true)
        var movedToTrash = false
        lock.lock()
        if fileManager.fileExists(atPath: targetDir.path) {
            if (try? fileManager.moveItem(at: targetDir, to: trashDir)) != nil {
                movedToTrash = true
            } else {
                try? fileManager.removeItem(at: targetDir)
            }
        }
        lock.unlock()
        if movedToTrash {
            DispatchQueue.global(qos: .utility).async {
                try? FileManager.default.removeItem(at: trashDir)
            }
        }
    }
}

/// Pure-Swift local TXT & EPUB importer (zero external dependencies; uses Apple Compression + SwiftSoup).
public enum LocalBookImporter {
    public static func importFile(at url: URL, localStorage: LocalBookStorage = .shared, storage: StorageManager = .shared) throws -> Book {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let maxImportBytes = 120 * 1024 * 1024
        if let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
           let fileSize = values.fileSize,
           fileSize > maxImportBytes {
            throw LocalBookImportError.fileTooLarge
        }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let fileSize = attrs[.size] as? NSNumber,
           fileSize.int64Value > Int64(maxImportBytes) {
            throw LocalBookImportError.fileTooLarge
        }
        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
            throw LocalBookImportError.unreadableFile
        }
        guard data.count <= maxImportBytes else {
            throw LocalBookImportError.fileTooLarge
        }
        let ext = url.pathExtension.lowercased()
        let baseName = url.deletingPathExtension().lastPathComponent
        let parsed: ImportedLocalBookData
        switch ext {
        case "txt":
            parsed = try parseTXT(data: data, fileName: baseName)
        case "epub":
            parsed = try parseEPUB(data: data, fileName: baseName)
        default:
            throw LocalBookImportError.unsupportedFormat
        }
        return try localStorage.save(imported: parsed, into: storage)
    }

    // MARK: - Smart TXT Decoding & Chapter Splitting
    public static func decodeTextData(_ data: Data) -> String {
        if data.starts(with: [0xEF, 0xBB, 0xBF]),
           let s = String(data: data.dropFirst(3), encoding: .utf8) {
            return s
        }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]),
           let s = String(data: data, encoding: .utf16) {
            return s
        }
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        let gb18030Enc = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        )
        let big5Enc = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.big5_HKSCS_1999.rawValue))
        )
        let gbDecoded = String(data: data, encoding: gb18030Enc)
        let big5Decoded = String(data: data, encoding: big5Enc)
        if let gb = gbDecoded, let big5 = big5Decoded {
            return scoreChineseReadability(big5) > scoreChineseReadability(gb) ? big5 : gb
        }
        if let gb = gbDecoded { return gb }
        if let big5 = big5Decoded { return big5 }
        return String(decoding: data, as: UTF8.self)
    }

    /// Scores how closely a decoded sample resembles natural Simplified or Traditional Chinese prose
    /// so Big5 TXT files are distinguished accurately from GB18030 without misclassifying Simplified GBK.
    private static func scoreChineseReadability(_ text: String) -> Int {
        // High-frequency Chinese characters and CJK punctuation (both Simplified & Traditional)
        let commonChars = Set("的一是在不了有和人这中大为上个国我以要他时来用们生到作地于出就分对成会可主发年动同工也能下过子说产种面而方后多定行学法所民得经十三之进着等部度家电力里如水化高自二理起小物现实加量都两体制机当使点从业本去把性好应开它合还因由其些然前外天政四日那社义事平形相全表间样与关各重新线内数正心反你明看原又么利比或但质气第向道命此变条只没结解问意建月公无系军很情者最立代想已通并提直题党程展五果料象员革位入常文总次品式活设及管特件长求老头基资边流路级少图山统接知较将组见计别她手角期根论运农指几九区强放决西被干做必战先回则任取据处队南给色光门即保治北造百规热领七海口东导器压志世金增争济阶油思术极交受联什认六共权收证改清己美再采转更单风切打白教速花带安场身车例真务具万每目至达走积示议声报斗完类八离华名确才科张信马节话米整空元况今集温传土许步群广石记需段研界拉林律叫且究观越织装影算低持音众书布复容儿须际商非验连断深难近矿千周委素技备半办青省列习响约支般史感劳便团往酸历市克何除消构府称太准精值号率族维划选标写存候毛亲快效斯院查江型眼王按格养易置派层片始却专状育厂京识适属圆包火住调满县局照参红细引听该铁价严這為們時來對會發動過說種後學經進著國電力實兩體機當點從開還因義無問長頭書聽該鐵價嚴章節回卷傳說氣體繁體測試內容，。！？：；“”「」『』（）《》")
        var score = 0
        var inspected = 0
        for scalar in text.unicodeScalars {
            if inspected >= 4096 { break }
            inspected += 1
            let value = scalar.value
            if value == 0xFFFD {
                score -= 20
            } else if value < 0x20 && value != 0x09 && value != 0x0A && value != 0x0D {
                score -= 10
            } else if commonChars.contains(Character(scalar)) {
                score += 4
            } else if (0x4E00...0x9FFF).contains(value) {
                score += 1
            } else if (0x3400...0x4DBF).contains(value) || (0xF900...0xFAFF).contains(value) {
                // Rare CJK Extension A / compatibility ideographs frequently appear in mojibake
                score -= 2
            }
        }
        return score
    }

    public static func parseTXT(data: Data, fileName: String) throws -> ImportedLocalBookData {
        let rawText = decodeTextData(data)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw LocalBookImportError.emptyContent }

        let title = fileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "本地文档" : fileName
        let chapterPattern = "(?m)^[ \\t\\u3000]*(?:(?:第[0-9零〇一二两三四五六七八九十百千万]+[章节回卷集部篇][^\\n]{0,48})|(?:(?:楔子|序章|序言|引子|尾声|番外)[^\\n]{0,30})|(?:Chapter\\s+\\d+[^\\n]{0,48}))$"
        let regex = try? NSRegularExpression(pattern: chapterPattern, options: [.caseInsensitive])
        let nsText = trimmed as NSString
        let matches = regex?.matches(in: trimmed, range: NSRange(location: 0, length: nsText.length)) ?? []

        var chapters: [Chapter] = []
        var contents: [String] = []

        if matches.count >= 2 {
            // Optional preface before first chapter
            if matches[0].range.location > 80 {
                let preface = nsText.substring(to: matches[0].range.location).trimmingCharacters(in: .whitespacesAndNewlines)
                if !preface.isEmpty {
                    chapters.append(Chapter(index: 0, title: "序言", url: "local://txt/0", isCached: true))
                    contents.append(formatPlainProse(preface))
                }
            }
            for i in 0..<matches.count {
                let match = matches[i]
                let headerTitle = nsText.substring(with: match.range).trimmingCharacters(in: .whitespacesAndNewlines)
                let bodyStart = match.range.location + match.range.length
                let bodyEnd = (i + 1 < matches.count) ? matches[i + 1].range.location : nsText.length
                guard bodyEnd > bodyStart else { continue }
                let rawBody = nsText.substring(with: NSRange(location: bodyStart, length: bodyEnd - bodyStart))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rawBody.isEmpty else { continue }
                let idx = chapters.count
                chapters.append(Chapter(index: idx, title: headerTitle, url: "local://txt/\(idx)", isCached: true))
                contents.append(formatPlainProse(rawBody))
            }
        }

        // Fallback: split unchaptered TXT cleanly into ~4500-char sections on paragraph boundaries
        if chapters.isEmpty {
            let paragraphs = trimmed.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            var buffer: [String] = []
            var charCount = 0
            for para in paragraphs {
                buffer.append("　　" + para)
                charCount += para.count
                if charCount >= 4500 {
                    let idx = chapters.count
                    chapters.append(Chapter(index: idx, title: "第 \(idx + 1) 节", url: "local://txt/\(idx)", isCached: true))
                    contents.append(buffer.joined(separator: "\n\n"))
                    buffer.removeAll()
                    charCount = 0
                }
            }
            if !buffer.isEmpty {
                let idx = chapters.count
                let chapTitle = chapters.isEmpty ? title : "第 \(idx + 1) 节"
                chapters.append(Chapter(index: idx, title: chapTitle, url: "local://txt/\(idx)", isCached: true))
                contents.append(buffer.joined(separator: "\n\n"))
            }
        }

        guard !chapters.isEmpty else { throw LocalBookImportError.emptyContent }
        let intro = String(contents[0].prefix(120)).replacingOccurrences(of: "\n", with: " ")
        return ImportedLocalBookData(title: title, author: "本地导入", intro: intro, chapters: chapters, contents: contents)
    }

    // MARK: - Pure-Swift EPUB Reader (Native ZIP + Apple Compression + SwiftSoup)
    public static func parseEPUB(data: Data, fileName: String) throws -> ImportedLocalBookData {
        let archive = try MinimalZipReader(data: data)
        guard let containerData = archive.extract(path: "META-INF/container.xml"),
              let containerXML = String(data: containerData, encoding: .utf8) else {
            throw LocalBookImportError.invalidEPUB("缺少 META-INF/container.xml")
        }
        guard let rawOpfPath = extractXMLAttribute(in: containerXML, attribute: "full-path") else {
            throw LocalBookImportError.invalidEPUB("无法定位 OPF 目录清单")
        }
        let decodedOpfPath = normalizeZipPath(rawOpfPath.removingPercentEncoding ?? rawOpfPath)
        guard let opfData = archive.extract(path: decodedOpfPath) ?? archive.extract(path: rawOpfPath),
              let opfXML = String(data: opfData, encoding: .utf8) else {
            throw LocalBookImportError.invalidEPUB("无法定位 OPF 目录清单")
        }

        let opfBaseDir = (decodedOpfPath as NSString).deletingLastPathComponent
        let opfDoc = try SwiftSoup.parse(opfXML, "", Parser.xmlParser())

        let title = ((try? opfDoc.select("title, dc|title").first()?.text()) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let author = ((try? opfDoc.select("creator, dc|creator").first()?.text()) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let intro = ((try? opfDoc.select("description, dc|description").first()?.text()) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        var manifest: [String: String] = [:]
        if let items = try? opfDoc.select("manifest item").array() {
            for item in items {
                if let id = try? item.attr("id"), let href = try? item.attr("href"), !id.isEmpty, !href.isEmpty {
                    manifest[id] = href.removingPercentEncoding ?? href
                }
            }
        }

        var spineHrefs: [String] = []
        if let itemrefs = try? opfDoc.select("spine itemref").array() {
            for ref in itemrefs {
                if let idref = try? ref.attr("idref"), let href = manifest[idref] {
                    spineHrefs.append(href)
                }
            }
        }
        if spineHrefs.isEmpty {
            spineHrefs = manifest.values.filter {
                let lower = $0.lowercased()
                return lower.hasSuffix(".xhtml") || lower.hasSuffix(".html") || lower.hasSuffix(".htm")
            }.sorted()
        }

        // Phase 1: Pre-check declared spine total & extract raw bytes under the 80 MB budget
        // BEFORE SwiftSoup DOM parsing (rejects oversized EPUBs and spoofed-header ZIP bombs fast).
        var declaredTotal = 0
        var resolvedSpineTargets: [(normalizedPath: String, rawHref: String)] = []
        resolvedSpineTargets.reserveCapacity(spineHrefs.count)
        for rawHref in spineHrefs {
            let href = rawHref.components(separatedBy: "#").first ?? rawHref
            guard !href.isEmpty else { continue }
            let fullPath = opfBaseDir.isEmpty ? href : "\(opfBaseDir)/\(href)"
            let normalizedPath = normalizeZipPath(fullPath)
            let declared = archive.declaredUncompressedSize(for: normalizedPath)
                ?? archive.declaredUncompressedSize(for: href)
                ?? 0
            let (sum, overflow) = declaredTotal.addingReportingOverflow(max(0, declared))
            if overflow || sum > MinimalZipReader.totalUncompressedBudgetBytes {
                throw LocalBookImportError.invalidEPUB("EPUB 解压总大小超出安全上限（80 MB）")
            }
            declaredTotal = sum
            resolvedSpineTargets.append((normalizedPath: normalizedPath, rawHref: href))
        }

        var extractedChapters: [Data] = []
        extractedChapters.reserveCapacity(resolvedSpineTargets.count)
        for target in resolvedSpineTargets {
            guard let entryData = archive.extract(path: target.normalizedPath) ?? archive.extract(path: target.rawHref) else {
                if archive.didExceedTotalBudget {
                    throw LocalBookImportError.invalidEPUB("EPUB 解压总大小超出安全上限（80 MB）")
                }
                continue
            }
            extractedChapters.append(entryData)
        }

        var chapters: [Chapter] = []
        var contents: [String] = []
        for idx in extractedChapters.indices {
            let entryData = extractedChapters[idx]
            extractedChapters[idx] = Data()
            let html = decodeTextData(entryData)
            guard let doc = try? SwiftSoup.parse(html) else { continue }
            _ = try? doc.select("script, style").remove()

            let heading = ((try? doc.select("h1, h2, h3, title").first()?.text()) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            var paragraphs: [String] = []
            if let pNodes = try? doc.select("p, div, blockquote, li").array() {
                for node in pNodes {
                    // Only leaf-like text blocks to avoid duplicating parent containers + child blocks
                    let tag = node.tagName().lowercased()
                    if (tag == "div" || tag == "blockquote" || tag == "li"),
                       ((try? node.select("p, div, blockquote, li").count) ?? 0) > 1 {
                        continue
                    }
                    let txt = ((try? node.text()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !txt.isEmpty {
                        paragraphs.append("　　" + txt)
                    }
                }
            }
            if paragraphs.isEmpty, let bodyText = try? doc.body()?.text() {
                let formatted = formatPlainProse(bodyText)
                if !formatted.isEmpty { paragraphs = [formatted] }
            }

            let joined = paragraphs.joined(separator: "\n\n")
            guard !joined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let idx = chapters.count
            let chapTitle = (!heading.isEmpty && heading.count <= 60) ? heading : "第 \(idx + 1) 章"
            chapters.append(Chapter(index: idx, title: chapTitle, url: "local://epub/\(idx)", isCached: true))
            contents.append(joined)
        }

        guard !chapters.isEmpty else {
            throw LocalBookImportError.emptyContent
        }

        let resolvedTitle = title.isEmpty ? (fileName.isEmpty ? "本地 EPUB" : fileName) : title
        let resolvedAuthor = author.isEmpty ? "本地电子书" : author
        let resolvedIntro = intro.isEmpty ? String(contents[0].prefix(120)).replacingOccurrences(of: "\n", with: " ") : intro
        return ImportedLocalBookData(
            title: resolvedTitle,
            author: resolvedAuthor,
            intro: resolvedIntro,
            chapters: chapters,
            contents: contents
        )
    }

    private static func formatPlainProse(_ raw: String) -> String {
        raw.components(separatedBy: .newlines)
            .map { $0.replacingOccurrences(of: "\u{3000}", with: " ").trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { "　　" + $0 }
            .joined(separator: "\n\n")
    }

    private static func extractXMLAttribute(in xml: String, attribute: String) -> String? {
        let pattern = "\(attribute)\\s*=\\s*[\"']([^\"']+)[\"']"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: xml, range: NSRange(xml.startIndex..., in: xml)),
              let range = Range(match.range(at: 1), in: xml) else {
            return nil
        }
        return String(xml[range])
    }

    private static func normalizeZipPath(_ raw: String) -> String {
        var stack: [String] = []
        let normalized = raw.replacingOccurrences(of: "\\", with: "/")
        for comp in normalized.components(separatedBy: "/") {
            if comp.isEmpty || comp == "." { continue }
            if comp == ".." {
                if !stack.isEmpty { stack.removeLast() }
            } else {
                stack.append(comp)
            }
        }
        return stack.joined(separator: "/")
    }
}

// MARK: - Minimal Safe ZIP Reader (STORE + Streaming DEFLATE via Apple Compression)
private final class MinimalZipReader {
    private struct Entry {
        let compressionMethod: UInt16
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int
    }

    private static let maxEntries = 4000
    private static let maxUncompressedBytes = 25 * 1024 * 1024
    private static let maxTotalUncompressedBytes = 80 * 1024 * 1024
    static let totalUncompressedBudgetBytes = maxTotalUncompressedBytes

    private let data: Data
    private var entries: [String: Entry] = [:]
    private var totalExtractedBytes = 0
    private(set) var didExceedTotalBudget = false

    func declaredUncompressedSize(for path: String) -> Int? {
        entries[path]?.uncompressedSize
    }

    init(data: Data) throws {
        // Normalize slice startIndex to 0 so integer indexing is always safe
        let normalizedData = data.startIndex == 0 ? data : Data(data)
        self.data = normalizedData
        guard normalizedData.count >= 22 else {
            throw LocalBookImportError.invalidEPUB("文件过小，不是有效的 ZIP/EPUB 容器")
        }
        // Locate End of Central Directory signature 0x06054b50 near tail (max comment 65535 bytes)
        let searchStart = max(0, normalizedData.count - 65_557)
        var eocdOffset: Int? = nil
        var i = normalizedData.count - 22
        while i >= searchStart {
            if normalizedData[i] == 0x50 && normalizedData[i + 1] == 0x4B && normalizedData[i + 2] == 0x05 && normalizedData[i + 3] == 0x06 {
                let commentLen = Int(UInt16(normalizedData[i + 20]) | (UInt16(normalizedData[i + 21]) << 8))
                if i + 22 + commentLen == normalizedData.count {
                    eocdOffset = i
                    break
                }
            }
            i -= 1
        }
        guard let eocd = eocdOffset else {
            throw LocalBookImportError.invalidEPUB("未找到 ZIP 中央目录结束标记")
        }

        let totalEntries = Int(readUInt16(at: eocd + 10))
        let cdSize = Int(readUInt32(at: eocd + 12))
        let cdOffset = Int(readUInt32(at: eocd + 16))
        guard totalEntries <= Self.maxEntries,
              cdOffset >= 0, cdSize >= 0, cdOffset + cdSize <= normalizedData.count else {
            throw LocalBookImportError.invalidEPUB("ZIP 中央目录元数据异常")
        }

        var cursor = cdOffset
        let end = cdOffset + cdSize
        var parsedCount = 0
        while cursor + 46 <= end && parsedCount < totalEntries {
            guard readUInt32(at: cursor) == 0x02014B50 else { break }
            let method = readUInt16(at: cursor + 10)
            let compSize = Int(readUInt32(at: cursor + 20))
            let uncompSize = Int(readUInt32(at: cursor + 24))
            let nameLen = Int(readUInt16(at: cursor + 28))
            let extraLen = Int(readUInt16(at: cursor + 30))
            let commentLen = Int(readUInt16(at: cursor + 32))
            let localOffset = Int(readUInt32(at: cursor + 42))
            let nameStart = cursor + 46
            guard nameStart + nameLen <= end else { break }
            let nameData = normalizedData.subdata(in: nameStart..<(nameStart + nameLen))
            if let rawName = String(data: nameData, encoding: .utf8) {
                let name = rawName.replacingOccurrences(of: "\\", with: "/")
                let segments = name.split(separator: "/")
                if !name.hasPrefix("/") && !segments.contains("..") {
                    entries[name] = Entry(
                        compressionMethod: method,
                        compressedSize: compSize,
                        uncompressedSize: uncompSize,
                        localHeaderOffset: localOffset
                    )
                }
            }
            cursor = nameStart + nameLen + extraLen + commentLen
            parsedCount += 1
        }
    }

    func extract(path: String) -> Data? {
        guard !didExceedTotalBudget else { return nil }
        guard let entry = entries[path] else { return nil }
        let remainingBudget = Self.maxTotalUncompressedBytes - totalExtractedBytes
        guard remainingBudget > 0 else {
            didExceedTotalBudget = true
            return nil
        }
        let allowedBytes = min(Self.maxUncompressedBytes, remainingBudget)
        guard entry.compressedSize >= 0,
              entry.uncompressedSize >= 0,
              entry.uncompressedSize <= Self.maxUncompressedBytes else {
            return nil
        }
        if entry.uncompressedSize > remainingBudget {
            didExceedTotalBudget = true
            return nil
        }
        let headerOffset = entry.localHeaderOffset
        guard headerOffset >= 0, headerOffset + 30 <= data.count,
              readUInt32(at: headerOffset) == 0x04034B50 else {
            return nil
        }
        let localNameLen = Int(readUInt16(at: headerOffset + 26))
        let localExtraLen = Int(readUInt16(at: headerOffset + 28))
        let payloadStart = headerOffset + 30 + localNameLen + localExtraLen
        let payloadEnd = payloadStart + entry.compressedSize
        guard payloadStart >= 0, payloadEnd <= data.count else { return nil }

        let payload = data.subdata(in: payloadStart..<payloadEnd)
        if entry.compressionMethod == 0 {
            if payload.count > allowedBytes {
                didExceedTotalBudget = true
                return nil
            }
            totalExtractedBytes += payload.count
            return payload
        }
        if entry.compressionMethod == 8 {
            guard let inflated = inflateRawDeflate(payload, maxBytes: allowedBytes) else {
                return nil
            }
            totalExtractedBytes += inflated.count
            return inflated
        }
        return nil
    }

    /// Streaming raw-DEFLATE decoder via `compression_stream` (handles arbitrary uncompressed sizes & Data Descriptor entries without truncation).
    private func inflateRawDeflate(_ compressed: Data, maxBytes: Int) -> Data? {
        guard !compressed.isEmpty else { return Data() }
        let dummyDst = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        let dummySrc = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        defer {
            dummyDst.deallocate()
            dummySrc.deallocate()
        }
        var stream = compression_stream(
            dst_ptr: dummyDst,
            dst_size: 0,
            src_ptr: dummySrc,
            src_size: 0,
            state: nil
        )
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            return nil
        }
        defer { compression_stream_destroy(&stream) }

        let chunkSize = 64 * 1024
        let dstBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        defer { dstBuffer.deallocate() }

        var output = Data()
        let ok: Bool = compressed.withUnsafeBytes { rawSrc -> Bool in
            guard let srcBase = rawSrc.bindMemory(to: UInt8.self).baseAddress else { return false }
            stream.src_ptr = srcBase
            stream.src_size = compressed.count

            while true {
                stream.dst_ptr = dstBuffer
                stream.dst_size = chunkSize
                let status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = chunkSize - stream.dst_size
                if produced > 0 {
                    if output.count + produced > maxBytes {
                        if totalExtractedBytes + output.count + produced > Self.maxTotalUncompressedBytes {
                            didExceedTotalBudget = true
                        }
                        return false
                    }
                    output.append(dstBuffer, count: produced)
                }
                if status == COMPRESSION_STATUS_END {
                    return true
                }
                if status != COMPRESSION_STATUS_OK {
                    return false
                }
                if produced == 0 && stream.src_size == 0 {
                    return false
                }
            }
        }
        return ok ? output : nil
    }

    private func readUInt16(at offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private func readUInt32(at offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }
}
