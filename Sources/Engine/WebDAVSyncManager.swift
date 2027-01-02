import Foundation
import Combine
#if canImport(UIKit)
import UIKit
#endif

public struct WebDAVConfig: Codable, Equatable {
    public var serverURL: String
    public var username: String
    public var remoteDirectory: String
    public var remoteFileName: String
    public var lastSyncedAt: Date?
    public var includeSensitiveData: Bool? = nil
    public var autoSyncEnabled: Bool? = nil

    public var effectiveIncludeSensitiveData: Bool {
        get { includeSensitiveData ?? true }
        set { includeSensitiveData = newValue }
    }

    public var effectiveAutoSyncEnabled: Bool {
        get { autoSyncEnabled ?? false }
        set { autoSyncEnabled = newValue }
    }

    public init(
        serverURL: String = "https://dav.jianguoyun.com/dav/",
        username: String = "",
        remoteDirectory: String = "YunJuanReader",
        remoteFileName: String = "yunjuan_cloud_backup.json",
        lastSyncedAt: Date? = nil,
        includeSensitiveData: Bool? = nil,
        autoSyncEnabled: Bool? = nil
    ) {
        self.serverURL = serverURL
        self.username = username
        self.remoteDirectory = remoteDirectory
        self.remoteFileName = remoteFileName
        self.lastSyncedAt = lastSyncedAt
        self.includeSensitiveData = includeSensitiveData
        self.autoSyncEnabled = autoSyncEnabled
    }
}

public enum WebDAVSyncError: LocalizedError {
    case invalidConfiguration
    case unauthorized
    case serverError(Int)
    case remoteBackupNotFound
    case localDataLocked
    case payloadTooLarge(Int)
    case syncInProgress
    case preconditionFailed

    public var errorDescription: String? {
        switch self {
        case .invalidConfiguration: return "请先填写完整的 WebDAV 服务器地址、账号与应用密码。"
        case .unauthorized: return "WebDAV 鉴权失败（401/403），请检查账号或坚果云应用专用密码。"
        case .serverError(let code): return "WebDAV 服务器返回异常状态码：HTTP \(code)"
        case .remoteBackupNotFound: return "云端尚未找到备份文件，请先点击「上传到云端」。"
        case .localDataLocked: return "本地书架或书源处于损坏保护锁定状态，已禁止上传以免空数据覆盖云端备份；请先使用「从云端拉取」恢复。"
        case .payloadTooLarge(let limitBytes):
            let mb = Double(limitBytes) / (1024 * 1024)
            return String(format: "备份体积超过 %.0f MB 上限，无法上传。", mb)
        case .syncInProgress:
            return "正在进行云端同步，请等待当前操作完成。"
        case .preconditionFailed:
            return "云端备份在同步期间已被其他设备更新，请重新点击同步。"
        }
    }
}

/// Pure-URLSession standard WebDAV cloud sync manager (compatible with Jianguoyun, Nextcloud, Alist, Synology).
/// Stores passwords safely in the iOS Keychain and merges remote backups non-destructively via `StorageManager`.
@MainActor
public final class WebDAVSyncManager: ObservableObject {
    public static let shared = WebDAVSyncManager()
    public static let maxBackupBytes = 20 * 1024 * 1024 // 20 MB

    private let defaults: UserDefaults
    private let configKey: String
    private let passwordAccount = "webdav_sync_password"
    private let network: NetworkManager
    @Published public private(set) var isSyncInFlight: Bool = false
    #if canImport(UIKit)
    private final class AutoSyncBackgroundTaskBox: @unchecked Sendable {
        private let lock = NSLock()
        private var taskID: UIBackgroundTaskIdentifier = .invalid
        private var expired = false

