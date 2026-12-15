import SwiftUI

@MainActor
public struct WebDAVSyncSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var sync = WebDAVSyncManager.shared
    @ObservedObject private var storage = StorageManager.shared

    @State private var password = ""
    @State private var sourcePolicy: BackupSourcePolicy = .keepLocal
    @State private var configPolicy: BackupConfigPolicy = .newest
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
                    Text("兼容坚果云（dav.jianguoyun.com/dav/）、Nextcloud、Alist 与群晖 NAS。密码仅存于系统 Keychain，不写入普通配置。")
                }
                .listRowBackground(AppPalette.cardBackground)

                Section("云端拉取合并策略") {
                    Picker("书源处理", selection: $sourcePolicy) {
                        Text("保留本地书源").tag(BackupSourcePolicy.keepLocal)
                        Text("使用云端规则更新").tag(BackupSourcePolicy.useBackup)
                    }
                    Picker("阅读偏好", selection: $configPolicy) {
                        Text("优先采用较新配置").tag(BackupConfigPolicy.newest)
                        Text("保留本地设置").tag(BackupConfigPolicy.keepLocal)
                        Text("使用云端设置").tag(BackupConfigPolicy.useBackup)
                    }
                }
                .listRowBackground(AppPalette.cardBackground)

                Section {
                    Button {
                        runAction {
                            let msg = try await sync.testConnection(passwordOverride: password)
                            return msg
                        }
                    } label: {
                        HStack {
                            Image(systemName: "network")
                            Text("测试 WebDAV 连通性")
                        }
                        .foregroundColor(AppPalette.inkAccent)
                    }
                    .disabled(isBusy)

                    Button {
                        runAction {
                            _ = try await sync.uploadBackup(storage: storage, passwordOverride: password)
                            return "已上传书架、阅读进度、书源与设置到云端。"
                        }
                    } label: {
                        HStack {
                            Image(systemName: "icloud.and.arrow.up.fill")
                            Text("立即上传备份到云端")
                                .fontWeight(.semibold)
                        }
                        .foregroundColor(AppPalette.celadon)
                    }
                    .disabled(isBusy)

                    Button {
                        runAction {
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
                    .disabled(isBusy)
                } header: {
                    if let synced = sync.config.lastSyncedAt {
                        Text("同步操作 · 上次同步 \(synced.formatted(date: .abbreviated, time: .shortened))")
                    } else {
                        Text("同步操作")
                    }
                }
                .listRowBackground(AppPalette.cardBackground)

                if isBusy || !statusMessage.isEmpty {
                    Section("同步状态") {
                        HStack(spacing: 8) {
                            if isBusy { ProgressView() }
                            Text(isBusy ? "正在与 WebDAV 服务器通信..." : statusMessage)
                                .font(.subheadline)
                                .foregroundColor(isBusy ? .secondary : (isError ? AppPalette.vermilion : AppPalette.celadon))
                        }
                    }
                    .listRowBackground(AppPalette.cardBackground)
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppAmbientBackdrop())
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
            .onAppear {
                password = sync.loadPassword()
            }
            .onDisappear {
                sync.savePassword(password)
                syncTask?.cancel()
                syncTask = nil
                isBusy = false
            }
        }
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
