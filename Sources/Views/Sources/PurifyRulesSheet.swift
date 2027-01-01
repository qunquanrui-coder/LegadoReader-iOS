import SwiftUI

@MainActor
public struct PurifyRulesSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var engine = PurifyRuleEngine.shared

    @State private var importURL = ""
    @State private var isImporting = false
    @State private var statusMessage = ""
    @State private var isError = false
    @State private var importTask: Task<Void, Never>? = nil

    @State private var newName = ""
    @State private var newPattern = ""
    @State private var newReplacement = ""
    @State private var newIsRegex = true
    @State private var showResetConfirmation = false

    private let wuyunMirrorURL = "https://legado.aoaostar.com/sources/3f067eb2.json"

    public init() {}

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle(isOn: $engine.isGlobalPurifyEnabled) {
                        Text("启用全局正文净化")
                            .font(AppTypography.bookTitle(size: 15, relativeTo: .headline))
                            .foregroundColor(AppPalette.primaryInk)
                    }
                    .tint(AppPalette.solidAccentFill)
                } footer: {
                    Text("自动剔除常见网站水印、防盗提示、零宽字符与广告行；自动拦截 @js:/<js> 脚本型替换规则，内置防误删与防膨胀双熔断。")
                }
                .listRowBackground(AppPalette.solidCardBackground)

                Section("网络导入净化规则 (Legado JSON)") {
                    TextField("粘贴 http(s):// 开头的净化规则 JSON 链接", text: $importURL)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)

                    Button {
                        performImport(urlStr: importURL)
                    } label: {
                        if isImporting {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("正在拉取并校验规则...")
                            }
                        } else {
                            Text("立即导入净化规则")
                                .fontWeight(.semibold)
                                .foregroundColor(AppPalette.inkAccent)
                        }
                    }
                    .disabled(importURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isImporting)

                    Button {
                        importURL = wuyunMirrorURL
                        performImport(urlStr: wuyunMirrorURL)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "sparkles")
                                .foregroundColor(AppPalette.celadon)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("一键导入「乌云净化」规则（aoaostar 镜像）")
                                    .font(.system(size: 13.5, weight: .semibold, design: .serif))
                                    .foregroundColor(.primary)
                                Text("精选社区主流防盗/水印净化规则，自动跳过脚本型（@js:）与危险正则")
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                        }
                        .padding(.vertical, 2)
                    }
                    .disabled(isImporting)
                }
                .listRowBackground(AppPalette.solidCardBackground)

                if !statusMessage.isEmpty {
                    Section("操作状态") {
                        Text(statusMessage)
                            .font(.subheadline)
                            .foregroundColor(isError ? AppPalette.vermilion : AppPalette.celadon)
                    }
                    .listRowBackground(AppPalette.solidCardBackground)
                }

                Section("快速新增自定义规则") {
                    TextField("规则名称（如：去除站点小广告）", text: $newName)
                    TextField("匹配文本或正则表达式", text: $newPattern)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                    TextField("替换为（留空表示删除）", text: $newReplacement)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                    Toggle("使用正则表达式", isOn: $newIsRegex)
                        .tint(AppPalette.inkAccent)
                    Button("添加到净化列表") {
                        let ok = engine.addCustomRule(
                            name: newName,
                            pattern: newPattern,
                            replacement: newReplacement,
                            isRegex: newIsRegex
                        )
                        if ok {
                            newName = ""
                            newPattern = ""
                            newReplacement = ""
                            isError = false
                            statusMessage = "已添加自定义净化规则。"
                        } else {
                            isError = true
                            statusMessage = "规则语法无效、包含 @js:/<js> 脚本或存在正则回溯风险，未添加。"
                        }
                    }
                    .fontWeight(.semibold)
                    .foregroundColor(AppPalette.inkAccent)
                    .disabled(newPattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .listRowBackground(AppPalette.solidCardBackground)

                Section("已保存规则（启用 \(engine.rules.filter(\.isEnabled).count) / \(engine.rules.count)）") {
                    ForEach(engine.rules) { rule in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(rule.name)
                                        .font(.system(size: 14, weight: .semibold, design: .serif))
                                        .lineLimit(1)
                                    Text(rule.group)
                                        .font(.system(size: 9.5, weight: .medium))
                                        .lineLimit(1)
                                        .fixedSize(horizontal: true, vertical: false)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1.5)
                                        .background(AppPalette.inkAccent.opacity(0.11))
                                        .foregroundColor(AppPalette.inkAccent)
                                        .clipShape(Capsule())
                                    if !engine.isSafeRuleCached(rule) {
                                        Text("因性能风险停用")
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .lineLimit(1)
                                            .fixedSize(horizontal: true, vertical: false)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(AppPalette.vermilion.opacity(0.14))
                                            .foregroundColor(AppPalette.vermilion)
                                            .clipShape(Capsule())
                                    }
                                }
                                Text(rule.pattern)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { rule.isEnabled },
                                set: { _ in engine.toggleRule(id: rule.id) }
                            ))
                            .labelsHidden()
                            .tint(AppPalette.celadon)
                        }
                        .padding(.vertical, 2)
                    }
                    .onDelete { offsets in
                        let ids = offsets.compactMap { engine.rules.indices.contains($0) ? engine.rules[$0].id : nil }
                        ids.forEach { engine.deleteRule(id: $0) }
                    }
                }
                .listRowBackground(AppPalette.solidCardBackground)

                Section {
                    Button {
                        StorageManager.shared.clearAllChapterCache()
                        isError = false
                        statusMessage = "已清理章节缓存，重新打开章节即可按当前净化规则重新加载。"
                    } label: {
                        Label("清理章节缓存（使新规则立即生效）", systemImage: "trash")
                            .foregroundColor(AppPalette.inkAccent)
                    }
                    Button("恢复默认内置净化规则", role: .destructive) {
                        showResetConfirmation = true
                    }
                } footer: {
                    Text("净化规则在抓取章节时生效；修改或恢复规则后，清理章节缓存可让已读章节按新规则重新净化。")
                }
                .listRowBackground(AppPalette.solidCardBackground)
            }
            .scrollContentBackground(.hidden)
            .background(AppPalette.canvasBackground.ignoresSafeArea())
            .navigationTitle("正文净化规则")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(AppPalette.canvasBackground, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") {
                        importTask?.cancel()
                        dismiss()
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(AppPalette.inkAccent)
                }
            }
            .onDisappear {
                importTask?.cancel()
                importTask = nil
                isImporting = false
            }
            .alert("确认恢复默认净化规则？", isPresented: $showResetConfirmation) {
                Button("确认恢复", role: .destructive) {
                    engine.resetToBuiltIn()
                    isError = false
                    statusMessage = "已恢复默认 \(PurifyRuleEngine.builtInRules.count) 条内置净化规则；如已读章节仍有旧内容，请点上方「清理章节缓存」。"
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将移除自定义和导入的净化规则，并恢复默认 \(PurifyRuleEngine.builtInRules.count) 条内置规则。")
            }
        }
    }

    private func performImport(urlStr: String) {
        let clean = urlStr.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !isImporting else { return }
        isImporting = true
        isError = false
        statusMessage = "正在拉取远程净化规则..."
        importTask?.cancel()
        importTask = Task {
            do {
                let (jsonText, _) = try await NetworkManager.shared.fetchString(
                    from: clean,
                    disallowHTTPSDowngrade: true
                )
                try Task.checkCancellation()
                let report = try engine.importRulesFromJSON(jsonText)
                self.isImporting = false
                self.isError = false
                self.statusMessage = "导入完成：新增 \(report.added) 条，更新 \(report.updated) 条，跳过不兼容脚本/无效规则 \(report.skipped) 条。"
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
}
