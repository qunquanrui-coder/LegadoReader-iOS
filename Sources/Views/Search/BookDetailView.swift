import SwiftUI

public struct BookDetailView: View {
    @ObservedObject var storage = StorageManager.shared
    @State var book: Book
    @State private var chapters: [Chapter] = []
    @State private var isLoadingChapters = true
    @State private var errorMessage: String?
    @State private var isReading = false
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
    
    public var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                // Atmospheric Blurred-Cover & Ink-Wash Hero Book Card
                HStack(alignment: .top, spacing: 16) {
                    BookCoverView(
                            title: book.title,
                            author: book.author,
                            coverUrl: book.coverUrl,
                            width: 96,
                            height: 132,
                            cornerRadius: 10
                        )
                        
                        VStack(alignment: .leading, spacing: 8) {
                            Text(book.title)
                                .font(.system(size: 20, weight: .bold, design: .serif))
                                .foregroundColor(.primary)
                                .lineLimit(2)
                            
                            HStack(spacing: 6) {
                                Image(systemName: "person.text.rectangle")
                                    .font(.caption)
                                    .foregroundColor(AppPalette.inkAccent)
                                Text(book.author)
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                            }
                            
                            HStack(spacing: 8) {
                                Text(book.sourceName)
                                    .font(.system(size: 11, weight: .semibold))
                                    .lineLimit(1)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(AppPalette.celadon.opacity(0.14))
                                    .foregroundColor(AppPalette.celadon)
                                    .clipShape(Capsule())
                                
                                Button {
                                    showChangeSource = true
                                } label: {
                                    HStack(spacing: 3) {
                                        Image(systemName: "arrow.triangle.2.circlepath")
                                        Text(initialSourceVariants.count > 1 ? "换源 (\(initialSourceVariants.count))" : "换源")
                                    }
                                    .font(.system(size: 11, weight: .semibold))
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(AppPalette.gildedAmber.opacity(0.16))
                                    .foregroundColor(AppPalette.gildedAmber)
                                    .clipShape(Capsule())
                                }
                            }
                            
                            if let latest = book.latestChapter, !latest.isEmpty {
                                Text("最新：\(latest)")
                                    .font(.system(size: 12))
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                            }
                            
                            if !chapters.isEmpty {
                                HStack(spacing: 6) {
                                    Image(systemName: isTocComplete ? "checkmark.seal.fill" : "clock.badge.exclamationmark")
                                        .font(.system(size: 10))
                                        .foregroundColor(isTocComplete ? AppPalette.celadon : AppPalette.gildedAmber)
                                    Text(isTocComplete ? "已解析完整目录 · 共 \(chapters.count) 章" : "目录预览 · 已加载 \(chapters.count) 章")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundColor(isTocComplete ? AppPalette.celadon : AppPalette.gildedAmber)
                                        .lineLimit(1)
                                }
                            }
                        }
                    Spacer(minLength: 0)
                }
                .padding(16)
                .background {
                    ZStack {
                        AppPalette.cardBackground
                        if let coverStr = book.coverUrl, let url = URL(string: coverStr) {
                            Color.clear
                                .overlay {
                                    AsyncImage(url: url) { phase in
                                        if case .success(let image) = phase {
                                            image
                                                .resizable()
                                                .scaledToFill()
                                                .blur(radius: 26)
                                                .opacity(0.20)
                                        }
                                    }
                                }
                                .clipped()
                                .allowsHitTesting(false)
                        } else {
                            LinearGradient(
                                colors: [AppPalette.gildedAmber.opacity(0.12), AppPalette.celadon.opacity(0.08), Color.clear],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                            .allowsHitTesting(false)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(OrientalFiligreeFrame(cornerRadius: 18))
                .shadow(color: Color.black.opacity(0.07), radius: 12, x: 0, y: 5)
                
                // Primary Sculpted Action Buttons
                HStack(spacing: 10) {
                    Button {
                        if isAddedToShelf && !shelfUsesDifferentSource {
                            showRemoveAlert = true
                        } else if shelfUsesDifferentSource {
                            pendingReplaceAction = { addCurrentBookToShelf() }
                            showReplaceSourceAlert = true
                        } else {
                            addCurrentBookToShelf()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: (isAddedToShelf && !shelfUsesDifferentSource) ? "checkmark.circle.fill" : "plus.circle.fill")
                            Text(shelfUsesDifferentSource ? "换用此源" : (isAddedToShelf ? "已在书架" : "加入书架"))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .font(.system(size: 13.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 13)
                        .background(OrientalPaperButtonSurface(cornerRadius: 14))
                        .foregroundColor((isAddedToShelf && !shelfUsesDifferentSource) ? .secondary : AppPalette.inkAccent)
                    }
                    .buttonStyle(OrientalTactilePressStyle())
                    
                    Button {
                        let startReadingAction = {
                            if let saved = storage.bookshelf.first(where: { $0.title == book.title && $0.author == book.author }) {
                                book.currentChapterIndex = saved.currentChapterIndex
                                book.currentParagraphIndex = saved.currentParagraphIndex
                                book.currentCharacterOffset = saved.currentCharacterOffset
                                book.currentChapterTitle = saved.currentChapterTitle
                            }
                            addCurrentBookToShelf()
                            storage.markBookAsRecentlyRead(book)
                            isReading = true
                        }
                        if shelfUsesDifferentSource {
                            pendingReplaceAction = startReadingAction
                            showReplaceSourceAlert = true
                        } else {
                            startReadingAction()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "book.fill")
                            Text(shelfUsesDifferentSource ? "换源阅读" : (isAddedToShelf ? "继续阅读" : "立即阅读"))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .font(.system(size: 13.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 13)
                        .background(OrientalGildedButtonSurface(cornerRadius: 14))
                        .foregroundColor(.white)
                    }
                    .buttonStyle(OrientalTactilePressStyle())
                    
                    Button {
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
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: isCachingFullBook ? "stop.circle.fill" : "arrow.down.to.line.circle.fill")
                            Text(isCachingFullBook ? "停止" : "缓存")
                                .lineLimit(1)
                        }
                        .font(.system(size: 13.5, weight: .semibold))
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 13)
                        .background(OrientalPaperButtonSurface(cornerRadius: 14))
                        .foregroundColor(AppPalette.gildedAmber)
                    }
                    .buttonStyle(OrientalTactilePressStyle())
                    .disabled(chapters.isEmpty)
                }
                
                if let status = fullCacheStatusText {
                    VStack(spacing: 7) {
                        HStack(spacing: 8) {
                            if isCachingFullBook {
                                ProgressView().scaleEffect(0.75)
                            } else {
                                Image(systemName: "checkmark.seal.fill")
                                    .foregroundColor(AppPalette.celadon)
                            }
                            Text(status)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(AppPalette.inkAccent)
                            Spacer()
                        }
                        if isCachingFullBook || fullCacheProgressFraction > 0 {
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(Color.primary.opacity(0.07))
                                        .frame(height: 4)
                                    Capsule()
                                        .fill(AppPalette.primaryGradient)
                                        .frame(width: max(10, geo.size.width * min(1.0, fullCacheProgressFraction)), height: 4)
                                }
                            }
                            .frame(height: 4)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(AppPalette.cardBackground)
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(AppPalette.cardBorder, lineWidth: 0.8)
                            )
                    )
                }
                
                // Synopsis Card with Editorial Quotation Ornaments
                if let intro = book.intro, !intro.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Text("作品简介")
                                .font(.system(size: 16, weight: .bold, design: .serif))
                            OrientalSealBadge("题记")
                        }
                        HStack(alignment: .top, spacing: 6) {
                            Text("“")
                                .font(.system(size: 26, weight: .bold, design: .serif))
                                .foregroundColor(AppPalette.inkAccent.opacity(0.42))
                                .offset(y: -4)
                            Text(intro)
                                .font(.system(size: 14))
                                .foregroundColor(.secondary)
                                .lineSpacing(5)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(AppPalette.cardBackground)
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .stroke(AppPalette.cardBorder, lineWidth: 0.8)
                            )
                    )
                }
                
                // Chapters Card
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("章节目录")
                            .font(.system(size: 16, weight: .bold, design: .serif))
                        Spacer()
                        if !chapters.isEmpty {
                            Button {
                                showAllChapters = true
                            } label: {
                                HStack(spacing: 4) {
                                    Text("共 \(chapters.count) 章 · 查看全部")
                                    Image(systemName: "chevron.right")
                                }
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(AppPalette.inkAccent)
                            }
                        }
                    }
                    
                    if isLoadingChapters {
                        HStack(spacing: 10) {
                            Spacer()
                            ProgressView()
                            Text("正在智能解析章节目录...")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                            Spacer()
                        }
                        .padding(.vertical, 30)
                    } else if let error = errorMessage {
                        VStack(spacing: 12) {
                            Text(error)
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.center)
                            HStack(spacing: 12) {
                                Button("重试加载") {
                                    loadChapters()
                                }
                                .buttonStyle(.bordered)
                                
                                Button {
                                    showChangeSource = true
                                } label: {
                                    Text("一键换源")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                        .background(AppPalette.primaryGradient)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 20)
                    } else {
                        VStack(spacing: 0) {
                            let activeBookId = shelfBook?.id ?? book.id
                            let activeChapterIndex = shelfBook?.currentChapterIndex ?? book.currentChapterIndex
                            ForEach(chapters.prefix(15)) { ch in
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
                                    // An explicit chapter selection takes precedence over source-change relocation.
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
                                    isReading = true
                                } label: {
                                    HStack(spacing: 8) {
                                        Text(ch.title)
                                            .font(.system(size: 14, weight: isCurrent ? .bold : .regular))
                                            .foregroundColor(isCurrent ? AppPalette.inkAccent : .primary)
                                            .lineLimit(1)
                                        Spacer()
                                        if isCached {
                                            Text("已缓存")
                                                .font(.system(size: 9.5, weight: .semibold))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(AppPalette.celadon.opacity(0.14))
                                                .foregroundColor(AppPalette.celadon)
                                                .clipShape(Capsule())
                                        }
                                        if isCurrent {
                                            Text("上次读到")
                                                .font(.system(size: 9.5, weight: .bold))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(AppPalette.inkAccent.opacity(0.15))
                                                .foregroundColor(AppPalette.inkAccent)
                                                .clipShape(Capsule())
                                        }
                                        Image(systemName: "chevron.right")
                                            .font(.caption2)
                                            .foregroundColor(.secondary.opacity(0.4))
                                    }
                                    .padding(.vertical, 11)
                                }
                                Divider()
                            }
                            
                            if chapters.count > 15 {
                                Button {
                                    showAllChapters = true
                                } label: {
                                    Text("展开全部 \(chapters.count) 个章节")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundColor(AppPalette.inkAccent)
                                        .frame(maxWidth: .infinity)
                                        .padding(.top, 12)
                                }
                            }
                        }
                    }
                }
                .padding(16)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(AppPalette.cardBackground)
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(AppPalette.cardBorder, lineWidth: 0.8)
                        )
                )
            }
            .padding(16)
        }
        .background(AppAmbientBackdrop())
        .navigationTitle(book.title)
        .navigationBarTitleDisplayMode(.inline)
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
            ReaderView(book: book)
        }
        .onChange(of: isReading) { reading in
            if !reading, let latestShelf = shelfBook {
                let sourceChanged = latestShelf.sourceUrl != book.sourceUrl || latestShelf.bookUrl != book.bookUrl
                self.book = latestShelf
                if sourceChanged {
                    loadChapters()
                }
            }
        }
    }
    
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
