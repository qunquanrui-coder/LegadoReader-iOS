import CryptoKit
import Foundation

public enum CachePathSafety {
    /// Returns a filesystem-safe single path component for `bookId` guaranteed <= 200 UTF-8 bytes
    /// and free of path-traversal separators. Clean legacy IDs remain unchanged for backwards compatibility.
    public static func directoryComponent(for bookId: String) -> String {
        let isSafeLegacy = !bookId.isEmpty
            && bookId.utf8.count <= 200
            && !bookId.contains("/")
            && !bookId.contains("\\")
            && !bookId.contains("..")
            && bookId != "."
        if isSafeLegacy { return bookId }
        let digest = SHA256.hash(data: Data(bookId.utf8))
        return "h_" + digest.map { String(format: "%02x", $0) }.joined()
    }
}

/// Versioned records prevent legacy single-page text files from being accepted as complete chapters.
public final class ChapterContentCache {
    private struct Entry: Codable {
        let version: Int
        let complete: Bool
        let chapterURL: String
        let sourceURL: String
        let pageCount: Int
        let text: String
    }

    private struct IndexEntry: Codable, Equatable {
        let chapterURL: String
        let sourceURL: String
        let fileSize: Int64
        let modTime: TimeInterval
    }

    private struct IndexManifest: Codable {
        let version: Int
        var entries: [Int: IndexEntry]
    }

    private static let indexLock = NSLock()
    private static var memoryIndex: [String: [Int: IndexEntry]] = [:]
    private static var dirtyDiskBooks: Set<String> = []

    private let directory: URL
    public init(directory: URL) { self.directory = directory }

    /// Clears process-wide memory index entries under `directory` (called after clearing chapter cache).
    public static func invalidateMemoryIndex(for directory: URL) {
        let target = directory.standardizedFileURL.path
        let prefix = target.hasSuffix("/") ? target : target + "/"
        indexLock.lock()
        memoryIndex = memoryIndex.filter { key, _ in
            key != target && !key.hasPrefix(prefix)
        }
        dirtyDiskBooks = dirtyDiskBooks.filter { key in
            key != target && !key.hasPrefix(prefix)
        }
        indexLock.unlock()
    }

    /// Preserve old downloads for recovery, while excluding them from verified cache reads.
    func quarantineLegacyCaches(at directories: [URL]) {
        let archive = directory.appendingPathComponent("legacy-unverified", isDirectory: true)
        let manager = FileManager.default
        for legacy in directories {
            guard legacy.standardizedFileURL != directory.standardizedFileURL,
                  manager.fileExists(atPath: legacy.path) else { continue }
            let destination = archive.appendingPathComponent(legacy.lastPathComponent, isDirectory: true)
            guard !manager.fileExists(atPath: destination.path) else { continue }
            do {
                try manager.createDirectory(at: archive, withIntermediateDirectories: true)
                try manager.moveItem(at: legacy, to: destination)
            } catch {
                // Leave the original untouched when it cannot be moved.
            }
        }
    }

    public func read(bookId: String, chapterIndex: Int, chapterURL: String? = nil, sourceURL: String? = nil) -> String? {
        let url = fileURL(bookId: bookId, chapterIndex: chapterIndex)
        guard let data = try? Data(contentsOf: url),
              let entry = try? JSONDecoder().decode(Entry.self, from: data),
              entry.version == 1, entry.complete, entry.pageCount > 0, !entry.text.isEmpty,
              chapterURL.map({ $0 == entry.chapterURL }) ?? true,
              sourceURL.map({ $0 == entry.sourceURL }) ?? true else { return nil }
        return entry.text
    }

    /// O(1) stat-validated cache membership check that avoids decoding chapter prose unless
    /// the file is missing from the sidecar index or was externally modified on disk.
    public func isCached(bookId: String, chapterIndex: Int, chapterURL: String? = nil, sourceURL: String? = nil) -> Bool {
        let url = fileURL(bookId: bookId, chapterIndex: chapterIndex)
        guard let stat = fileStat(at: url) else { return false }
        let bookDir = bookDirectory(for: bookId)
        var entries = loadEntries(for: bookDir)
        if let indexed = entries[chapterIndex],
           indexed.fileSize == stat.size,
           abs(indexed.modTime - stat.modTime) < 0.001 {
            let urlMatch = chapterURL.map({ $0 == indexed.chapterURL }) ?? true
            let sourceMatch = sourceURL.map({ $0 == indexed.sourceURL }) ?? true
            return urlMatch && sourceMatch
        }
        if let verified = verifyFile(at: url, stat: stat) {
            entries[chapterIndex] = verified
            storeMemoryEntries(entries, for: bookDir, markDiskDirty: true)
            let urlMatch = chapterURL.map({ $0 == verified.chapterURL }) ?? true
            let sourceMatch = sourceURL.map({ $0 == verified.sourceURL }) ?? true
            return urlMatch && sourceMatch
        }
        if entries.removeValue(forKey: chapterIndex) != nil {
            storeMemoryEntries(entries, for: bookDir, markDiskDirty: true)
        }
        return false
    }

