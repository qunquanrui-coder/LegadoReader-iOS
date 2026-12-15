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
    case unreadableFontData
    case registrationFailed

    public var errorDescription: String? {
        switch self {
        case .unsupportedExtension: return "请导入 .ttf 或 .otf 格式的字体文件。"
        case .unreadableFontData: return "无法解析该字体文件，请确认文件完整未损坏。"
        case .registrationFailed: return "字体注册失败，该字体格式可能不受 iOS 支持。"
        }
    }
}

/// Imports, persists, and registers user-supplied `.ttf` / `.otf` fonts via CoreText for reader typography.
@MainActor
public final class CustomFontManager: ObservableObject {
    public static let shared = CustomFontManager()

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

    public func registerAllSavedFonts() {
        for font in fonts {
            let fileURL = fontsDirectory.appendingPathComponent(font.fileName)
            guard let data = try? Data(contentsOf: fileURL),
                  let provider = CGDataProvider(data: data as CFData),
                  let cgFont = CGFont(provider) else {
                continue
            }
            CTFontManagerRegisterGraphicsFont(cgFont, nil)
        }
    }

    @discardableResult
    public func importFont(from url: URL) throws -> CustomFontEntry {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let ext = url.pathExtension.lowercased()
        guard ext == "ttf" || ext == "otf" else {
            throw CustomFontImportError.unsupportedExtension
        }
        guard let data = try? Data(contentsOf: url), !data.isEmpty,
              let provider = CGDataProvider(data: data as CFData),
              let cgFont = CGFont(provider),
              let psName = cgFont.postScriptName as String?, !psName.isEmpty else {
            throw CustomFontImportError.unreadableFontData
        }

        // Register in process memory (only allow alreadyRegistered error 105)
        var cfError: Unmanaged<CFError>?
        let registered = CTFontManagerRegisterGraphicsFont(cgFont, &cfError)
        if !registered {
            let errCode = (cfError?.takeRetainedValue() as Error? as NSError?)?.code
            if errCode != CTFontManagerError.alreadyRegistered.rawValue {
                throw CustomFontImportError.registrationFailed
            }
        }

        let safeFileName = "\(UUID().uuidString).\(ext)"
        let destination = fontsDirectory.appendingPathComponent(safeFileName)
        try fileManager.createDirectory(at: fontsDirectory, withIntermediateDirectories: true)
        try data.write(to: destination, options: .atomic)

        let staleEntries = fonts.filter { $0.postScriptName == psName }
        for stale in staleEntries {
            try? fileManager.removeItem(at: fontsDirectory.appendingPathComponent(stale.fileName))
        }

        let rawDisplay = url.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        let entry = CustomFontEntry(
            displayName: rawDisplay.isEmpty ? psName : rawDisplay,
            postScriptName: psName,
            fileName: safeFileName
        )
        fonts.removeAll { $0.postScriptName == psName }
        fonts.insert(entry, at: 0)
        persist()
        return entry
    }

    public func deleteFont(id: String) {
        if let entry = fonts.first(where: { $0.id == id }) {
            let fileURL = fontsDirectory.appendingPathComponent(entry.fileName)
            if let data = try? Data(contentsOf: fileURL),
               let provider = CGDataProvider(data: data as CFData),
               let cgFont = CGFont(provider) {
                CTFontManagerUnregisterGraphicsFont(cgFont, nil)
            }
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
