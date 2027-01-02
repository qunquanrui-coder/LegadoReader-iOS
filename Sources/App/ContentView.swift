import SwiftUI
import UniformTypeIdentifiers
import UIKit

public struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var storage = StorageManager.shared
    @State private var openURLImportAlert: String? = nil
    @State private var isImportingExternalURL = false
    @State private var pendingExternalURLs: [URL] = []
    @State private var selectedTab: Int = {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--ui-testing-full") { return 0 }
        return args.contains("--ui-testing") ? 3 : 0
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
        .onChange(of: scenePhase) { phase in
            if phase == .background {
                WebDAVSyncManager.shared.scheduleAutoSync(storage: storage, isBackgrounding: true)
            }
        }
        .onOpenURL { url in
            handleIncomingExternalBookURL(url)
        }
        .task {
            _ = CustomFontManager.shared
            Task.detached(priority: .utility) {
                BackupFileExporter.cleanupStaleExports()
            }
            #if DEBUG
            let args = ProcessInfo.processInfo.arguments
            if args.contains("--ui-testing") || args.contains("--ui-testing-full") {
                return
            }
            #endif
            await SourceSubscriptionStore.shared.refreshIfDue(storage: storage)
        }
        .alert(
            openURLImportAlert != nil ? "本地导入提示" : "数据安全提醒",
            isPresented: Binding(
                get: { openURLImportAlert != nil || storage.storageWarningMessage != nil },
                set: { presented in
                    if !presented {
                        if openURLImportAlert != nil {
                            openURLImportAlert = nil
                        } else {
                            storage.storageWarningMessage = nil
                        }
                    }
                }
            )
        ) {
            Button(openURLImportAlert != nil ? "好的" : "我知道了", role: .cancel) {}
        } message: {
            Text(openURLImportAlert ?? storage.storageWarningMessage ?? "")
        }
    }

    nonisolated private static func isInsideAppInbox(_ url: URL) -> Bool {
        guard let docsDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return false
        }
        let inboxPath = docsDir.appendingPathComponent("Inbox", isDirectory: true).resolvingSymlinksInPath().path
        let candidatePath = url.resolvingSymlinksInPath().path
        let prefix = inboxPath.hasSuffix("/") ? inboxPath : inboxPath + "/"
        return candidatePath.hasPrefix(prefix)
    }

    @MainActor
    private func handleIncomingExternalBookURL(_ url: URL) {
        guard url.isFileURL else { return }
        pendingExternalURLs.append(url)
        processNextExternalBookURLIfNeeded()
    }

    @MainActor
    private func processNextExternalBookURLIfNeeded() {
        guard !isImportingExternalURL, !pendingExternalURLs.isEmpty else { return }
        let url = pendingExternalURLs.removeFirst()
        let isInboxFile = Self.isInsideAppInbox(url)
        let ext = url.pathExtension.lowercased()
        guard ext == "txt" || ext == "epub" else {
            if isInboxFile {
                try? FileManager.default.removeItem(at: url)
            }
            openURLImportAlert = "云卷仅支持直接导入 .txt 与 .epub 格式的电子书文件。"
            processNextExternalBookURLIfNeeded()
            return
        }
        selectedTab = 0
        isImportingExternalURL = true
        Task {
            defer {
                if isInboxFile {
                    try? FileManager.default.removeItem(at: url)
                }
                isImportingExternalURL = false
                processNextExternalBookURLIfNeeded()
            }
            do {
                let parsed: ImportedLocalBookData = try await Task.detached(priority: .userInitiated) {
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                    if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                       let fileSize = attrs[.size] as? NSNumber,
                       fileSize.int64Value > 120 * 1024 * 1024 {
                        throw LocalBookImportError.fileTooLarge
                    }
                    guard let data = try? Data(contentsOf: url), !data.isEmpty else {
                        throw LocalBookImportError.unreadableFile
                    }
                    guard data.count <= 120 * 1024 * 1024 else { throw LocalBookImportError.fileTooLarge }
                    let baseName = url.deletingPathExtension().lastPathComponent
                    return ext == "epub"
                        ? try LocalBookImporter.parseEPUB(data: data, fileName: baseName)
                        : try LocalBookImporter.parseTXT(data: data, fileName: baseName)
                }.value
                let saved = try await LocalBookStorage.shared.saveAsync(imported: parsed, into: storage)
                let normalizedTitle = parsed.title.trimmingCharacters(in: .whitespacesAndNewlines)
                if saved.title != normalizedTitle {
                    openURLImportAlert = "导入成功：检测到同名本地书，已保存为《\(saved.title)》（共 \(parsed.chapters.count) 章）。"
                } else {
                    openURLImportAlert = "导入成功：《\(saved.title)》共解析 \(parsed.chapters.count) 章，已加入本地书架。"
                }
            } catch {
                openURLImportAlert = "导入失败：\(error.localizedDescription)"
            }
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
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appGlassTheme) private var glassTheme
    @ObservedObject var storage = StorageManager.shared
    @ObservedObject private var stats = ReadingStatsStore.shared
    @ObservedObject private var notesStore = ReadingNotesStore.shared
    @State private var cacheSizeStr = "计算中..."
    @State private var cacheSizeTask: Task<Void, Never>?
    @State private var showClearAlert = false
    @State private var showFileImporter = false
    @State private var showWebDAVSheet = false
    @State private var showGlobalNotesSheet = false
    @State private var statsChartDays = 7
    @State private var backupAlertMessage: String? = nil
    @State private var backupAlertTask: Task<Void, Never>?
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
    @State private var containerWidth: CGFloat = 375
    @State private var topSafeAreaInset: CGFloat = 0
    @State private var trailingSafeAreaInset: CGFloat = 0
    private let backupExporter = BackupFileExporter()

    private var appVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "6.4.0"
    }

    private var isWideLayout: Bool {
        containerWidth >= 560
    }

    var body: some View {
        let _ = glassTheme
        NavigationStack {
            ZStack(alignment: .topTrailing) {
                AppPalette.canvasBackground.ignoresSafeArea()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 20) {
                        immersiveHeaderSection
                        paperSettingsSheet
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .ignoresSafeArea(edges: [.top, .trailing])
            }
            .background {
                GeometryReader { geo in
                    Color.clear
                        .onAppear {
                            containerWidth = geo.size.width
                            topSafeAreaInset = geo.safeAreaInsets.top
                            trailingSafeAreaInset = geo.safeAreaInsets.trailing
                        }
                        .onChange(of: geo.size.width) { newWidth in
                            containerWidth = newWidth
                        }
                        .onChange(of: geo.safeAreaInsets.top) { newTop in
                            topSafeAreaInset = newTop
                        }
                        .onChange(of: geo.safeAreaInsets.trailing) { newTrailing in
                            trailingSafeAreaInset = newTrailing
                        }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .onAppear {
                calculateCacheSize()
                Task.detached(priority: .utility) {
                    BackupFileExporter.cleanupStaleExports()
                }
            }
            .onDisappear {
                backupOperationID = UUID()
                backupTask?.cancel()
                backupAlertTask?.cancel()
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
            .sheet(isPresented: $showGlobalNotesSheet) {
                GlobalReadingNotesSheet()
            }
            .alert("确认合并恢复备份？", isPresented: $showRestoreConfirmation) {
                Button("恢复") { restorePendingBackup() }
                Button("取消", role: .cancel) { pendingRestoreJSON = nil }
            } message: {
                Text("将按上面选择的书源和阅读设置策略合并备份，保留较新的阅读进度。")
            }
            .alert("完整重置全部书源？", isPresented: $showResetSources) {
                Button("保存快照并重置", role: .destructive) {
                    do {
                        _ = try storage.resetSourcesToDefaults()
                        presentBackupAlertAfterDismiss("已重置为内置源，可使用“撤销上次书源重置”恢复。")
                    } catch {
                        presentBackupAlertAfterDismiss("未重置书源：\(error.localizedDescription)")
                    }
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
                            // Wait for UIDocumentPickerViewController to finish dismissing so SwiftUI does not drop the confirmation alert.
                            try? await Task.sleep(nanoseconds: 350_000_000)
                            guard !Task.isCancelled, operation == backupOperationID, pendingRestoreJSON != nil else { return }
                            showRestoreConfirmation = true
                        } catch {
                            guard !Task.isCancelled, operation == backupOperationID else { return }
                            try? await Task.sleep(nanoseconds: 350_000_000)
                            guard !Task.isCancelled, operation == backupOperationID else { return }
                            backupAlertMessage = "读取备份失败：\(error.localizedDescription)"
                        }
                    }
                case .failure(let err):
                    let nsErr = err as NSError
                    if nsErr.domain == NSCocoaErrorDomain && nsErr.code == NSUserCancelledError { return }
                    backupAlertMessage = "读取文件失败：\(err.localizedDescription)"
                }
            }
        }
    }

    // MARK: - Scheme C Editorial Profile Header

    @Environment(\.dynamicTypeSize) private var settingsTypeSize

    private var immersiveHeaderSection: some View {
        let horizontalPad: CGFloat = isWideLayout ? 32 : 20
        let rightContentPad: CGFloat = horizontalPad + trailingSafeAreaInset
        let topPad: CGFloat = max(14, topSafeAreaInset + 12)
        let enabledCount = storage.bookSources.filter { $0.enabled != false }.count

        return VStack(alignment: .leading, spacing: 14) {
            Text("我的书房")
                .font(AppTypography.displayTitle(size: isWideLayout ? 30 : 25, relativeTo: .largeTitle))
                .foregroundColor(AppPalette.primaryInk)
                .lineLimit(1)

            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center, spacing: 14) {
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
                    .frame(width: 50, height: 50)
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .stroke(AppPalette.solidCardBorder, lineWidth: 0.9)
                    )
                    .shadow(color: Color.black.opacity(0.12), radius: 6, x: 0, y: 3)

                    VStack(alignment: .leading, spacing: 3) {
                        Text("云卷")
                            .font(AppTypography.displayTitle(size: 19, relativeTo: .title3))
                            .foregroundColor(AppPalette.primaryInk)
                            .lineLimit(1)
                        Text("v\(appVersion)")
                            .font(AppTypography.label(size: 12.5, bold: false, relativeTo: .footnote))
                            .foregroundColor(AppPalette.secondaryInk)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)
                }

                Divider()

                let columns = Array(
                    repeating: GridItem(.flexible(), spacing: isWideLayout ? 16 : 10, alignment: .leading),
                    count: settingsTypeSize.isAccessibilitySize ? 1 : (isWideLayout ? 6 : 3)
                )
                LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                    immersiveStatItem(value: "\(stats.todayMinutes)", unit: "分钟", label: "今日阅读")
                    immersiveStatItem(value: "\(stats.totalMinutes)", unit: "分钟", label: "累计阅读")
                    immersiveStatItem(value: "\(stats.activeStreakDays)", unit: "天", label: "连续阅读")
                    immersiveStatItem(value: "\(storage.bookshelf.count)", unit: "册", label: "书架藏书")
                    immersiveStatItem(value: "\(enabledCount)", unit: "个", label: "已启用书源")
                    immersiveStatItem(value: cacheSizeStr, unit: "", label: "离线缓存")
                }

                Divider()

                readingActivityChartSection

                Divider()

                Button {
                    Haptics.light()
                    showGlobalNotesSheet = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "highlighter")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(AppPalette.inkAccent)
                        Text("全部书签与批注")
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundColor(AppPalette.primaryInk)
                        Spacer()
                        Text("\(notesStore.highlights.count) 批注 · \(notesStore.bookmarks.count) 书签")
                            .font(.caption.monospacedDigit())
                            .foregroundColor(AppPalette.secondaryInk)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(AppPalette.secondaryInk.opacity(0.55))
                    }
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(16)
            .paperPanel(radius: 22)
        }
        .padding(.top, topPad)
        .padding(.leading, horizontalPad)
        .padding(.trailing, rightContentPad)
    }

    private var readingActivityChartSection: some View {
        let points = stats.recentDailyBreakdown(days: statsChartDays)
        let rawPeak = points.map(\.totalMinutes).max() ?? 0
        let scalePeak = max(1, rawPeak)
        let periodTotal = points.reduce(0) { $0 + $1.totalMinutes }

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("近 \(statsChartDays) 天阅读轨迹")
                    .font(AppTypography.label(size: 12.5, bold: true, relativeTo: .caption))
                    .foregroundColor(AppPalette.primaryInk)
                Text("共 \(periodTotal) 分钟")
                    .font(.caption2.monospacedDigit())
                    .foregroundColor(AppPalette.secondaryInk)
                Spacer()
                HStack(spacing: 4) {
                    ForEach([7, 14], id: \.self) { days in
                        let selected = (statsChartDays == days)
                        Button {
                            Haptics.selection()
                            statsChartDays = days
                        } label: {
                            Text("\(days)天")
                                .font(.caption2.weight(selected ? .bold : .medium))
                                .foregroundColor(selected ? .white : AppPalette.secondaryInk)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(
                                    Capsule().fill(selected ? AppPalette.solidAccentFill : AppPalette.subtleSurface)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack(alignment: .bottom, spacing: statsChartDays <= 7 ? 8 : 4) {
                ForEach(Array(points.enumerated()), id: \.element.id) { idx, point in
                    let barMaxHeight: CGFloat = 46
                    let rawReadHeight = point.readingMinutes > 0
                        ? max(3, barMaxHeight * CGFloat(point.readingMinutes) / CGFloat(scalePeak))
                        : 0
                    let rawListenHeight = point.listeningMinutes > 0
                        ? max(3, barMaxHeight * CGFloat(point.listeningMinutes) / CGFloat(scalePeak))
                        : 0
                    let readHeight = min(barMaxHeight, rawReadHeight)
                    let listenHeight = min(rawListenHeight, max(0, barMaxHeight - readHeight))
                    let showLabel = (statsChartDays <= 7) || (idx % 3 == 0) || point.isToday

                    VStack(spacing: 4) {
                        ZStack(alignment: .bottom) {
                            Capsule()
                                .fill(AppPalette.primaryInk.opacity(0.06))
                                .frame(height: barMaxHeight)
                            VStack(spacing: 0) {
                                if listenHeight > 0 {
                                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                                        .fill(AppPalette.celadon)
                                        .frame(height: listenHeight)
                                }
                                if readHeight > 0 {
                                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                                        .fill(point.isToday ? AppPalette.inkAccent : AppPalette.inkAccent.opacity(0.72))
                                        .frame(height: readHeight)
                                }
                            }
                            .clipShape(Capsule())
                        }
                        .frame(maxWidth: statsChartDays <= 7 ? 16 : 10)

                        Text(showLabel ? point.shortLabel : "")
                            .font(.system(size: 9.5, weight: point.isToday ? .bold : .regular))
                            .foregroundColor(point.isToday ? AppPalette.inkAccent : AppPalette.secondaryInk)
                            .lineLimit(1)
                            .frame(height: 12)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(point.id)，阅读 \(point.readingMinutes) 分钟，听书 \(point.listeningMinutes) 分钟")
                }
            }
            .frame(height: 64)

            HStack(spacing: 12) {
                HStack(spacing: 4) {
                    Circle().fill(AppPalette.inkAccent).frame(width: 6, height: 6)
                    Text("阅读").font(.caption2).foregroundColor(AppPalette.secondaryInk)
                }
                HStack(spacing: 4) {
                    Circle().fill(AppPalette.celadon).frame(width: 6, height: 6)
                    Text("听书").font(.caption2).foregroundColor(AppPalette.secondaryInk)
                }
                Spacer()
                Text("峰值 \(rawPeak) 分/日")
                    .font(.caption2.monospacedDigit())
                    .foregroundColor(AppPalette.secondaryInk)
            }
        }
    }

    private func immersiveStatItem(value: String, unit: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(AppTypography.displayTitle(size: 18, relativeTo: .headline))
                    .foregroundColor(AppPalette.inkAccent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                if !unit.isEmpty {
                    Text(unit)
                        .font(AppTypography.label(size: 10.5, bold: false, relativeTo: .caption2))
                        .foregroundColor(AppPalette.secondaryInk)
                }
            }
            Text(label)
                .font(AppTypography.label(size: 11, bold: false, relativeTo: .caption2))
                .foregroundColor(AppPalette.secondaryInk)
                .lineLimit(1)
        }
    }

    // MARK: - Settings Cards

    private var paperSettingsSheet: some View {
        let horizontalPad: CGFloat = isWideLayout ? 32 : 20
        let rightContentPad: CGFloat = horizontalPad + trailingSafeAreaInset

        return VStack(alignment: .leading, spacing: 20) {
            appearanceAndReadingSection
            sourceEngineSection
            backupAndRestoreSection
            storageAndCacheSection
        }
        .padding(.leading, horizontalPad)
        .padding(.trailing, rightContentPad)
        .padding(.bottom, 48)
    }

    // MARK: - Section 1: Source Engine (Exact accessibilityIdentifiers preserved for UI Tests)

    private var sourceEngineSection: some View {
        let firstSourceName = storage.bookSources.first?.bookSourceName ?? "无"
        return settingsCardSection(title: "书源引擎") {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Image(systemName: "network")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(AppPalette.inkAccent)
                        .frame(width: 24)
                    Text("已保存书源规则")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(AppPalette.primaryInk)
                    Spacer(minLength: 8)
                    Text("\(storage.bookSources.count) 个 · 首源：\(firstSourceName)")
                        .font(.system(size: 13.5))
                        .foregroundColor(AppPalette.secondaryInk)
                        .lineLimit(1)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .id("sources-summary-\(storage.bookSources.count)-\(firstSourceName)")
                .accessibilityElement(children: .combine)
                .accessibilityLabel("已保存书源规则，\(storage.bookSources.count) 个 · 首源：\(firstSourceName)")
                .accessibilityIdentifier("settings.sources.summary")

                Divider().padding(.leading, 16)

                Button {
                    Haptics.light()
                    let count = storage.loadDefaultSources()
                    backupAlertMessage = "已补充 \(count) 个内置书源，保留原有导入和自定义规则。"
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(AppPalette.inkAccent)
                            .frame(width: 24)
                            .accessibilityHidden(true)
                        Text("补充内置精选书源")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(AppPalette.inkAccent)
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings.sources.supplement")

                Divider().padding(.leading, 16)

                Button(role: .destructive) {
                    Haptics.warning()
                    showResetSources = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(AppPalette.vermilion)
                            .frame(width: 24)
                            .accessibilityHidden(true)
                        Text("完整重置书源…")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(AppPalette.vermilion)
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings.sources.reset")

                if storage.hasSourceResetSnapshot {
                    Divider().padding(.leading, 16)

                    Button {
                        Haptics.medium()
                        do {
                            let count = try storage.restoreSourcesFromLastResetSnapshot()
                            backupAlertMessage = "已恢复重置前的 \(count) 个书源。"
                        } catch {
                            backupAlertMessage = "恢复书源快照失败：\(error.localizedDescription)"
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "arrow.uturn.backward.circle.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(AppPalette.celadon)
                                .frame(width: 24)
                                .accessibilityHidden(true)
                            Text("撤销上次书源重置")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundColor(AppPalette.primaryInk)
                            Spacer()
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings.sources.undoReset")
                }
            }
        }
    }

    // MARK: - Section 2: Appearance & Reading Preferences (2 Curated Themes Only)

    private var appearanceAndReadingSection: some View {
        settingsCardSection(title: "外观与阅读偏好") {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("外观主题")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(AppPalette.primaryInk)

                    let displayedTheme: AppGlassTheme? = {
                        let current = storage.readerConfig.effectiveAppGlassTheme
                        guard AppGlassTheme.selectableThemes.contains(current) else {
                            return nil
                        }
                        if storage.readerConfig.effectiveAppAppearanceMode == .system {
                            return colorScheme == .dark ? .obsidianGold : .xuanPaperGold
                        }
                        return current
                    }()

                    Group {
                        if isWideLayout {
                            HStack(spacing: 12) {
                                ForEach(AppGlassTheme.selectableThemes) { theme in
                                    themeSelectionCard(theme: theme, isSelected: displayedTheme == theme)
                                }
                            }
                        } else {
                            VStack(spacing: 10) {
                                ForEach(AppGlassTheme.selectableThemes) { theme in
                                    themeSelectionCard(theme: theme, isSelected: displayedTheme == theme)
                                }
                            }
                        }
                    }
                }
                .padding(16)

                Divider().padding(.leading, 16)

                Toggle(isOn: Binding(
                    get: { storage.readerConfig.effectiveAppAppearanceMode == .system },
                    set: { followSystem in
                        Haptics.selection()
                        let activeToneTheme = storage.readerConfig.effectiveAppGlassTheme.matchingTone(isDark: colorScheme == .dark)
                        storage.readerConfig.selectGlassTheme(activeToneTheme, followSystem: followSystem)
                        storage.saveConfig()
                    }
                )) {
                    Text("深浅外观跟随系统")
                        .font(.system(size: 15))
                        .foregroundColor(AppPalette.primaryInk)
                }
                .tint(AppPalette.inkAccent)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                Divider().padding(.leading, 16)

                HStack {
                    Text("默认背景主题")
                        .font(.system(size: 15))
                        .foregroundColor(AppPalette.primaryInk)
                    Spacer()
                    Picker("默认背景主题", selection: Binding(
                        get: { storage.readerConfig.theme },
                        set: { val in
                            Haptics.selection()
                            storage.selectReaderPaper(val)
                        }
                    )) {
                        ForEach(ReaderBackgroundTheme.allCases, id: \.self) { t in
                            Text(t.rawValue).tag(t)
                        }
                    }
                    .labelsHidden()
                    .tint(AppPalette.inkAccent)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                Divider().padding(.leading, 16)

                HStack {
                    Text("默认字体排版")
                        .font(.system(size: 15))
                        .foregroundColor(AppPalette.primaryInk)
                    Spacer()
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
                    .labelsHidden()
                    .tint(AppPalette.inkAccent)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                Divider().padding(.leading, 16)

                Toggle(isOn: Binding(
                    get: { storage.readerConfig.effectiveEnableOnlineSearchSuggestions },
                    set: { enabled in
                        Haptics.selection()
                        storage.readerConfig.effectiveEnableOnlineSearchSuggestions = enabled
                        storage.saveConfig()
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("在线搜索联想")
                            .font(.system(size: 15))
                            .foregroundColor(AppPalette.primaryInk)
                        Text("开启时会向纵横与豆瓣请求实时补全；关闭后仅匹配本地榜单")
                            .font(.system(size: 11.5))
                            .foregroundColor(AppPalette.secondaryInk)
                    }
                }
                .tint(AppPalette.inkAccent)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .accessibilityIdentifier("settings.privacy.onlineSuggestions")
            }
        }
    }

    private func themeSelectionCard(theme: AppGlassTheme, isSelected: Bool) -> some View {
        Button {
            Haptics.selection()
            storage.readerConfig.selectGlassTheme(theme, followSystem: false)
            storage.saveConfig()
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: theme.previewBackdropColors,
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 34, height: 34)
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .stroke(Color.white.opacity(theme.isDark ? 0.22 : 0.75), lineWidth: 0.9)
                        )
                    Circle()
                        .fill(theme.previewAccentColor)
                        .frame(width: 12, height: 12)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(theme.displayTitle)
                        .font(AppTypography.label(size: 14, bold: true, relativeTo: .subheadline))
                        .foregroundColor(AppPalette.primaryInk)
                        .lineLimit(1)
                    Text(theme.subtitle)
                        .font(AppTypography.label(size: 11, bold: false, relativeTo: .caption2))
                        .foregroundColor(AppPalette.secondaryInk)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(AppPalette.inkAccent)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(isSelected ? AppPalette.inkAccent.opacity(0.11) : AppPalette.subtleSurface.opacity(0.55))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(isSelected ? AppPalette.inkAccent : AppPalette.solidCardBorder, lineWidth: isSelected ? 1.5 : 0.9)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Section 3: Backup & Restore

    private var backupAndRestoreSection: some View {
        settingsCardSection(title: "数据备份与恢复") {
            VStack(alignment: .leading, spacing: 0) {
                backupExportSubgroup
                Divider().padding(.leading, 16)
                backupRestoreSubgroup
            }
        }
    }

    private var backupExportSubgroup: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                showWebDAVSheet = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "icloud.and.arrow.up.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(AppPalette.celadon)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("WebDAV 一键云同步")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(AppPalette.primaryInk)
                        Text("支持坚果云 / Nextcloud / Alist 跨设备同步")
                            .font(.system(size: 12))
                            .foregroundColor(AppPalette.secondaryInk)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(AppPalette.secondaryInk.opacity(0.55))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Divider().padding(.leading, 16)

            Toggle("备份包含书源 Header 与私有订阅", isOn: $includeSensitiveBackupData)
                .font(.system(size: 15))
                .foregroundColor(AppPalette.primaryInk)
                .tint(AppPalette.inkAccent)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

            Divider().padding(.leading, 16)

            settingsActionRow(
                icon: "square.and.arrow.up",
                title: preparingBackup ? "正在准备备份…" : "导出完整备份文件 (书架/进度/书源)",
                color: AppPalette.inkAccent,
                disabled: preparingBackup
            ) {
                prepareBackup(share: true)
            }

            Divider().padding(.leading, 16)

            settingsActionRow(
                icon: "doc.on.doc",
                title: "复制备份 JSON 到剪贴板",
                color: AppPalette.inkAccent,
                disabled: preparingBackup
            ) {
                prepareBackup(share: false)
            }

            Divider().padding(.leading, 16)

            Text(includeSensitiveBackupData
                 ? "当前备份为明文 JSON，包含书源请求头（可能含 Cookie）与私有订阅地址，请妥善保管。"
                 : "已开启脱敏模式：导出文件将排除书源 Cookie/Header 与私有订阅密钥，恢复时不会清空本机已有配置。")
                .font(.system(size: 12))
                .foregroundColor(AppPalette.secondaryInk)
                .lineSpacing(3)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
        }
    }

    private var backupRestoreSubgroup: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("恢复时的书源")
                    .font(.system(size: 15))
                    .foregroundColor(AppPalette.primaryInk)
                Spacer()
                Picker("恢复时的书源", selection: $sourcePolicy) {
                    Text("保留本地书源").tag(BackupSourcePolicy.keepLocal)
                    Text("使用备份书源").tag(BackupSourcePolicy.useBackup)
                }
                .labelsHidden()
                .tint(AppPalette.inkAccent)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider().padding(.leading, 16)

            HStack {
                Text("恢复时的阅读设置")
                    .font(.system(size: 15))
                    .foregroundColor(AppPalette.primaryInk)
                Spacer()
                Picker("恢复时的阅读设置", selection: $configPolicy) {
                    Text("按设置修改时间").tag(BackupConfigPolicy.newest)
                    Text("保留本地设置").tag(BackupConfigPolicy.keepLocal)
                    Text("使用备份设置").tag(BackupConfigPolicy.useBackup)
                }
                .labelsHidden()
                .tint(AppPalette.inkAccent)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider().padding(.leading, 16)

            settingsActionRow(
                icon: "arrow.down.doc",
                title: "从剪贴板恢复备份",
                color: AppPalette.primaryInk,
                disabled: false
            ) {
                guard let str = UIPasteboard.general.string, !str.isEmpty else {
                    backupAlertMessage = "剪贴板为空，请先复制备份 JSON 内容"
                    return
                }
                pendingRestoreJSON = str
                showRestoreConfirmation = true
            }

            Divider().padding(.leading, 16)

            settingsActionRow(
                icon: "folder.badge.plus",
                title: "从备份文件导入恢复 (.json)",
                color: AppPalette.primaryInk,
                disabled: false
            ) {
                showFileImporter = true
            }
        }
    }

    // MARK: - Section 4: Storage & Cache

    private var storageAndCacheSection: some View {
        settingsCardSection(title: "存储与缓存") {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Image(systemName: "internaldrive")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(AppPalette.secondaryInk)
                        .frame(width: 24)
                    Text("离线章节缓存")
                        .font(.system(size: 15))
                        .foregroundColor(AppPalette.primaryInk)
                    Spacer()
                    Text(cacheSizeStr)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(AppPalette.secondaryInk)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)

                Divider().padding(.leading, 16)

                Button(role: .destructive) {
                    showClearAlert = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "trash")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(AppPalette.vermilion)
                            .frame(width: 24)
                        Text("清理离线章节缓存")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(AppPalette.vermilion)
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func settingsCardSection<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(AppTypography.bookTitle(size: 17, relativeTo: .headline))
                .foregroundColor(AppPalette.primaryInk)
                .padding(.horizontal, 4)

            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(AppPalette.solidCardBackground)
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(AppPalette.solidCardBorder, lineWidth: 1)
                        )
                )
        }
    }

    private func settingsActionRow(
        icon: String,
        title: String,
        color: Color,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(color)
                    .frame(width: 24)
                Text(title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(color)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1.0)
    }

    // MARK: - Backup & Cache Helpers (Preserved)

    private func prepareBackup(share: Bool) {
        backupTask?.cancel()
        let operation = UUID(); backupOperationID = operation
        let payload = storage.makeFullBackupPayload(includeSensitiveData: includeSensitiveBackupData)
        preparingBackup = true
        backupTask = Task {
            do {
                let result = try await backupExporter.prepare(payload)
                guard !Task.isCancelled, operation == backupOperationID else {
                    try? FileManager.default.removeItem(at: result.url)
                    return
                }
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

    private func presentBackupAlertAfterDismiss(_ message: String) {
        backupAlertTask?.cancel()
        backupAlertTask = Task { @MainActor in
            // Allow the preceding confirmation UIAlertController to finish dismissing before presenting the result alert.
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            backupAlertMessage = message
        }
    }

    private func restorePendingBackup() {
        guard let json = pendingRestoreJSON else { return }
        pendingRestoreJSON = nil
        let selectedSourcePolicy = sourcePolicy
        let selectedConfigPolicy = configPolicy
        backupTask?.cancel()
        let operation = UUID()
        backupOperationID = operation
        backupTask = Task {
            do {
                let payload: StorageManager.FullBackupPayload = try await Task.detached(priority: .userInitiated) {
                    let cleanJSON = json.hasPrefix("\u{FEFF}") ? String(json.dropFirst()) : json
                    guard let data = cleanJSON.data(using: .utf8) else {
                        throw NSError(domain: "LegadoReader", code: -10, userInfo: [NSLocalizedDescriptionKey: "备份文本编码无效"])
                    }
                    return try JSONDecoder().decode(StorageManager.FullBackupPayload.self, from: data)
                }.value
                guard !Task.isCancelled, operation == backupOperationID else { return }
                let result = try storage.restoreFromBackupPayload(
                    payload,
                    sourcePolicy: selectedSourcePolicy,
                    configPolicy: selectedConfigPolicy
                )
                presentBackupAlertAfterDismiss("恢复完成：已处理 \(result.booksCount) 本书和 \(result.sourcesCount) 个书源。")
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, operation == backupOperationID else { return }
                presentBackupAlertAfterDismiss("备份恢复失败：\(error.localizedDescription)")
            }
        }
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
