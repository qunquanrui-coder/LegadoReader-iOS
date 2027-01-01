import SwiftUI
import UniformTypeIdentifiers

@MainActor
public struct ImportSourceSheet: View {
    @Environment(\.dismiss) var dismiss
    @ObservedObject var storage = StorageManager.shared
    @ObservedObject var subscriptionStore = SourceSubscriptionStore.shared
    
    @State private var inputUrl = ""
    @State private var showLocalJSONImporter = false
    @State private var subscriptionUrl = ""
    @State private var subscriptionName = ""
    @State private var subscriptionStatus = ""
    @State private var pendingPlaintextImportAction: (() -> Void)? = nil
    @State private var showPlaintextHTTPAlert = false
    @State private var isImporting = false
    @State private var statusMessage = ""
    @State private var isError = false
    @State private var updateExisting = true
    @State private var onlySupported = true
    @State private var importTask: Task<Void, Never>? = nil
    @State private var subscriptionTask: Task<Void, Never>? = nil

    private static let maxSourceJSONBytes = 25 * 1024 * 1024

    private struct SourcePreset: Identifiable {
        let id: String
        let title: String
        let description: String
        let badge: String
        let icon: String
        let url: String
    }

    private let remotePresets: [SourcePreset] = [
        SourcePreset(
            id: "tickmao",
            title: "tickmao 每日严格验活源（~397 源）",
            description: "GitHub 每日自动 CI 验活，含高速 JSON API 源与丰富分类",
            badge: "推荐",
            icon: "checkmark.seal.fill",
            url: "https://fastly.jsdelivr.net/gh/tickmao/Novel@master/sources/legado/full.json"
        ),
        SourcePreset(
            id: "xiu2",
            title: "XIU2 精品主力书源（aoaostar 镜像）",
            description: "口碑精选低广告主力书源，国内镜像直连导入",
            badge: "精选",
            icon: "sparkles",
            url: "https://legado.aoaostar.com/sources/71e56d4f.json"
        ),
        SourcePreset(
            id: "yck",
            title: "YCK 墨辰整理小说源（~267 源）",
            description: "社区持续维护的网文与完结老书精选合集",
            badge: "活跃",
            icon: "books.vertical.fill",
            url: "https://fastly.jsdelivr.net/gh/liufuyou/read@main/sources/yck-novel.json"
        ),
        SourcePreset(
            id: "yiove",
            title: "Yiove 星辰小说源（~714 源）",
            description: "大而全的热门与小众冷门题材补充库",
            badge: "扩充",
            icon: "globe.asia.australia.fill",
            url: "https://fastly.jsdelivr.net/gh/liufuyou/read@main/sources/yiove-novel.json"
        ),
        SourcePreset(
            id: "shidahuilang",
            title: "全网 3000+ 综合合集（备用）",
            description: "体量极大，建议开启「自动跳过暂不支持的规则」",
            badge: "备用",
            icon: "arrow.down.circle.fill",
            url: "https://fastly.jsdelivr.net/gh/shidahuilang/shuyuan-bak@main/good.json"
        )
    ]
    
    public init() {}
    
    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("私有订阅直链（如 https://你的域名/<密钥>/sources.json）", text: $subscriptionUrl)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                    TextField("备注名称（可选，如：我的精选书源）", text: $subscriptionName)
                    HStack(spacing: 12) {
                        Button {
                            let cleanSub = subscriptionUrl.trimmingCharacters(in: .whitespacesAndNewlines)
                            if cleanSub.lowercased().hasPrefix("http://") {
                                pendingPlaintextImportAction = { commitAddSubscription() }
                                showPlaintextHTTPAlert = true
                            } else {
                                commitAddSubscription()
                            }
                        } label: {
                            Text("添加并同步")
                                .fontWeight(.semibold)
                                .foregroundColor(AppPalette.inkAccent)
                        }
                        .buttonStyle(.borderless)
                        .disabled(subscriptionUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || subscriptionStore.isRefreshing || isImporting)

                        Spacer()

                        if !subscriptionStore.subscriptions.isEmpty {
                            Button {
                                subscriptionTask?.cancel()
                                subscriptionTask = Task {
                                    let status = await subscriptionStore.refresh(storage: storage, force: true)
                                    guard !Task.isCancelled else { return }
                                    subscriptionStatus = status
                                }
                            } label: {
                                if subscriptionStore.isRefreshing {
                                    ProgressView().scaleEffect(0.8)
                                } else {
                                    Text("立即全部更新")
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(AppPalette.celadon)
                                }
                            }
                            .buttonStyle(.borderless)
                            .disabled(subscriptionStore.isRefreshing || isImporting)
                        }
                    }

