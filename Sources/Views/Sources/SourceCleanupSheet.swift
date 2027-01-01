import SwiftUI
import UIKit

@MainActor
public struct SourceCleanupSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var storage = StorageManager.shared

    let onCompleted: (String) -> Void

    @State private var removeUnsupported = true
    @State private var disableFailing = true
    @State private var mergeDuplicates = true
    @State private var failureThreshold = SourceLibraryCleanup.defaultFailureThreshold
    @State private var errorMessage: String? = nil
    @State private var plan = SourceCleanupPlan()
    @State private var isCalculatingPlan = true

    public init(onCompleted: @escaping (String) -> Void) {
        self.onCompleted = onCompleted
    }

    private var planTaskKey: String {
        "\(storage.bookSources.count)-\(storage.bookshelf.count)-\(failureThreshold)"
    }

    private var selectedOptions: SourceCleanupOptions {
        var opts: SourceCleanupOptions = []
        if removeUnsupported { opts.insert(.removeUnsupported) }
        if disableFailing { opts.insert(.disableFailing) }
        if mergeDuplicates { opts.insert(.mergeDuplicates) }
        return opts
    }

    private func selectedActionCount(for currentPlan: SourceCleanupPlan) -> Int {
        var count = 0
        if removeUnsupported { count += currentPlan.unsupportedURLs.count }
        if disableFailing { count += currentPlan.failingURLs.count }
        if mergeDuplicates { count += currentPlan.duplicateURLs.count }
        return count
    }

    public var body: some View {
        let currentPlan = plan
        let actionCount = selectedActionCount(for: currentPlan)
        let isActionDisabled = isCalculatingPlan || actionCount == 0 || selectedOptions.isEmpty
        NavigationStack {
            Form {
                Section {
                    Toggle(isOn: $removeUnsupported) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text("删除引擎不支持的书源")
                                    .font(.system(size: 14, weight: .semibold))
                                countPill(currentPlan.unsupportedURLs.count, color: AppPalette.vermilion)
                            }
                            Text("清理重脚本 / WebView / XPath 等无法在原生引擎中运行的规则")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .tint(AppPalette.inkAccent)

                    Toggle(isOn: $disableFailing) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text("停用连续失败或未验活通过的源")
                                    .font(.system(size: 14, weight: .semibold))
                                countPill(currentPlan.failingURLs.count, color: AppPalette.gildedAmber)
                            }
                            Text("仅关闭启用开关不删除，后续可随时在列表中重新打开")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .tint(AppPalette.inkAccent)

                    Toggle(isOn: $mergeDuplicates) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text("合并同站点重复书源")
                                    .font(.system(size: 14, weight: .semibold))
                                countPill(currentPlan.duplicateURLs.count, color: AppPalette.celadon)
                            }
                            Text("自动忽略 http/https、www. 与末尾斜杠差异，优先保留更健康或已启用的源")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .tint(AppPalette.inkAccent)

                    Stepper(value: $failureThreshold, in: 2...8) {
                        HStack {
                            Text("连续失败停用阈值")
                                .font(.system(size: 13.5))
                            Spacer()
                            Text("≥ \(failureThreshold) 次")
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .foregroundColor(AppPalette.inkAccent)
                        }
                    }
                } header: {
                    Text("整理项预览")
                } footer: {
                    Text("书架中正在阅读的书籍所属书源已自动受保护，不会被误删；整理前会自动保存恢复快照，可随时在「···」菜单中撤销。")
                }
                .listRowBackground(AppPalette.solidCardBackground)

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundColor(AppPalette.vermilion)
                    }
                    .listRowBackground(AppPalette.solidCardBackground)
                }

                Section {
                    Button {
                        applyCleanup(currentPlan)
                    } label: {
                        HStack(spacing: 6) {
                            if isCalculatingPlan {
                                ProgressView().tint(.white).scaleEffect(0.8)
                            } else {
                                Image(systemName: "wand.and.stars")
                            }
                            Text(isCalculatingPlan ? "正在分析书源库…" : (actionCount > 0 ? "立即整理（处理 \(actionCount) 项）" : "当前书源库已很整洁"))
                        }
                    }
                    .buttonStyle(.yunJuanPrimary(fillsWidth: true))
                    .disabled(isActionDisabled)
                    .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                }
                .listRowBackground(Color.clear)
            }
            .scrollContentBackground(.hidden)
            .background(AppPalette.canvasBackground.ignoresSafeArea())
            .navigationTitle("一键整理书源库")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(AppPalette.canvasBackground, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .task(id: planTaskKey) {
                isCalculatingPlan = true
                let sourcesSnapshot = storage.bookSources
                let protectedSnapshot = Set(storage.bookshelf.map(\.sourceUrl))
                let thresholdSnapshot = failureThreshold
                let computed = await Task.detached(priority: .userInitiated) {
                    SourceLibraryCleanup.plan(
                        for: sourcesSnapshot,
                        health: SourceHealthTracker.shared.allRecords(),
                        protectedURLs: protectedSnapshot,
                        failureThreshold: thresholdSnapshot
                    )
                }.value
                guard !Task.isCancelled else { return }
                plan = computed
                isCalculatingPlan = false
            }
        }
    }

    private func countPill(_ count: Int, color: Color) -> some View {
        Text("\(count) 源")
            .font(.system(size: 10, weight: .bold, design: .rounded))
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(color.opacity(count > 0 ? 0.14 : 0.08))
            .foregroundColor(count > 0 ? color : .secondary)
            .clipShape(Capsule())
    }

    private func applyCleanup(_ currentPlan: SourceCleanupPlan) {
        do {
            let outcome = try storage.applySourceCleanup(currentPlan, options: selectedOptions)
            let summary = "整理完成：清理 \(outcome.removed) 个无效/重复源，停用 \(outcome.disabled) 个异常源（可在菜单中撤销）。"
            onCompleted(summary)
            dismiss()
        } catch {
            errorMessage = "整理失败：\(error.localizedDescription)"
        }
    }
}

public struct SourceExportShareSheet: UIViewControllerRepresentable {
    let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    public func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
