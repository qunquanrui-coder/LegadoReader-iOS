import SwiftUI

@MainActor
public struct ImportSourceSheet: View {
    @Environment(\.dismiss) var dismiss
    @ObservedObject var storage = StorageManager.shared
    
    @State private var inputUrl = ""
    @State private var isImporting = false
    @State private var statusMessage = ""
    @State private var isError = false
    @State private var updateExisting = true
    @State private var onlySupported = true
    @State private var importTask: Task<Void, Never>? = nil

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
            url: "https://raw.githubusercontent.com/tickmao/Novel/master/sources/legado/full.json"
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
            url: "https://raw.githubusercontent.com/liufuyou/read/main/sources/yck-novel.json"
        ),
        SourcePreset(
            id: "yiove",
            title: "Yiove 星辰小说源（~714 源）",
            description: "大而全的热门与小众冷门题材补充库",
            badge: "扩充",
            icon: "globe.asia.australia.fill",
            url: "https://raw.githubusercontent.com/liufuyou/read/main/sources/yiove-novel.json"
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
                Section("自定义网络导入 (JSON 直链)") {
                    TextField("粘贴 http(s):// 开头的书源 JSON 链接", text: $inputUrl)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                    
                    Button {
                        performImport(urlStr: inputUrl)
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
                    .disabled(inputUrl.trimmingCharacters(in: .whitespaces).isEmpty || isImporting)
                }
                .listRowBackground(AppPalette.cardBackground)
                
                Section {
                    Toggle("网络导入时更新同地址规则", isOn: $updateExisting)
                        .tint(AppPalette.inkAccent)
                        .disabled(isImporting)
                    Toggle("自动跳过引擎暂不支持的规则", isOn: $onlySupported)
                        .tint(AppPalette.celadon)
                        .disabled(isImporting)
                } footer: {
                    Text("保留原有启用/禁用设置；开启智能过滤可避免不兼容的重脚本/WebView 规则拖慢搜索。")
                }
                .listRowBackground(AppPalette.cardBackground)

                Section("2026 活跃开源书源仓库 (一键导入)") {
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
                    .disabled(isImporting || storage.bundledSourceCount == 0)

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
                        .disabled(isImporting)
                    }
                }
                .listRowBackground(AppPalette.cardBackground)
                
                if !statusMessage.isEmpty {
                    Section("导入结果") {
                        Text(statusMessage)
                            .font(.subheadline)
                            .foregroundColor(isError ? AppPalette.vermilion : AppPalette.celadon)
                    }
                    .listRowBackground(AppPalette.cardBackground)
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppAmbientBackdrop())
            .navigationTitle("导入书源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") {
                        importTask?.cancel()
                        dismiss()
                    }
                }
            }
            .onDisappear {
                importTask?.cancel()
                importTask = nil
                isImporting = false
            }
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
        guard !cleanUrl.isEmpty, !isImporting else { return }
        let shouldUpdate = updateExisting
        let filterSupported = onlySupported
        
        isImporting = true
        statusMessage = "正在拉取远程书源数据..."
        isError = false
        
        importTask?.cancel()
        importTask = Task {
            do {
                let (jsonText, _) = try await NetworkManager.shared.fetchString(from: cleanUrl)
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
            } catch {
                self.isImporting = false
                self.isError = true
                self.statusMessage = "导入失败：\(error.localizedDescription)"
            }
        }
    }
}
