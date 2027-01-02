import SwiftUI

@MainActor
public struct WebDAVSyncSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var sync = WebDAVSyncManager.shared
    @ObservedObject private var storage = StorageManager.shared

    @State private var password = ""
    @State private var sourcePolicy: BackupSourcePolicy = .keepLocal
    @State private var configPolicy: BackupConfigPolicy = .newest
    @State private var pendingPlaintextAction: (() async throws -> String)? = nil
    @State private var showPlaintextHTTPWarning = false
    @State private var showOverwriteUploadConfirmation = false
    @State private var isBusy = false
    @State private var statusMessage = ""
    @State private var isError = false
    @State private var syncTask: Task<Void, Never>? = nil

    public init() {}

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("服务器地址（默认坚果云）", text: $sync.config.serverURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                    TextField("账号 / 邮箱", text: $sync.config.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                    SecureField("应用专用密码（安全存入钥匙串）", text: $password)
                    TextField("远程同步目录", text: $sync.config.remoteDirectory)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                } header: {
                    Text("WebDAV 服务器配置")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if sync.isPlaintextHTTP {
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.caption)
                                    .padding(.top, 1)
                                Text("当前为明文 http:// 地址，WebDAV Basic 认证密码在公共网络下可能被截获；建议优先使用 https://，仅在受信任的局域网内使用 http://。")
                            }
                            .foregroundColor(AppPalette.vermilion)
                        }
                        Text("兼容坚果云（dav.jianguoyun.com/dav/）、Nextcloud、Alist 与群晖 NAS。密码仅存于系统 Keychain，不写入普通配置。")
                    }
                }
                .listRowBackground(AppPalette.solidCardBackground)

                Section {
                    Toggle("退出阅读 / 切后台自动双向同步", isOn: $sync.config.effectiveAutoSyncEnabled)
                        .tint(AppPalette.inkAccent)
                    Toggle("上传备份包含书源 Header 与私有订阅", isOn: $sync.config.effectiveIncludeSensitiveData)
                        .tint(AppPalette.inkAccent)
                    Picker("书源处理", selection: $sourcePolicy) {
                        Text("保留本地书源").tag(BackupSourcePolicy.keepLocal)
                        Text("使用云端规则更新").tag(BackupSourcePolicy.useBackup)
                    }
                    Picker("阅读偏好", selection: $configPolicy) {
                        Text("优先采用较新配置").tag(BackupConfigPolicy.newest)
                        Text("保留本地设置").tag(BackupConfigPolicy.keepLocal)
                        Text("使用云端设置").tag(BackupConfigPolicy.useBackup)
                    }
                } header: {
                    Text("自动同步与合并策略")
                } footer: {
                    Text("开启自动同步后，退出阅读页或应用切至后台时将按 3 分钟冷却间隔静默执行安全双向同步（仅在 https:// 加密地址生效，明文 http:// 需手动确认；失败不弹窗打扰）。关闭敏感信息开关可排除书源 Cookie/Header 与私有订阅；智能同步已记录删除墓碑，删掉的书籍/书源/书签不会复活。")
                }
                .listRowBackground(AppPalette.solidCardBackground)

                Section {
                    Button {
                        runActionWithHTTPGuard {
                            let includeSensitive = sync.config.effectiveIncludeSensitiveData
                            return try await sync.smartSync(
                                storage: storage,
                                sourcePolicy: sourcePolicy,
                                configPolicy: configPolicy,
                                passwordOverride: password,
                                includeSensitiveData: includeSensitive
                            )
                        }
                    } label: {
                        HStack {
                            Image(systemName: "arrow.triangle.2.circlepath.icloud.fill")
                            Text("智能双向同步（推荐 · 先合并再上传）")
                                .fontWeight(.semibold)
                        }
                        .foregroundColor(AppPalette.inkAccent)
                    }
                    .disabled(isBusy || sync.isSyncInFlight)

                    Button {
                        runActionWithHTTPGuard {
                            let msg = try await sync.testConnection(passwordOverride: password)
                            return msg
                        }
                    } label: {
                        HStack {
                            Image(systemName: "network")
                            Text("测试 WebDAV 连通性")
                        }
                        .foregroundColor(AppPalette.secondaryInk)
                    }
                    .disabled(isBusy || sync.isSyncInFlight)

                    Button {
                        showOverwriteUploadConfirmation = true
                    } label: {
                        HStack {
                            Image(systemName: "icloud.and.arrow.up.fill")
                            Text("仅上传覆盖云端备份")
                                .fontWeight(.semibold)
                        }
                        .foregroundColor(AppPalette.celadon)
                    }
                    .disabled(isBusy || sync.isSyncInFlight)

                    Button {
                        runActionWithHTTPGuard {
                            let summary = try await sync.downloadAndMerge(
                                storage: storage,
                                sourcePolicy: sourcePolicy,
                                configPolicy: configPolicy,
                                passwordOverride: password
                            )
                            return "云端同步完成：\(summary)"
                        }
                    } label: {
                        HStack {
                            Image(systemName: "icloud.and.arrow.down.fill")
                            Text("从云端拉取并智能合并")
                                .fontWeight(.semibold)
                        }
                        .foregroundColor(AppPalette.gildedAmber)
                    }
                    .disabled(isBusy || sync.isSyncInFlight)
                } header: {
                    if let synced = sync.config.lastSyncedAt {
                        Text("同步操作 · 上次同步 \(synced.formatted(date: .abbreviated, time: .shortened))")
                    } else {
                        Text("同步操作")
                    }
                }
                .listRowBackground(AppPalette.solidCardBackground)

                if isBusy || sync.isSyncInFlight || !statusMessage.isEmpty || (sync.lastAutoSyncNotice != nil) {
                    Section("同步状态") {
                        if isBusy || sync.isSyncInFlight || !statusMessage.isEmpty {
                            HStack(spacing: 8) {
                                if isBusy || sync.isSyncInFlight { ProgressView() }
                                Text((isBusy || sync.isSyncInFlight) ? "正在与 WebDAV 服务器通信..." : statusMessage)
                                    .font(.subheadline)
                                    .foregroundColor((isBusy || sync.isSyncInFlight) ? .secondary : (isError ? AppPalette.vermilion : AppPalette.celadon))
                            }
                        }
                        if let autoNotice = sync.lastAutoSyncNotice, !autoNotice.isEmpty {
                            Text(autoNotice)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .listRowBackground(AppPalette.solidCardBackground)
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppPalette.canvasBackground.ignoresSafeArea())
            .toolbarBackground(AppPalette.canvasBackground, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .navigationTitle("WebDAV 云同步")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") {
                        sync.savePassword(password)
                        syncTask?.cancel()
                        dismiss()
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(AppPalette.inkAccent)
                }
            }
            .alert("确认通过明文 HTTP 连接？", isPresented: $showPlaintextHTTPWarning) {
                Button("仍在局域网继续", role: .destructive) {
                    let action = pendingPlaintextAction
                    pendingPlaintextAction = nil
                    if let action { runAction(action) }
                }
                Button("取消", role: .cancel) {
                    pendingPlaintextAction = nil
                }
            } message: {
                Text("当前 WebDAV 地址使用未加密的 http://，账号与密码将以明文传输。请确认处于受信任的局域网，或改用 https://。")
            }
            .alert("确认覆盖云端备份？", isPresented: $showOverwriteUploadConfirmation) {
                Button("覆盖上传", role: .destructive) {
                    runActionWithHTTPGuard {
                        let includeSensitive = sync.config.effectiveIncludeSensitiveData
                        _ = try await sync.uploadBackup(
                            storage: storage,
                            passwordOverride: password,
                            includeSensitiveData: includeSensitive
                        )
                        return includeSensitive
                            ? "已覆盖上传书架、阅读进度、书源、净化规则与设置到云端。"
                            : "已覆盖上传脱敏备份到云端（已排除书源 Header 与私有订阅密钥）。"
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("此操作会直接用本机当前数据替换云端备份文件，不先合并云端已有更改。若需保留其他设备的新进度或书签，请使用「智能双向同步」。")
            }
            .onAppear {
                password = sync.loadPassword()
            }
            .onDisappear {
                sync.savePassword(password)
                pendingPlaintextAction = nil
                showPlaintextHTTPWarning = false
                showOverwriteUploadConfirmation = false
                syncTask?.cancel()
                syncTask = nil
                isBusy = false
            }
        }
    }

    private func runActionWithHTTPGuard(_ work: @escaping () async throws -> String) {
        guard !isBusy else { return }
        if sync.isPlaintextHTTP {
            pendingPlaintextAction = work
            showPlaintextHTTPWarning = true
            return
        }
        runAction(work)
    }

    private func runAction(_ work: @escaping () async throws -> String) {
        guard !isBusy else { return }
        sync.savePassword(password)
        isBusy = true
        isError = false
        statusMessage = ""
        syncTask?.cancel()
        syncTask = Task {
            do {
                let message = try await work()
                try Task.checkCancellation()
                self.isBusy = false
                self.isError = false
                self.statusMessage = message
            } catch is CancellationError {
                self.isBusy = false
            } catch let urlErr as URLError where urlErr.code == .cancelled {
                self.isBusy = false
            } catch {
                self.isBusy = false
                self.isError = true
                self.statusMessage = error.localizedDescription
            }
        }
    }
}
