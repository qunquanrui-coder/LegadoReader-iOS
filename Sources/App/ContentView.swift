import SwiftUI
import UniformTypeIdentifiers
import UIKit

public struct ContentView: View {
    @ObservedObject private var storage = StorageManager.shared
    @State private var selectedTab: Int = {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("--ui-testing") ? 3 : 0
        #else
        return 0
        #endif
    }()

    public init() {}
    
    public var body: some View {
        let activeGlassTheme = storage.readerConfig.effectiveAppGlassTheme
        let _ = AppPalette.setActiveGlassTheme(activeGlassTheme)
        TabView(selection: $selectedTab) {
            BookshelfView()
                .tabItem {
                    Label("书架", image: selectedTab == 0 ? AppIconGlyph.shelfFill.rawValue : AppIconGlyph.shelf.rawValue)
                }
                .tag(0)
            
            SearchView()
                .tabItem {
                    Label("探索", image: selectedTab == 1 ? AppIconGlyph.exploreFill.rawValue : AppIconGlyph.explore.rawValue)
                }
                .tag(1)
            
            SourceManagerView()
                .tabItem {
                    Label("书源", image: selectedTab == 2 ? AppIconGlyph.sourceFill.rawValue : AppIconGlyph.source.rawValue)
                }
                .tag(2)
            
            SettingsView()
                .tabItem {
                    Label("我的", image: selectedTab == 3 ? AppIconGlyph.mineFill.rawValue : AppIconGlyph.mine.rawValue)
                }
                .tag(3)
        }
        .tint(AppPalette.inkAccent)
        .environment(\.appGlassTheme, storage.readerConfig.effectiveAppGlassTheme)
        .preferredColorScheme(storage.readerConfig.effectiveAppAppearanceMode.colorScheme)
        .onAppear {
            AppPalette.setActiveGlassTheme(storage.readerConfig.effectiveAppGlassTheme)
            Self.applyWindowAppearance(storage.readerConfig.effectiveAppAppearanceMode)
        }
        .onChange(of: storage.readerConfig.effectiveAppAppearanceMode) { mode in
            Self.applyWindowAppearance(mode)
        }
        .onChange(of: storage.readerConfig.effectiveAppGlassTheme) { theme in
            AppPalette.setActiveGlassTheme(theme)
            Self.applyWindowAppearance(storage.readerConfig.effectiveAppAppearanceMode)
        }
        .task {
            _ = CustomFontManager.shared
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--ui-testing") {
                return
            }
            #endif
            await SourceSubscriptionStore.shared.refreshIfDue(storage: storage)
        }
        .alert("数据安全提醒", isPresented: Binding(
            get: { storage.storageWarningMessage != nil },
            set: { if !$0 { storage.storageWarningMessage = nil } }
        )) {
            Button("我知道了", role: .cancel) {
                storage.storageWarningMessage = nil
            }
        } message: {
            Text(storage.storageWarningMessage ?? "")
        }
    }

    @MainActor
    static func applyWindowAppearance(_ mode: AppAppearanceMode) {
        let style: UIUserInterfaceStyle
        switch mode {
        case .system: style = .unspecified
        case .light: style = .light
        case .dark: style = .dark
        }
        // Eliminate default navigation bar bottom separator hairline when scrolled
        let barAppearance = UINavigationBarAppearance()
        barAppearance.configureWithOpaqueBackground()
        barAppearance.shadowColor = .clear
        barAppearance.shadowImage = UIImage()
        barAppearance.backgroundColor = UIColor(AppPalette.canvasBackground)
        UINavigationBar.appearance().standardAppearance = barAppearance
        UINavigationBar.appearance().scrollEdgeAppearance = barAppearance
        UINavigationBar.appearance().compactAppearance = barAppearance
        UINavigationBar.appearance().compactScrollEdgeAppearance = barAppearance
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                window.overrideUserInterfaceStyle = style
                refreshNavigationBars(in: window, appearance: barAppearance)
            }
        }
    }

    @MainActor
    private static func refreshNavigationBars(in view: UIView, appearance: UINavigationBarAppearance) {
        if let navBar = view as? UINavigationBar {
            navBar.standardAppearance = appearance
            navBar.scrollEdgeAppearance = appearance
            navBar.compactAppearance = appearance
            navBar.compactScrollEdgeAppearance = appearance
            navBar.setNeedsLayout()
        }
        for subview in view.subviews {
            refreshNavigationBars(in: subview, appearance: appearance)
        }
    }
}

