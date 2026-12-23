import SwiftUI

public enum SourceFilterCategory: String, CaseIterable, Identifiable {
    case all = "全部"
    case enabled = "已启用"
    case apiFast = "API极速"
    case curatedNew = "精选主力"
    case fastVerified = "测速通过"
    
    public var id: String { rawValue }
}

private struct InspectingSourceItem: Identifiable {
    let id: String
}

private struct ExportedSourceFileItem: Identifiable {
    let id = UUID()
    let url: URL
}

@MainActor
public struct SourceManagerView: View {
    @ObservedObject var storage = StorageManager.shared
    @State private var showingImportSheet = false
    @State private var showingPurifySheet = false
    @State private var showingCleanupSheet = false
    @State private var inspectingSource: InspectingSourceItem? = nil
    @State private var exportedSourceFile: ExportedSourceFileItem? = nil
    @State private var searchSourceText = ""
    @State private var selectedFilter: SourceFilterCategory = .all
    @State private var isTestingSpeed = false
    @State private var speedTestStatus = ""
    @State private var speedTestFraction: Double = 0
    @State private var validationTask: Task<Void, Never>?
    @State private var validationID = UUID()
    @State private var showResetConfirmation = false
    
    private func isJSONAPISource(_ source: BookSource) -> Bool {
        guard let list = source.ruleSearch?.bookList else { return false }
        return LegadoJSONPath.isJSONRule(list)
    }

    private func isCuratedNew(_ source: BookSource) -> Bool {
        guard let tag = source.displayGroupTag else { return false }
        return tag == "API极速" || tag == "精选主力" || tag == "新增精选"
    }
    