                    ForEach(subscriptionStore.subscriptions) { sub in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(sub.name)
                                    .font(.system(size: 13.5, weight: .semibold, design: .serif))
                                Spacer()
                                if let date = sub.lastUpdatedAt {
                                    Text(date, style: .relative)
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                            }
                            Text(sub.url)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                            if let result = sub.lastResult, !result.isEmpty {
                                Text(result)
                                    .font(.caption2)
                                    .foregroundColor(result.hasPrefix("失败") ? AppPalette.vermilion : AppPalette.celadon)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .onDelete { offsets in
                        subscriptionStore.remove(atOffsets: offsets)
                    }

                    if !subscriptionStatus.isEmpty {
                        Text(subscriptionStatus)
                            .font(.caption)
                            .foregroundColor(subscriptionStatus.contains("失败") ? AppPalette.vermilion : AppPalette.celadon)
                    }
                } header: {
                    Text("私有书源订阅（启动自动更新）")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if subscriptionUrl.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("http://")
                            || subscriptionStore.subscriptions.contains(where: { $0.url.lowercased().hasPrefix("http://") }) {
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.caption)
                                    .padding(.top, 1)
                                Text("检测到明文 http:// 订阅地址，传输过程未加密，在公共网络下可能被窃听或篡改，建议使用 https://。")
                            }
                            .foregroundColor(AppPalette.vermilion)
                        }
                        Text("支持配合私有 Cloudflare Worker 的 /<密钥>/sources.json 链接，应用每 12 小时启动时自动静默增量同步，保留本地启停开关。")
                    }
                }
                .listRowBackground(AppPalette.solidCardBackground)

                Section("本地文件导入 (.json)") {
                    Button {
                        showLocalJSONImporter = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "folder.badge.plus")
                                .foregroundColor(AppPalette.inkAccent)
                            Text("从本地导入 Legado 书源 JSON 文件")
                                .fontWeight(.semibold)
                                .foregroundColor(AppPalette.inkAccent)
                        }
                    }
                    .disabled(isImporting || subscriptionStore.isRefreshing)
                }
                .listRowBackground(AppPalette.solidCardBackground)

                Section("自定义网络导入 (JSON 直链)") {
                    TextField("粘贴 http(s):// 开头的书源 JSON 链接", text: $inputUrl)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                    
                    Button {
                        let cleanCustom = inputUrl.trimmingCharacters(in: .whitespacesAndNewlines)
                        if cleanCustom.lowercased().hasPrefix("http://") {
                            pendingPlaintextImportAction = { performImport(urlStr: cleanCustom) }
                            showPlaintextHTTPAlert = true
                        } else {
                            performImport(urlStr: cleanCustom)
                        }
                    } label: {
                        if isImporting {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("正在下载并校验规则...")
                            }
                        } else {
                            Text("立即网络导入")
                                .fontWeight(.semibold)
                                .foregroundColor(AppPalette.inkAccent)
                        }
                    }
                    .disabled(inputUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isImporting || subscriptionStore.isRefreshing)
                }
                .listRowBackground(AppPalette.solidCardBackground)
                
                Section {
                    Toggle("网络导入时更新同地址规则", isOn: $updateExisting)
                        .tint(AppPalette.inkAccent)
                        .disabled(isImporting || subscriptionStore.isRefreshing)
                    Toggle("自动跳过引擎暂不支持的规则", isOn: $onlySupported)
                        .tint(AppPalette.celadon)
                        .disabled(isImporting || subscriptionStore.isRefreshing)
                } footer: {
                    Text("保留原有启用/禁用设置；开启智能过滤可避免不兼容的重脚本/WebView 规则拖慢搜索。")
                }
                .listRowBackground(AppPalette.solidCardBackground)

                Section("开源精选书源仓库 (一键导入)") {
                    Button {
                        let added = storage.loadDefaultSources()
                        isError = false
                        statusMessage = "已补充 \(added) 个内置实测书源。当前共保存 \(storage.bookSources.count) 个书源。"
                    } label: {
                        presetLabel(
                            "云卷内置实测精选（\(storage.bundledSourceCount) 个）",
                            description: "含高速 JSON API 源与三段实网验活主力源，无需下载",
                            badge: "本地",
                            icon: "plus.circle.fill"
                        )
                    }
                    .disabled(isImporting || subscriptionStore.isRefreshing || storage.bundledSourceCount == 0)

                    ForEach(remotePresets) { preset in
                        Button {
                            inputUrl = preset.url
                            performImport(urlStr: preset.url)
                        } label: {
                            presetLabel(
                                preset.title,
                                description: preset.description,
                                badge: preset.badge,
                                icon: preset.icon
                            )
                        }
                        .disabled(isImporting || subscriptionStore.isRefreshing)
                    }
                }
                .listRowBackground(AppPalette.solidCardBackground)
                
                if !statusMessage.isEmpty {
                    Section("导入结果") {
                        Text(statusMessage)
                            .font(.subheadline)
                            .foregroundColor(isError ? AppPalette.vermilion : AppPalette.celadon)
                    }
                    .listRowBackground(AppPalette.solidCardBackground)
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppPalette.canvasBackground.ignoresSafeArea())
            .navigationTitle("导入书源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(AppPalette.canvasBackground, for: .navigationBar)
            .fileImporter(
                isPresented: $showLocalJSONImporter,
                allowedContentTypes: [.json, .plainText],
                allowsMultipleSelection: false
            ) { result in
                importLocalSourceJSON(result)
            }
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") {
                        importTask?.cancel()
                        subscriptionTask?.cancel()
                        dismiss()
                    }
                }
            }
            .onDisappear {
                pendingPlaintextImportAction = nil
                showPlaintextHTTPAlert = false
                importTask?.cancel()
                importTask = nil
                subscriptionTask?.cancel()
                subscriptionTask = nil
                isImporting = false
            }
            .alert("确认使用明文 HTTP 链接？", isPresented: $showPlaintextHTTPAlert) {
                Button("继续连接", role: .destructive) {
                    let action = pendingPlaintextImportAction
                    pendingPlaintextImportAction = nil
                    action?()
                }
                Button("取消", role: .cancel) {
                    pendingPlaintextImportAction = nil
                }
            } message: {
                Text("当前地址使用未加密的 http://，若链接包含私有密钥或在公共网络使用，可能被截获或篡改。建议改用 https://。")
            }
        }
    }

    private func commitAddSubscription() {
        let added = subscriptionStore.add(url: subscriptionUrl, name: subscriptionName)
        if added {
            subscriptionUrl = ""
            subscriptionName = ""
            subscriptionStatus = "已添加订阅，正在同步…"
            subscriptionTask?.cancel()
            subscriptionTask = Task {
                let status = await subscriptionStore.refresh(storage: storage, force: true)
                guard !Task.isCancelled else { return }
                subscriptionStatus = status
            }
        } else {
            subscriptionStatus = "请输入有效的 http(s):// 链接且未重复添加"
        }
    }
    
    private func presetLabel(_ title: String, description: String, badge: String, icon: String) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [AppPalette.gildedAmber.opacity(0.18), AppPalette.inkAccent.opacity(0.10)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 38, height: 38)
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(AppPalette.inkAccent)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 14, weight: .bold, design: .serif))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    Text(badge)
                        .font(.system(size: 9.5, weight: .bold))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(AppPalette.inkAccent.opacity(0.12))
                        .foregroundColor(AppPalette.inkAccent)
                        .clipShape(Capsule())
                }
                Text(description)
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                    .lineLimit(2)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundColor(.secondary.opacity(0.45))
        }
        .padding(.vertical, 4)
    }

    private func performImport(urlStr: String) {
        let cleanUrl = urlStr.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUrl.isEmpty, !isImporting, !subscriptionStore.isRefreshing else { return }
        let shouldUpdate = updateExisting
        let filterSupported = onlySupported
        
        isImporting = true
        statusMessage = "正在拉取远程书源数据..."
        isError = false
        
        importTask?.cancel()
        importTask = Task {
            do {
                let (jsonText, _) = try await NetworkManager.shared.fetchString(
                    from: cleanUrl,
                    maxBytes: Self.maxSourceJSONBytes,
                    disallowHTTPSDowngrade: true
                )
                try Task.checkCancellation()
                let report = try storage.importSourcesFromJSON(
                    jsonString: jsonText,
                    updateExisting: shouldUpdate,
                    onlySupported: filterSupported
                )
                let unsupported = storage.bookSources.filter { SourceSearchPolicy.unsupportedReason($0) != nil }.count
                self.isImporting = false
                self.isError = false
                let filterNote = report.filteredUnsupported > 0 ? "，自动过滤 \(report.filteredUnsupported) 个不兼容规则" : ""
                self.statusMessage = "导入完成：新增 \(report.added)，更新 \(report.updated)，跳过 \(report.skipped)\(filterNote)。当前共保存 \(storage.bookSources.count) 个书源（其中 \(unsupported) 个暂不支持）。"
            } catch is CancellationError {
                self.isImporting = false
            } catch let urlErr as URLError where urlErr.code == .cancelled {
                self.isImporting = false
            } catch {
                self.isImporting = false
                self.isError = true
                self.statusMessage = "导入失败：\(error.localizedDescription)"
            }
        }
    }

    private func importLocalSourceJSON(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let err):
            let nsErr = err as NSError
            if nsErr.domain == NSCocoaErrorDomain && nsErr.code == NSUserCancelledError { return }
            isError = true
            statusMessage = "选择文件失败：\(err.localizedDescription)"
        case .success(let urls):
            guard let url = urls.first, !isImporting, !subscriptionStore.isRefreshing else { return }
            let shouldUpdate = updateExisting
            let filterSupported = onlySupported
            let maxBytes = Self.maxSourceJSONBytes
            isImporting = true
            isError = false
            statusMessage = "正在解析本地书源 JSON 文件..."
            importTask?.cancel()
            importTask = Task {
                do {
                    let jsonText: String = try await Task.detached(priority: .userInitiated) {
                        let accessed = url.startAccessingSecurityScopedResource()
                        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                        if let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
                           let fileSize = values.fileSize,
                           fileSize > maxBytes {
                            throw NSError(domain: "ImportSource", code: -3, userInfo: [NSLocalizedDescriptionKey: "书源 JSON 文件超过 25 MB 大小上限"])
                        }
                        var data = try Data(contentsOf: url)
                        guard data.count <= maxBytes else {
                            throw NSError(domain: "ImportSource", code: -3, userInfo: [NSLocalizedDescriptionKey: "书源 JSON 文件超过 25 MB 大小上限"])
                        }
                        if data.starts(with: [0xEF, 0xBB, 0xBF]) {
                            data.removeFirst(3)
                        }
                        guard var str = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .unicode) else {
                            throw NSError(domain: "ImportSource", code: -1, userInfo: [NSLocalizedDescriptionKey: "无法以 UTF-8 解码该 JSON 文件"])
                        }
                        if str.hasPrefix("\u{FEFF}") {
                            str.removeFirst()
                        }
                        return str
                    }.value
                    try Task.checkCancellation()
                    let report = try storage.importSourcesFromJSON(
                        jsonString: jsonText,
                        updateExisting: shouldUpdate,
                        onlySupported: filterSupported
                    )
                    let unsupported = storage.bookSources.filter { SourceSearchPolicy.unsupportedReason($0) != nil }.count
                    self.isImporting = false
                    self.isError = false
                    let filterNote = report.filteredUnsupported > 0 ? "，自动过滤 \(report.filteredUnsupported) 个不兼容规则" : ""
                    self.statusMessage = "本地导入完成：新增 \(report.added)，更新 \(report.updated)，跳过 \(report.skipped)\(filterNote)。当前共保存 \(storage.bookSources.count) 个书源（其中 \(unsupported) 个暂不支持）。"
                } catch is CancellationError {
                    self.isImporting = false
                } catch {
                    self.isImporting = false
                    self.isError = true
                    self.statusMessage = "本地导入失败：\(error.localizedDescription)"
                }
            }
        }
    }
}
