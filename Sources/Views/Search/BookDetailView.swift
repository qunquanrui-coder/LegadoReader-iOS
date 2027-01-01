import SwiftUI

public struct BookDetailView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appGlassTheme) private var glassTheme
    @ObservedObject var storage = StorageManager.shared

    @State var book: Book
    @State private var chapters: [Chapter] = []
    @State private var isLoadingChapters = true
    @State private var errorMessage: String?
    @State private var chapterJumpNotice: String? = nil
    @State private var isReading = false
    @State private var startListeningOnOpen = false
    @State private var pendingChapter: Chapter?
    @State private var initialChapterIndex: Int?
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
    @State private var previewCachedIndices: Set<Int> = []
    @State private var previewCacheRefreshToken: Int = 0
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
        storage.shelfBook(matching: book)
    }

    private var isAddedToShelf: Bool {
        shelfBook != nil
    }

    private var isLocalBook: Bool {
        LocalBookStorage.isLocalBook(book)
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
                VStack(alignment: .leading, spacing: isWideLayout ? 24 : 18) {
                    immersiveHeroSection
                    paperDetailSheet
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
            if chapters.isEmpty
                || loadedTocSourceUrl != book.sourceUrl
                || loadedTocBookUrl != book.bookUrl {
                loadChapters()
            } else {
                previewCacheRefreshToken &+= 1
            }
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
        .alert("目录已更新", isPresented: Binding(
            get: { chapterJumpNotice != nil },
            set: { if !$0 { chapterJumpNotice = nil } }
        )) {
            Button("知道了", role: .cancel) { chapterJumpNotice = nil }
        } message: {
            Text(chapterJumpNotice ?? "")
        }
        .sheet(isPresented: $showChangeSource) {
            ChangeSourceSheet(currentBook: book, preloadedCandidates: initialSourceVariants) { newBook in
                self.book = newBook
                loadChapters()
            }
        }
        .sheet(isPresented: $showAllChapters, onDismiss: {
            guard let selected = pendingChapter else { return }
            pendingChapter = nil
            openChapter(selected)
        }) {
            ChapterListView(
                bookId: shelfBook?.id ?? book.id,
                sourceURL: book.sourceUrl,
                chapters: chapters,
                currentIndex: shelfBook?.currentChapterIndex ?? book.currentChapterIndex,
                onSelectChapter: { idx in
                    // Present the replacement alert or the reader only after the sheet closes.
                    pendingChapter = chapters.first { $0.index == idx }
                }
            )
        }
        .fullScreenCover(isPresented: $isReading) {
            ReaderView(book: book, startListeningImmediately: startListeningOnOpen,
                       initialChapterIndex: initialChapterIndex)
        }
        .onChange(of: isReading) { reading in
            if !reading {
                initialChapterIndex = nil
                startListeningOnOpen = false
                previewCacheRefreshToken &+= 1
                if let latestShelf = shelfBook {
                    let sourceChanged = latestShelf.sourceUrl != book.sourceUrl || latestShelf.bookUrl != book.bookUrl
                    self.book = latestShelf
                    if sourceChanged {
                        loadChapters()
                    }
                }
            }
        }
        .onChange(of: isCachingFullBook) { caching in
            if !caching {
                previewCacheRefreshToken &+= 1
            }
        }
    }

    // MARK: - Scheme C Editorial Hero

    private var immersiveHeroSection: some View {
        let horizontalPad: CGFloat = isWideLayout ? 32 : 20
        let rightContentPad: CGFloat = horizontalPad + trailingSafeAreaInset
        let topPad: CGFloat = max(14, topSafeAreaInset + 10)

        return VStack(alignment: .leading, spacing: isWideLayout ? 20 : 16) {
            // Top navigation row
            HStack(spacing: 12) {
                EditorialGlassPillButton(title: "返回", glyph: .back, height: 38, accessibilityLabel: "返回") {
                    dismiss()
                }

                Spacer(minLength: 8)

                EditorialGlassPillButton(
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

            // Cover + metadata card
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: isWideLayout ? 26 : 16) {
                    Cover3D(
                        title: book.title,
                        author: book.author,
                        coverUrl: book.coverUrl,
                        width: isWideLayout ? 148 : 104,
                        height: isWideLayout ? 208 : 146,
                        elevation: .hero
                    )

                    VStack(alignment: .leading, spacing: isWideLayout ? 10 : 8) {
                        Text(book.title)
                            .font(AppTypography.displayTitle(size: isWideLayout ? 28 : 22, relativeTo: .title2))
                            .foregroundColor(AppPalette.primaryInk)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)

                        if !book.author.isEmpty {
                            Text(book.author)
                                .font(.subheadline)
                                .foregroundColor(AppPalette.secondaryInk)
                                .lineLimit(2)
                        }

                        Label(book.sourceName, systemImage: isLocalBook ? "doc.text" : "globe")
                            .font(.caption)
                            .foregroundColor(AppPalette.secondaryInk)
                            .lineLimit(1)

                        if let latest = cleanLatestChapter {
                            Text("最新章节  \(latest)")
                                .font(AppTypography.body(size: 12.5, relativeTo: .footnote))
                                .foregroundColor(AppPalette.secondaryInk)
                                .lineLimit(1)
                        }

                        if !chapters.isEmpty {
                            HStack(spacing: 5) {
                                Image(systemName: isTocComplete ? "checkmark.seal.fill" : "clock.badge.exclamationmark")
                                    .font(.system(size: 11))
                                Text(isTocComplete ? "已解析完整目录 · 共 \(chapters.count) 章" : "目录预览 · 已加载 \(chapters.count) 章")
                                    .font(AppTypography.label(size: 12, bold: false, relativeTo: .caption))
                                    .lineLimit(1)
                            }
                            .foregroundColor(isTocComplete ? AppPalette.celadon : AppPalette.secondaryInk)
                        }

                        if isWideLayout {
                            Spacer(minLength: 4)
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
            .padding(isWideLayout ? 22 : 16)
            .paperPanel(radius: 20)
        }
        .padding(.top, topPad)
        .padding(.leading, horizontalPad)
        .padding(.trailing, rightContentPad)
    }

    private var heroActionButtons: some View {
        let primaryLabel = shelfUsesDifferentSource ? "换源阅读" : (isAddedToShelf ? "继续阅读" : "开始阅读")
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                startReadingButton(title: primaryLabel, fillsWidth: false)
                listenButton
                if !isLocalBook {
                    changeSourceButton
                    cacheButton
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    startReadingButton(title: primaryLabel, fillsWidth: true)
                    listenButton
                }
                if !isLocalBook {
                    HStack(spacing: 10) {
                        changeSourceButton
                        cacheButton
                    }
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
        .buttonStyle(.yunJuanPrimary(fillsWidth: fillsWidth))
    }

    private var listenButton: some View {
        EditorialGlassPillButton(title: "听书", glyph: .listen, height: 44, accessibilityLabel: "开始听书") {
            launchReader(startListening: true)
        }
    }

    private var changeSourceButton: some View {
        EditorialGlassPillButton(
            title: initialSourceVariants.count > 1 ? "换源 (\(initialSourceVariants.count))" : "换源",
            glyph: .swap,
            height: 44,
            accessibilityLabel: "换源"
        ) {
            showChangeSource = true
        }
    }

    private var cacheButton: some View {
        EditorialGlassPillButton(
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

    private func openChapter(_ selected: Chapter) {
        let action = {
            // A refresh may have reordered the catalogue while confirmation was on screen.
            // Prefer exact (index, url) match first so duplicate placeholder URLs do not jump backward.
            let matchedIndex: Int?
            if chapters.indices.contains(selected.index), chapters[selected.index].url == selected.url {
                matchedIndex = selected.index
            } else {
                matchedIndex = chapters.firstIndex(where: { $0.url == selected.url })
            }
            guard let index = matchedIndex else {
                chapterJumpNotice = "目录已更新，原章节链接已变更，请在最新目录列表中重新选择。"
                return
            }
            addCurrentBookToShelf()
            initialChapterIndex = index
            startListeningOnOpen = false
            isReading = true
        }
        if shelfUsesDifferentSource {
            pendingReplaceAction = action
            showReplaceSourceAlert = true
        } else {
            action()
        }
    }

    private func launchReader(startListening: Bool) {
        let action = {
            if let saved = shelfBook {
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
                        .tint(AppPalette.inkAccent)
                        .scaleEffect(0.8)
                } else {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 12))
                        .foregroundColor(AppPalette.inkAccent)
                }
                Text(status)
                    .font(AppTypography.label(size: 12.5, bold: true, relativeTo: .footnote))
                    .foregroundColor(AppPalette.primaryInk)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
            if isCachingFullBook || fullCacheProgressFraction > 0 {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(AppPalette.primaryInk.opacity(0.10))
                            .frame(height: 4)
                        Capsule()
                            .fill(AppPalette.solidAccentFill)
                            .frame(width: max(12, geo.size.width * min(1.0, fullCacheProgressFraction)), height: 4)
                    }
                }
                .frame(height: 4)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(AppPalette.subtleSurface.opacity(0.65))
        )
    }

    // MARK: - Lower Detail Content

    private var paperDetailSheet: some View {
        let horizontalPad: CGFloat = isWideLayout ? 32 : 20
        let rightContentPad: CGFloat = horizontalPad + trailingSafeAreaInset

        return Group {
            if isWideLayout {
                HStack(alignment: .top, spacing: 22) {
                    synopsisCard
                        .frame(width: min(320, max(240, (containerWidth - horizontalPad * 2 - 22) * 0.36)))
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
        .padding(.leading, horizontalPad)
        .padding(.trailing, rightContentPad)
        .padding(.bottom, 44)
    }

    private var synopsisCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("作品简介")
                .font(AppTypography.bookTitle(size: 17, relativeTo: .headline))
                .foregroundColor(AppPalette.primaryInk)

            if let intro = cleanIntroText {
                Text(intro)
                    .font(.body)
                    .foregroundColor(AppPalette.secondaryInk)
                    .lineSpacing(6)
                    .lineLimit(introExpanded || intro.count <= 100 ? nil : (isWideLayout ? 10 : 5))

                if intro.count > 100 {
                    Button {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                            introExpanded.toggle()
                        }
                    } label: {
                        Label(introExpanded ? "收起简介" : "展开简介", systemImage: introExpanded ? "chevron.up" : "chevron.down")
                            .font(.subheadline.weight(.medium))
                            .frame(minHeight: 44)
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
                    primaryActionTitle: isLocalBook ? nil : "一键换源",
                    primaryAction: isLocalBook ? nil : { showChangeSource = true },
                    secondaryActionTitle: "重试加载",
                    secondaryAction: { loadChapters() }
                )
                .padding(.vertical, 8)
            } else {
                VStack(spacing: 0) {
                    let activeChapterIndex = shelfBook?.currentChapterIndex ?? book.currentChapterIndex
                    let previewList = Array(chapters.prefix(15))
                    ForEach(Array(previewList.enumerated()), id: \.element.id) { idx, ch in
                        let isCurrent = isAddedToShelf && ch.index == activeChapterIndex
                        let isCached = isLocalBook || previewCachedIndices.contains(ch.index)
                        Button {
                            openChapter(ch)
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
                .task(id: "\(shelfBook?.id ?? book.id)|\(book.sourceUrl)|\(chapters.prefix(15).count)|\(chapters.first?.url ?? "")|\(previewCacheRefreshToken)") {
                    let preview = Array(chapters.prefix(15))
                    guard !preview.isEmpty else {
                        previewCachedIndices = []
                        return
                    }
                    if isLocalBook {
                        previewCachedIndices = Set(preview.map(\.index))
                        return
                    }
                    let targetBookId = shelfBook?.id ?? book.id
                    let targetSourceURL = book.sourceUrl
                    let cacheDir = storage.cacheDirectoryURL
                    let scanTask = Task.detached(priority: .utility) { () -> Set<Int> in
                        let cache = ChapterContentCache(directory: cacheDir)
                        var hits = Set<Int>()
                        for ch in preview {
                            if Task.isCancelled { return [] }
                            if cache.isCached(bookId: targetBookId, chapterIndex: ch.index, chapterURL: ch.url, sourceURL: targetSourceURL) {
                                hits.insert(ch.index)
                            }
                        }
                        return hits
                    }
                    let found = await withTaskCancellationHandler {
                        await scanTask.value
                    } onCancel: {
                        scanTask.cancel()
                    }
                    guard !Task.isCancelled else { return }
                    previewCachedIndices = found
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
            let targetBook = book
            let tocSnapshot = chapters
            let completeSnapshot = isTocComplete
            let token = storage.bookWriteToken(for: targetBook)
            let storeRef = storage
            Task.detached(priority: .utility) {
                _ = storeRef.saveCachedToc(for: targetBook, chapters: tocSnapshot, complete: completeSnapshot, writeToken: token)
            }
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
        let bookTitle = book.title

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
                                                                                       referer: bookUrl, nextChapterURL: nextURL,
                                                                                       bookTitle: bookTitle)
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

        let canonicalBook = (!shelfUsesDifferentSource ? shelfBook : nil) ?? book
        let requestedBook = canonicalBook
        let writeToken = storage.bookWriteToken(for: requestedBook)

        // Local books load strictly from offline LocalBookStorage / persisted TOC — never hit network.
        if LocalBookStorage.isLocalBook(requestedBook) {
            let localChapters = LocalBookStorage.shared.loadChapters(for: requestedBook)
            if !localChapters.isEmpty {
                chapters = localChapters
                book.totalChapters = localChapters.count
                isTocComplete = true
                loadedTocSourceUrl = requestedBook.sourceUrl
                loadedTocBookUrl = requestedBook.bookUrl
                isLoadingChapters = false
                return
            }
            if let cachedToc = storage.loadCachedToc(for: requestedBook) {
                chapters = cachedToc.chapters
                book.totalChapters = cachedToc.chapters.count
                isTocComplete = true
                loadedTocSourceUrl = requestedBook.sourceUrl
                loadedTocBookUrl = requestedBook.bookUrl
                isLoadingChapters = false
                return
            }
            errorMessage = "未找到该本地藏书的离线章节数据，请重新导入本地文件。"
            isLoadingChapters = false
            return
        }

        let source = storage.bookSources.first(where: { $0.bookSourceUrl == requestedBook.sourceUrl })
            ?? BookSource(bookSourceName: requestedBook.sourceName, bookSourceUrl: requestedBook.sourceUrl)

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
                    guard !Task.isCancelled, self.book.sourceUrl == requestedBook.sourceUrl,
                          self.book.bookUrl == requestedBook.bookUrl else { return }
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
                        let tocChapters = result.chapters
                        let tocComplete = result.complete
                        let storeRef = self.storage
                        Task.detached(priority: .utility) {
                            _ = storeRef.saveCachedToc(for: canonicalBook, chapters: tocChapters, complete: tocComplete, writeToken: writeToken)
                        }
                    }
                    self.isLoadingChapters = false
                }
            } catch is CancellationError {
                return
            } catch {
                await MainActor.run {
                    guard !Task.isCancelled, self.book.sourceUrl == requestedBook.sourceUrl,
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