        private static func endTaskOnMain(_ id: UIBackgroundTaskIdentifier) {
            guard id != .invalid else { return }
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    UIApplication.shared.endBackgroundTask(id)
                }
            } else {
                Task { @MainActor in
                    UIApplication.shared.endBackgroundTask(id)
                }
            }
        }

        func assign(_ id: UIBackgroundTaskIdentifier) {
            lock.lock()
            let shouldEndImmediately = expired && id != .invalid
            if !shouldEndImmediately {
                taskID = id
            }
            lock.unlock()
            if shouldEndImmediately {
                Self.endTaskOnMain(id)
            }
        }

        func endIfNeeded(markExpired: Bool = false) {
            lock.lock()
            if markExpired { expired = true }
            let id = taskID
            taskID = .invalid
            lock.unlock()
            if id != .invalid {
                Self.endTaskOnMain(id)
            }
        }

        var hasActiveTask: Bool {
            lock.lock(); defer { lock.unlock() }
            return taskID != .invalid
        }
    }
    private var activeAutoSyncBgBox: AutoSyncBackgroundTaskBox? = nil
    #endif

    @Published public private(set) var lastAutoSyncNotice: String? = nil
    private var lastAutoSyncAttemptAt: Date = .distantPast
    private var autoSyncTask: Task<Void, Never>? = nil
    private var isAutoSyncScheduled: Bool = false

    @Published public var config: WebDAVConfig {
        didSet {
            if let data = try? JSONEncoder().encode(config) {
                defaults.set(data, forKey: configKey)
            }
        }
    }

    public init(
        defaults: UserDefaults = .standard,
        configKey: String = "LegadoReader_WebDAVConfig_v5",
        network: NetworkManager = .webDAV
    ) {
        self.defaults = defaults
        self.configKey = configKey
        self.network = network
        if let data = defaults.data(forKey: configKey),
           let decoded = try? JSONDecoder().decode(WebDAVConfig.self, from: data) {
            self.config = decoded
        } else {
            self.config = WebDAVConfig()
        }
    }

    public func savePassword(_ password: String) {
        KeychainSecretStore.save(password.trimmingCharacters(in: .whitespacesAndNewlines), account: passwordAccount)
    }

    public func loadPassword() -> String {
        KeychainSecretStore.load(account: passwordAccount) ?? ""
    }

    public var isPlaintextHTTP: Bool {
        let trimmed = config.serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return URL(string: trimmed)?.scheme?.lowercased() == "http"
    }

    public func resolvedBaseURL() throws -> URL {
        let baseStr = config.serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !baseStr.isEmpty,
              let base = URL(string: baseStr.hasSuffix("/") ? baseStr : baseStr + "/"),
              ["http", "https"].contains(base.scheme?.lowercased() ?? ""),
              let host = base.host, !host.isEmpty,
              let comps = URLComponents(url: base, resolvingAgainstBaseURL: false),
              comps.user == nil, comps.password == nil,
              comps.query == nil, comps.fragment == nil else {
            throw WebDAVSyncError.invalidConfiguration
        }
        return base
    }

    /// Extracts a strong ETag suitable for RFC 7232 `If-Match`. Weak ETags (`W/...`) are ignored.
    public static func strongETag(from response: HTTPURLResponse) -> String? {
        guard let raw = response.value(forHTTPHeaderField: "ETag")?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        if raw.lowercased().hasPrefix("w/") {
            return nil
        }
        return raw
    }

    private static func hasMultiStatusSuccess(_ data: Data) -> Bool {
        guard !data.isEmpty else { return true }
        guard let body = String(data: data, encoding: .utf8)?.lowercased() else { return false }
        return body.contains("http/1.1 2")
            || body.contains("http/1.0 2")
            || body.contains("http/2 2")
            || body.contains("http/2.0 2")
    }

    public func resolvedDirectorySegments() -> [String] {
        config.remoteDirectory
            .replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    public func resolvedDirectoryURL() throws -> URL {
        var url = try resolvedBaseURL()
        for segment in resolvedDirectorySegments() {
            url = url.appendingPathComponent(segment, isDirectory: true)
        }
        return url
    }

    public func resolvedBackupFileURL() throws -> URL {
        let dirURL = try resolvedDirectoryURL()
        let rawName = config.remoteFileName
            .replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "." && $0 != ".." }
            .last ?? ""
        return dirURL.appendingPathComponent(rawName.isEmpty ? "yunjuan_cloud_backup.json" : rawName)
    }

    private func authorizedRequest(url: URL, method: String, password: String) throws -> URLRequest {
        let user = config.username.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPass = password.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !user.isEmpty, !cleanPass.isEmpty else {
            throw WebDAVSyncError.invalidConfiguration
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 30
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        let credential = Data("\(user):\(cleanPass)".utf8).base64EncodedString()
        request.setValue("Basic \(credential)", forHTTPHeaderField: "Authorization")
        return request
    }

    public func testConnection(passwordOverride: String? = nil) async throws -> String {
        let password = passwordOverride ?? loadPassword()
        let baseURL = try resolvedBaseURL()
        var req = try authorizedRequest(url: baseURL, method: "PROPFIND", password: password)
        req.setValue("0", forHTTPHeaderField: "Depth")
        let (data, resp) = try await network.performDataRequest(
            req,
            maxBytes: 2 * 1024 * 1024,
            disallowHTTPSDowngrade: true
        )
        guard let http = resp as? HTTPURLResponse else {
            throw WebDAVSyncError.serverError(-1)
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw WebDAVSyncError.unauthorized
        }
        if http.statusCode == 207 {
            guard Self.hasMultiStatusSuccess(data) else {
                throw WebDAVSyncError.serverError(207)
            }
            return "连接成功（HTTP 207）"
        }
        guard (200..<300).contains(http.statusCode) else {
            throw WebDAVSyncError.serverError(http.statusCode)
        }
        let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        if contentType.contains("text/html") {
            throw WebDAVSyncError.serverError(http.statusCode)
        }
        return "连接成功（HTTP \(http.statusCode)）"
    }

    @discardableResult
    public func uploadBackup(
        storage: StorageManager = .shared,
        passwordOverride: String? = nil,
        includeSensitiveData: Bool? = nil
    ) async throws -> Date {
        guard !isSyncInFlight else { throw WebDAVSyncError.syncInProgress }
        isSyncInFlight = true
        defer { isSyncInFlight = false }
        let uploadedAt = try await performUploadBackup(
            storage: storage,
            passwordOverride: passwordOverride,
            includeSensitiveData: includeSensitiveData,
            ifMatchETag: nil
        )
        lastAutoSyncAttemptAt = Date()
        return uploadedAt
    }

    private func performUploadBackup(
        storage: StorageManager,
        passwordOverride: String?,
        includeSensitiveData: Bool?,
        ifMatchETag: String?
    ) async throws -> Date {
        guard !storage.isBookshelfWriteLocked, !storage.isBookSourcesWriteLocked else {
            throw WebDAVSyncError.localDataLocked
        }
        let password = passwordOverride ?? loadPassword()
        let effectiveIncludeSensitive = includeSensitiveData ?? config.effectiveIncludeSensitiveData
        let baseURL = try resolvedBaseURL()
        let segments = resolvedDirectorySegments()
        let fileURL = try resolvedBackupFileURL()

        // Ensure nested remote directories exist: probe with PROPFIND first so read-only parent dirs on NAS/Alist/Jianguoyun don't 403 on MKCOL
        var currentDir = baseURL
        for segment in segments {
            currentDir = currentDir.appendingPathComponent(segment, isDirectory: true)
            var probeReq = try authorizedRequest(url: currentDir, method: "PROPFIND", password: password)
            probeReq.setValue("0", forHTTPHeaderField: "Depth")
            let (_, probeResp) = try await network.performDataRequest(
                probeReq,
                maxBytes: 2 * 1024 * 1024,
                disallowHTTPSDowngrade: true
            )
            if let http = probeResp as? HTTPURLResponse {
                if http.statusCode == 401 {
                    throw WebDAVSyncError.unauthorized
                }
                if (200..<300).contains(http.statusCode) || http.statusCode == 207 {
                    continue
                }
            }
            let mkcolReq = try authorizedRequest(url: currentDir, method: "MKCOL", password: password)
            let (_, mkcolResp) = try await network.performDataRequest(
                mkcolReq,
                maxBytes: 2 * 1024 * 1024,
                disallowHTTPSDowngrade: true
            )
            if let http = mkcolResp as? HTTPURLResponse {
                if http.statusCode == 401 {
                    throw WebDAVSyncError.unauthorized
                }
                if !((200..<300).contains(http.statusCode) || [301, 302, 307, 308, 405].contains(http.statusCode)) {
                    // If parent dir was 403/409 because it already exists on a restricted mount, let final PUT validate write permission
                    if http.statusCode != 403 && http.statusCode != 409 {
                        throw WebDAVSyncError.serverError(http.statusCode)
                    }
                }
            }
        }

        let payload = storage.makeFullBackupPayload(includeSensitiveData: effectiveIncludeSensitive)
        let payloadData: Data = try await Task.detached(priority: .userInitiated) {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            return try encoder.encode(payload)
        }.value
        guard payloadData.count <= Self.maxBackupBytes else {
            throw WebDAVSyncError.payloadTooLarge(Self.maxBackupBytes)
        }
        var putReq = try authorizedRequest(url: fileURL, method: "PUT", password: password)
        putReq.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        if let etag = ifMatchETag, !etag.isEmpty {
            putReq.setValue(etag, forHTTPHeaderField: "If-Match")
        }
        putReq.httpBody = payloadData
        let (_, putResp) = try await network.performDataRequest(
            putReq,
            maxBytes: 2 * 1024 * 1024,
            disallowHTTPSDowngrade: true
        )
        guard let http = putResp as? HTTPURLResponse else {
            throw WebDAVSyncError.serverError(-1)
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw WebDAVSyncError.unauthorized
        }
        if http.statusCode == 412 {
            throw WebDAVSyncError.preconditionFailed
        }
        guard (200..<300).contains(http.statusCode) else {
            throw WebDAVSyncError.serverError(http.statusCode)
        }
        let now = Date()
        config.lastSyncedAt = now
        return now
    }

    public func downloadAndMerge(
        storage: StorageManager = .shared,
        sourcePolicy: BackupSourcePolicy = .keepLocal,
        configPolicy: BackupConfigPolicy = .newest,
        passwordOverride: String? = nil,
        recordSyncTimestamp: Bool = true
    ) async throws -> String {
        guard !isSyncInFlight else { throw WebDAVSyncError.syncInProgress }
        isSyncInFlight = true
        defer { isSyncInFlight = false }
        return try await performDownloadAndMerge(
            storage: storage,
            sourcePolicy: sourcePolicy,
            configPolicy: configPolicy,
            passwordOverride: passwordOverride,
            recordSyncTimestamp: recordSyncTimestamp
        ).summary
    }

    private func performDownloadAndMerge(
        storage: StorageManager,
        sourcePolicy: BackupSourcePolicy,
        configPolicy: BackupConfigPolicy,
        passwordOverride: String?,
        recordSyncTimestamp: Bool
    ) async throws -> (summary: String, etag: String?) {
        let password = passwordOverride ?? loadPassword()
        let fileURL = try resolvedBackupFileURL()
        let getReq = try authorizedRequest(url: fileURL, method: "GET", password: password)
        let (data, resp) = try await network.performDataRequest(
            getReq,
            maxBytes: Self.maxBackupBytes,
            disallowHTTPSDowngrade: true
        )
        guard let http = resp as? HTTPURLResponse else {
            throw WebDAVSyncError.serverError(-1)
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw WebDAVSyncError.unauthorized
        }
        // Jianguoyun returns 409 Conflict when the remote sync directory has not been created yet.
        if http.statusCode == 404 || http.statusCode == 409 {
            throw WebDAVSyncError.remoteBackupNotFound
        }
        guard (200..<300).contains(http.statusCode) else {
            throw WebDAVSyncError.serverError(http.statusCode)
        }
        let etag = Self.strongETag(from: http)
        let cleanData = data.starts(with: [0xEF, 0xBB, 0xBF]) ? Data(data.dropFirst(3)) : data
        guard String(data: cleanData, encoding: .utf8) != nil else {
            throw WebDAVSyncError.serverError(-2)
        }
        let payload: StorageManager.FullBackupPayload = try await Task.detached(priority: .userInitiated) {
            try JSONDecoder().decode(StorageManager.FullBackupPayload.self, from: cleanData)
        }.value
        let result = try storage.restoreFromBackupPayload(
            payload,
            sourcePolicy: sourcePolicy,
            configPolicy: configPolicy,
            applyTombstones: true
        )
        let stillLocked = storage.isBookshelfWriteLocked || storage.isBookSourcesWriteLocked
        if recordSyncTimestamp && !stillLocked {
            config.lastSyncedAt = Date()
        }
        if stillLocked {
            return ("云端备份为空，未能解除本地损坏保护锁定（已保护本机残留数据）", etag)
        }
        return ("已合并 \(result.booksCount) 本藏书、\(result.sourcesCount) 个书源", etag)
    }

    /// Safe two-way sync: first downloads & merges any existing remote backup into local state
    /// (preventing multi-device silent clobber), then uploads the unified state back to WebDAV
    /// with strong `ETag`/`If-Match` optimistic locking (re-merging once on HTTP 412 conflict).
    public func smartSync(
        storage: StorageManager = .shared,
        sourcePolicy: BackupSourcePolicy = .keepLocal,
        configPolicy: BackupConfigPolicy = .newest,
        passwordOverride: String? = nil,
        includeSensitiveData: Bool? = nil
    ) async throws -> String {
        guard !isSyncInFlight else { throw WebDAVSyncError.syncInProgress }
        isSyncInFlight = true
        defer { isSyncInFlight = false }
        var mergedSummary: String? = nil
        var remoteETag: String? = nil
        do {
            let downloaded = try await performDownloadAndMerge(
                storage: storage,
                sourcePolicy: sourcePolicy,
                configPolicy: configPolicy,
                passwordOverride: passwordOverride,
                recordSyncTimestamp: false
            )
            mergedSummary = downloaded.summary
            remoteETag = downloaded.etag
        } catch WebDAVSyncError.remoteBackupNotFound {
            mergedSummary = nil
            remoteETag = nil
        }
        do {
            _ = try await performUploadBackup(
                storage: storage,
                passwordOverride: passwordOverride,
                includeSensitiveData: includeSensitiveData,
                ifMatchETag: remoteETag
            )
        } catch WebDAVSyncError.preconditionFailed {
            // Another device updated the remote snapshot between GET and PUT: re-download, re-merge, and retry once.
            let retryDownload = try await performDownloadAndMerge(
                storage: storage,
                sourcePolicy: sourcePolicy,
                configPolicy: configPolicy,
                passwordOverride: passwordOverride,
                recordSyncTimestamp: false
            )
            mergedSummary = retryDownload.summary
            _ = try await performUploadBackup(
                storage: storage,
                passwordOverride: passwordOverride,
                includeSensitiveData: includeSensitiveData,
                ifMatchETag: retryDownload.etag
            )
        }
        lastAutoSyncAttemptAt = Date()
        if let mergedSummary {
            return "双向同步完成（\(mergedSummary)，并已回写云端最新快照）"
        }
        return "云端尚无历史备份，已首次上传当前书架、书源与设置。"
    }

    /// Triggers a throttled, silent two-way sync when the user has opted into automatic sync
    /// (called on reader exit or entering background). Never displays blocking alerts on failure,
    /// and never transmits credentials silently over plaintext `http://`.
    @discardableResult
    public func scheduleAutoSync(
        storage: StorageManager = .shared,
        minInterval: TimeInterval = 180,
        isBackgrounding: Bool = false,
        passwordOverride: String? = nil
    ) -> Bool {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--ui-testing") || args.contains("--ui-testing-full") {
            return false
        }
        #endif
        guard config.effectiveAutoSyncEnabled else { return false }

        // If an auto-sync is already running in the foreground and the app just entered background,
        // attach a scoped UIBackgroundTask assertion to protect the in-flight upload from suspension.
        if isAutoSyncScheduled || isSyncInFlight {
            #if canImport(UIKit)
            if isBackgrounding, let box = activeAutoSyncBgBox, !box.hasActiveTask {
                let runningTask = autoSyncTask
                let bgID = UIApplication.shared.beginBackgroundTask(withName: "YunJuanWebDAVAutoSync") {
                    runningTask?.cancel()
                    box.endIfNeeded(markExpired: true)
                }
                box.assign(bgID)
            }
            #endif
            return false
        }

        guard !storage.isBookshelfWriteLocked, !storage.isBookSourcesWriteLocked else {
            return false
        }
        if isPlaintextHTTP {
            lastAutoSyncNotice = "已跳过自动同步：明文 http:// 需在 WebDAV 页面手动确认"
            return false
        }
        let now = Date()
        let lastAnchor = max(lastAutoSyncAttemptAt, config.lastSyncedAt ?? .distantPast)
        guard now.timeIntervalSince(lastAnchor) >= max(0, minInterval) else {
            return false
        }
        let resolvedPassword = (passwordOverride ?? loadPassword()).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !config.username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !resolvedPassword.isEmpty,
              (try? resolvedBaseURL()) != nil else {
            return false
        }
        lastAutoSyncAttemptAt = now
        isAutoSyncScheduled = true
        autoSyncTask?.cancel()

        #if canImport(UIKit)
        let bgBox = AutoSyncBackgroundTaskBox()
        activeAutoSyncBgBox = bgBox
        #endif

        let runTask = Task { @MainActor [weak self] in
            defer {
                #if canImport(UIKit)
                bgBox.endIfNeeded()
                if self?.activeAutoSyncBgBox === bgBox {
                    self?.activeAutoSyncBgBox = nil
                }
                #endif
                self?.isAutoSyncScheduled = false
                self?.autoSyncTask = nil
            }
            guard let self else { return }
            do {
                let summary = try await self.smartSync(
                    storage: storage,
                    sourcePolicy: .keepLocal,
                    configPolicy: .newest,
                    passwordOverride: resolvedPassword,
                    includeSensitiveData: self.config.effectiveIncludeSensitiveData
                )
                self.lastAutoSyncNotice = "自动同步成功：\(summary)"
            } catch is CancellationError {
                return
            } catch let urlErr as URLError where urlErr.code == .cancelled {
                return
            } catch {
                self.lastAutoSyncNotice = "自动同步暂未完成：\(error.localizedDescription)"
            }
        }
        autoSyncTask = runTask

        #if canImport(UIKit)
        if isBackgrounding {
            let bgID = UIApplication.shared.beginBackgroundTask(withName: "YunJuanWebDAVAutoSync") {
                runTask.cancel()
                bgBox.endIfNeeded(markExpired: true)
            }
            bgBox.assign(bgID)
        }
        #endif
        return true
    }

    internal func waitForAutoSyncIfRunning() async {
        await autoSyncTask?.value
    }
}
