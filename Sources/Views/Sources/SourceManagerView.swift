import SwiftUI

public enum SourceFilterCategory: String, CaseIterable, Identifiable {
    case all = "全部"
    case enabled = "已启用"
    case disabled = "已停用"
    case unchecked = "待检测"
    case unsuccessful = "未通过"
    case apiFast = "API极速"
    case curatedNew = "精选主力"
    case fastVerified = "测速通过"
    
    public var id: String { rawValue }

    func includes(_ source: BookSource) -> Bool {
        switch self {
        case .all: return true
        case .enabled: return source.enabled ?? true
        case .disabled: return source.enabled == false
        case .unchecked: return source.respondTime == nil
        case .unsuccessful: return (source.respondTime ?? 0) >= 90000
        case .fastVerified: return (source.respondTime ?? 99999) < 90000
        case .apiFast:
            guard let list = source.ruleSearch?.bookList else { return false }
            return LegadoJSONPath.isJSONRule(list)
        case .curatedNew:
            guard let tag = source.displayGroupTag else { return false }
            return ["API极速", "精选主力", "新增精选"].contains(tag)
        }
    }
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appGlassTheme) private var glassTheme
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
    @State private var statusDismissTask: Task<Void, Never>?
    @State private var showResetConfirmation = false
    @State private var sourceContainerWidth: CGFloat = 375
    @State private var topSafeAreaInset: CGFloat = 0
    @State private var trailingSafeAreaInset: CGFloat = 0
    
    private var filteredSources: [BookSource] {
        let base = storage.bookSources.filter { selectedFilter.includes($0) }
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
        let _ = glassTheme
        let matches = filteredSources
        let wide = sourceContainerWidth >= 560
        let hPad: CGFloat = wide ? 28 : 16
        let contentTrailingPad = hPad + trailingSafeAreaInset
        let stats = storage.bookSources.reduce(into: (enabled: 0, total: 0, verified: 0)) { acc, src in
            acc.total += 1
            if src.enabled ?? true { acc.enabled += 1 }
            if SourceFilterCategory.fastVerified.includes(src) { acc.verified += 1 }
        }

        NavigationStack {
            ZStack(alignment: .top) {
                AppPalette.canvasBackground.ignoresSafeArea()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(spacing: 10) {
                            Text("书源")
                                .font(AppTypography.displayTitle(size: wide ? 30 : 25, relativeTo: .largeTitle))
                                .foregroundColor(AppPalette.primaryInk)
                            Spacer(minLength: 8)
                            EditorialGlassPillButton(title: "净化", height: 38, accessibilityLabel: "正文净化规则") {
                                Haptics.light()
                                showingPurifySheet = true
                            }
                            EditorialGlassPillButton(title: "导入", glyph: .import, height: 38, accessibilityLabel: "导入书源") {
                                Haptics.light()
                                showingImportSheet = true
                            }
                        }
                        .padding(.top, topSafeAreaInset + 12)

                        // Scheme C Editorial Liquid Glass Stats & Actions Bar
                        VStack(alignment: .leading, spacing: 14) {
                            let validateAction = Button {
                                Haptics.medium()
                                if isTestingSpeed { cancelValidation() } else { runDeepValidationAndOptimize() }
                            } label: {
                                HStack(spacing: 6) {
                                    if isTestingSpeed {
                                        ProgressView().tint(.white).scaleEffect(0.72)
                                    }
                                    Text(isTestingSpeed ? "停止检测" : "检测并排序")
                                        .lineLimit(1)
                                }
                            }
                            .buttonStyle(.yunJuanPrimary)

                            let cleanupAction = EditorialGlassPillButton(title: "一键整理", height: 44, accessibilityLabel: "一键整理书源库") {
                                Haptics.light()
                                cancelValidation()
                                showingCleanupSheet = true
                            }

                            let moreMenu = Menu {
                                Button {
                                    Haptics.light()
                                    cancelValidation()
                                    let added = storage.loadDefaultSources()
                                    showTransientStatus(added > 0
                                        ? "已补充 \(added) 个缺失的内置精选书源"
                                        : "内置 \(storage.bundledSourceCount) 个精选书源已齐全，保留自定义设置")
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
                                        showTransientStatus("导出书源失败")
                                    }
                                } label: {
                                    Label("导出已启用书源 JSON…", systemImage: "square.and.arrow.up")
                                }
                                Button {
                                    Haptics.light()
                                    SourceHealthTracker.shared.reset()
                                    storage.clearSourceRespondTimes()
                                    showTransientStatus("已重置书源健康度与测速记录")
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
                                            showTransientStatus("已恢复快照中的 \(count) 个书源")
                                        } catch { showTransientStatus("恢复失败：\(error.localizedDescription)") }
                                    }
                                }
                            } label: {
                                AppIconView(.more, size: AppIconSize.toolbar)
                                    .foregroundColor(AppPalette.primaryInk)
                                    .frame(width: 44, height: 44)
                                    .appleFloatingGlass(in: Circle(), interactive: true)
                            }
                            .accessibilityLabel("书源管理与恢复")

                            let statRow = HStack(spacing: wide ? 32 : 22) {
                                sourceBigStat(value: "\(stats.enabled)", label: "已启用", highlight: true)
                                sourceBigStat(value: "\(stats.total)", label: "全部书源", highlight: false)
                                sourceBigStat(value: "\(stats.verified)", label: "测速通过", highlight: false)
                            }

                            if wide {
                                HStack(alignment: .center, spacing: 10) {
                                    statRow
                                    Spacer(minLength: 10)
                                    validateAction
                                    cleanupAction
                                    moreMenu
                                }
                            } else {
                                statRow
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 10) {
                                        validateAction
                                        cleanupAction
                                        moreMenu
                                    }
                                }
                            }

                            if isTestingSpeed || !speedTestStatus.isEmpty {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(speedTestStatus)
                                        .font(AppTypography.label(size: 12, bold: false, relativeTo: .caption))
                                        .foregroundColor(isTestingSpeed ? AppPalette.inkAccent : AppPalette.secondaryInk)
                                        .lineLimit(2)

                                    if isTestingSpeed {
                                        ProgressView(value: min(1, max(0, speedTestFraction)))
                                            .tint(AppPalette.celadon)
                                            .accessibilityLabel("书源检测进度")
                                    }
                                }
                            }
                        }
                        .padding(18)
                        .paperPanel(radius: 22)

                        // Search Input
                        HStack(spacing: 8) {
                            AppIconView(.search, size: 17)
                                .foregroundColor(AppPalette.secondaryInk)
                            TextField("搜索书源名称、域名或分组…", text: $searchSourceText)
                                .textFieldStyle(.plain)
                                .font(AppTypography.body(size: 14.5, relativeTo: .body))
                                .foregroundColor(AppPalette.primaryInk)
                            if !searchSourceText.isEmpty {
                                Button {
                                    searchSourceText = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundColor(AppPalette.secondaryInk)
                                        .frame(width: 44, height: 44)
                                        .contentShape(Rectangle())
                                }
                                .accessibilityLabel("清空筛选")
                            }
                        }
                        .padding(.horizontal, 16)
                        .frame(height: 44)
                        .paperPanel(radius: 22)

                        // Filter Pills
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(SourceFilterCategory.allCases) { filter in
                                    let active = (selectedFilter == filter)
                                    EditorialGlassPillButton(
                                        title: filter.rawValue,
                                        height: 36,
                                        isSelected: active,
                                        accessibilityLabel: filter.rawValue
                                    ) {
                                        Haptics.light()
                                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                                            selectedFilter = filter
                                        }
                                    }
                                    .accessibilityAddTraits(active ? .isSelected : [])
                                }
                            }
                        }

                        HStack {
                            Text("匹配 \(matches.count) 个书源")
                                .font(.footnote.monospacedDigit())
                                .foregroundColor(AppPalette.secondaryInk)
                            Spacer()
                            if selectedFilter != .all || !searchSourceText.isEmpty {
                                Button {
                                    selectedFilter = .all
                                    searchSourceText = ""
                                } label: {
                                    Text("清除筛选")
                                        .font(.footnote.weight(.medium))
                                        .frame(minHeight: 44)
                                        .contentShape(Rectangle())
                                }
                                .foregroundColor(AppPalette.inkAccent)
                            }
                        }
                        // Source Rows
                        if matches.isEmpty {
                            ImmersiveEmptyStateView(
                                glyph: .source,
                                title: "暂无匹配的书源",
                                subtitle: "清除筛选条件，或点右上角导入书源"
                            )
                        } else {
                            LazyVStack(spacing: 10) {
                                ForEach(matches) { source in
                                    sourceRowCard(source)
                                }
                            }
                        }
                    }
                    .padding(.leading, hPad)
                    .padding(.trailing, contentTrailingPad)
                    .padding(.bottom, 36)
                }
                .ignoresSafeArea(edges: [.top, .trailing])
            }
            .background(
                GeometryReader { geo in
                    Color.clear
                        .onAppear {
                            if geo.size.width > 0 { sourceContainerWidth = geo.size.width }
                            topSafeAreaInset = geo.safeAreaInsets.top
                            trailingSafeAreaInset = geo.safeAreaInsets.trailing
                        }
                        .onChange(of: geo.size.width) { newWidth in
                            if newWidth > 0 { sourceContainerWidth = newWidth }
                        }
                        .onChange(of: geo.safeAreaInsets.top) { newTop in
                            topSafeAreaInset = newTop
                        }
                        .onChange(of: geo.safeAreaInsets.trailing) { newTrailing in
                            trailingSafeAreaInset = newTrailing
                        }
                }
            )
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .onDisappear {
                statusDismissTask?.cancel()
                statusDismissTask = nil
                cancelValidation(silent: true)
            }
            .alert("完整重置全部书源？", isPresented: $showResetConfirmation) {
                Button("重置并保存恢复快照", role: .destructive) {
                    cancelValidation()
                    do {
                        _ = try storage.resetSourcesToDefaults()
                        showTransientStatus("已完整重置；可在菜单中撤销上次重置")
                    } catch { showTransientStatus("重置未完成：\(error.localizedDescription)") }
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
                    showTransientStatus(summary)
                }
            }
            .sheet(item: $exportedSourceFile) { item in
                SourceExportShareSheet(url: item.url)
            }
        }
    }

    private func sourceBigStat(value: String, label: String, highlight: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(AppTypography.displayTitle(size: 26, relativeTo: .title2))
                .foregroundColor(highlight ? AppPalette.inkAccent : AppPalette.primaryInk)
                .monospacedDigit()
            Text(label)
                .font(AppTypography.label(size: 12, bold: false, relativeTo: .caption))
                .foregroundColor(AppPalette.secondaryInk)
        }
    }

    private func sourceInitialChar(for name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "源" }
        return String(first)
    }

    private func sourceRowCard(_ source: BookSource) -> some View {
        let isEnabled = source.enabled ?? true
        let healthRecord = SourceHealthTracker.shared.record(for: source.bookSourceUrl)
        let activeFailedStageLabel = (healthRecord?.consecutiveFailures ?? 0) > 0
            ? healthRecord?.lastProbeFailure.flatMap { SourceProbeStage(rawValue: $0)?.failureLabel }
            : nil

        return HStack(spacing: 12) {
            // Left first-character tinted block + overlaid status dot (matches 04-书源 without losing dot info)
            ZStack(alignment: .bottomTrailing) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isEnabled ? AppPalette.subtleSurface : AppPalette.subtleSurface.opacity(0.55))
                    .frame(width: 38, height: 38)
                    .overlay(
                        Text(sourceInitialChar(for: source.bookSourceName))
                            .font(AppTypography.bookTitle(size: 15, relativeTo: .headline))
                            .foregroundColor(isEnabled ? AppPalette.inkAccent : AppPalette.secondaryInk)
                    )

                Circle()
                    .fill(isEnabled ? AppPalette.celadon : Color.gray.opacity(0.45))
                    .frame(width: 9, height: 9)
                    .overlay(Circle().stroke(AppPalette.solidCardBackground, lineWidth: 1.5))
                    .offset(x: 2, y: 2)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(source.bookSourceName)
                    .font(AppTypography.bookTitle(size: 15, relativeTo: .headline))
                    .foregroundColor(isEnabled ? AppPalette.primaryInk : AppPalette.secondaryInk)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    if SourceFilterCategory.apiFast.includes(source) {
                        sourceBadge("API", tint: AppPalette.celadon)
                    } else if let group = source.displayGroupTag {
                        sourceBadge(group, tint: AppPalette.secondaryInk)
                    }
                    if let ms = source.respondTime {
                        speedBadge(ms: ms, failedLabel: activeFailedStageLabel)
                            .layoutPriority(1)
                    } else if let health = healthRecord, health.averageLatencyMs > 0 {
                        Text("历史响应 \(health.averageLatencyMs) ms")
                            .font(.caption2.monospacedDigit())
                            .foregroundColor(AppPalette.secondaryInk)
                            .lineLimit(1)
                    }
                }

                HStack(spacing: 6) {
                    Text(source.hostDisplayName)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundColor(AppPalette.secondaryInk)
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
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
                inspectingSource = InspectingSourceItem(id: source.bookSourceUrl)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("查看书源详情")
            .accessibilityAction {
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
            .accessibilityLabel("启用书源\(source.bookSourceName)")
            .tint(AppPalette.solidAccentFill)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(AppPalette.solidCardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(AppPalette.solidCardBorder, lineWidth: 1)
        )
        .contextMenu {
            Button {
                inspectingSource = InspectingSourceItem(id: source.bookSourceUrl)
            } label: {
                Label("查看 / 编辑规则", systemImage: "slider.horizontal.3")
            }
            Button(role: .destructive) {
                storage.removeBookSource(url: source.bookSourceUrl)
                Haptics.medium()
            } label: {
                Label("删除此书源", systemImage: "trash")
            }
        }
    }

    private func showTransientStatus(_ message: String, durationSeconds: Double = 4.5) {
        statusDismissTask?.cancel()
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            speedTestStatus = message
        }
        statusDismissTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(durationSeconds * 1_000_000_000))
            guard !Task.isCancelled, !isTestingSpeed else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                if speedTestStatus == message {
                    speedTestStatus = ""
                }
            }
        }
    }
    
    private func sourceBadge(_ title: String, tint: Color) -> some View {
        Text(title)
            .font(.caption2.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .foregroundColor(AppPalette.primaryInk)
            .background(Capsule().fill(tint.opacity(0.15)))
    }

    @ViewBuilder
    private func speedBadge(ms: Int, failedLabel: String? = nil) -> some View {
        if ms >= 90000 {
            sourceBadge(failedLabel ?? "未通过", tint: AppPalette.vermilion)
        } else if ms < 600 {
            sourceBadge("\(ms) ms 极速", tint: AppPalette.celadon)
        } else if ms < 1800 {
            sourceBadge("\(ms) ms 良好", tint: AppPalette.gildedAmber)
        } else {
            sourceBadge("\(ms) ms 较慢", tint: AppPalette.secondaryInk)
        }
    }

    private func cancelValidation(silent: Bool = false) {
        validationID = UUID()
        validationTask?.cancel()
        validationTask = nil
        if isTestingSpeed && !silent { showTransientStatus("测试已停止，保留原有设置") }
        isTestingSpeed = false
    }

    private func runDeepValidationAndOptimize() {
        let sources = storage.bookSources
        guard !sources.isEmpty else { return }
        cancelValidation(silent: true)
        statusDismissTask?.cancel()
        let id = UUID()
        validationID = id
        isTestingSpeed = true
        speedTestFraction = 0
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
                let liveURLs = Set(storage.bookSources.map(\.bookSourceUrl))
                let liveProbes = probeResults.filter { liveURLs.contains($0.sourceURL) }
                SourceHealthTracker.shared.recordProbes(liveProbes)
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
                showTransientStatus("三段验活完成：通过 \(passed) 源 · 搜/目/正失败 \(searchFail)/\(tocFail)/\(contentFail)，可在「一键整理」停用失效源。", durationSeconds: 6.0)
            } catch {
                guard validationID == id else { return }
                isTestingSpeed = false
                showTransientStatus("三段验活已停止，保留原有设置")
            }
        }
    }

    private func runSpeedTestAndOptimize() {
        let sources = storage.bookSources
        guard !sources.isEmpty else { return }
        cancelValidation(silent: true)
        statusDismissTask?.cancel()
        let id = UUID()
        validationID = id
        isTestingSpeed = true
        speedTestFraction = 0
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
                let liveURLs = Set(storage.bookSources.map(\.bookSourceUrl))
                let quickProbes: [SourceDeepProbeResult] = tested.compactMap { item in
                    guard liveURLs.contains(item.bookSourceUrl), (item.enabled ?? true), let ms = item.respondTime else { return nil }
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
                showTransientStatus("测试完成：\(passed) 个源返回搜索结果。未通过不代表永久失效，启用设置保持不变。", durationSeconds: 6.0)
            } catch {
                guard validationID == id else { return }
                isTestingSpeed = false
                showTransientStatus("测试已停止，保留原有设置")
            }
        }
    }
}
