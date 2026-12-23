import SwiftUI

public struct BookDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appGlassTheme) private var glassTheme
    @ObservedObject var storage = StorageManager.shared

    @State var book: Book
    @State private var chapters: [Chapter] = []
    @State private var isLoadingChapters = true
    @State private var errorMessage: String?
    @State private var isReading = false
    @State private var startListeningOnOpen = false
    @State private var pendingOpenReader = false
    @State private var showChangeSource = false
    @State private var showAllChapters = false
    @State private var showRemoveAlert = false
    @State private var showReplaceSourceAlert = false
    @State private var pendingReplaceAction: (() -> Void)? = nil
    @State private var isCachingFullBook = false
    @State private var fullCacheStatusText: String? = nil
    @State private var fullCacheProgressFraction: Double = 0
    @State private var cacheTask: Task<Void, Never>? = nil
    @State private var cacheRunID = UUID()
    @State private var tocTask: Task<Void, Never>? = nil
    /// False when the catalogue was only partially fetched — "全本缓存完成" must not be claimed.
    @State private var isTocComplete: Bool = true
    /// Identity (source URL + book URL) of the chapter list currently shown in this page.
    @State private var loadedTocSourceUrl: String? = nil
    @State private var loadedTocBookUrl: String? = nil
    @State private var introExpanded = false
    @State private var containerWidth: CGFloat = 375
    @State private var topSafeAreaInset: CGFloat = 0
    @State private var trailingSafeAreaInset: CGFloat = 0

    private let initialSourceVariants: [Book]

    public init(book: Book, initialSourceVariants: [Book] = []) {
        _book = State(initialValue: book)
        self.initialSourceVariants = initialSourceVariants
    }

    private var shelfBook: Book? {
        storage.bookshelf.first(where: {
            $0.id == book.id
                || ($0.title == book.title
                    && $0.author == book.author
                    && LocalBookStorage.isLocalBook($0) == LocalBookStorage.isLocalBook(book))
        })
    }

    private var isAddedToShelf: Bool {
        shelfBook != nil
    }

    private var shelfUsesDifferentSource: Bool {
        guard let shelf = shelfBook else { return false }
        return shelf.sourceUrl != book.sourceUrl || shelf.bookUrl != book.bookUrl
    }

    private var isWideLayout: Bool {
        containerWidth >= 600
    }

    private var cleanLatestChapter: String? {
        BookDisplaySanitizer.cleanLatestChapter(book.latestChapter)
    }

    private var cleanIntroText: String? {
        BookDisplaySanitizer.cleanIntro(book.intro)
    }

    public var body: some View {
        let _ = glassTheme
        ZStack(alignment: .topTrailing) {
            AppPalette.canvasBackground.ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    immersiveHeroSection
                    paperDetailSheet
                }
                .frame(maxWidth: .infinity)
            }
            .ignoresSafeArea(edges: [.top, .trailing])

            DuoRightStatusGlassPill(
                trailingInset: trailingSafeAreaInset,
                topInset: topSafeAreaInset
            )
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
            loadChapters()
        }
        .onDisappear {
            tocTask?.cancel()
            if !isReading {
                cancelCacheRun()
                isCachingFullBook = false
            }
        }
        .alert("从书架移除《\(book.title)》？", isPresented: $showRemoveAlert) {
            Button(LocalBookStorage.isLocalBook(book) ? "确认移出并删除文件" : "移除并清理缓存", role: .destructive) {
                cancelCacheRun()
                isCachingFullBook = false
                fullCacheStatusText = nil
                storage.removeBookFromShelf(book)
                Haptics.medium()
            }
            Button("取消", role: .cancel) {}
        } message: {
            if LocalBookStorage.isLocalBook(book) {
                Text("移除后将永久删除本书的本地导入文件数据、阅读进度、书签与批注，此操作不可撤销。")
            } else {
                Text("移除后将同时清理本书已下载的离线章节缓存、阅读位置记录、书签与批注，此操作不可撤销。")
            }
        }
        .alert("切换书源并替换缓存？", isPresented: $showReplaceSourceAlert) {
            Button("确认换源", role: .destructive) {
                let action = pendingReplaceAction
                pendingReplaceAction = nil
                action?()
            }
            Button("取消", role: .cancel) { pendingReplaceAction = nil }
        } message: {
            Text("书架中已存在《\(book.title)》（当前书源：\(shelfBook?.sourceName ?? "原书源")）。切换为「\(book.sourceName)」将清理原书源离线缓存并保留阅读进度。")
        }
        .sheet(isPresented: $showChangeSource) {
            ChangeSourceSheet(currentBook: book, preloadedCandidates: initialSourceVariants) { newBook in
                self.book = newBook
                loadChapters()
            }
        }
        .sheet(isPresented: $showAllChapters, onDismiss: {
            if pendingOpenReader {
                pendingOpenReader = false
                startListeningOnOpen = false
                isReading = true
            }
        }) {
            ChapterListView(
                bookId: shelfBook?.id ?? book.id,
                sourceURL: book.sourceUrl,
                chapters: chapters,
                currentIndex: shelfBook?.currentChapterIndex ?? book.currentChapterIndex,
                onSelectChapter: { idx in
                    book.currentChapterIndex = idx
                    book.currentParagraphIndex = 0
                    book.currentCharacterOffset = 0
                    if idx < chapters.count {
                        book.currentChapterTitle = chapters[idx].title
                    }
                    addCurrentBookToShelf()
                    _ = storage.consumePendingRelocation(for: book)
                    storage.updateBookProgress(
                        bookId: book.id,
                        bookTitle: book.title,
                        bookAuthor: book.author,
                        chapterIndex: idx,
                        chapterTitle: idx < chapters.count ? chapters[idx].title : "",
                        totalChapters: chapters.count,
                        paragraphIndex: 0
                    )
                    pendingOpenReader = true
                }
            )
        }
        .fullScreenCover(isPresented: $isReading) {
            ReaderView(book: book, startListeningImmediately: startListeningOnOpen)
        }
        .onChange(of: isReading) { reading in
            if !reading {
                startListeningOnOpen = false
                if let latestShelf = shelfBook {
                    let sourceChanged = latestShelf.sourceUrl != book.sourceUrl || latestShelf.bookUrl != book.bookUrl
                    self.book = latestShelf
                    if sourceChanged {
                        loadChapters()
                    }
                }
            }
        }
    }

    // MARK: - Immersive Top Hero

    private var immersiveHeroSection: some View {
        let horizontalPad: CGFloat = isWideLayout ? 32 : 20
        let rightContentPad: CGFloat = horizontalPad + trailingSafeAreaInset
        let topPad: CGFloat = max(14, topSafeAreaInset + 10)

        return ImmersiveHeader(
            coverUrl: book.coverUrl,
            fallbackSeed: book.title,
            minHeight: isWideLayout ? 360 : 340
        ) {
            VStack(alignment: .leading, spacing: isWideLayout ? 22 : 18) {
                // Top navigation row
                HStack(spacing: 12) {
                    GlassPillButton(title: "返回", glyph: .back, height: 38, accessibilityLabel: "返回") {
                        dismiss()
                    }

                    Spacer(minLength: 8)

                    GlassPillButton(
                        title: shelfUsesDifferentSource ? "换用此源" : (isAddedToShelf ? "已在书架" : "加入书架"),
                        systemImage: (isAddedToShelf && !shelfUsesDifferentSource) ? "checkmark" : "plus",
                        height: 38
                    ) {
                        if isAddedToShelf && !shelfUsesDifferentSource {
                            showRemoveAlert = true
                        } else if shelfUsesDifferentSource {
                            pendingReplaceAction = { addCurrentBookToShelf() }
                            showReplaceSourceAlert = true
                        } else {
                            Haptics.success()
                            addCurrentBookToShelf()
                        }
                    }
                }

                // Cover + metadata
                HStack(alignment: .top, spacing: isWideLayout ? 26 : 16) {
                    Cover3D(
                        title: book.title,
                        author: book.author,
                        coverUrl: book.coverUrl,
                        width: isWideLayout ? 152 : 108,
                        height: isWideLayout ? 212 : 150,
                        elevation: .hero
                    )

                    VStack(alignment: .leading, spacing: isWideLayout ? 10 : 8) {
                        Text(book.title)
                            .font(AppTypography.displayTitle(size: isWideLayout ? 28 : 22, relativeTo: .title2))
                            .foregroundColor(.white)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)

                        HStack(spacing: 8) {
                            if !book.author.isEmpty {
                                Text(book.author)
                                    .font(.system(size: isWideLayout ? 15 : 13.5, weight: .medium))
                                    .foregroundColor(Color.white.opacity(0.86))
                                    .lineLimit(1)
                            }
                            Text(book.sourceName)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(AppPalette.immersiveHighlight)
                                .lineLimit(1)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(Color.white.opacity(0.14)))
                                .overlay(Capsule().stroke(Color.white.opacity(0.22), lineWidth: 0.7))
                        }

                        if let latest = cleanLatestChapter {
                            Text("最新：\(latest)")
                                .font(.system(size: 12.5))
                                .foregroundColor(Color.white.opacity(0.76))
                                .lineLimit(1)
                        }

                        if !chapters.isEmpty {
                            HStack(spacing: 5) {
                                Image(systemName: isTocComplete ? "checkmark.seal.fill" : "clock.badge.exclamationmark")
                                    .font(.system(size: 11))
                                Text(isTocComplete ? "已解析完整目录 · 共 \(chapters.count) 章" : "目录预览 · 已加载 \(chapters.count) 章")
                                    .font(.system(size: 12, weight: .medium))
                                    .lineLimit(1)
                            }
                            .foregroundColor(isTocComplete ? AppPalette.immersiveHighlight : Color.white.opacity(0.78))
                        }

                        if isWideLayout {
                            Spacer(minLength: 6)
                            heroActionButtons
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if !isWideLayout {
                    heroActionButtons
                }

                if let status = fullCacheStatusText {
                    cacheStatusStrip(status: status)
                }
            }
            .padding(.top, topPad)
            .padding(.leading, horizontalPad)
            .padding(.trailing, rightContentPad)
            .padding(.bottom, 38)
        }
    }

    private var heroActionButtons: some View {
        let primaryLabel = shelfUsesDifferentSource ? "换源阅读" : (isAddedToShelf ? "继续阅读" : "开始阅读")
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                startReadingButton(title: primaryLabel, fillsWidth: false)
                listenButton
                changeSourceButton
                cacheButton
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    startReadingButton(title: primaryLabel, fillsWidth: true)
                    listenButton
                }
                HStack(spacing: 10) {
                    changeSourceButton
                    cacheButton
                }
            }
        }
    }

    private func startReadingButton(title: String, fillsWidth: Bool) -> some View {
        Button {
            launchReader(startListening: false)
        } label: {
            Text(title)
                .lineLimit(1)
        }
        .buttonStyle(.yunJuanImmersivePrimary(fillsWidth: fillsWidth))
    }

    private var listenButton: some View {
        GlassPillButton(title: "听书", glyph: .listen, height: 44, accessibilityLabel: "开始听书") {
            launchReader(startListening: true)
        }
    }

    private var changeSourceButton: some View {
        GlassPillButton(
            title: initialSourceVariants.count > 1 ? "换源 (\(initialSourceVariants.count))" : "换源",
            glyph: .swap,
            height: 44,
            accessibilityLabel: "换源"
        ) {
            showChangeSource = true
        }
    }

    private var cacheButton: some View {
        GlassPillButton(
            title: isCachingFullBook ? "停止" : "缓存",
            systemImage: isCachingFullBook ? "stop.fill" : "arrow.down.to.line",
            height: 44,
            accessibilityLabel: isCachingFullBook ? "停止缓存" : "缓存全本"
        ) {
            if isCachingFullBook {
                cancelCacheRun()
                isCachingFullBook = false
                fullCacheStatusText = "已暂停缓存"
            } else if shelfUsesDifferentSource {
                pendingReplaceAction = { startFullBookCache() }
                showReplaceSourceAlert = true
            } else {
                startFullBookCache()
            }
        }
        .disabled(chapters.isEmpty)
        .opacity(chapters.isEmpty ? 0.45 : 1.0)
    }

    private func launchReader(startListening: Bool) {
        let action = {
            if let saved = storage.bookshelf.first(where: { $0.title == book.title && $0.author == book.author }) {
                book.currentChapterIndex = saved.currentChapterIndex
                book.currentParagraphIndex = saved.currentParagraphIndex
                book.currentCharacterOffset = saved.currentCharacterOffset
                book.currentChapterTitle = saved.currentChapterTitle
            }
            addCurrentBookToShelf()
            storage.markBookAsRecentlyRead(book)
            startListeningOnOpen = startListening
            isReading = true
        }
        if shelfUsesDifferentSource {
            pendingReplaceAction = action
            showReplaceSourceAlert = true
        } else {
            action()
        }
    }

    private func cacheStatusStrip(status: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                if isCachingFullBook {
                    ProgressView()
                        .tint(AppPalette.immersiveHighlight)
                        .scaleEffect(0.8)
                } else {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 12))
                        .foregroundColor(AppPalette.immersiveHighlight)
                }
                Text(status)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
            if isCachingFullBook || fullCacheProgressFraction > 0 {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.18))
                            .frame(height: 4)
                        Capsule()
                            .fill(AppPalette.immersiveHighlight)
                            .frame(width: max(12, geo.size.width * min(1.0, fullCacheProgressFraction)), height: 4)
                    }
                }
                .frame(height: 4)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.white.opacity(0.20), lineWidth: 0.8)
                )
        )
    }

    // MARK: - Paper Sheet Content

    private var paperDetailSheet: some View {
        let horizontalPad: CGFloat = isWideLayout ? 32 : 20
        let rightContentPad: CGFloat = horizontalPad + trailingSafeAreaInset

        return PaperSheet(cornerRadius: 28, overlap: 20) {
            Group {
                if isWideLayout {
                    HStack(alignment: .top, spacing: 24) {
                        synopsisCard
                            .frame(width: min(320, max(240, (containerWidth - horizontalPad - rightContentPad - 24) * 0.36)))
                        chaptersCard
                            .frame(maxWidth: .infinity)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 18) {
                        synopsisCard
                        chaptersCard
                    }
                }
            }
            .padding(.top, 24)
            .padding(.leading, horizontalPad)
            .padding(.trailing, rightContentPad)
            .padding(.bottom, 44)
        }
    }

    private var synopsisCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("作品简介")
                .font(AppTypography.bookTitle(size: 17, relativeTo: .headline))
                .foregroundColor(AppPalette.primaryInk)

            if let intro = cleanIntroText {
                Text(intro)
                    .font(.system(size: 14.5))
                    .foregroundColor(AppPalette.secondaryInk)
                    .lineSpacing(6)
                    .lineLimit(introExpanded ? nil : (isWideLayout ? 10 : 5))

                if intro.count > 100 {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            introExpanded.toggle()
                        }
                    } label: {
                        Text(introExpanded ? "收起简介" : "展开全部")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(AppPalette.inkAccent)
                    }
                    .buttonStyle(.plain)
                }
            } else {
                Text("暂无简介")
                    .font(.system(size: 14))
                    .foregroundColor(AppPalette.secondaryInk.opacity(0.7))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(AppPalette.solidCardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(AppPalette.solidCardBorder, lineWidth: 1)
                )
        )
    }

    private var chaptersCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("章节目录")
                    .font(AppTypography.bookTitle(size: 17, relativeTo: .headline))
                    .foregroundColor(AppPalette.primaryInk)
                Spacer(minLength: 8)
                if !chapters.isEmpty {
                    Button {
                        showAllChapters = true
                    } label: {
                        HStack(spacing: 4) {
                            Text("共 \(chapters.count) 章 · 查看全部")
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(AppPalette.inkAccent)
                    }
                    .buttonStyle(.plain)
                }
            }

            if isLoadingChapters {
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        ProgressView().tint(AppPalette.inkAccent)
                        Text("正在解析章节目录...")
                            .font(.system(size: 13.5))
                            .foregroundColor(AppPalette.secondaryInk)
                    }
                    .padding(.vertical, 6)
                    ForEach(0..<4, id: \.self) { _ in
                        ImmersiveSkeletonBlock(height: 20, cornerRadius: 6)
                    }
                }
                .padding(.vertical, 12)
            } else if let error = errorMessage {
                ImmersiveEmptyStateView(
                    glyph: .toc,
                    title: "目录暂不可用",
                    subtitle: error,
                    primaryActionTitle: "一键换源",
                    primaryAction: { showChangeSource = true },
                    secondaryActionTitle: "重试加载",
                    secondaryAction: { loadChapters() }
                )
                .padding(.vertical, 8)
            } else {
                VStack(spacing: 0) {
                    let activeBookId = shelfBook?.id ?? book.id
                    let activeChapterIndex = shelfBook?.currentChapterIndex ?? book.currentChapterIndex
                    let previewList = Array(chapters.prefix(15))
                    ForEach(Array(previewList.enumerated()), id: \.element.id) { idx, ch in
                        let isCurrent = isAddedToShelf && ch.index == activeChapterIndex
                        let isCached = storage.isChapterCached(
                            bookId: activeBookId,
                            chapterIndex: ch.index,
                            chapterURL: ch.url,
                            sourceURL: book.sourceUrl
                        )
                        Button {
                            book.currentChapterIndex = ch.index
                            book.currentChapterTitle = ch.title
                            book.currentParagraphIndex = 0
                            book.currentCharacterOffset = 0
                            addCurrentBookToShelf()
                            _ = storage.consumePendingRelocation(for: book)
                            storage.updateBookProgress(
                                bookId: book.id,
                                bookTitle: book.title,
                                bookAuthor: book.author,
                                chapterIndex: ch.index,
                                chapterTitle: ch.title,
                                totalChapters: chapters.count,
                                paragraphIndex: 0
                            )
                            startListeningOnOpen = false
                            isReading = true
                        } label: {
                            HStack(spacing: 8) {
                                Text(ch.title)
                                    .font(.system(size: 14.5, weight: isCurrent ? .semibold : .regular))
                                    .foregroundColor(isCurrent ? AppPalette.inkAccent : AppPalette.primaryInk)
                                    .lineLimit(1)
                                Spacer(minLength: 6)
                                if isCached {
                                    Text("已缓存")
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2.5)
                                        .background(AppPalette.celadon.opacity(0.14))
                                        .foregroundColor(AppPalette.celadon)
                                        .clipShape(Capsule())
                                }
                                if isCurrent {
                                    Text("上次读到")
                                        .font(.system(size: 10.5, weight: .bold))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2.5)
                                        .background(AppPalette.inkAccent.opacity(0.15))
                                        .foregroundColor(AppPalette.inkAccent)
                                        .clipShape(Capsule())
                                }
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(AppPalette.secondaryInk.opacity(0.45))
                            }
                            .padding(.vertical, 12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if idx < previewList.count - 1 {
                            Divider()
                        }
                    }

                    if chapters.count > 15 {
                        Divider().padding(.top, 2)
                        Button {
                            showAllChapters = true
                        } label: {
                            Text("展开全部 \(chapters.count) 个章节")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundColor(AppPalette.inkAccent)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 14)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(AppPalette.solidCardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(AppPalette.solidCardBorder, lineWidth: 1)
                )
        )
    }

    // MARK: - Data & Caching Logic (Preserved)

    /// Search results can have a different ID from the same work already on the shelf.
    /// Persist the current TOC under the identity the reader will actually reopen.
    private func addCurrentBookToShelf() {
        book = storage.addBookToShelf(book)
        if !chapters.isEmpty, loadedTocSourceUrl == book.sourceUrl, loadedTocBookUrl == book.bookUrl {
            storage.saveCachedToc(for: book, chapters: chapters, complete: isTocComplete,
                                  writeToken: storage.bookWriteToken(for: book))
        }
    }

    private func startFullBookCache() {
        guard !chapters.isEmpty else { return }
        addCurrentBookToShelf()
        isCachingFullBook = true
        fullCacheProgressFraction = 0.02
        let allChapters = chapters
        let total = allChapters.count
        // Snapshot the completeness together with the chapter list: a TOC refresh during the
        // download must not let this old download claim a complete-book cache.
        let tocCompleteSnapshot = isTocComplete
        fullCacheStatusText = "正在启动全本高速缓存 (0/\(total) 章)..."

        let source = storage.bookSources.first(where: { $0.bookSourceUrl == book.sourceUrl })
            ?? BookSource(bookSourceName: book.sourceName, bookSourceUrl: book.sourceUrl)
        let bookId = book.id
        let bookUrl = book.bookUrl

        cancelCacheRun()
        let runID = cacheRunID
        let writeToken = storage.bookWriteToken(for: book)
        cacheTask = Task {
            var completed = 0
            let chunkSize = 6
            for chunkStart in stride(from: 0, to: total, by: chunkSize) {
                guard !Task.isCancelled else { break }
                let chunkEnd = min(total, chunkStart + chunkSize)
                let slice = Array(allChapters[chunkStart..<chunkEnd])

                let savedCount = await withTaskGroup(of: Bool.self) { group -> Int in
                    for ch in slice {
                        group.addTask {
                            guard !Task.isCancelled else { return false }
                            if StorageManager.shared.isChapterCached(bookId: bookId, chapterIndex: ch.index,
                                                                      chapterURL: ch.url, sourceURL: source.bookSourceUrl) { return true }
                            let nextURL = ch.index + 1 < allChapters.count ? allChapters[ch.index + 1].url : nil
                            do {
                                let content = try await ChapterContentLoader.shared.load(chapter: ch, source: source,
                                                                                       referer: bookUrl, nextChapterURL: nextURL)
                                try Task.checkCancellation()
                                return StorageManager.shared.saveChapterCache(bookId: bookId, chapterIndex: ch.index, content: content, writeToken: writeToken)
                            } catch { return false }
                        }
                    }
                    var saved = 0
                    for await success in group { if success { saved += 1 } }
                    return saved
                }
                completed += savedCount
                let doneNow = completed
                let pct = Int(Double(doneNow) / Double(max(1, total)) * 100.0)
                let frac = Double(doneNow) / Double(max(1, total))
                guard !Task.isCancelled else { return }
                guard storage.acceptsBookWrite(writeToken) else {
                    await MainActor.run {
                        guard self.cacheRunID == runID else { return }
                        self.isCachingFullBook = false
                    }
                    return
                }
                await MainActor.run {
                    guard self.cacheRunID == runID, !Task.isCancelled else { return }
                    self.fullCacheProgressFraction = frac
                    self.fullCacheStatusText = "正在全本缓存 \(doneNow)/\(total) 章 (\(pct)%)"
                }
            }
            guard !Task.isCancelled else { return }
            let savedTotal = completed
            await MainActor.run {
                guard self.cacheRunID == runID, !Task.isCancelled else { return }
                self.isCachingFullBook = false
                guard storage.acceptsBookWrite(writeToken) else { return }
                self.fullCacheProgressFraction = Double(savedTotal) / Double(max(1, total))
                if TocUpdatePolicy.isFullCacheComplete(savedCount: savedTotal, totalCount: total,
                                                       tocComplete: tocCompleteSnapshot) {
                    self.fullCacheStatusText = "全本 \(total) 章完整缓存完成"
                } else if savedTotal == total {
                    self.fullCacheStatusText = "已缓存当前获取的 \(total) 章，但目录尚不完整，无法确认全本"
                } else {
                    self.fullCacheStatusText = "缓存未完成：成功 \(savedTotal)/\(total) 章，请重试失败章节"
                }
            }
        }
    }

    private func cancelCacheRun() {
        cacheRunID = UUID()
        cacheTask?.cancel()
        cacheTask = nil
    }

    private func loadChapters() {
        tocTask?.cancel()
        isLoadingChapters = true
        errorMessage = nil

        let requestedBook = book
        let writeToken = storage.bookWriteToken(for: requestedBook)
        let source = storage.bookSources.first(where: { $0.bookSourceUrl == requestedBook.sourceUrl })
            ?? BookSource(bookSourceName: requestedBook.sourceName, bookSourceUrl: requestedBook.sourceUrl)

        // A source switch must drop the previous source's catalogue (and its running download):
        // otherwise a failed new-source request keeps showing A's chapters, and a partial B
        // result would be rejected because a stale non-empty list is still considered "local".
        if TocUpdatePolicy.requiresTocReset(loadedSourceUrl: loadedTocSourceUrl,
                                            loadedBookUrl: loadedTocBookUrl,
                                            currentSourceUrl: requestedBook.sourceUrl,
                                            currentBookUrl: requestedBook.bookUrl) {
            cancelCacheRun()
            isCachingFullBook = false
            fullCacheStatusText = nil
            chapters = []
            isTocComplete = false
            loadedTocSourceUrl = requestedBook.sourceUrl
            loadedTocBookUrl = requestedBook.bookUrl
        }

        // Offline-first: the persisted TOC also powers 目录预览 and 全本缓存 without network.
        if let cachedToc = storage.loadCachedToc(for: requestedBook) {
            chapters = cachedToc.chapters
            book.totalChapters = cachedToc.chapters.count
            isTocComplete = cachedToc.complete
            isLoadingChapters = false
        }

        tocTask = Task {
            do {
                let result = try await LegadoParser.shared.fetchToc(bookUrl: requestedBook.bookUrl, source: source)
                try Task.checkCancellation()
                await MainActor.run {
                    // A slow request from the previous source must never touch the new one.
                    guard self.book.sourceUrl == requestedBook.sourceUrl,
                          self.book.bookUrl == requestedBook.bookUrl else { return }
                    // An incomplete refresh must never replace a usable catalogue.
                    guard TocUpdatePolicy.shouldAcceptRefresh(resultComplete: result.complete,
                                                              localChapterCount: self.chapters.count) else {
                        self.isLoadingChapters = false
                        return
                    }
                    self.isTocComplete = result.complete
                    if result.chapters.isEmpty {
                        if self.chapters.isEmpty {
                            self.errorMessage = "当前站点未返回有效目录，建议点击「一键换源」切换其他书源"
                        }
                    } else {
                        self.chapters = result.chapters
                        self.book.totalChapters = result.chapters.count
                        self.storage.saveCachedToc(for: self.book, chapters: result.chapters, complete: result.complete, writeToken: writeToken)
                    }
                    self.isLoadingChapters = false
                }
            } catch is CancellationError {
                return
            } catch {
                await MainActor.run {
                    guard self.book.sourceUrl == requestedBook.sourceUrl,
                          self.book.bookUrl == requestedBook.bookUrl else { return }
                    if self.chapters.isEmpty {
                        self.errorMessage = "目录拉取超时或站点受限，请点击「一键换源」切换书源"
                    }
                    self.isLoadingChapters = false
                }
            }
        }
    }
}
