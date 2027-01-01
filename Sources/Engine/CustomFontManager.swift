import Foundation
import Combine
import CoreText
import CoreGraphics

public struct CustomFontEntry: Identifiable, Codable, Equatable, Hashable {
    public var id: String
    public var displayName: String
    public var postScriptName: String
    public var fileName: String

    public init(id: String = UUID().uuidString, displayName: String, postScriptName: String, fileName: String) {
        self.id = id
        self.displayName = displayName
        self.postScriptName = postScriptName
        self.fileName = fileName
    }
}

public enum CustomFontImportError: LocalizedError {
    case unsupportedExtension
    case fileTooLarge
    case unreadableFontData
    case registrationFailed

    public var errorDescription: String? {
        switch self {
        case .unsupportedExtension: return "请导入 .ttf 或 .otf 格式的字体文件。"
        case .fileTooLarge: return "字体文件超过 60 MB 上限，无法导入。"
        case .unreadableFontData: return "无法解析该字体文件，请确认文件完整未损坏。"
        case .registrationFailed: return "字体注册失败，该字体格式可能不受 iOS 支持。"
        }
    }
}

/// Imports, persists, and registers user-supplied `.ttf` / `.otf` fonts via CoreText for reader typography.
@MainActor
public final class CustomFontManager: ObservableObject {
    public static let shared = CustomFontManager()
    public static let maxFontBytes = 60 * 1024 * 1024

    private let defaults: UserDefaults
    private let storageKey: String
    private let fontsDirectory: URL
    private let fileManager = FileManager.default

    @Published public private(set) var fonts: [CustomFontEntry] = []

    public init(
        defaults: UserDefaults = .standard,
        storageKey: String = "LegadoReader_CustomFonts_v5",
        fontsDirectory: URL? = nil
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        if let fontsDirectory {
            self.fontsDirectory = fontsDirectory
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.fontsDirectory = base.appendingPathComponent("CustomFonts", isDirectory: true)
        }
        try? fileManager.createDirectory(at: self.fontsDirectory, withIntermediateDirectories: true)

        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([CustomFontEntry].self, from: data) {
            self.fonts = decoded
        }
        registerAllSavedFonts()
    }

    internal func safeFontFileURL(for fileName: String) -> URL? {
        let clean = fileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty,
              clean != ".",
              clean != "..",
              !clean.contains("/"),
              !clean.contains("\\"),
              !clean.contains("\0") else {
            return nil
        }
        let candidate = fontsDirectory.appendingPathComponent(clean).standardizedFileURL
        let base = fontsDirectory.standardizedFileURL
        let basePrefix = base.path.hasSuffix("/") ? base.path : base.path + "/"
        guard candidate.path.hasPrefix(basePrefix) else { return nil }
        return candidate
    }

    public func registerAllSavedFonts() {
        for font in fonts {
            guard let fileURL = safeFontFileURL(for: font.fileName),
                  fileManager.fileExists(atPath: fileURL.path) else {
                continue
            }
            CTFontManagerRegisterFontsForURL(fileURL as CFURL, .process, nil)
        }
    }

    @discardableResult
    public func importFont(from url: URL) throws -> CustomFontEntry {
        let prepared = try Self.prepareAndValidateFontFile(from: url, into: fontsDirectory)
        return try commitPreparedFont(prepared)
    }

    /// Offloads security-scoped file copying and CoreText descriptor validation off the main thread
    /// to keep large CJK `.ttf`/`.otf` imports smooth without a 60 MB memory spike.
    @discardableResult
    public func importFontAsync(from url: URL) async throws -> CustomFontEntry {
        let targetDirectory = fontsDirectory
        let prepared = try await Task.detached(priority: .userInitiated) {
            try Self.prepareAndValidateFontFile(from: url, into: targetDirectory)
        }.value
        if Task.isCancelled {
            try? fileManager.removeItem(at: prepared.destination)
            throw CancellationError()
        }
        return try commitPreparedFont(prepared)
    }

    private struct PreparedFontImport: Sendable {
        let destination: URL
        let safeFileName: String
        let displayName: String
        let postScriptName: String
    }

