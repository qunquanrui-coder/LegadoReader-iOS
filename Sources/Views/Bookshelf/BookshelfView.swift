import SwiftUI
import UniformTypeIdentifiers

public enum BookshelfSortOrder: String, CaseIterable {
    case recent = "最近"
    case title = "书名"
}

private enum BookshelfAlert {
    case importNotice(String)
    case confirmRemoval(Book)

    var title: String {
        switch self {
        case .importNotice: return "本地导入提示"
        case .confirmRemoval: return "移出书架？"
        }
    }
}

public struct BookshelfView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appGlassTheme) private var glassTheme
    @ObservedObject var storage = StorageManager.shared
    @ObservedObject var speech = SpeechSynthesizerManager.shared
    @State private var selectedBook: Book?
    @State private var detailBook: Book?
    @State private var openWithAutoListen = false
    @State private var showingSearch = false
    @State private var isGridView = true
    @State private var sortOrder: BookshelfSortOrder = .recent
    @State private var selectedGroup: String = "全部"
    @State private var showLocalBookImporter = false
    @State private var isImportingLocalBook = false
    @State private var activeAlert: BookshelfAlert? = nil
    @State private var isCheckingUpdates = false
    @State private var updateStatusBanner: String? = nil
    @State private var shelfContainerWidth: CGFloat = 375
    @State private var topSafeAreaInset: CGFloat = 0
    @State private var trailingSafeAreaInset: CGFloat = 0
    @State private var showScrolledStatusShield = false

    // Adaptive column count per shelf row (6 on unfolded Duo inner screen, 4 on medium, 3 on iPhone / Duo outer cover)
    private var shelfColumnCount: Int {
        if shelfContainerWidth >= 660 { return 6 }
        if shelfContainerWidth >= 480 { return 4 }
        return 3
    }

    private var shelfGridSpacing: CGFloat {
        if shelfColumnCount >= 6 { return 18 }
        if shelfColumnCount >= 4 { return 16 }
        return 14
    }

    private var isWideLayout: Bool {
        shelfContainerWidth >= 560
    }

    private var availableShelfGroups: [String] {
        var groups = ["全部", "在追", "本地", "完本"]
        for book in storage.bookshelf {
            if let g = book.shelfGroup?.trimmingCharacters(in: .whitespacesAndNewlines),
               !g.isEmpty, !groups.contains(g) {
                groups.append(g)
            }
        }
        return groups
    }

    private func chunkedShelfRows(columns: Int) -> [[Book]] {
        let books = sortedShelfBooks
        guard columns > 0, !books.isEmpty else { return [] }
        return stride(from: 0, to: books.count, by: columns).map { start in
            Array(books[start..<min(start + columns, books.count)])
        }
    }

    private var sortedShelfBooks: [Book] {
        let filtered: [Book]
        switch selectedGroup {
        case "全部":
            filtered = storage.bookshelf
        case "本地":
            filtered = storage.bookshelf.filter { LocalBookStorage.isLocalBook($0) || $0.shelfGroup == "本地" }
        case "在追":
            filtered = storage.bookshelf.filter {
                $0.shelfGroup == "在追" || ($0.shelfGroup == nil && !LocalBookStorage.isLocalBook($0))
            }
        default:
            filtered = storage.bookshelf.filter { $0.shelfGroup == selectedGroup }
        }

        let pinned = filtered.filter { $0.isPinned == true }
        let unpinned = filtered.filter { $0.isPinned != true }

        switch sortOrder {
        case .recent:
            return pinned + unpinned
        case .title:
            let sortByTitle: (Book, Book) -> Bool = { $0.title.localizedCompare($1.title) == .orderedAscending }
            return pinned.sorted(by: sortByTitle) + unpinned.sorted(by: sortByTitle)
        }
    }

    public init() {}

    private func openBook(_ book: Book, startListening: Bool = false) {
        let isLocal = LocalBookStorage.isLocalBook(book)
        let fresh = storage.bookshelf.first(where: { $0.id == book.id })
            ?? storage.bookshelf.first(where: {
                $0.title == book.title && $0.author == book.author && LocalBookStorage.isLocalBook($0) == isLocal
            })
            ?? book
        openWithAutoListen = startListening
        storage.markBookAsRecentlyRead(fresh)
        selectedBook = storage.bookshelf.first(where: { $0.id == fresh.id })
            ?? storage.bookshelf.first(where: {
                $0.title == fresh.title && $0.author == fresh.author && LocalBookStorage.isLocalBook($0) == isLocal
            })
            ?? fresh
    }

    private func toggleAppearanceTone() {
        Haptics.selection()
        let current = storage.readerConfig.effectiveAppGlassTheme
        let wantDark = (colorScheme != .dark)
        let nextTheme = (current.isDark == wantDark) ? current : current.oppositeTonePeer
        storage.readerConfig.selectGlassTheme(nextTheme, followSystem: false)
        storage.saveConfig()
    }

    private func performShelfUpdateCheck() async {
        guard !isCheckingUpdates, !storage.bookshelf.isEmpty else { return }
        let hasOnlineBooks = storage.bookshelf.contains { !LocalBookStorage.isLocalBook($0) }
        guard hasOnlineBooks else {
            withAnimation { updateStatusBanner = "当前书架均为本地离线藏书，无需联网追更" }
            Task {
                try? await Task.sleep(nanoseconds: 2_400_000_000)
                withAnimation { updateStatusBanner = nil }
            }
            return
        }
        isCheckingUpdates = true
        withAnimation { updateStatusBanner = "正在检查线上藏书最新章节..." }
        let outcome = await storage.checkBookshelfUpdates()
        isCheckingUpdates = false
        withAnimation {
            if outcome.updated > 0 {
                updateStatusBanner = "追更完成：发现 \(outcome.updated) 本藏书有新章节"
            } else if outcome.checked > 0 {
                updateStatusBanner = "已检查 \(outcome.checked) 本藏书 · 当前均为最新章节"
            } else {
                updateStatusBanner = "网络繁忙，请稍后下拉重试"
            }
        }
        Task {
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            if !isCheckingUpdates {
                withAnimation { updateStatusBanner = nil }
            }
        }
    }

    public var body: some View {
        let _ = glassTheme
        let hasHeroBook = storage.mostRecentBook != nil
        NavigationStack {
            ZStack(alignment: .top) {
                AppPalette.canvasBackground
                    .ignoresSafeArea()

                if let recentBook = storage.mostRecentBook {
                    immersiveBookshelfScrollView(heroBook: recentBook)
                } else {
                    emptyBookshelfScrollView
                }

                // Duo Light-Mode frosted backing strictly behind top-right system clock/battery rail
                if hasHeroBook {
                    DuoRightStatusGlassPill(
                        trailingInset: trailingSafeAreaInset,
                        topInset: topSafeAreaInset
                    )
                }

                // Status-bar readability shield (covers y = 0...topSafeAreaInset cleanly on all devices)
                if hasHeroBook && topSafeAreaInset > 0 {
                    VStack(spacing: 0) {
                        Group {
                            if showScrolledStatusShield {
                                AppPalette.canvasBackground
                                    .opacity(0.96)
                                    .overlay(alignment: .bottom) {
                                        Rectangle()
                                            .fill(AppPalette.solidCardBorder.opacity(0.6))
                                            .frame(height: 0.5)
                                    }
                            } else {
                                LinearGradient(
                                    colors: [Color.black.opacity(0.45), Color.clear],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            }
                        }
                        .frame(height: topSafeAreaInset)
                        Spacer(minLength: 0)
                    }
                    .ignoresSafeArea(edges: .top)
                    .allowsHitTesting(false)
                    .animation(.easeOut(duration: 0.16), value: showScrolledStatusShield)
                }
            }
            .background(
                GeometryReader { geo in
                    Color.clear
                        .onAppear {
                            if geo.size.width > 0 { shelfContainerWidth = geo.size.width }
                            topSafeAreaInset = geo.safeAreaInsets.top
                            trailingSafeAreaInset = geo.safeAreaInsets.trailing
                        }
                        .onChange(of: geo.size.width) { newWidth in
                            if newWidth > 0 { shelfContainerWidth = newWidth }
                        }
                        .onChange(of: geo.safeAreaInsets.top) { newTop in
                            topSafeAreaInset = newTop
                        }
                        .onChange(of: geo.safeAreaInsets.trailing) { newTrailing in
                            trailingSafeAreaInset = newTrailing
                        }
                }
            )
            .safeAreaInset(edge: .bottom) {
                if speech.isSpeaking {
                    miniTTSPlayerBar
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)
                }
            }
            .navigationTitle(hasHeroBook ? "" : "云卷")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(hasHeroBook ? .hidden : .visible, for: .navigationBar)
            .toolbarBackground(AppPalette.canvasBackground, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                if !hasHeroBook {
                    ToolbarItem(placement: .navigationBarLeading) {
                        HStack(spacing: 8) {
                            Button {
                                Haptics.light()
                                showLocalBookImporter = true
                            } label: {
                                HStack(spacing: 4) {
                                    if isImportingLocalBook {
                                        ProgressView().scaleEffect(0.7)
                                    } else {
                                        AppIconView(.import, size: AppIconSize.button)
                                    }
                                    Text("导入")
                                        .font(.system(size: 13.5, weight: .semibold))
                                }
                                .foregroundColor(AppPalette.inkAccent)
                                .frame(minWidth: 44, minHeight: 44)
                            }
                            .disabled(isImportingLocalBook)

                            Button {
                                toggleAppearanceTone()
                            } label: {
                                AppIconView(.night, size: AppIconSize.toolbar)
                                    .foregroundColor(AppPalette.inkAccent)
                                    .frame(width: 44, height: 44)
                            }
                            .accessibilityLabel(colorScheme == .dark ? "切换浅色主题" : "切换深色主题")
                        }
                    }
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button {
                            Haptics.light()
                            showingSearch = true
                        } label: {
                            HStack(spacing: 4) {
                                AppIconView(.search, size: AppIconSize.button)
                                Text("搜书")
                                    .font(.system(size: 13.5, weight: .semibold))
                            }
                            .foregroundColor(AppPalette.inkAccent)
                        }
                    }
                }
            }
            .fileImporter(
                isPresented: $showLocalBookImporter,
                allowedContentTypes: [
                    .plainText,
                    UTType(filenameExtension: "epub") ?? .data
                ],
                allowsMultipleSelection: false
            ) { result in
                handleLocalBookImport(result)
            }
            .alert(
                activeAlert?.title ?? "",
                isPresented: Binding(
                    get: { activeAlert != nil },
                    set: { if !$0 { activeAlert = nil } }
                ),
                presenting: activeAlert
            ) { alert in
                switch alert {
                case .importNotice:
                    Button("好的", role: .cancel) {}
                case .confirmRemoval(let target):
                    Button(LocalBookStorage.isLocalBook(target) ? "确认移出并删除文件" : "确认移出", role: .destructive) {
                        storage.removeBookFromShelf(target)
                        Haptics.medium()
                    }
                    Button("取消", role: .cancel) {}
                }
            } message: { alert in
                switch alert {
                case .importNotice(let msg):
                    Text(msg)
                case .confirmRemoval(let target):
                    if LocalBookStorage.isLocalBook(target) {
                        Text("将《\(target.title)》移出书架，并永久删除本地导入的电子书文件数据、阅读进度、书签与批注，此操作不可撤销。")
                    } else {
                        Text("将《\(target.title)》移出书架，并一并清理离线章节缓存、阅读进度、书签与批注，此操作不可撤销。")
                    }
                }
            }
            .sheet(isPresented: $showingSearch) {
                SearchView(showsCloseButton: true)
            }
            .sheet(item: $detailBook) { book in
                NavigationStack {
                    BookDetailView(book: book)
                }
            }
            .fullScreenCover(item: $selectedBook) { book in
                ReaderView(book: book, startListeningImmediately: openWithAutoListen)
            }
        }
    }

    // MARK: - Immersive Bookshelf (Matches 01-书架-浅色 / 01-书架-深色 / 12-外屏书架)

    private func immersiveBookshelfScrollView(heroBook: Book) -> some View {
        let wide = isWideLayout
        let hPad: CGFloat = wide ? 28 : 16
        let contentTrailingPad: CGFloat = hPad + trailingSafeAreaInset
        return ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                ImmersiveHeader(
                    coverUrl: heroBook.coverUrl,
                    fallbackSeed: heroBook.title,
                    minHeight: (wide ? 356 : 276) + topSafeAreaInset
                ) {
                    VStack(alignment: .leading, spacing: wide ? 20 : 14) {
                        immersiveHeaderTopBar(wide: wide)

                        if let banner = updateStatusBanner {
                            HStack(spacing: 8) {
                                if isCheckingUpdates {
                                    ProgressView()
                                        .tint(.white)
                                        .scaleEffect(0.75)
                                } else {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundColor(AppPalette.immersiveHighlight)
                                }
                                Text(banner)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundColor(.white)
                                    .lineLimit(2)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Capsule().fill(Color.white.opacity(0.14)))
                            .overlay(Capsule().stroke(Color.white.opacity(0.24), lineWidth: 0.8))
                            .transition(.opacity)
                        }

                        immersiveHeroContent(book: heroBook, wide: wide)
                    }
                    .padding(.leading, hPad)
                    .padding(.trailing, contentTrailingPad)
                    .padding(.top, topSafeAreaInset + (wide ? 14 : 10))
                    .padding(.bottom, wide ? 42 : 38)
                }

                // Threshold sentinel for status-bar shield (flips boolean only on crossing, zero per-pixel state churn)
                PaperSheet(cornerRadius: 28, overlap: 20) {
                    VStack(alignment: .leading, spacing: wide ? 20 : 16) {
                        categoryAndControlsBar(wide: wide)
                            .padding(.leading, hPad)
                            .padding(.trailing, contentTrailingPad)
                            .padding(.top, 20)

                        if sortedShelfBooks.isEmpty {
                            ImmersiveEmptyStateView(
                                glyph: .shelf,
                                title: "「\(selectedGroup)」分组暂无藏书",
                                subtitle: selectedGroup == "本地"
                                    ? "可导入本地 .txt 或 .epub 电子书离线阅读"
                                    : "长按任意书架封面即可归类到此分组",
                                primaryActionTitle: selectedGroup == "本地" ? "导入本地书" : nil,
                                primaryAction: selectedGroup == "本地" ? { showLocalBookImporter = true } : nil
                            )
                            .padding(.leading, hPad)
                            .padding(.trailing, contentTrailingPad)
                        } else if isGridView {
                            let cols = shelfColumnCount
                            let gridSpacing = shelfGridSpacing
                            let rows = chunkedShelfRows(columns: cols)
                            LazyVStack(spacing: wide ? 24 : 18) {
                                ForEach(Array(rows.enumerated()), id: \.offset) { _, rowBooks in
                                    HStack(alignment: .top, spacing: gridSpacing) {
                                        ForEach(rowBooks) { book in
                                            BookshelfGridItem(book: book)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .contentShape(Rectangle())
                                                .onTapGesture {
                                                    openBook(book)
                                                }
                                                .contextMenu {
                                                    bookContextMenu(for: book)
                                                }
                                        }
                                        if rowBooks.count < cols {
                                            ForEach(0..<(cols - rowBooks.count), id: \.self) { _ in
                                                Color.clear
                                                    .frame(maxWidth: .infinity)
                                            }
                                        }
                                    }
                                }
                            }
                            .padding(.leading, hPad)
                            .padding(.trailing, contentTrailingPad)
                            .padding(.bottom, 36)
                        } else {
                            LazyVStack(spacing: 12) {
                                ForEach(sortedShelfBooks) { book in
                                    BookshelfListItem(book: book)
                                        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                        .onTapGesture {
                                            openBook(book)
                                        }
                                        .contextMenu {
                                            bookContextMenu(for: book)
                                        }
                                }
                            }
                            .padding(.leading, hPad)
                            .padding(.trailing, contentTrailingPad)
                            .padding(.bottom, 36)
                        }
                    }
                    .frame(minHeight: 360, alignment: .top)
                }
                .background(
                    GeometryReader { sheetGeo in
                        let minY = sheetGeo.frame(in: .named("bookshelfScroll")).minY
                        let shouldShield = minY <= max(topSafeAreaInset, 16)
                        Color.clear
                            .onAppear {
                                showScrolledStatusShield = shouldShield
                            }
                            .onChange(of: shouldShield) { next in
                                if showScrolledStatusShield != next {
                                    withAnimation(.easeOut(duration: 0.16)) {
                                        showScrolledStatusShield = next
                                    }
                                }
                            }
                    }
                )
            }
        }
        .ignoresSafeArea(edges: [.top, .trailing])
        .coordinateSpace(name: "bookshelfScroll")
        .refreshable {
            await performShelfUpdateCheck()
        }
    }

    @ViewBuilder
    private func immersiveHeaderTopBar(wide: Bool) -> some View {
        HStack(spacing: 8) {
            Text("云卷")
                .font(AppTypography.displayTitle(size: wide ? 26 : 22, relativeTo: .title2))
                .foregroundColor(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            Spacer(minLength: 8)

            if wide {
                HStack(spacing: 8) {
                    GlassPillButton(
                        title: isImportingLocalBook ? "导入中" : "导入",
                        height: 38,
                        accessibilityLabel: "导入本地书"
                    ) {
                        Haptics.light()
                        showLocalBookImporter = true
                    }
                    .disabled(isImportingLocalBook)

                    GlassPillButton(
                        title: colorScheme == .dark ? "浅色" : "深色",
                        height: 38,
                        accessibilityLabel: colorScheme == .dark ? "切换浅色主题" : "切换深色主题"
                    ) {
                        toggleAppearanceTone()
                    }

                    GlassPillButton(
                        title: isCheckingUpdates ? "刷新中" : "刷新",
                        height: 38,
                        accessibilityLabel: "追更检查"
                    ) {
                        Haptics.light()
                        Task { await performShelfUpdateCheck() }
                    }
                    .disabled(isCheckingUpdates)

                    GlassPillButton(
                        title: "搜书",
                        height: 38,
                        accessibilityLabel: "搜索小说"
                    ) {
                        Haptics.light()
                        showingSearch = true
                    }
                }
            } else {
                // Compact iPhone / Duo outer cover (matches 12-外屏书架 + More menu for Theme & Refresh)
                HStack(spacing: 6) {
                    GlassPillButton(
                        title: isImportingLocalBook ? "导入中" : "导入",
                        height: 38,
                        accessibilityLabel: "导入本地书"
                    ) {
                        Haptics.light()
                        showLocalBookImporter = true
                    }
                    .disabled(isImportingLocalBook)

                    GlassPillButton(
                        title: "搜书",
                        height: 38,
                        accessibilityLabel: "搜索小说"
                    ) {
                        Haptics.light()
                        showingSearch = true
                    }

                    Menu {
                        Button {
                            toggleAppearanceTone()
                        } label: {
                            Label(
                                colorScheme == .dark ? "切换浅色主题" : "切换深色主题",
                                systemImage: colorScheme == .dark ? "sun.max" : "moon.stars"
                            )
                        }
                        Button {
                            Haptics.light()
                            Task { await performShelfUpdateCheck() }
                        } label: {
                            Label("追更检查", systemImage: "arrow.clockwise")
                        }
                        .disabled(isCheckingUpdates)
                    } label: {
                        AppIconView(.more, size: AppIconSize.toolbar)
                            .foregroundColor(.white)
                            .frame(width: 38, height: 38)
                            .background(Circle().fill(Color.white.opacity(0.16)))
                            .overlay(Circle().stroke(Color.white.opacity(0.30), lineWidth: 1))
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("更多操作")
                }
            }
        }
    }

    private func immersiveHeroContent(book: Book, wide: Bool) -> some View {
        let savedPos = storage.getSavedReadingPosition(for: book)
        let chapIdx = max(book.currentChapterIndex, savedPos.chapterIndex)
        let paraNum = (savedPos.chapterIndex == chapIdx ? savedPos.paragraphIndex : (book.currentParagraphIndex ?? 0)) + 1
        let progressFraction: Double = book.totalChapters > 0
            ? min(1.0, max(0.02, Double(chapIdx + 1) / Double(book.totalChapters)))
            : 0.08
        let progressText = book.totalChapters > 0
            ? "\(chapIdx + 1) / \(book.totalChapters) 章"
            : "第 \(paraNum) 段"
        let chapterSubtitle = book.currentChapterTitle ?? "点击开始阅读第一章"

        return Group {
            if wide {
                HStack(alignment: .center, spacing: 28) {
                    Cover3D(
                        title: book.title,
                        author: book.author,
                        coverUrl: book.coverUrl,
                        width: 166,
                        height: 232,
                        elevation: .hero
                    )
                    .contentShape(Rectangle())
                    .onTapGesture {
                        Haptics.light()
                        openBook(book, startListening: false)
                    }

                    VStack(alignment: .leading, spacing: 11) {
                        Text("继续阅读")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(AppPalette.immersiveHighlight)

                        Text(book.title)
                            .font(AppTypography.displayTitle(size: 38, relativeTo: .largeTitle))
                            .foregroundColor(.white)
                            .lineLimit(2)
                            .minimumScaleFactor(0.68)

                        Text(chapterSubtitle)
                            .font(.system(size: 14.5))
                            .foregroundColor(Color.white.opacity(0.82))
                            .lineLimit(1)

                        HStack(spacing: 12) {
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(Color.white.opacity(0.20))
                                        .frame(height: 3.5)
                                    Capsule()
                                        .fill(AppPalette.immersiveHighlight)
                                        .frame(width: max(10, geo.size.width * progressFraction), height: 3.5)
                                }
                            }
                            .frame(maxWidth: 320, minHeight: 4, maxHeight: 4)

                            Text(progressText)
                                .font(.system(size: 12.5, weight: .medium, design: .rounded))
                                .foregroundColor(Color.white.opacity(0.76))
                                .monospacedDigit()
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .padding(.top, 4)

                        HStack(spacing: 12) {
                            Button {
                                Haptics.light()
                                openBook(book, startListening: false)
                            } label: {
                                Text("接着读")
                                    .frame(minWidth: 92)
                            }
                            .buttonStyle(.yunJuanImmersivePrimary)

                            GlassPillButton(
                                title: "续听",
                                glyph: .listen,
                                height: 44,
                                accessibilityLabel: "续听"
                            ) {
                                Haptics.medium()
                                openBook(book, startListening: true)
                            }
                        }
                        .padding(.top, 8)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                // Compact iPhone & Duo outer cover layout (matches 12-外屏书架.png, wraps cleanly on large Dynamic Type)
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .center, spacing: 16) {
                        Cover3D(
                            title: book.title,
                            author: book.author,
                            coverUrl: book.coverUrl,
                            width: 110,
                            height: 154,
                            elevation: .hero
                        )
                        .contentShape(Rectangle())
                        .onTapGesture {
                            Haptics.light()
                            openBook(book, startListening: false)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("继续阅读")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(AppPalette.immersiveHighlight)

                            Text(book.title)
                                .font(AppTypography.displayTitle(size: 24, relativeTo: .title2))
                                .foregroundColor(.white)
                                .lineLimit(2)
                                .minimumScaleFactor(0.74)

                            Text(chapterSubtitle)
                                .font(.system(size: 13))
                                .foregroundColor(Color.white.opacity(0.80))
                                .lineLimit(1)

                            Text(progressText)
                                .font(.system(size: 12, weight: .medium, design: .rounded))
                                .foregroundColor(Color.white.opacity(0.72))
                                .monospacedDigit()
                                .padding(.top, 2)

                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(Color.white.opacity(0.20))
                                        .frame(height: 3)
                                    Capsule()
                                        .fill(AppPalette.immersiveHighlight)
                                        .frame(width: max(8, geo.size.width * progressFraction), height: 3)
                                }
                            }
                            .frame(height: 3)
                            .padding(.top, 2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) {
                            Button {
                                Haptics.light()
                                openBook(book, startListening: false)
                            } label: {
                                Text("接着读")
                                    .lineLimit(1)
                            }
                            .buttonStyle(.yunJuanImmersivePrimary(fillsWidth: true))

                            GlassPillButton(
                                title: "续听",
                                glyph: .listen,
                                height: 44,
                                accessibilityLabel: "续听"
                            ) {
                                Haptics.medium()
                                openBook(book, startListening: true)
                            }
                            .frame(minWidth: 104)
                        }

                        VStack(spacing: 10) {
                            Button {
                                Haptics.light()
                                openBook(book, startListening: false)
                            } label: {
                                Text("接着读")
                                    .lineLimit(1)
                            }
                            .buttonStyle(.yunJuanImmersivePrimary(fillsWidth: true))

                            GlassPillButton(
                                title: "续听",
                                glyph: .listen,
                                height: 44,
                                fillsWidth: true,
                                accessibilityLabel: "续听"
                            ) {
                                Haptics.medium()
                                openBook(book, startListening: true)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - PaperSheet Category Underline Tabs & Sort / Grid-List Controls

    private func categoryAndControlsBar(wide: Bool) -> some View {
        HStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: wide ? 24 : 18) {
                    ForEach(availableShelfGroups, id: \.self) { group in
                        let active = (selectedGroup == group)
                        Button {
                            Haptics.light()
                            withAnimation(.easeInOut(duration: 0.18)) {
                                selectedGroup = group
                            }
                        } label: {
                            VStack(spacing: 6) {
                                Text(group)
                                    .font(.system(size: wide ? 16 : 15, weight: active ? .bold : .medium))
                                    .foregroundColor(active ? AppPalette.primaryInk : AppPalette.secondaryInk)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)

                                Capsule()
                                    .fill(active ? AppPalette.solidAccentFill : Color.clear)
                                    .frame(height: 2.5)
                            }
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if wide {
                HStack(spacing: 8) {
                    Button {
                        Haptics.light()
                        withAnimation(.easeInOut(duration: 0.2)) {
                            sortOrder = (sortOrder == .recent) ? .title : .recent
                        }
                    } label: {
                        Text("排序（\(sortOrder.rawValue)）")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundColor(AppPalette.secondaryInk)
                            .fixedSize(horizontal: true, vertical: false)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("切换排序，当前为\(sortOrder.rawValue)")

                    Text("·")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundColor(AppPalette.secondaryInk.opacity(0.6))

                    Button {
                        Haptics.light()
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isGridView.toggle()
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text("网格")
                                .font(.system(size: 13.5, weight: isGridView ? .semibold : .regular))
                                .foregroundColor(isGridView ? AppPalette.primaryInk : AppPalette.secondaryInk)
                            Text("/")
                                .font(.system(size: 12.5))
                                .foregroundColor(AppPalette.secondaryInk.opacity(0.6))
                            Text("列表")
                                .font(.system(size: 13.5, weight: !isGridView ? .semibold : .regular))
                                .foregroundColor(!isGridView ? AppPalette.primaryInk : AppPalette.secondaryInk)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isGridView ? "切换为列表视图" : "切换为网格视图")
                }
            } else {
                HStack(spacing: 2) {
                    Button {
                        Haptics.light()
                        withAnimation(.easeInOut(duration: 0.2)) {
                            sortOrder = (sortOrder == .recent) ? .title : .recent
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(AppPalette.secondaryInk)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("切换排序，当前为\(sortOrder.rawValue)")

                    Button {
                        Haptics.light()
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isGridView.toggle()
                        }
                    } label: {
                        Image(systemName: isGridView ? "list.bullet" : "square.grid.2x2")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(AppPalette.secondaryInk)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isGridView ? "切换为列表视图" : "切换为网格视图")
                }
            }
        }
    }

    // MARK: - Empty Bookshelf (Normal Navigation Bar + Unified Empty State)

    private var emptyBookshelfScrollView: some View {
        ScrollView(showsIndicators: false) {
            ImmersiveEmptyStateView(
                glyph: .shelf,
                title: "一卷云舒，清风自来",
                subtitle: "随应用提供 \(storage.bundledSourceCount) 个内置书源\n可按书名或作者搜索，站点可用性以联网结果为准",
                primaryActionTitle: "探索全网小说",
                primaryAction: {
                    Haptics.light()
                    showingSearch = true
                },
                secondaryActionTitle: "导入本地书",
                secondaryAction: {
                    Haptics.light()
                    showLocalBookImporter = true
                }
            )
            .padding(.top, 56)
            .padding(.horizontal, 16)
        }
    }

    // MARK: - Local Book Import

    private func handleLocalBookImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let err):
            activeAlert = .importNotice("选择文件失败：\(err.localizedDescription)")
        case .success(let urls):
            guard let url = urls.first else { return }
            isImportingLocalBook = true
            Task {
                do {
                    let parsed: ImportedLocalBookData = try await Task.detached(priority: .userInitiated) {
                        let accessed = url.startAccessingSecurityScopedResource()
                        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                           let fileSize = attrs[.size] as? NSNumber,
                           fileSize.int64Value > 120 * 1024 * 1024 {
                            throw LocalBookImportError.unreadableFile
                        }
                        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
                            throw LocalBookImportError.unreadableFile
                        }
                        let ext = url.pathExtension.lowercased()
                        let baseName = url.deletingPathExtension().lastPathComponent
                        switch ext {
                        case "txt":
                            return try LocalBookImporter.parseTXT(data: data, fileName: baseName)
                        case "epub":
                            return try LocalBookImporter.parseEPUB(data: data, fileName: baseName)
                        default:
                            throw LocalBookImportError.unsupportedFormat
                        }
                    }.value
                    let book = Book(
                        title: parsed.title,
                        author: parsed.author,
                        intro: parsed.intro,
                        latestChapter: parsed.chapters.last?.title,
                        sourceUrl: LocalBookStorage.localSourceURL,
                        sourceName: "本地藏书",
                        bookUrl: "local://book/\(LocalBookStorage.stableBookKey(title: parsed.title, author: parsed.author))",
                        currentChapterIndex: 0,
                        currentChapterTitle: parsed.chapters.first?.title,
                        lastReadTime: Date(),
                        totalChapters: parsed.chapters.count,
                        shelfGroup: "本地"
                    )
                    // Resolve target bookId BEFORE writing disk files atomically off MainActor, then add to shelf only on success
                    let targetBookId = storage.bookshelf.first(where: {
                        $0.id == book.id
                            || ($0.title == book.title && $0.author == book.author && LocalBookStorage.isLocalBook($0))
                    })?.id ?? book.id
                    try await Task.detached(priority: .userInitiated) {
                        try LocalBookStorage.shared.writeBookFiles(bookId: targetBookId, imported: parsed)
                    }.value
                    let saved = storage.addBookToShelf(book)
                    if saved.id != targetBookId {
                        try await Task.detached(priority: .userInitiated) {
                            try LocalBookStorage.shared.writeBookFiles(bookId: saved.id, imported: parsed)
                        }.value
                    }
                    _ = storage.saveCachedToc(for: saved, chapters: parsed.chapters, complete: true)
                    isImportingLocalBook = false
                    activeAlert = .importNotice("导入成功：《\(saved.title)》共解析 \(parsed.chapters.count) 章，已加入本地书架。")
                } catch {
                    isImportingLocalBook = false
                    activeAlert = .importNotice(error.localizedDescription)
                }
            }
        }
    }

    // MARK: - Detached Mini TTS Player Bar (Section 11: Deep Ink + Mini Cover + Play/Close)

    private var miniTTSPlayerBar: some View {
        let activeBook = speech.context?.book ?? storage.mostRecentBook
        let titleText = speech.currentBookTitle.isEmpty ? (activeBook?.title ?? "正在听书") : speech.currentBookTitle
        let subtitleText = speech.currentChapterTitle.isEmpty
            ? (speech.activeSpeakerLabel.isEmpty ? speech.selectedVoice.shortName : speech.activeSpeakerLabel)
            : speech.currentChapterTitle

        return HStack(spacing: 12) {
            if let book = activeBook {
                Cover3D(
                    title: book.title,
                    author: book.author,
                    coverUrl: book.coverUrl,
                    width: 32,
                    height: 44,
                    elevation: .compact
                )
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(titleText)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    SpeechWaveformView(
                        isActive: speech.isSpeaking && !speech.isPaused && !speech.isLoadingAudio,
                        barColor: AppPalette.immersiveHighlight,
                        barCount: 4
                    )
                }
                Text(subtitleText)
                    .font(.system(size: 11.5))
                    .foregroundColor(Color.white.opacity(0.68))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
                if let book = activeBook {
                    openBook(book)
                }
            }

            HStack(spacing: 4) {
                Button {
                    speech.resumeOrPause()
                } label: {
                    Image(systemName: speech.isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(AppPalette.immersivePrimaryText)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(AppPalette.immersivePrimaryFill))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(speech.isPaused ? "继续听书" : "暂停听书")

                Button {
                    speech.stop()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(Color.white.opacity(0.78))
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(Color.white.opacity(0.12)))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭听书条")
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(AppPalette.deepInkHUD)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 0.8)
        )
        .shadow(color: Color.black.opacity(0.28), radius: 14, x: 0, y: 6)
    }

    // MARK: - Context Menu

    @ViewBuilder
    private func bookContextMenu(for book: Book) -> some View {
        Button {
            openBook(book, startListening: false)
        } label: {
            Label("立即阅读", systemImage: "book.fill")
        }
        Button {
            openBook(book, startListening: true)
        } label: {
            Label("立即听书 (多角色剧场)", systemImage: "headphones")
        }
        Button {
            detailBook = book
        } label: {
            Label("书籍详情与目录", systemImage: "info.circle")
        }
        Divider()
        Button {
            Haptics.medium()
            storage.togglePin(for: book)
        } label: {
            Label(book.isPinned == true ? "取消置顶" : "置顶书架", systemImage: book.isPinned == true ? "pin.slash" : "pin.fill")
        }
        Menu {
            ForEach(["在追", "完本", "囤书", "本地"], id: \.self) { grp in
                Button {
                    Haptics.light()
                    storage.setShelfGroup(grp, for: book)
                } label: {
                    HStack {
                        Text(grp)
                        if book.shelfGroup == grp { Image(systemName: "checkmark") }
                    }
                }
            }
            Button("清除分组") {
                Haptics.light()
                storage.setShelfGroup(nil, for: book)
            }
        } label: {
            Label("移至分组", systemImage: "folder")
        }
        Divider()
        Button(role: .destructive) {
            Haptics.warning()
            activeAlert = .confirmRemoval(book)
        } label: {
            Label("移出书架", systemImage: "trash")
        }
    }
}

// MARK: - Grid Book Card (Matches 01-书架-浅色 / 01-书架-深色 / 12-外屏书架)

struct BookshelfGridCoverCell: View {
    @Environment(\.appGlassTheme) private var glassTheme
    let book: Book

    var body: some View {
        let _ = glassTheme
        ZStack(alignment: .topTrailing) {
            Cover3D(
                title: book.title,
                author: book.author,
                coverUrl: book.coverUrl,
                elevation: .card
            )

            if book.hasUnreadUpdate == true {
                Circle()
                    .fill(AppPalette.solidVermilionBadge)
                    .frame(width: 12, height: 12)
                    .overlay(
                        Circle()
                            .stroke(AppPalette.canvasBackground, lineWidth: 1.5)
                    )
                    .offset(x: 4, y: -4)
                    .accessibilityLabel("有更新")
            } else if book.isPinned == true {
                Image(systemName: "pin.fill")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(.white)
                    .padding(4)
                    .background(AppPalette.solidAccentFill)
                    .clipShape(Circle())
                    .offset(x: 3, y: -4)
                    .accessibilityLabel("已置顶")
            } else if LocalBookStorage.isLocalBook(book) {
                Text("本地")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(AppPalette.solidCeladonBadge)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .offset(x: 3, y: -4)
            }
        }
    }
}

struct BookshelfGridCaptionCell: View {
    @Environment(\.appGlassTheme) private var glassTheme
    let book: Book

    private var subtitleText: String {
        if book.totalChapters > 0 {
            let pct = min(100, max(1, Int((Double(book.currentChapterIndex + 1) / Double(book.totalChapters)) * 100)))
            return "已读 \(pct)%"
        }
        if let ch = book.currentChapterTitle, !ch.isEmpty {
            return ch
        }
        return book.author.isEmpty ? "尚未开始" : book.author
    }

    var body: some View {
        let _ = glassTheme
        VStack(alignment: .leading, spacing: 3) {
            Text(book.title)
                .font(AppTypography.bookTitle(size: 13.5, relativeTo: .footnote))
                .lineLimit(1)
                .foregroundColor(AppPalette.primaryInk)

            Text(subtitleText)
                .font(.system(size: 11.5))
                .lineLimit(1)
                .foregroundColor(AppPalette.secondaryInk)
        }
    }
}

struct BookshelfGridItem: View {
    let book: Book

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            BookshelfGridCoverCell(book: book)
            BookshelfGridCaptionCell(book: book)
        }
    }
}

// MARK: - List Book Card (Matches 11-搜索结果 Card Language)

struct BookshelfListItem: View {
    @Environment(\.appGlassTheme) private var glassTheme
    let book: Book

    private var progressFraction: Double {
        guard book.totalChapters > 0 else { return 0 }
        return min(1.0, max(0.03, Double(book.currentChapterIndex + 1) / Double(book.totalChapters)))
    }

    private var progressPercentText: String? {
        guard book.totalChapters > 0 else { return nil }
        let pct = min(100, max(1, Int((Double(book.currentChapterIndex + 1) / Double(book.totalChapters)) * 100)))
        return "已读 \(pct)%"
    }

    var body: some View {
        let _ = glassTheme
        HStack(spacing: 14) {
            Cover3D(
                title: book.title,
                author: book.author,
                coverUrl: book.coverUrl,
                width: 56,
                height: 78,
                elevation: .compact
            )

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    if book.isPinned == true {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(AppPalette.inkAccent)
                            .accessibilityLabel("已置顶")
                    }
                    Text(book.title)
                        .font(AppTypography.displayTitle(size: 16.5, relativeTo: .headline))
                        .foregroundColor(AppPalette.primaryInk)
                        .lineLimit(1)

                    if book.hasUnreadUpdate == true {
                        Text("有更新")
                            .font(.system(size: 9.5, weight: .bold))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundColor(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(AppPalette.solidVermilionBadge)
                            .clipShape(Capsule())
                    }

                    Spacer(minLength: 4)

                    if let pctText = progressPercentText {
                        Text(pctText)
                            .font(.system(size: 11.5, weight: .medium, design: .rounded))
                            .foregroundColor(AppPalette.secondaryInk)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }

                HStack(spacing: 6) {
                    Text(book.author.isEmpty ? "佚名" : book.author)
                        .font(.system(size: 12.5))
                        .foregroundColor(AppPalette.secondaryInk)
                        .lineLimit(1)

                    Text("·")
                        .foregroundColor(AppPalette.secondaryInk.opacity(0.5))

                    Text(book.sourceName)
                        .font(.system(size: 11.5))
                        .foregroundColor(AppPalette.secondaryInk)
                        .lineLimit(1)
                }

                Text(book.currentChapterTitle ?? "尚未开始阅读")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(AppPalette.inkAccent)
                    .lineLimit(1)

                if book.totalChapters > 0 {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(AppPalette.solidCardBorder)
                                .frame(height: 3)
                            Capsule()
                                .fill(AppPalette.solidAccentFill)
                                .frame(width: max(8, geo.size.width * progressFraction), height: 3)
                        }
                    }
                    .frame(height: 3)
                    .padding(.top, 2)
                }
            }

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundColor(AppPalette.secondaryInk.opacity(0.5))
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(AppPalette.solidCardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(AppPalette.solidCardBorder, lineWidth: 1)
        )
    }
}