private struct PreparedBackupItem: Identifiable {
    let id = UUID()
    let url: URL
}

@MainActor
struct SettingsView: View {
    @ObservedObject var storage = StorageManager.shared
    @ObservedObject private var stats = ReadingStatsStore.shared
    @State private var cacheSizeStr = "计算中..."
    @State private var cacheSizeTask: Task<Void, Never>?
    @State private var showClearAlert = false
    @State private var showFileImporter = false
    @State private var showWebDAVSheet = false
    @State private var backupAlertMessage: String? = nil
    @State private var preparingBackup = false
    @State private var backupTask: Task<Void, Never>?
    @State private var backupOperationID = UUID()
    @State private var preparedBackupItem: PreparedBackupItem?
    @State private var pendingCleanupBackupURL: URL?
    @State private var pendingRestoreJSON: String?
    @State private var showRestoreConfirmation = false
    @State private var showResetSources = false
    @State private var sourcePolicy: BackupSourcePolicy = .keepLocal
    @State private var configPolicy: BackupConfigPolicy = .newest
    @State private var includeSensitiveBackupData = true
    private let backupExporter = BackupFileExporter()
    
    private var appVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "5.0.0"
    }
    
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 14) {
                            Group {
                                if let emblem = UIImage(named: "BrandEmblem") {
                                    Image(uiImage: emblem)
                                        .resizable()
                                        .scaledToFill()
                                } else {
                                    ZStack {
                                        AppPalette.primaryGradient
                                        Image(systemName: "books.vertical.fill")
                                            .font(.title3.weight(.semibold))
                                            .foregroundColor(.white)
                                    }
                                }
                            }
                            .frame(width: 56, height: 56)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(AppPalette.cardBorder, lineWidth: 1)
                            )
                            .shadow(color: Color.black.opacity(0.10), radius: 6, x: 0, y: 3)
                            
                            VStack(alignment: .leading, spacing: 3.5) {
                                HStack(spacing: 6) {
                                    Text(ReaderConfig.isDuoEditionBuild ? "云卷 · iPhone Duo 典藏版" : "云卷 · 纯净典藏版")
                                        .font(.system(size: 17, weight: .bold, design: .serif))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.85)
                                    OrientalSealBadge("云卷")
                                }
                                Text(ReaderConfig.isDuoEditionBuild
                                     ? "v\(appVersion) · 琉璃磨玻璃 · 双页对开 & 多角色听书"
                                     : "v\(appVersion) · 琉璃磨玻璃 · 多角色听书 & 离线追更")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                        
                        HStack(spacing: 8) {
                            settingsMetricPill(label: "馆藏", value: "\(storage.bookshelf.count) 册", color: AppPalette.inkAccent)
                            settingsMetricPill(label: "启用源", value: "\(storage.bookSources.filter { $0.enabled != false }.count) 个", color: AppPalette.celadon)
                            settingsMetricPill(label: "缓存", value: cacheSizeStr, color: AppPalette.gildedAmber)
                        }

                        // v5.0 书房印记：今日 / 累计阅读与听书时长
                        HStack(spacing: 8) {
                            settingsMetricPill(label: "今日阅读", value: "\(stats.todayMinutes) 分钟", color: AppPalette.vermilion)
                            settingsMetricPill(label: "累计品读", value: "\(stats.totalMinutes) 分钟", color: AppPalette.inkAccent)
                            settingsMetricPill(label: "连续打卡", value: "\(stats.activeStreakDays) 天", color: AppPalette.celadon)
                        }
                    }
                    .padding(.vertical, 6)
                }
                .listRowBackground(AppleGlassRowBackground())

                Section("书源引擎") {
                    let firstSourceName = storage.bookSources.first?.bookSourceName ?? "无"
                    HStack(spacing: 10) {
                        OrientalIconMedallion(systemName: "network", color: AppPalette.inkAccent)
                        Text("已保存书源规则")
                        Spacer()
                        Text("\(storage.bookSources.count) 个 · 首源：\(firstSourceName)")
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    .id("sources-summary-\(storage.bookSources.count)-\(firstSourceName)")
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("已保存书源规则，\(storage.bookSources.count) 个 · 首源：\(firstSourceName)")
                    .accessibilityIdentifier("settings.sources.summary")

                    Button {
                        Haptics.light()
                        let count = storage.loadDefaultSources()
                        backupAlertMessage = "已补充 \(count) 个内置书源，保留原有导入和自定义规则。"
                    } label: {
                        HStack(spacing: 10) {
                            OrientalIconMedallion(systemName: "plus.circle.fill", color: AppPalette.inkAccent)
                            Text("补充内置精选书源")
                                .foregroundColor(AppPalette.inkAccent)
                                .fontWeight(.medium)
                        }
                    }
                    .accessibilityIdentifier("settings.sources.supplement")
                    Button("完整重置书源…", role: .destructive) {
                        Haptics.warning()
                        showResetSources = true
                    }
                        .accessibilityIdentifier("settings.sources.reset")
                    if storage.hasSourceResetSnapshot {
                        Button("撤销上次书源重置") {
                            Haptics.medium()
                            do { let count = try storage.restoreSourcesFromLastResetSnapshot(); backupAlertMessage = "已恢复重置前的 \(count) 个书源。" }
                            catch { backupAlertMessage = "恢复书源快照失败：\(error.localizedDescription)" }
                        }
                        .accessibilityIdentifier("settings.sources.undoReset")
                    }
                }
                .listRowBackground(AppleGlassRowBackground())
                
                Section("外观与阅读偏好") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("全站琉璃主题")
                            .font(.subheadline.weight(.semibold))
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                            ForEach(AppGlassTheme.allCases) { theme in
                                let isSelected = storage.readerConfig.effectiveAppGlassTheme == theme
                                Button {
                                    Haptics.selection()
                                    storage.readerConfig.selectGlassTheme(theme, followSystem: false)
                                    storage.saveConfig()
                                } label: {
                                    HStack(spacing: 8) {
                                        ZStack {
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .fill(
                                                    LinearGradient(
                                                        colors: theme.previewBackdropColors,
                                                        startPoint: .topLeading,
                                                        endPoint: .bottomTrailing
                                                    )
                                                )
                                                .frame(width: 30, height: 30)
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                        .stroke(Color.white.opacity(theme.isDark ? 0.22 : 0.75), lineWidth: 0.8)
                                                )
                                            Circle()
                                                .fill(theme.previewAccentColor)
                                                .frame(width: 11, height: 11)
                                        }

                                        VStack(alignment: .leading, spacing: 1.5) {
                                            Text(theme.rawValue)
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundColor(.primary)
                                                .lineLimit(1)
                                            Text(theme.subtitle)
                                                .font(.system(size: 10.5))
                                                .foregroundColor(.secondary)
                                                .lineLimit(1)
                                        }
                                        Spacer(minLength: 0)
                                        if isSelected {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.system(size: 14, weight: .semibold))
                                                .foregroundColor(AppPalette.inkAccent)
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .background(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(isSelected ? AppPalette.inkAccent.opacity(0.12) : AppPalette.subtleSurface.opacity(0.55))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .stroke(isSelected ? AppPalette.inkAccent : AppPalette.cardBorder, lineWidth: isSelected ? 1.4 : 0.8)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.vertical, 4)

                    Toggle(isOn: Binding(
                        get: { storage.readerConfig.effectiveAppAppearanceMode == .system },
                        set: { followSystem in
                            Haptics.selection()
                            let currentTheme = storage.readerConfig.effectiveAppGlassTheme
                            storage.readerConfig.selectGlassTheme(currentTheme, followSystem: followSystem)
                            storage.saveConfig()
                        }
                    )) {
                        Text("深浅外观跟随系统")
                    }
                    .tint(AppPalette.inkAccent)

                    Picker("默认背景主题", selection: Binding(
                        get: { storage.readerConfig.theme },
                        set: { val in
                            Haptics.selection()
                            storage.readerConfig.theme = val
                            storage.saveConfig()
                        }
                    )) {
                        ForEach(ReaderBackgroundTheme.allCases, id: \.self) { t in
                            Text(t.rawValue).tag(t)
                        }
                    }
                    
                    Picker("默认字体排版", selection: Binding(
                        get: { storage.readerConfig.fontDesign },
                        set: { val in
                            Haptics.selection()
                            storage.readerConfig.fontDesign = val
                            storage.readerConfig.customFontPostScriptName = nil
                            storage.saveConfig()
                        }
                    )) {
                        ForEach(ReaderFontDesign.allCases, id: \.self) { d in
                            Text(d.rawValue).tag(d)
                        }
                    }
                }
                .listRowBackground(AppleGlassRowBackground())
                
                Section("数据备份与恢复 (防丢失)") {
                    Button {
                        showWebDAVSheet = true
                    } label: {
                        HStack(spacing: 10) {
                            OrientalIconMedallion(systemName: "icloud.and.arrow.up.fill", color: AppPalette.celadon)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("WebDAV 一键云同步")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(.primary)
                                Text("支持坚果云 / Nextcloud / Alist 跨设备同步")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.secondary.opacity(0.5))
                        }
                    }

                    Toggle("备份包含书源 Header 与私有订阅", isOn: $includeSensitiveBackupData)
                        .tint(AppPalette.inkAccent)

                    Button { prepareBackup(share: true) } label: {
                        Label(preparingBackup ? "正在准备备份…" : "导出完整备份文件 (书架/进度/书源)", systemImage: "square.and.arrow.up")
                    }.disabled(preparingBackup)
                    
                    Button {
                        prepareBackup(share: false)
                    } label: {
                        Label("复制备份 JSON 到剪贴板", systemImage: "doc.on.doc")
                    }
                    .disabled(preparingBackup)

                    Text(includeSensitiveBackupData
                         ? "当前备份为明文 JSON，包含书源请求头（可能含 Cookie）与私有订阅地址，请妥善保管。"
                         : "已开启脱敏模式：导出文件将排除书源 Cookie/Header 与私有订阅密钥，恢复时不会清空本机已有配置。")
                        .font(.caption).foregroundColor(.secondary)

                    Picker("恢复时的书源", selection: $sourcePolicy) {
                        Text("保留本地书源").tag(BackupSourcePolicy.keepLocal)
                        Text("使用备份书源").tag(BackupSourcePolicy.useBackup)
                    }
                    Picker("恢复时的阅读设置", selection: $configPolicy) {
                        Text("按设置修改时间").tag(BackupConfigPolicy.newest)
                        Text("保留本地设置").tag(BackupConfigPolicy.keepLocal)
                        Text("使用备份设置").tag(BackupConfigPolicy.useBackup)
                    }
                    Text("保留本地书源可继续使用原有离线内容；更换为备份书源后可能需要重新缓存。备份文件不包含离线正文。")
                        .font(.caption).foregroundColor(.secondary)
                    
                    Button {
                        guard let str = UIPasteboard.general.string, !str.isEmpty else {
                            backupAlertMessage = "剪贴板为空，请先复制备份 JSON 内容"
                            return
                        }
                        pendingRestoreJSON = str
                        showRestoreConfirmation = true
                    } label: {
                        Label("从剪贴板恢复备份", systemImage: "arrow.down.doc")
                    }
                    
                    Button {
                        showFileImporter = true
                    } label: {
                        Label("从备份文件导入恢复 (.json)", systemImage: "folder.badge.plus")
                    }
                }
                .listRowBackground(AppleGlassRowBackground())
                
                Section("存储与缓存") {
                    HStack {
                        Label("离线章节缓存", systemImage: "internaldrive")
                        Spacer()
                        Text(cacheSizeStr)
                            .foregroundColor(.secondary)
                    }
                    
                    Button(role: .destructive) {
                        showClearAlert = true
                    } label: {
                        Label("清理离线章节缓存", systemImage: "trash")
                    }
                }
                .listRowBackground(AppleGlassRowBackground())
            }
            .scrollContentBackground(.hidden)
            .background(AppPalette.canvasBackground.ignoresSafeArea())
            .navigationTitle("我的 · 书房")
            .toolbarBackground(AppPalette.canvasBackground, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .onAppear {
                calculateCacheSize()
            }
            .onDisappear {
                backupOperationID = UUID()
                backupTask?.cancel()
                cacheSizeTask?.cancel()
                preparingBackup = false
            }
            .sheet(item: $preparedBackupItem, onDismiss: {
                if let url = pendingCleanupBackupURL {
                    try? FileManager.default.removeItem(at: url)
                    pendingCleanupBackupURL = nil
                }
            }) { item in
                BackupShareSheet(url: item.url)
            }
            .sheet(isPresented: $showWebDAVSheet) {
                WebDAVSyncSheet()
            }
            .alert("确认合并恢复备份？", isPresented: $showRestoreConfirmation) {
                Button("恢复") { restorePendingBackup() }
                Button("取消", role: .cancel) { pendingRestoreJSON = nil }
            } message: {
                Text("将按上面选择的书源和阅读设置策略合并备份，保留较新的阅读进度。")
            }
            .alert("完整重置全部书源？", isPresented: $showResetSources) {
                Button("保存快照并重置", role: .destructive) {
                    do { _ = try storage.resetSourcesToDefaults(); backupAlertMessage = "已重置为内置源，可使用“撤销上次书源重置”恢复。" }
                    catch { backupAlertMessage = "未重置书源：\(error.localizedDescription)" }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将替换全部导入和自定义书源。成功保存原列表快照后才会重置。")
            }
            .alert("确认清理离线缓存？", isPresented: $showClearAlert) {
                Button("立即清理", role: .destructive) {
                    clearCache()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("书架记录与阅读进度将保留，仅清理已下载的章节文本。")
            }
            .alert("备份与恢复提示", isPresented: Binding(
                get: { backupAlertMessage != nil },
                set: { if !$0 { backupAlertMessage = nil } }
            )) {
                Button("好的", role: .cancel) { backupAlertMessage = nil }
            } message: {
                Text(backupAlertMessage ?? "")
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.json, .plainText],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    backupTask?.cancel()
                    let operation = UUID(); backupOperationID = operation
                    backupTask = Task {
                        do {
                            let content = try await backupExporter.read(url)
                            guard !Task.isCancelled, operation == backupOperationID else { return }
                            pendingRestoreJSON = content
                            showRestoreConfirmation = true
                        } catch {
                            guard !Task.isCancelled, operation == backupOperationID else { return }
                            backupAlertMessage = "读取备份失败：\(error.localizedDescription)"
                        }
                    }
                case .failure(let err):
                    backupAlertMessage = "读取文件失败：\(err.localizedDescription)"
                }
            }
        }
    }

    private func prepareBackup(share: Bool) {
        backupTask?.cancel()
        let operation = UUID(); backupOperationID = operation
        let payload = storage.makeFullBackupPayload(includeSensitiveData: includeSensitiveBackupData)
        preparingBackup = true
        backupTask = Task {
            do {
                let result = try await backupExporter.prepare(payload)
                guard !Task.isCancelled, operation == backupOperationID else { return }
                preparingBackup = false
                if share {
                    pendingCleanupBackupURL = result.url
                    preparedBackupItem = PreparedBackupItem(url: result.url)
                } else {
                    UIPasteboard.general.string = result.json
                    try? FileManager.default.removeItem(at: result.url)
                    backupAlertMessage = "完整备份 JSON 已复制到剪贴板。"
                }
            } catch {
                guard !Task.isCancelled, operation == backupOperationID else { return }
                preparingBackup = false
                backupAlertMessage = "生成备份失败：\(error.localizedDescription)"
            }
        }
    }

    private func restorePendingBackup() {
        guard let json = pendingRestoreJSON else { return }
        pendingRestoreJSON = nil
        do {
            let result = try storage.restoreFromBackupJSON(json, sourcePolicy: sourcePolicy, configPolicy: configPolicy)
            backupAlertMessage = "恢复完成：已处理 \(result.booksCount) 本书和 \(result.sourcesCount) 个书源。"
        } catch { backupAlertMessage = "备份恢复失败：\(error.localizedDescription)" }
    }
    
    private func calculateCacheSize() {
        cacheSizeTask?.cancel()
        let cacheDir = storage.cacheDirectoryURL
        cacheSizeTask = Task {
            let formatted = await Task.detached(priority: .utility) { () -> String in
                let total = StorageManager.directorySizeBytes(at: cacheDir)
                let mb = Double(total) / (1024 * 1024)
                return String(format: "%.2f MB", mb)
            }.value
            guard !Task.isCancelled else { return }
            self.cacheSizeStr = formatted
        }
    }
    
    @ViewBuilder
    private func settingsMetricPill(label: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2.5) {
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundColor(color)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.09))
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func clearCache() {
        storage.clearAllChapterCache()
        calculateCacheSize()
    }
}

private struct BackupShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