    nonisolated private static func prepareAndValidateFontFile(
        from url: URL,
        into fontsDirectory: URL
    ) throws -> PreparedFontImport {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let ext = url.pathExtension.lowercased()
        guard ext == "ttf" || ext == "otf" else {
            throw CustomFontImportError.unsupportedExtension
        }
        if let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
           let fileSize = values.fileSize {
            if fileSize <= 0 {
                throw CustomFontImportError.unreadableFontData
            }
            if fileSize > maxFontBytes {
                throw CustomFontImportError.fileTooLarge
            }
        }

        let fm = FileManager.default
        let safeFileName = "\(UUID().uuidString).\(ext)"
        try fm.createDirectory(at: fontsDirectory, withIntermediateDirectories: true)
        let destination = fontsDirectory.appendingPathComponent(safeFileName).standardizedFileURL
        let base = fontsDirectory.standardizedFileURL
        let basePrefix = base.path.hasSuffix("/") ? base.path : base.path + "/"
        guard destination.path.hasPrefix(basePrefix) else {
            throw CustomFontImportError.registrationFailed
        }

        do {
            try fm.copyItem(at: url, to: destination)
        } catch {
            try? fm.removeItem(at: destination)
            throw CustomFontImportError.unreadableFontData
        }

        if let copiedValues = try? destination.resourceValues(forKeys: [.fileSizeKey]),
           let copiedSize = copiedValues.fileSize {
            if copiedSize <= 0 {
                try? fm.removeItem(at: destination)
                throw CustomFontImportError.unreadableFontData
            }
            if copiedSize > maxFontBytes {
                try? fm.removeItem(at: destination)
                throw CustomFontImportError.fileTooLarge
            }
        }

        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(destination as CFURL) as? [CTFontDescriptor],
              let firstDescriptor = descriptors.first,
              let psName = CTFontDescriptorCopyAttribute(firstDescriptor, kCTFontNameAttribute) as? String,
              !psName.isEmpty else {
            try? fm.removeItem(at: destination)
            throw CustomFontImportError.unreadableFontData
        }

        let rawDisplay = url.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        return PreparedFontImport(
            destination: destination,
            safeFileName: safeFileName,
            displayName: rawDisplay.isEmpty ? psName : rawDisplay,
            postScriptName: psName
        )
    }

    private func commitPreparedFont(_ prepared: PreparedFontImport) throws -> CustomFontEntry {
        let staleEntries = fonts.filter { $0.postScriptName == prepared.postScriptName }
        let staleURLs = staleEntries.compactMap { safeFontFileURL(for: $0.fileName) }
        for staleURL in staleURLs {
            CTFontManagerUnregisterFontsForURL(staleURL as CFURL, .process, nil)
        }

        // Register via modern URL-based CoreText API (only allow alreadyRegistered error 105)
        var cfError: Unmanaged<CFError>?
        let registered = CTFontManagerRegisterFontsForURL(prepared.destination as CFURL, .process, &cfError)
        if !registered {
            let errCode = (cfError?.takeRetainedValue() as Error? as NSError?)?.code
            if errCode != CTFontManagerError.alreadyRegistered.rawValue {
                try? fileManager.removeItem(at: prepared.destination)
                for staleURL in staleURLs where fileManager.fileExists(atPath: staleURL.path) {
                    CTFontManagerRegisterFontsForURL(staleURL as CFURL, .process, nil)
                }
                throw CustomFontImportError.registrationFailed
            }
        }

        for staleURL in staleURLs {
            try? fileManager.removeItem(at: staleURL)
        }

        let entry = CustomFontEntry(
            displayName: prepared.displayName,
            postScriptName: prepared.postScriptName,
            fileName: prepared.safeFileName
        )
        fonts.removeAll { $0.postScriptName == prepared.postScriptName }
        fonts.insert(entry, at: 0)
        persist()
        return entry
    }

    public func deleteFont(id: String) {
        if let entry = fonts.first(where: { $0.id == id }),
           let fileURL = safeFontFileURL(for: entry.fileName) {
            CTFontManagerUnregisterFontsForURL(fileURL as CFURL, .process, nil)
            try? fileManager.removeItem(at: fileURL)
        }
        fonts.removeAll { $0.id == id }
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(fonts) {
            defaults.set(data, forKey: storageKey)
        }
    }
}
