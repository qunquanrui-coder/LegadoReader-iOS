import Foundation

struct PreparedBackup {
    let json: String
    let url: URL
}

enum BackupFileExporterError: LocalizedError, Equatable {
    case fileTooLarge(Int)
    case unreadableEncoding

    var errorDescription: String? {
        switch self {
        case .fileTooLarge(let limitBytes):
            let mb = Double(limitBytes) / (1024 * 1024)
            return String(format: "备份文件超过 %.0f MB 上限，无法读取。", mb)
        case .unreadableEncoding:
            return "备份文件编码无效，请确认文件为 UTF-8 JSON 格式。"
        }
    }
}

/// Serialization and file writes are requested by an action, never from a SwiftUI body.
actor BackupFileExporter {
    static let maxBackupBytes = 20 * 1024 * 1024

    func prepare(_ payload: StorageManager.FullBackupPayload, directory: URL = FileManager.default.temporaryDirectory) throws -> PreparedBackup {
        try Task.checkCancellation()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(payload)
        try Task.checkCancellation()
        let url = directory.appendingPathComponent("云卷全量备份_\(UUID().uuidString).json")
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return PreparedBackup(json: String(decoding: data, as: UTF8.self), url: url)
    }

    /// Removes stale temporary plaintext backup/source export files from `directory`.
    static func cleanupStaleExports(
        in directory: URL = FileManager.default.temporaryDirectory,
        olderThan age: TimeInterval = 3600
    ) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        let cutoff = Date().addingTimeInterval(-max(0, age))
        for item in items {
            let name = item.lastPathComponent
            let isTempExport = ((name.hasPrefix("云卷全量备份_") || name.hasPrefix("custom_sources")) && name.hasSuffix(".json"))
                || (name.hasPrefix("云卷笔记导出_") && (name.hasSuffix(".md") || name.hasSuffix(".txt")))
            guard isTempExport else { continue }
            if age <= 0 {
                try? fm.removeItem(at: item)
                continue
            }
            if let mod = try? item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
               mod < cutoff {
                try? fm.removeItem(at: item)
            }
        }
    }

    func read(_ url: URL) throws -> String {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        try Task.checkCancellation()
        if let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
           let fileSize = values.fileSize,
           fileSize > Self.maxBackupBytes {
            throw BackupFileExporterError.fileTooLarge(Self.maxBackupBytes)
        }
        let data = try Data(contentsOf: url)
        try Task.checkCancellation()
        guard data.count <= Self.maxBackupBytes else {
            throw BackupFileExporterError.fileTooLarge(Self.maxBackupBytes)
        }
        let cleanData = data.starts(with: [0xEF, 0xBB, 0xBF]) ? Data(data.dropFirst(3)) : data
        guard let json = String(data: cleanData, encoding: .utf8) else {
            throw BackupFileExporterError.unreadableEncoding
        }
        return json
    }
}
