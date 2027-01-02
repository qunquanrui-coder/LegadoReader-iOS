import SwiftUI
import UniformTypeIdentifiers

public enum BookshelfSortOrder: String, CaseIterable {
    case recent = "最近"
    case title = "书名"
}

/// The shelf knows the current chapter, not how much of its text has been read.
struct ShelfChapterPosition {
    let number: Int
    let total: Int

    init?(index: Int, total: Int) {
        guard total > 0, index >= 0, index < total else { return nil }
        self.number = index + 1
        self.total = total
    }

    var fraction: Double { Double(number) / Double(total) }
    var showsBar: Bool { total > 1 }
    var caption: String { total == 1 ? "全 1 章" : "第 \(number) 章" }
    var compact: String {
        number == 1 || number == total ? caption : "\(Int(fraction * 100))%"
    }
    var detail: String { "\(number) / \(total) 章" }
}

private enum BookshelfAlert {
    case importNotice(String)
    case confirmRemoval(Book)
    case confirmBatchRemoval([Book])

    var title: String {
        switch self {
        case .importNotice: return "本地导入提示"
        case .confirmRemoval: return "移出书架？"
        case .confirmBatchRemoval(let books): return "批量移出 \(books.count) 本藏书？"
        }
    }
}

public struct BookshelfView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
    @State private var updateBannerTask: Task<Void, Never>? = nil
    @State private var shelfContainerWidth: CGFloat = 375
    @State private var topSafeAreaInset: CGFloat = 0
    @State private var trailingSafeAreaInset: CGFloat = 0
    @State private var showScrolledStatusShield = false
    @State private var showShelfSearchBar = false
    @State private var shelfSearchText = ""
    @State private var isBatchManaging = false
    @State private var selectedBookIDs: Set<String> = []

    // Adaptive column count per shelf row (6 on unfolded Duo inner screen, 4 on medium, 3 on iPhone / Duo outer cover)
    private var shelfColumnCount: Int {
        if shelfTypeSize.isAccessibilitySize { return shelfContainerWidth >= 560 ? 3 : 2 }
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

    private var sortedShelfBooks: [Book] {
        let groupFiltered: [Book]
        switch selectedGroup {
        case "全部":
            groupFiltered = storage.bookshelf
        case "本地":
            groupFiltered = storage.bookshelf.filter { LocalBookStorage.isLocalBook($0) || $0.shelfGroup == "本地" }
        case "在追":
            groupFiltered = storage.bookshelf.filter {
                $0.shelfGroup == "在追" || ($0.shelfGroup == nil && !LocalBookStorage.isLocalBook($0))
            }
        default:
            groupFiltered = storage.bookshelf.filter { $0.shelfGroup == selectedGroup }
        }

        let query = shelfSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered: [Book]
        if query.isEmpty {
            filtered = groupFiltered
        } else {
            filtered = groupFiltered.filter { book in
                book.title.localizedCaseInsensitiveContains(query)
                    || book.author.localizedCaseInsensitiveContains(query)
                    || book.sourceName.localizedCaseInsensitiveContains(query)
            }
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

    private var selectedBatchBooks: [Book] {
        sortedShelfBooks.filter { selectedBookIDs.contains($0.id) }
    }

    private func toggleBatchSelection(_ book: Book) {
        Haptics.selection()
        if selectedBookIDs.contains(book.id) {
            selectedBookIDs.remove(book.id)
        } else {
            selectedBookIDs.insert(book.id)
        }
    }

    private func exitBatchManagement() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
            isBatchManaging = false
            selectedBookIDs.removeAll()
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
        let wantDark = (colorScheme != .dark)
        let nextTheme = storage.readerConfig.effectiveAppGlassTheme.matchingTone(isDark: wantDark)
        storage.readerConfig.selectGlassTheme(nextTheme, followSystem: false)
        storage.saveConfig()
    }

    private func scheduleBannerClear(after nanoseconds: UInt64) {
        updateBannerTask?.cancel()
        updateBannerTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: nanoseconds)
            guard !Task.isCancelled, !isCheckingUpdates else { return }
            withAnimation(reduceMotion ? nil : .default) { updateStatusBanner = nil }
        }
    }

    private func performShelfUpdateCheck() async {
        guard !isCheckingUpdates, !storage.bookshelf.isEmpty else { return }
        updateBannerTask?.cancel()
        let hasOnlineBooks = storage.bookshelf.contains { !LocalBookStorage.isLocalBook($0) }
        guard hasOnlineBooks else {
            withAnimation(reduceMotion ? nil : .default) { updateStatusBanner = "当前书架均为本地离线藏书，无需联网追更" }
            scheduleBannerClear(after: 2_400_000_000)
            return
        }
        isCheckingUpdates = true
        withAnimation(reduceMotion ? nil : .default) { updateStatusBanner = "正在检查线上藏书最新章节..." }
        let outcome = await storage.checkBookshelfUpdates()
        isCheckingUpdates = false
        withAnimation(reduceMotion ? nil : .default) {
            if outcome.updated > 0 {
                updateStatusBanner = "追更完成：发现 \(outcome.updated) 本藏书有新章节"
            } else if outcome.checked > 0 {
                updateStatusBanner = "已检查 \(outcome.checked) 本藏书 · 当前均为最新章节"
            } else {
                updateStatusBanner = "网络繁忙，请稍后下拉重试"
            }
        }
        scheduleBannerClear(after: 2_800_000_000)
    }

    public var body: some View {
        let _ = glassTheme
        let hasHeroBook = storage.mostRecentBook != nil
        NavigationStack {
            ZStack(alignment: .top) {
                AppPalette.canvasBackground.ignoresSafeArea()

                if let recentBook = storage.mostRecentBook {
                    immersiveBookshelfScrollView(heroBook: recentBook)
                } else {
                    emptyBookshelfScrollView
                }

                // Subtle top safe-area readability shield when scrolled
                if hasHeroBook && topSafeAreaInset > 0 && showScrolledStatusShield {
                    VStack(spacing: 0) {
                        AppPalette.canvasBackground
                            .opacity(0.94)
                            .overlay(alignment: .bottom) {
                                Rectangle()
                                    .fill(AppPalette.solidCardBorder)
                                    .frame(height: 0.5)
                            }
                            .frame(height: topSafeAreaInset)
                        Spacer(minLength: 0)
                    }
                    .ignoresSafeArea(edges: .top)
                    .allowsHitTesting(false)
                    .transition(.opacity)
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
                VStack(spacing: 8) {
                    if isBatchManaging {
                        batchManagementBar
                            .padding(.leading, 16)
                            .padding(.trailing, 16 + trailingSafeAreaInset)
                    } else if speech.isSpeaking {
                        miniTTSPlayerBar
                            .padding(.leading, 16)
                            .padding(.trailing, 16 + trailingSafeAreaInset)
                    }
                }
                .padding(.bottom, 8)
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
                                Group {
                                    if colorScheme == .dark {
                                        Image(systemName: "sun.max")
                                            .font(.system(size: 18, weight: .medium))
                                    } else {
                                        AppIconView(.night, size: AppIconSize.toolbar)
                                    }
                                }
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
                case .confirmBatchRemoval(let targets):
                    Button("确认移出 \(targets.count) 本", role: .destructive) {
                        storage.removeBooksFromShelf(targets)
                        Haptics.medium()
                        exitBatchManagement()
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
                case .confirmBatchRemoval(let targets):
                    let localCount = targets.filter { LocalBookStorage.isLocalBook($0) }.count
                    if localCount > 0 {
                        Text("将所选 \(targets.count) 本藏书（含 \(localCount) 本本地导入书）移出书架，并永久清理其离线文件、缓存、进度、书签与批注，此操作不可撤销。")
                    } else {
                        Text("将所选 \(targets.count) 本藏书移出书架，并清理离线章节缓存、阅读进度、书签与批注，此操作不可撤销。")
                    }
                }
            }
            .onChange(of: storage.bookshelf.map(\.id)) { ids in
                let idSet = Set(ids)
                selectedBookIDs = selectedBookIDs.intersection(idSet)
                if ids.isEmpty && isBatchManaging {
                    isBatchManaging = false
                }
                if !availableShelfGroups.contains(selectedGroup) {
                    selectedGroup = "全部"
                }
            }
            .onChange(of: availableShelfGroups) { groups in
                if !groups.contains(selectedGroup) {
                    selectedGroup = "全部"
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
            .onDisappear {
                updateBannerTask?.cancel()
                updateBannerTask = nil
            }
        }
    }

    // MARK: - Bookshelf

    private func immersiveBookshelfScrollView(heroBook: Book) -> some View {
        let wide = isWideLayout
        let books = sortedShelfBooks
        let hPad: CGFloat = wide ? 28 : 16
        let contentTrailingPad: CGFloat = hPad + trailingSafeAreaInset
        return ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: wide ? 22 : 16) {
                immersiveHeaderTopBar(wide: wide)
                    .padding(.top, topSafeAreaInset + (wide ? 14 : 10))

                if let banner = updateStatusBanner {
                    HStack(spacing: 8) {
                        if isCheckingUpdates {
                            ProgressView()
                                .tint(AppPalette.inkAccent)
                                .scaleEffect(0.75)
                        } else {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(AppPalette.inkAccent)
                        }
                        Text(banner)
                            .font(AppTypography.label(size: 12.5, bold: false, relativeTo: .footnote))
                            .foregroundColor(AppPalette.primaryInk)
                            .lineLimit(2)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .paperPanel(radius: 16)
                    .transition(.opacity)
                }

                immersiveHeroContent(book: heroBook, wide: wide)
                    .padding(wide ? 22 : 16)
                    .paperPanel(radius: 20)
                    .background(
                        GeometryReader { heroGeo in
                            let minY = heroGeo.frame(in: .named("bookshelfScroll")).minY
                            let shouldShield = minY < topSafeAreaInset - 12
                            Color.clear
                                .onAppear { showScrolledStatusShield = shouldShield }
                                .onChange(of: shouldShield) { next in
                                    if showScrolledStatusShield != next {
                                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                                            showScrolledStatusShield = next
                                        }
                                    }
                                }
                        }
                    )

                categoryAndControlsBar(wide: wide)

                if showShelfSearchBar {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(AppPalette.inkAccent)
                        TextField("在当前书架筛选书名、作者或书源…", text: $shelfSearchText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 14))
                            .submitLabel(.done)
                        if !shelfSearchText.isEmpty {
                            Button {
                                shelfSearchText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(.secondary)
                            }
                            .accessibilityLabel("清空书架筛选")
                        }
                        Button("取消") {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                                shelfSearchText = ""
                                showShelfSearchBar = false
                            }
                        }
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(AppPalette.inkAccent)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(AppPalette.solidCardBackground)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(AppPalette.solidCardBorder, lineWidth: 1)
                            )
                    )
                    .transition(.opacity)
                }

                if books.isEmpty {
                    let isFiltering = !shelfSearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ImmersiveEmptyStateView(
                        glyph: isFiltering ? .search : .shelf,
                        title: isFiltering ? "书架中未找到「\(shelfSearchText)」" : "「\(selectedGroup)」分组暂无藏书",
                        subtitle: isFiltering
                            ? "可清空筛选条件，或点击右上角搜书全网查找"
                            : (selectedGroup == "本地"
                                ? "可导入本地 .txt 或 .epub 电子书离线阅读"
                                : "长按任意书架封面即可归类到此分组"),
                        primaryActionTitle: isFiltering ? "清空筛选" : (selectedGroup == "本地" && !isImportingLocalBook ? "导入本地书" : nil),
                        primaryAction: isFiltering
                            ? { shelfSearchText = "" }
                            : (selectedGroup == "本地" ? { showLocalBookImporter = true } : nil)
                    )
                } else if isGridView {
                    let columns = Array(repeating: GridItem(.flexible(), spacing: shelfGridSpacing,
                                                          alignment: .topLeading), count: shelfColumnCount)
                    LazyVGrid(columns: columns, alignment: .leading, spacing: wide ? 24 : 18) {
                        ForEach(books) { book in
                            let savedChapterIdx = storage.getSavedReadingPosition(for: book).chapterIndex
                            let isSelected = selectedBookIDs.contains(book.id)
                            Button {
                                if isBatchManaging {
                                    toggleBatchSelection(book)
                                } else {
                                    openBook(book)
                                }
                            } label: {
                                BookshelfGridItem(
                                    book: book,
                                    savedChapterIndex: savedChapterIdx,
                                    isBatchManaging: isBatchManaging,
                                    isSelected: isSelected
                                )
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .contextMenu { if !isBatchManaging { bookContextMenu(for: book) } }
                        }
                    }
                    .padding(.bottom, 36)
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(books) { book in
                            let savedChapterIdx = storage.getSavedReadingPosition(for: book).chapterIndex
                            let isSelected = selectedBookIDs.contains(book.id)
                            Button {
                                if isBatchManaging {
                                    toggleBatchSelection(book)
                                } else {
                                    openBook(book)
                                }
                            } label: {
                                BookshelfListItem(
                                    book: book,
                                    savedChapterIndex: savedChapterIdx,
                                    isBatchManaging: isBatchManaging,
                                    isSelected: isSelected
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .contextMenu { if !isBatchManaging { bookContextMenu(for: book) } }
                        }
                    }
                    .padding(.bottom, 36)
                }
            }
            .padding(.leading, hPad)
            .padding(.trailing, contentTrailingPad)
            .frame(maxWidth: .infinity, alignment: .topLeading)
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
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("云卷")
                    .font(AppTypography.displayTitle(size: wide ? 30 : 25, relativeTo: .largeTitle))
                    .foregroundColor(AppPalette.primaryInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                OrientalSealBadge("藏")
                    .accessibilityHidden(true)

                if wide {
                    Text("藏书 · \(storage.bookshelf.count) 册")
                        .font(AppTypography.label(size: 12.5, bold: false, relativeTo: .footnote))
                        .foregroundColor(AppPalette.secondaryInk)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            if wide {
                HStack(spacing: 6) {
                    EditorialGlassPillButton(
                        title: isImportingLocalBook ? "导入中" : "导入",
                        glyph: .import,
                        height: 38,
                        accessibilityLabel: "导入本地书"
                    ) {
                        Haptics.light()
                        showLocalBookImporter = true
                    }
                    .disabled(isImportingLocalBook)

                    EditorialGlassPillButton(
                        title: colorScheme == .dark ? "浅色" : "深色",
                        glyph: colorScheme == .dark ? nil : .night,
                        systemImage: colorScheme == .dark ? "sun.max" : nil,
                        height: 38,
                        accessibilityLabel: colorScheme == .dark ? "切换浅色主题" : "切换深色主题"
                    ) {
                        toggleAppearanceTone()
                    }

                    EditorialGlassPillButton(
                        glyph: .refresh,
                        height: 38,
                        accessibilityLabel: "追更检查"
                    ) {
                        Haptics.light()
                        Task { await performShelfUpdateCheck() }
                    }
                    .disabled(isCheckingUpdates)

                    EditorialGlassPillButton(
                        glyph: .search,
                        height: 38,
                        accessibilityLabel: "搜索小说"
                    ) {
                        Haptics.light()
                        showingSearch = true
                    }
                }
            } else {
                HStack(spacing: 0) {
                    Button {
                        Haptics.light()
                        showLocalBookImporter = true
                    } label: {
                        Image(systemName: isImportingLocalBook ? "hourglass" : "plus")
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(isImportingLocalBook ? "正在导入" : "导入本地书")
                    .disabled(isImportingLocalBook)

                    Button {
                        Haptics.light()
                        showingSearch = true
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("搜索小说")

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
                        AppIconView(.more, size: 18)
                            .foregroundColor(AppPalette.primaryInk)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("更多操作")
                }
                .foregroundColor(AppPalette.primaryInk)
            }
        }
    }

    @Environment(\.dynamicTypeSize) private var shelfTypeSize

    private var useStackedHero: Bool {
        shelfTypeSize >= .xLarge || shelfContainerWidth < 375
    }

    private func immersiveHeroContent(book: Book, wide: Bool) -> some View {
        let savedPos = storage.getSavedReadingPosition(for: book)
        let position = ShelfChapterPosition(index: savedPos.chapterIndex, total: book.totalChapters)
        let paragraph = min(Int.max - 1, max(0, savedPos.paragraphIndex)) + 1
        let progressText = position.map { $0.showsBar ? $0.detail : "全 1 章 · 第 \(paragraph) 段" } ?? "第 \(paragraph) 段"
        let chapterSubtitle = savedPos.chapterIndex == book.currentChapterIndex
            ? (book.currentChapterTitle ?? position?.caption ?? "从第一章开始")
            : (position?.caption ?? "继续阅读")

        return Group {
            if wide {
                HStack(alignment: .center, spacing: 26) {
                    Button {
                        Haptics.light()
                        openBook(book, startListening: false)
                    } label: {
                        Cover3D(title: book.title, author: book.author, coverUrl: book.coverUrl,
                                width: 118, height: 166, elevation: .hero)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("继续阅读《\(book.title)》")

                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Text("最近阅读")
                                .font(.caption.weight(.medium))
                                .foregroundColor(AppPalette.secondaryInk)

                            if !book.author.isEmpty {
                                Text(book.author)
                                    .font(AppTypography.label(size: 12.5, bold: false, relativeTo: .footnote))
                                    .foregroundColor(AppPalette.secondaryInk)
                                    .lineLimit(1)
                            }
                        }

                        Text(book.title)
                            .font(AppTypography.displayTitle(size: 27, relativeTo: .title))
                            .foregroundColor(AppPalette.primaryInk)
                            .lineLimit(2)
                            .minimumScaleFactor(0.74)

                        Text(chapterSubtitle)
                            .font(AppTypography.body(size: 13.5, relativeTo: .subheadline))
                            .foregroundColor(AppPalette.secondaryInk)
                            .lineLimit(1)

                        HStack(spacing: 12) {
                            if let position, position.showsBar {
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule()
                                            .fill(AppPalette.primaryInk.opacity(0.10))
                                            .frame(height: 4.5)
                                        Capsule()
                                            .fill(AppPalette.celadon)
                                            .frame(width: geo.size.width * position.fraction, height: 4.5)
                                    }
                                }
                                .frame(maxWidth: 280, minHeight: 5, maxHeight: 5)
                            }

                            Text(progressText)
                                .font(AppTypography.label(size: 12, bold: false, relativeTo: .caption))
                                .foregroundColor(AppPalette.secondaryInk)
                                .monospacedDigit()
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .padding(.top, 2)

                        HStack(spacing: 10) {
                            Button {
                                Haptics.light()
                                openBook(book, startListening: false)
                            } label: {
                                Text("继续阅读")
                                    .frame(minWidth: 88)
                            }
                            .buttonStyle(.yunJuanPrimary)
                            .accessibilityIdentifier("bookshelf.hero.continueReading")

                            EditorialGlassPillButton(
                                title: "续听",
                                glyph: .listen,
                                height: 44,
                                accessibilityLabel: "续听"
                            ) {
                                Haptics.medium()
                                openBook(book, startListening: true)
                            }

                            EditorialGlassPillButton(
                                title: "详情目录",
                                height: 44,
                                accessibilityLabel: "查看书籍详情与目录"
                            ) {
                                Haptics.light()
                                detailBook = book
                            }
                        }
                        .padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                let layout = useStackedHero
                    ? AnyLayout(VStackLayout(spacing: 12))
                    : AnyLayout(HStackLayout(spacing: 14))
                layout {
                    Button {
                        Haptics.light()
                        openBook(book, startListening: false)
                    } label: {
                        Cover3D(title: book.title, author: book.author, coverUrl: book.coverUrl,
                                width: 88, height: 126, elevation: .hero)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("继续阅读《\(book.title)》")

                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            Haptics.light()
                            detailBook = book
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(book.title)
                                    .font(AppTypography.displayTitle(size: 21, relativeTo: .title3))
                                    .foregroundColor(AppPalette.primaryInk)
                                    .lineLimit(2)
                                    .minimumScaleFactor(0.78)

                                Text(chapterSubtitle)
                                    .font(AppTypography.body(size: 12.5, relativeTo: .footnote))
                                    .foregroundColor(AppPalette.secondaryInk)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("查看书籍详情与目录")

                        HStack(spacing: 8) {
                            if let position, position.showsBar {
                                ProgressView(value: position.fraction)
                                    .tint(AppPalette.celadon)
                                    .accessibilityHidden(true)
                            }
                            Text(position?.compact ?? progressText)
                                .font(.caption.monospacedDigit())
                                .foregroundColor(AppPalette.secondaryInk)
                                .accessibilityLabel(progressText)
                        }
                        HStack(spacing: 6) {
                            Button {
                                Haptics.light()
                                openBook(book, startListening: false)
                            } label: {
                                Text("继续阅读")
                                    .lineLimit(1)
                            }
                            .buttonStyle(.yunJuanPrimary(fillsWidth: true))
                            .accessibilityIdentifier("bookshelf.hero.continueReading")

                            EditorialGlassPillButton(
                                glyph: .listen,
                                height: 44,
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

    private func categoryAndControlsBar(wide: Bool) -> some View {
        HStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(availableShelfGroups, id: \.self) { group in
                        let active = (selectedGroup == group)
                        Button {
                            Haptics.light()
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                                selectedGroup = group
                            }
                        } label: {
                            Text(group)
                                .font(.subheadline.weight(active ? .semibold : .regular))
                                .foregroundColor(active ? AppPalette.inkAccent : AppPalette.primaryInk)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .frame(minWidth: 44, minHeight: 44)
                                .overlay(alignment: .bottom) {
                                    Capsule()
                                        .fill(active ? AppPalette.inkAccent : Color.clear)
                                        .frame(height: 2)
                                }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("筛选\(group)")
                        .accessibilityAddTraits(active ? .isSelected : [])
                    }
                }
            }

            if wide {
                HStack(spacing: 8) {
                    Button {
                        Haptics.light()
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                            showShelfSearchBar.toggle()
                            if !showShelfSearchBar { shelfSearchText = "" }
                        }
                    } label: {
                        Image(systemName: showShelfSearchBar || !shelfSearchText.isEmpty ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(showShelfSearchBar || !shelfSearchText.isEmpty ? AppPalette.inkAccent : AppPalette.secondaryInk)
                            .frame(width: 36, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("筛选书架藏书")

                    Button {
                        Haptics.light()
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                            isBatchManaging.toggle()
                            if !isBatchManaging { selectedBookIDs.removeAll() }
                        }
                    } label: {
                        Text(isBatchManaging ? "完成" : "管理")
                            .font(AppTypography.label(size: 13, bold: isBatchManaging, relativeTo: .footnote))
                            .foregroundColor(isBatchManaging ? AppPalette.inkAccent : AppPalette.secondaryInk)
                            .fixedSize(horizontal: true, vertical: false)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isBatchManaging ? "退出批量管理" : "批量管理书架")

                    Text("·")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundColor(AppPalette.secondaryInk.opacity(0.6))

                    Button {
                        Haptics.light()
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                            sortOrder = (sortOrder == .recent) ? .title : .recent
                        }
                    } label: {
                        Text("排序（\(sortOrder.rawValue)）")
                            .font(AppTypography.label(size: 13, bold: false, relativeTo: .footnote))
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
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                            isGridView.toggle()
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text("网格")
                                .font(AppTypography.label(size: 13, bold: isGridView, relativeTo: .footnote))
                                .foregroundColor(isGridView ? AppPalette.primaryInk : AppPalette.secondaryInk)
                            Text("/")
                                .font(.system(size: 12.5))
                                .foregroundColor(AppPalette.secondaryInk.opacity(0.6))
                            Text("列表")
                                .font(AppTypography.label(size: 13, bold: !isGridView, relativeTo: .footnote))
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
                HStack(spacing: 0) {
                    Button {
                        Haptics.light()
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                            showShelfSearchBar.toggle()
                            if !showShelfSearchBar { shelfSearchText = "" }
                        }
                    } label: {
                        Image(systemName: showShelfSearchBar || !shelfSearchText.isEmpty ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(showShelfSearchBar || !shelfSearchText.isEmpty ? AppPalette.inkAccent : AppPalette.secondaryInk)
                            .frame(width: 40, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("筛选书架藏书")

                    Button {
                        Haptics.light()
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                            isBatchManaging.toggle()
                            if !isBatchManaging { selectedBookIDs.removeAll() }
                        }
                    } label: {
                        Image(systemName: isBatchManaging ? "checkmark.circle.fill" : "checklist")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(isBatchManaging ? AppPalette.inkAccent : AppPalette.secondaryInk)
                            .frame(width: 40, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isBatchManaging ? "退出批量管理" : "批量管理书架")

                    Button {
                        Haptics.light()
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                            sortOrder = (sortOrder == .recent) ? .title : .recent
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(AppPalette.secondaryInk)
                            .frame(width: 40, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("切换排序，当前为\(sortOrder.rawValue)")

                    Button {
                        Haptics.light()
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                            isGridView.toggle()
                        }
                    } label: {
                        Image(systemName: isGridView ? "list.bullet" : "square.grid.2x2")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(AppPalette.secondaryInk)
                            .frame(width: 40, height: 44)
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
                secondaryActionTitle: isImportingLocalBook ? nil : "导入本地书",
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
        guard !isImportingLocalBook else { return }
        switch result {
        case .failure(let err):
            let nsError = err as NSError
            if nsError.domain == NSCocoaErrorDomain && nsError.code == NSUserCancelledError { return }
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
                            throw LocalBookImportError.fileTooLarge
                        }
                        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
                            throw LocalBookImportError.unreadableFile
                        }
                        guard data.count <= 120 * 1024 * 1024 else { throw LocalBookImportError.fileTooLarge }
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
                    let saved = try await LocalBookStorage.shared.saveAsync(imported: parsed, into: storage)
                    isImportingLocalBook = false
                    let normalizedParsedTitle = parsed.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    if saved.title != normalizedParsedTitle {
                        activeAlert = .importNotice("导入成功：检测到书架已有同名本地书，已作为新副本《\(saved.title)》保存（共 \(parsed.chapters.count) 章），原书与进度未受影响。")
                    } else {
                        activeAlert = .importNotice("导入成功：《\(saved.title)》共解析 \(parsed.chapters.count) 章，已加入本地书架。")
                    }
                } catch {
                    isImportingLocalBook = false
                    activeAlert = .importNotice(error.localizedDescription)
                }
            }
        }
    }

    // MARK: - Batch Management Action Bar

    private var batchManagementBar: some View {
        let visibleBooks = sortedShelfBooks
        let selected = selectedBatchBooks
        let allVisibleSelected = !visibleBooks.isEmpty && visibleBooks.allSatisfy { selectedBookIDs.contains($0.id) }
        let allSelectedPinned = !selected.isEmpty && selected.allSatisfy { $0.isPinned == true }

        return HStack(spacing: 6) {
            Button {
                Haptics.selection()
                if allVisibleSelected {
                    for b in visibleBooks { selectedBookIDs.remove(b.id) }
                } else {
                    for b in visibleBooks { selectedBookIDs.insert(b.id) }
                }
            } label: {
                Text(allVisibleSelected ? "全不选" : "全选")
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                    .foregroundColor(AppPalette.inkAccent)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Text("已选\(selected.count)")
                .font(.caption.weight(.medium).monospacedDigit())
                .foregroundColor(AppPalette.secondaryInk)
                .lineLimit(1)
                .minimumScaleFactor(0.82)

            Spacer(minLength: 2)

            Button {
                Haptics.medium()
                storage.setPinned(!allSelectedPinned, forBooks: selected)
                exitBatchManagement()
            } label: {
                Text(allSelectedPinned ? "取消置顶" : "置顶")
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                    .foregroundColor(selected.isEmpty ? AppPalette.secondaryInk.opacity(0.45) : AppPalette.primaryInk)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(selected.isEmpty)

            Menu {
                ForEach(["在追", "完本", "囤书", "本地"], id: \.self) { grp in
                    Button(grp) {
                        Haptics.light()
                        storage.setShelfGroup(grp, forBooks: selected)
                        exitBatchManagement()
                    }
                }
                Divider()
                Button("清除分组") {
                    Haptics.light()
                    storage.setShelfGroup(nil, forBooks: selected)
                    exitBatchManagement()
                }
            } label: {
                Text("分组")
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                    .foregroundColor(selected.isEmpty ? AppPalette.secondaryInk.opacity(0.45) : AppPalette.primaryInk)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .disabled(selected.isEmpty)

            Button {
                Haptics.warning()
                activeAlert = .confirmBatchRemoval(selected)
            } label: {
                Text("移出")
                    .font(.system(size: 13, weight: .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                    .foregroundColor(selected.isEmpty ? AppPalette.vermilion.opacity(0.35) : AppPalette.vermilion)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(selected.isEmpty)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .paperPanel(radius: 20)
    }

    // MARK: - Detached Mini TTS Player Bar (Section 11: Deep Ink + Mini Cover + Play/Close)

    private var miniTTSPlayerBar: some View {
        let activeBook = speech.context?.book ?? storage.mostRecentBook
        let titleText = speech.currentBookTitle.isEmpty ? (activeBook?.title ?? "正在听书") : speech.currentBookTitle
        let subtitleText = speech.currentChapterTitle.isEmpty
            ? (speech.activeSpeakerLabel.isEmpty ? speech.selectedVoice.shortName : speech.activeSpeakerLabel)
            : speech.currentChapterTitle

        return HStack(spacing: 12) {
            Button {
                if let book = activeBook { openBook(book) }
            } label: {
                HStack(spacing: 12) {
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
                                .font(AppTypography.label(size: 13.5, bold: true, relativeTo: .subheadline))
                                .foregroundColor(AppPalette.primaryInk)
                                .lineLimit(1)
                            SpeechWaveformView(
                                isActive: speech.isSpeaking && !speech.isPaused && !speech.isLoadingAudio,
                                barColor: AppPalette.inkAccent,
                                barCount: 4
                            )
                        }
                        Text(subtitleText)
                            .font(AppTypography.label(size: 11.5, bold: false, relativeTo: .caption))
                            .foregroundColor(AppPalette.secondaryInk)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(activeBook == nil)
            .accessibilityLabel("打开《\(titleText)》，\(subtitleText)")

            HStack(spacing: 4) {
                Button {
                    speech.resumeOrPause()
                } label: {
                    Image(systemName: speech.isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(AppPalette.solidAccentFill))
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
                        .foregroundColor(AppPalette.secondaryInk)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(AppPalette.subtleSurface))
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
        .paperPanel(radius: 22)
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
    var savedChapterIndex: Int? = nil

    private var effectiveChapterIndex: Int {
        savedChapterIndex ?? book.currentChapterIndex
    }

    private var subtitleText: String {
        if let position = ShelfChapterPosition(index: effectiveChapterIndex, total: book.totalChapters) {
            return position.caption
        }
        if effectiveChapterIndex == book.currentChapterIndex,
           let ch = book.currentChapterTitle, !ch.isEmpty {
            return ch
        }
        return book.author.isEmpty ? "尚未开始" : book.author
    }

    var body: some View {
        let _ = glassTheme
        VStack(alignment: .leading, spacing: 3) {
            Text(book.title)
                .font(AppTypography.bookTitle(size: 13.5, relativeTo: .footnote))
                .lineLimit(2)
                .foregroundColor(AppPalette.primaryInk)

            Text(subtitleText)
                .font(.caption)
                .lineLimit(1)
                .foregroundColor(AppPalette.secondaryInk)
        }
    }
}

struct BookshelfGridItem: View {
    let book: Book
    var savedChapterIndex: Int? = nil
    var isBatchManaging: Bool = false
    var isSelected: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ZStack(alignment: .bottomTrailing) {
                BookshelfGridCoverCell(book: book)
                    .opacity(isBatchManaging && !isSelected ? 0.82 : 1.0)
                if isBatchManaging {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(isSelected ? AppPalette.inkAccent : .white)
                        .background(
                            Circle()
                                .fill(isSelected ? Color.white : Color.black.opacity(0.35))
                                .padding(2)
                        )
                        .padding(6)
                }
            }
            BookshelfGridCaptionCell(book: book, savedChapterIndex: savedChapterIndex)
        }
    }
}

// MARK: - List Book Card (Matches 11-搜索结果 Card Language)

struct BookshelfListItem: View {
    @Environment(\.appGlassTheme) private var glassTheme
    let book: Book
    var savedChapterIndex: Int? = nil
    var isBatchManaging: Bool = false
    var isSelected: Bool = false

    private var effectiveChapterIndex: Int {
        savedChapterIndex ?? book.currentChapterIndex
    }

    private var position: ShelfChapterPosition? {
        ShelfChapterPosition(index: effectiveChapterIndex, total: book.totalChapters)
    }

    private var chapterSubtitle: String {
        if effectiveChapterIndex == book.currentChapterIndex,
           let ch = book.currentChapterTitle, !ch.isEmpty {
            return ch
        }
        return position?.caption ?? "尚未开始阅读"
    }

    var body: some View {
        let _ = glassTheme
        HStack(spacing: 14) {
            if isBatchManaging {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundColor(isSelected ? AppPalette.inkAccent : AppPalette.secondaryInk.opacity(0.55))
            }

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

                    if let position {
                        Text(position.caption)
                            .font(.caption2.weight(.medium).monospacedDigit())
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

                Text(chapterSubtitle)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(AppPalette.inkAccent)
                    .lineLimit(1)

                if let position, position.showsBar {
                    ProgressView(value: position.fraction)
                        .tint(AppPalette.celadon)
                        .accessibilityHidden(true)
                        .padding(.top, 2)
                }
            }

            if !isBatchManaging {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(AppPalette.secondaryInk.opacity(0.5))
            }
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
