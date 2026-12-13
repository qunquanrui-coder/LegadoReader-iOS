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
    @State private var importTask: Task<Void, Never>? = nil
    
    private let externalCatalogURL = "https://fastly.jsdelivr.net/gh/shidahuilang/shuyuan-bak@main/good.json"
    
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
                } footer: {
                    Text("保留原有启用/禁用设置。导入只保存规则，不代表书源已通过联网验证。")
                }
                .listRowBackground(AppPalette.cardBackground)
                Section("书源仓库 (点击一键导入)") {
                    Button {
                        let added = storage.loadDefaultSources()
                        isError = false
                        statusMessage = "已补充 \(added) 个内置书源。当前共保存 \(storage.bookSources.count) 个书源。"
                    } label: {
                        presetLabel("云卷内置精选书源（\(storage.bundledSourceCount) 个）",
                                    description: "无需下载，补齐缺失的内置规则",
                                    icon: "plus.circle.fill")
                    }
                    .disabled(isImporting || storage.bundledSourceCount == 0)

                    Button {
                        inputUrl = externalCatalogURL
                        performImport(urlStr: externalCatalogURL)
                    } label: {
                        presetLabel("全网 3000+ 综合书源合集",
                                    description: "数量较多，部分规则暂不支持；导入后可测试搜索",
                                    icon: "arrow.down.circle.fill")
                    }
                    .disabled(isImporting)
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
    
    private func presetLabel(_ title: String, description: String, icon: String) -> some View {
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
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(AppPalette.inkAccent)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 14.5, weight: .bold, design: .serif))
                    .foregroundColor(.primary)
                Text(description)
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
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
        
        isImporting = true
        statusMessage = "正在拉取远程书源数据..."
        isError = false
        
        importTask?.cancel()
        importTask = Task {
            do {
                let (jsonText, _) = try await NetworkManager.shared.fetchString(from: cleanUrl)
                try Task.checkCancellation()
                let report = try storage.importSourcesFromJSON(jsonString: jsonText, updateExisting: shouldUpdate)
                let unsupported = storage.bookSources.filter { SourceSearchPolicy.unsupportedReason($0) != nil }.count
                self.isImporting = false
                self.isError = false
                self.statusMessage = "导入完成：新增 \(report.added)，更新 \(report.updated)，跳过 \(report.skipped)。共保存 \(storage.bookSources.count) 个书源，其中 \(unsupported) 个缺少搜索规则或暂不支持。实际可用性需联网测试。"
            } catch is CancellationError {
                self.isImporting = false
            } catch {
                self.isImporting = false
                self.isError = true
                self.statusMessage = "导入失败: \(error.localizedDescription)"
            }
        }
    }
}