    private var filteredSources: [BookSource] {
        let base: [BookSource]
        switch selectedFilter {
        case .all:
            base = storage.bookSources
        case .enabled:
            base = storage.bookSources.filter { $0.enabled ?? true }
        case .apiFast:
            base = storage.bookSources.filter { isJSONAPISource($0) }
        case .curatedNew:
            base = storage.bookSources.filter { isCuratedNew($0) }
        case .fastVerified:
            base = storage.bookSources.filter { ($0.respondTime ?? 99999) < 90000 }
        }
        let query = searchSourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return base }
        return base.filter {
            $0.bookSourceName.localizedCaseInsensitiveContains(query) ||
            $0.bookSourceUrl.localizedCaseInsensitiveContains(query) ||
            ($0.displayGroupTag?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }
    
    public init() {}
    
    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Compact Apple Frosted-Glass Summary & Action Strip
                VStack(spacing: 8) {
                    let stats = storage.bookSources.reduce(into: (enabled: 0, compat: 0, api: 0, verified: 0)) { acc, src in
                        if src.enabled ?? true { acc.enabled += 1 }
                        if SourceSearchPolicy.unsupportedReason(src) == nil { acc.compat += 1 }
                        if isJSONAPISource(src) { acc.api += 1 }
                        if (src.respondTime ?? 99999) < 90000 { acc.verified += 1 }
                    }

                    let summaryLine: String = {
                        var parts = ["\(stats.enabled)/\(storage.bookSources.count) 启用", "可搜 \(stats.compat)"]
                        if stats.api > 0 { parts.append("API \(stats.api)") }
                        if stats.verified > 0 { parts.append("验活 \(stats.verified)") }
                        return parts.joined(separator: " · ")
                    }()

                    HStack(spacing: 8) {
                        Text(summaryLine)
                            .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                            .foregroundColor(.primary.opacity(0.85))
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)

                        Spacer(minLength: 4)

                        Menu {
                            Button {
                                Haptics.light()
                                cancelValidation()
                                let added = storage.loadDefaultSources()
                                speedTestStatus = added > 0
                                    ? "已补充 \(added) 个缺失的内置精选书源"
                                    : "内置 \(storage.bundledSourceCount) 个精选书源已齐全，保留自定义设置"
                            } label: {
                                Label("补充内置源", systemImage: "plus.circle")
                            }
                            Button {
                                Haptics.medium()
                                runSpeedTestAndOptimize()
                            } label: {
                                Label("仅快速测搜并排序", systemImage: "hare")
                            }
                            .disabled(isTestingSpeed)
                            Button {
                                showingPurifySheet = true
                            } label: {
                                Label("正文净化规则…", systemImage: "sparkles")
                            }
                            Divider()
                            Button {
                                if let url = storage.exportBookSourcesFileURL(enabledOnly: true) {
                                    exportedSourceFile = ExportedSourceFileItem(url: url)
                                } else {
                                    speedTestStatus = "导出书源失败"
                                }
                            } label: {
                                Label("导出已启用书源 JSON…", systemImage: "square.and.arrow.up")
                            }
                            Button {
                                Haptics.light()
                                SourceHealthTracker.shared.reset()
                                speedTestStatus = "已重置书源搜索健康度统计"
                            } label: {
                                Label("重置健康度排序记录", systemImage: "arrow.counterclockwise")
                            }
                            Divider()
                            Button("完整重置书源…", role: .destructive) {
                                Haptics.warning()
                                showResetConfirmation = true
                            }
                            if storage.hasSourceResetSnapshot {
                                Button("撤销上次整理/重置") {
                                    Haptics.medium()
                                    cancelValidation()
                                    do {
                                        let count = try storage.restoreSourcesFromLastResetSnapshot()
                                        speedTestStatus = "已恢复快照中的 \(count) 个书源"
                                    } catch { speedTestStatus = "恢复失败：\(error.localizedDescription)" }
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.system(size: 16.5, weight: .medium))
                                .foregroundColor(AppPalette.inkAccent)
                                .frame(minWidth: 34, minHeight: 34)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("书源管理与恢复")
                    }

                    HStack(spacing: 8) {
                        Button {
                            Haptics.medium()
                            if isTestingSpeed { cancelValidation() } else { runDeepValidationAndOptimize() }
                        } label: {
                            HStack(spacing: 5) {
                                if isTestingSpeed {
                                    ProgressView()
                                        .tint(.white)
                                        .scaleEffect(0.62)
                                        .frame(width: 12, height: 12)
                                } else {
                                    Image(systemName: "bolt.fill")
                                        .font(.system(size: 11, weight: .bold))
                                        .frame(width: 12, height: 12)
                                }
                                Text(isTestingSpeed ? "停止检测" : "三段验活排序")
                                    .lineLimit(1)
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .background(OrientalGildedButtonSurface(isCapsule: true))
                            .foregroundColor(.white)
                        }
                        .buttonStyle(OrientalTactilePressStyle())

                        Button {
                            Haptics.light()
                            cancelValidation()
                            showingCleanupSheet = true
                        } label: {
                            Text("一键整理")
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 14)
                                .frame(minHeight: 34)
                                .background(OrientalPaperButtonSurface(isCapsule: true))
                                .foregroundColor(AppPalette.inkAccent)
                        }
                        .buttonStyle(OrientalTactilePressStyle())
                    }

                    if isTestingSpeed || !speedTestStatus.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(speedTestStatus)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(isTestingSpeed ? AppPalette.inkAccent : .primary.opacity(0.68))
                                .lineLimit(2)

                            if isTestingSpeed {
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule()
                                            .fill(Color.primary.opacity(0.08))
                                            .frame(height: 3.5)
                                        Capsule()
                                            .fill(AppPalette.primaryGradient)
                                            .frame(width: max(12, geo.size.width * min(1.0, speedTestFraction)), height: 3.5)
                                    }
                                }
                                .frame(height: 3.5)
                            }
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .appleGlassCard(cornerRadius: 16)
                .padding(.horizontal, 16)
                .padding(.top, 6)
                
                // Search Bar & Category Filter Pills
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundColor(AppPalette.inkAccent)
                            .font(.system(size: 14, weight: .semibold))
                        TextField("搜索书源名称、域名或分组...", text: $searchSourceText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 14))
                        if !searchSourceText.isEmpty {
                            Button {
                                searchSourceText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 9)
                    .appleGlassCard(cornerRadius: 12, showShadow: false)
                    
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(SourceFilterCategory.allCases) { filter in
                                let active = (selectedFilter == filter)
                                Button {
                                    Haptics.light()
                                    withAnimation(.easeInOut(duration: 0.18)) {
                                        selectedFilter = filter
                                    }
                                } label: {
                                    Text(filter.rawValue)
                                        .font(.system(size: 12, weight: .semibold))
                                        .lineLimit(1)
                                        .fixedSize(horizontal: true, vertical: false)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 5.5)
                                        .background(
                                            Group {
                                                if active {
                                                    OrientalGildedButtonSurface(isCapsule: true)
                                                } else {
                                                    OrientalPaperButtonSurface(isCapsule: true)
                                                }
                                            }
                                        )
                                        .foregroundColor(active ? .white : .primary.opacity(0.72))
                                }
                                .buttonStyle(OrientalTactilePressStyle())
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                
                // Source List
                List {
                    ForEach(filteredSources) { source in
                        HStack(spacing: 12) {
                            Circle()
                                .fill((source.enabled ?? true) ? AppPalette.celadon : Color.gray.opacity(0.4))
                                .frame(width: 8, height: 8)
                            
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(source.bookSourceName)
                                        .font(.system(size: 15, weight: .bold, design: .serif))
                                        .lineLimit(1)
                                    
                                    if isJSONAPISource(source) {
                                        Text("API")
                                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                                            .lineLimit(1)
                                            .fixedSize(horizontal: true, vertical: false)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(AppPalette.celadon.opacity(0.16))
                                            .foregroundColor(AppPalette.celadon)
                                            .clipShape(Capsule())
                                    } else if isCuratedNew(source) {
                                        Text(source.displayGroupTag ?? "精选主力")
                                            .font(.system(size: 10, weight: .bold))
                                            .lineLimit(1)
                                            .fixedSize(horizontal: true, vertical: false)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(AppPalette.gildedAmber.opacity(0.16))
                                            .foregroundColor(AppPalette.gildedAmber)
                                            .clipShape(Capsule())
                                    } else if let group = source.displayGroupTag {
                                        Text(group)
                                            .font(.system(size: 10, weight: .medium))
                                            .lineLimit(1)
                                            .fixedSize(horizontal: true, vertical: false)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(AppPalette.inkAccent.opacity(0.14))
                                            .foregroundColor(AppPalette.inkAccent)
                                            .clipShape(Capsule())
                                    }
                                    
                                    let healthRecord = SourceHealthTracker.shared.record(for: source.bookSourceUrl)
                                    let activeFailedStageLabel = (healthRecord?.consecutiveFailures ?? 0) > 0
                                        ? healthRecord?.lastProbeFailure.flatMap { SourceProbeStage(rawValue: $0)?.failureLabel }
                                        : nil
                                    if let ms = source.respondTime {
                                        speedBadge(ms: ms, failedLabel: activeFailedStageLabel)
                                    } else if let health = healthRecord, health.averageLatencyMs > 0 || activeFailedStageLabel != nil {
                                        let effectiveMs = (health.consecutiveFailures >= 2 || activeFailedStageLabel != nil) ? 99999 : health.averageLatencyMs
                                        speedBadge(ms: effectiveMs, failedLabel: activeFailedStageLabel)
                                    }
                                }
                                
                                HStack(spacing: 6) {
                                    Text(source.hostDisplayName)
                                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                        .foregroundColor(.primary.opacity(0.62))
                                        .lineLimit(1)
                                    
                                    if SourceSearchPolicy.unsupportedReason(source) != nil {
                                        Text("脚本受限")
                                            .font(.system(size: 10, weight: .semibold))
                                            .lineLimit(1)
                                            .fixedSize(horizontal: true, vertical: false)
                                            .foregroundColor(AppPalette.gildedAmber)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                inspectingSource = InspectingSourceItem(id: source.bookSourceUrl)
                            }
                            
                            Toggle("", isOn: Binding(
                                get: { source.enabled ?? true },
                                set: { newValue in
                                    Haptics.light()
                                    if let idx = storage.bookSources.firstIndex(where: { $0.bookSourceUrl == source.bookSourceUrl }) {
                                        storage.bookSources[idx].enabled = newValue
                                        storage.saveBookSources()
                                    }
                                }
                            ))
                            .labelsHidden()
                            .tint(AppPalette.inkAccent)
                        }
                        .padding(.vertical, 3)
                        .listRowBackground(AppleGlassRowBackground())
                    }
                    .onDelete(perform: deleteSource)
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
            }
            .background(AppAmbientBackdrop())
            .navigationTitle("书源 · 藏经")
            .toolbarBackground(AppPalette.canvasBackground, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        Haptics.light()
                        showingPurifySheet = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "sparkles")
                            Text("净化")
                        }
                        .font(.system(size: 12.5, weight: .semibold))
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5.5)
                        .foregroundColor(AppPalette.celadon)
                        .appleToolbarGlass(in: Capsule())
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Haptics.light()
                        showingImportSheet = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus.circle.fill")
                            Text("导入")
                        }
                        .font(.system(size: 12.5, weight: .semibold))
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5.5)
                        .foregroundColor(AppPalette.inkAccent)
                        .appleToolbarGlass(in: Capsule())
                    }
                }
            }
            .onDisappear { cancelValidation() }
            .alert("完整重置全部书源？", isPresented: $showResetConfirmation) {
                Button("重置并保存恢复快照", role: .destructive) {
                    cancelValidation()
                    do {
                        _ = try storage.resetSourcesToDefaults()
                        speedTestStatus = "已完整重置；可在菜单中撤销上次重置"
                    } catch { speedTestStatus = "重置未完成：\(error.localizedDescription)" }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("这会替换所有已导入和自定义规则。重置前会先保存恢复快照；只想补回内置源，请使用“补充内置源”。")
            }
            .sheet(isPresented: $showingImportSheet) {
                ImportSourceSheet()
            }
            .sheet(isPresented: $showingPurifySheet) {
                PurifyRulesSheet()
            }
            .sheet(item: $inspectingSource) { item in
                SourceDetailSheet(sourceURL: item.id)
            }
            .sheet(isPresented: $showingCleanupSheet) {
                SourceCleanupSheet { summary in
                    speedTestStatus = summary
                }
            }
            .sheet(item: $exportedSourceFile) { item in
                SourceExportShareSheet(url: item.url)
            }
        }
    }
    
    @ViewBuilder
    private func speedBadge(ms: Int, failedLabel: String? = nil) -> some View {
        if ms >= 90000 {
            Text(failedLabel ?? "未验证")
                .font(.system(size: 10, weight: .bold))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 6.5)
                .padding(.vertical, 2)
                .background(AppPalette.vermilion.opacity(0.14))
                .foregroundColor(AppPalette.vermilion)
                .clipShape(Capsule())
        } else if ms < 600 {
            Text("\(ms)ms 极速")
                .font(.system(size: 10, weight: .bold))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 6.5)
                .padding(.vertical, 2)
                .background(AppPalette.celadon.opacity(0.14))
                .foregroundColor(AppPalette.celadon)
                .clipShape(Capsule())
        } else if ms < 1800 {
            Text("\(ms)ms 良好")
                .font(.system(size: 10, weight: .bold))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 6.5)
                .padding(.vertical, 2)
                .background(AppPalette.gildedAmber.opacity(0.15))
                .foregroundColor(AppPalette.gildedAmber)
                .clipShape(Capsule())
        } else {
            Text("\(ms)ms 较慢")
                .font(.system(size: 10, weight: .medium))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 6.5)
                .padding(.vertical, 2)
                .background(Color.secondary.opacity(0.15))
                .foregroundColor(.primary.opacity(0.68))
                .clipShape(Capsule())
        }
    }
    
    private func cancelValidation() {
        validationID = UUID()
        validationTask?.cancel()
        validationTask = nil
        if isTestingSpeed { speedTestStatus = "测试已停止，保留原有设置" }
        isTestingSpeed = false
    }

    private func runDeepValidationAndOptimize() {
        let sources = storage.bookSources
        guard !sources.isEmpty else { return }
        cancelValidation()
        let id = UUID()
        validationID = id
        isTestingSpeed = true
        speedTestFraction = 0.04
        speedTestStatus = "正在执行三段验活（搜索 → 目录 → 正文）..."
        validationTask = Task {
            do {
                let probeResults = try await SourceDeepValidation.validate(sources: sources, concurrency: 6) { done, total in
                    guard validationID == id else { return }
                    speedTestFraction = Double(done) / Double(max(1, total))
                    speedTestStatus = "三段验活 \(done)/\(total)（搜索→目录→正文）；可随时停止"
                }
                try Task.checkCancellation()
                guard validationID == id else { return }
                SourceHealthTracker.shared.recordProbes(probeResults)
                let timed = SourceDeepValidation.timedSources(from: probeResults, original: sources)
                storage.bookSources = SourceValidationPolicy.applying(timed, original: sources, to: storage.bookSources)
                storage.saveBookSources()
                var passed = 0, searchFail = 0, tocFail = 0, contentFail = 0
                for item in probeResults {
                    switch item.failedStage {
                    case nil: passed += 1
                    case .search: searchFail += 1
                    case .toc: tocFail += 1
                    case .content: contentFail += 1
                    }
                }
                isTestingSpeed = false
                speedTestStatus = "三段验活完成：通过 \(passed) 源 · 搜/目/正失败 \(searchFail)/\(tocFail)/\(contentFail)，可在「一键整理」停用失效源。"
            } catch {
                guard validationID == id else { return }
                isTestingSpeed = false
                speedTestStatus = "三段验活已停止，保留原有设置"
            }
        }
    }

    private func runSpeedTestAndOptimize() {
        let sources = storage.bookSources
        guard !sources.isEmpty else { return }
        cancelValidation()
        let id = UUID()
        validationID = id
        isTestingSpeed = true
        speedTestFraction = 0.04
        speedTestStatus = "正在测试实际搜索结果..."
        validationTask = Task {
            do {
                let tested = try await SourceValidationPolicy.validate(sources: sources) { done, total in
                    guard validationID == id else { return }
                    speedTestFraction = Double(done) / Double(max(1, total))
                    speedTestStatus = "已检查 \(done)/\(total) 个书源；可随时停止"
                }
                try Task.checkCancellation()
                guard validationID == id else { return }
                let quickProbes: [SourceDeepProbeResult] = tested.compactMap { item in
                    guard (item.enabled ?? true), let ms = item.respondTime else { return nil }
                    return SourceDeepProbeResult(
                        sourceURL: item.bookSourceUrl,
                        failedStage: ms < 90000 ? nil : .search,
                        elapsedMs: ms < 90000 ? ms : 1
                    )
                }
                SourceHealthTracker.shared.recordProbes(quickProbes)
                storage.bookSources = SourceValidationPolicy.applying(tested, original: sources, to: storage.bookSources)
                storage.saveBookSources()
                let passed = tested.filter { ($0.enabled ?? true) && ($0.respondTime ?? 99999) < 90000 }.count
                isTestingSpeed = false
                speedTestStatus = "测试完成：\(passed) 个源返回搜索结果。未通过不代表永久失效，启用设置保持不变。"
            } catch {
                guard validationID == id else { return }
                isTestingSpeed = false
                speedTestStatus = "测试已停止，保留原有设置"
            }
        }
    }

    private func deleteSource(at offsets: IndexSet) {
        let snapshot = filteredSources
        let urls = Set(offsets.compactMap { snapshot.indices.contains($0) ? snapshot[$0].bookSourceUrl : nil })
        guard !urls.isEmpty else { return }
        storage.bookSources.removeAll { urls.contains($0.bookSourceUrl) }
        storage.saveBookSources()
    }
}