    @discardableResult
    public func save(_ content: CompleteChapterContent, bookId: String, chapterIndex: Int) -> Bool {
        guard !content.text.isEmpty, content.pageCount > 0 else { return false }
        let url = fileURL(bookId: bookId, chapterIndex: chapterIndex)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let entry = Entry(version: 1, complete: true, chapterURL: content.chapterURL,
                              sourceURL: content.sourceURL, pageCount: content.pageCount, text: content.text)
            let encoded = try JSONEncoder().encode(entry)
            try encoded.write(to: url, options: .atomic)
            if let stat = fileStat(at: url) {
                let bookDir = bookDirectory(for: bookId)
                let indexEntry = IndexEntry(
                    chapterURL: content.chapterURL,
                    sourceURL: content.sourceURL,
                    fileSize: stat.size,
                    modTime: stat.modTime
                )
                updateSingleMemoryEntry(indexEntry, for: bookDir, chapterIndex: chapterIndex)
            }
            return true
        } catch { return false }
    }

    /// Removes a single chapter cache file and evicts its memory-index entry.
    public func removeChapter(bookId: String, chapterIndex: Int) {
        let url = fileURL(bookId: bookId, chapterIndex: chapterIndex)
        try? FileManager.default.removeItem(at: url)
        let key = bookDirectory(for: bookId).standardizedFileURL.path
        Self.indexLock.lock()
        Self.memoryIndex[key]?.removeValue(forKey: chapterIndex)
        Self.dirtyDiskBooks.insert(key)
        Self.indexLock.unlock()
    }

    /// Returns all verified cached chapter indices for a book using stat-validated sidecar metadata
    /// so opening a 1,000+ chapter TOC never decodes 20+ MB of chapter prose.
    public func cachedChapterIndices(bookId: String, sourceURL: String? = nil, chapters: [Chapter]? = nil) -> Set<Int> {
        let bookDir = bookDirectory(for: bookId)
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: bookDir,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        var entries = loadEntries(for: bookDir)
        var dirty = false
        var presentIndices = Set<Int>()
        var indices = Set<Int>()
        let currentURLs = chapters.map { Dictionary($0.map { ($0.index, $0.url) }, uniquingKeysWith: { first, _ in first }) }

        for file in files where file.pathExtension == "json" {
            if Task.isCancelled { return [] }
            guard let idx = Int(file.deletingPathExtension().lastPathComponent) else { continue }
            presentIndices.insert(idx)
            if let currentURLs, currentURLs[idx] == nil { continue }
            guard let stat = fileStat(at: file) else { continue }

            let resolved: IndexEntry?
            if let indexed = entries[idx],
               indexed.fileSize == stat.size,
               abs(indexed.modTime - stat.modTime) < 0.001 {
                resolved = indexed
            } else if let verified = verifyFile(at: file, stat: stat) {
                entries[idx] = verified
                dirty = true
                resolved = verified
            } else {
                if entries.removeValue(forKey: idx) != nil {
                    dirty = true
                }
                resolved = nil
            }

            if let resolved {
                let urlMatch = currentURLs?[idx].map({ $0 == resolved.chapterURL }) ?? true
                let sourceMatch = sourceURL.map({ $0 == resolved.sourceURL }) ?? true
                if urlMatch && sourceMatch {
                    indices.insert(idx)
                }
            }
        }

        if Task.isCancelled { return [] }

        let staleKeys = entries.keys.filter { !presentIndices.contains($0) }
        if !staleKeys.isEmpty {
            for key in staleKeys { entries.removeValue(forKey: key) }
            dirty = true
        }

        let wasDiskDirty = consumeDiskDirty(for: bookDir)
        let needsDiskPersist = dirty
            || wasDiskDirty
            || (!entries.isEmpty && !FileManager.default.fileExists(atPath: indexFileURL(in: bookDir).path))
        if needsDiskPersist {
            storeMemoryEntries(entries, for: bookDir)
            persistIndexManifest(entries, in: bookDir)
        }
        return indices
    }

    private func bookDirectory(for bookId: String) -> URL {
        directory.appendingPathComponent(CachePathSafety.directoryComponent(for: bookId), isDirectory: true)
    }

    private func fileURL(bookId: String, chapterIndex: Int) -> URL {
        bookDirectory(for: bookId).appendingPathComponent("\(chapterIndex).json")
    }

    private func indexFileURL(in bookDir: URL) -> URL {
        bookDir.appendingPathComponent("cache_index.json")
    }

    private func fileStat(at url: URL) -> (size: Int64, modTime: TimeInterval)? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let size = values.fileSize,
              let mod = values.contentModificationDate else {
            return nil
        }
        return (Int64(size), mod.timeIntervalSinceReferenceDate)
    }

    private func verifyFile(at url: URL, stat: (size: Int64, modTime: TimeInterval)) -> IndexEntry? {
        guard let data = try? Data(contentsOf: url),
              let entry = try? JSONDecoder().decode(Entry.self, from: data),
              entry.version == 1, entry.complete, entry.pageCount > 0, !entry.text.isEmpty else {
            return nil
        }
        return IndexEntry(
            chapterURL: entry.chapterURL,
            sourceURL: entry.sourceURL,
            fileSize: stat.size,
            modTime: stat.modTime
        )
    }

    private func loadEntries(for bookDir: URL) -> [Int: IndexEntry] {
        let key = bookDir.standardizedFileURL.path
        Self.indexLock.lock()
        if let cached = Self.memoryIndex[key] {
            Self.indexLock.unlock()
            return cached
        }
        Self.indexLock.unlock()

        var loaded: [Int: IndexEntry] = [:]
        if let data = try? Data(contentsOf: indexFileURL(in: bookDir)),
           let manifest = try? JSONDecoder().decode(IndexManifest.self, from: data),
           manifest.version == 1 {
            loaded = manifest.entries
        }
        storeMemoryEntries(loaded, for: bookDir)
        return loaded
    }

    private func storeMemoryEntries(_ entries: [Int: IndexEntry], for bookDir: URL, markDiskDirty: Bool = false) {
        let key = bookDir.standardizedFileURL.path
        Self.indexLock.lock()
        if Self.memoryIndex.count >= 64 && Self.memoryIndex[key] == nil {
            Self.memoryIndex.removeAll(keepingCapacity: true)
        }
        Self.memoryIndex[key] = entries
        if markDiskDirty {
            Self.dirtyDiskBooks.insert(key)
        }
        Self.indexLock.unlock()
    }

    private func consumeDiskDirty(for bookDir: URL) -> Bool {
        let key = bookDir.standardizedFileURL.path
        Self.indexLock.lock()
        let wasDirty = Self.dirtyDiskBooks.remove(key) != nil
        Self.indexLock.unlock()
        return wasDirty
    }

    private func updateSingleMemoryEntry(_ entry: IndexEntry, for bookDir: URL, chapterIndex: Int) {
        let key = bookDir.standardizedFileURL.path
        Self.indexLock.lock()
        if Self.memoryIndex[key] == nil {
            var loaded: [Int: IndexEntry] = [:]
            if let data = try? Data(contentsOf: indexFileURL(in: bookDir)),
               let manifest = try? JSONDecoder().decode(IndexManifest.self, from: data),
               manifest.version == 1 {
                loaded = manifest.entries
            }
            if Self.memoryIndex.count >= 64 {
                Self.memoryIndex.removeAll(keepingCapacity: true)
            }
            Self.memoryIndex[key] = loaded
        }
        Self.memoryIndex[key]?[chapterIndex] = entry
        Self.dirtyDiskBooks.insert(key)
        Self.indexLock.unlock()
    }

    private func persistIndexManifest(_ entries: [Int: IndexEntry], in bookDir: URL) {
        let manifest = IndexManifest(version: 1, entries: entries)
        if let data = try? JSONEncoder().encode(manifest) {
            try? data.write(to: indexFileURL(in: bookDir), options: .atomic)
        }
    }
}
