import SwiftUI

public enum BookshelfSortOrder: String, CaseIterable {
    case recent = "最近"
    case title = "书名"
}

public struct BookshelfView: View {
    @ObservedObject var storage = StorageManager.shared
    @ObservedObject var speech = SpeechSynthesizerManager.shared
    @State private var selectedBook: Book?
    @State private var openWithAutoListen = false
    @State private var showingSearch = false
    @State private var isGridView = true
    @State private var sortOrder: BookshelfSortOrder = .recent
    @State private var isCheckingUpdates = false
    @State private var updateStatusBanner: String? = nil
    
    @Environment(\.dynamicTypeSize) private var typeSize

    private func layout(in geometry: GeometryProxy) -> ShelfLayout {
        var fold: CGRect?
        if #available(iOS 27.1, *) {
            fold = geometry.reservedRegions(kind: .division, options: .includeInactive)
                .map(\.frame).first { $0.height > $0.width }
        }
        return ShelfLayout(width: geometry.size.width, fold: fold, largeText: typeSize.isAccessibilitySize)
    }

    private var sortedShelfBooks: [Book] {
        switch sortOrder {
        case .recent:
            return storage.bookshelf
        case .title:
            return storage.bookshelf.sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
        }
    }

    public init() {}
    
    private func openBook(_ book: Book, startListening: Bool = false) {
        let fresh = storage.bookshelf.first(where: {
            $0.id == book.id || ($0.title == book.title && $0.author == book.author)
        }) ?? book
        openWithAutoListen = startListening
        storage.markBookAsRecentlyRead(fresh)
        selectedBook = storage.bookshelf.first(where: {
            $0.id == fresh.id || ($0.title == fresh.title && $0.author == fresh.author)
        }) ?? fresh
    }

    private func performShelfUpdateCheck() async {
        guard !isCheckingUpdates, !storage.bookshelf.isEmpty else { return }
        isCheckingUpdates = true
        withAnimation { updateStatusBanner = "正在检查 \(storage.bookshelf.count) 本藏书最新章节..." }
        let outcome = await storage.checkBookshelfUpdates()
        isCheckingUpdates = false
        withAnimation {
            if outcome.updated > 0 {
                updateStatusBanner = "追更完成：发现 \(outcome.updated) 本藏书有新章节！"
            } else if outcome.checked > 0 {
                updateStatusBanner = "已检查 \(outcome.checked) 本藏书 · 当前均为最新章节"
            } else {
                updateStatusBanner = "网络繁忙，请稍后下拉重试"
            }
        }
        try? await Task.sleep(nanoseconds: 2_800_000_000)
        if !isCheckingUpdates {
            withAnimation { updateStatusBanner = nil }
        }
    }
    
    public var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                shelfContent(layout: layout(in: geometry))
            }
            .background(AppAmbientBackdrop())
            .refreshable {
                await performShelfUpdateCheck()
            }
            .safeAreaInset(edge: .bottom) {
                if speech.isSpeaking {
                    miniTTSPlayerBar
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showingSearch) {
                SearchView()
            }
            .fullScreenCover(item: $selectedBook) { book in
                ReaderView(book: book, startListeningImmediately: openWithAutoListen)
            }
        }
    }
    
    private func shelfContent(layout: ShelfLayout) -> some View {
        ScrollView(showsIndicators: false) {
            if storage.bookshelf.isEmpty {
                shelfHeading(onArtwork: false)
                emptyShelfView
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    if let banner = updateStatusBanner {
                        HStack(spacing: 8) {
                            if isCheckingUpdates {
                                ProgressView().scaleEffect(0.75)
                            } else {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundColor(AppPalette.gildedAmber)
                            }
                            Text(banner)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.primary)
                            Spacer()
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(AppPalette.cardBackground)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(AppPalette.cardBorder, lineWidth: 0.8))
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                        .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        shelfHeading(onArtwork: true)
                        if let recentBook = storage.mostRecentBook {
                            continueReadingCard(book: recentBook, layout: layout)
                        }
                    }
                    .background(DuskPanorama(compact: !layout.isWide))
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .shadow(color: AppPalette.twilight.opacity(0.16), radius: 10, y: 5)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)

                    HStack(spacing: 6) {
                        Text("全部藏书")
                            .accessibilityIdentifier("shelf.all")
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .layoutPriority(1)
                            .font(.headline)
                        Text("\(storage.bookshelf.count)")
                            .font(.caption.bold().monospacedDigit())
                            .foregroundStyle(AppPalette.inkAccent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(AppPalette.inkAccent.opacity(0.10), in: Capsule())
                        Spacer(minLength: 0)
                        Button {
                            sortOrder = sortOrder == .recent ? .title : .recent
                        } label: {
                            Label(sortOrder.rawValue, systemImage: "arrow.up.arrow.down")
                                .font(.subheadline)
                                .frame(minHeight: 44)
                        }
                        Button {
                            isGridView.toggle()
                        } label: {
                            Label(isGridView ? "列表" : "宫格", systemImage: isGridView ? "list.bullet" : "square.grid.2x2")
                                .labelStyle(.iconOnly)
                                .frame(width: 44, height: 44)
                        }
                    }
                    .foregroundColor(.primary)
                    .padding(.horizontal, 16)

                    // Bookshelf Grid or List
                    if isGridView {
                        LazyVGrid(columns: layout.columns, spacing: 22) {
                            ForEach(sortedShelfBooks) { book in
                                BookshelfGridItem(book: book)
                                    .onTapGesture {
                                        openBook(book)
                                    }
                                    .contextMenu {
                                        bookContextMenu(for: book)
                                    }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 32)
                    } else {
                        LazyVStack(spacing: 12) {
                            ForEach(sortedShelfBooks) { book in
                                BookshelfListItem(book: book)
                                    .onTapGesture {
                                        openBook(book)
                                    }
                                    .contextMenu {
                                        bookContextMenu(for: book)
                                    }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 32)
                    }
                }
            }
        }
    }

    // MARK: - Detached Mini TTS Player Bar
    private var speechBadgeText: String {
        switch speech.expressiveStyle {
        case .multiRoleDrama: return "剧场分角"
        case .emotionalSingleVoice: return "情感演绎"
        case .flat: return speech.selectedVoice.shortName
        }
    }

    private var miniTTSPlayerBar: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [AppPalette.violet, AppPalette.indigo],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 36, height: 36)
                Image(systemName: speech.isPaused ? "headphones" : "waveform")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(.white)
            }
            
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(speech.currentBookTitle)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    
                    Text(speechBadgeText)
                        .font(.system(size: 9.5, weight: .bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(AppPalette.inkAccent.opacity(0.15))
                        .foregroundColor(AppPalette.inkAccent)
                        .clipShape(Capsule())
                }
                Text(speech.currentChapterTitle)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
                if let ctx = speech.context {
                    openBook(ctx.book)
                } else if let recent = storage.mostRecentBook {
                    openBook(recent)
                }
            }
            
            Button {
                speech.resumeOrPause()
            } label: {
                Image(systemName: speech.isPaused ? "play.circle.fill" : "pause.circle.fill")
                    .font(.system(size: 29))
                    .foregroundStyle(
                        LinearGradient(colors: [AppPalette.violet, AppPalette.indigo], startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
            }
            
            Button {
                speech.skipNext()
            } label: {
                Image(systemName: "forward.end.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.primary.opacity(0.85))
                    .frame(width: 28, height: 28)
                    .background(Color.primary.opacity(0.06))
                    .clipShape(Circle())
            }
            
            Button {
                speech.stop()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.secondary)
                    .frame(width: 24, height: 24)
                    .background(Color.secondary.opacity(0.12))
                    .clipShape(Circle())
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(
                    LinearGradient(
                        colors: [AppPalette.inkAccent.opacity(0.28), AppPalette.inkAccent.opacity(0.16), Color.clear],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
        .shadow(color: Color.black.opacity(0.14), radius: 10, x: 0, y: 4)
    }
    
    private func shelfHeading(onArtwork: Bool) -> some View {
        LibraryHeader(title: "书架", onArtwork: onArtwork) {
            Button { showingSearch = true } label: {
                Label("搜书", systemImage: "magnifyingglass")
            }
            if !storage.bookshelf.isEmpty {
                Button {
                    Task { await performShelfUpdateCheck() }
                } label: {
                    if isCheckingUpdates {
                        ProgressView().tint(.white)
                    } else {
                        Label("追更", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(isCheckingUpdates)
            }
        }
    }

    // MARK: - Hero Continue Reading Banner
    private func continueReadingCard(book: Book, layout: ShelfLayout) -> some View {
        let savedPos = storage.getSavedReadingPosition(for: book)
        let chapIdx = max(book.currentChapterIndex, savedPos.chapterIndex)
        let paraNum = (savedPos.chapterIndex == chapIdx ? savedPos.paragraphIndex : (book.currentParagraphIndex ?? 0)) + 1
        let progressFraction: Double = book.totalChapters > 0
            ? min(1.0, max(0, Double(chapIdx + 1) / Double(book.totalChapters)))
            : 0.08
        let progressPercent: Int = book.totalChapters > 0
            ? min(100, max(1, Int((progressFraction * 100).rounded())))
            : 0

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: layout.isWide ? 20 : 12) {
                Button { openBook(book) } label: {
                    BookCoverView(title: book.title, author: book.author, coverUrl: book.coverUrl,
                                  width: layout.coverWidth, height: layout.coverWidth * 1.44, cornerRadius: 7)
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(.white.opacity(0.25)))
                        .shadow(color: .black.opacity(0.26), radius: 7, y: 4)
                }
                .accessibilityLabel("打开\(book.title)")
                VStack(alignment: .leading, spacing: 7) {
                    Button { openBook(book) } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(book.title)
                                .font(layout.isWide ? .title2.bold() : .headline)
                            Text(book.currentChapterTitle ?? "开始阅读")
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.86))
                        }
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    HStack(spacing: 8) {
                        if book.totalChapters > 0 {
                            ProgressView(value: progressFraction)
                                .tint(AppPalette.apricot)
                            Text("\(progressPercent)%")
                        } else {
                            Text("第 \(chapIdx + 1) 章 · 第 \(paraNum) 段")
                        }
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppPalette.apricot)
                    .frame(maxWidth: 240, alignment: .leading)
                    if !layout.stackActions {
                        resumeButtons(book, compact: layout.iconOnly)
                    }
                }
                .frame(maxWidth: layout.isWide ? layout.infoWidth : .infinity, alignment: .leading)
                if layout.isWide { Spacer(minLength: 0) }
            }
            if layout.stackActions { resumeButtons(book, compact: false) }
        }
        .buttonStyle(.plain)
        .foregroundColor(.white)
        .padding(.horizontal, 16)
        .padding(.top, layout.isWide ? 6 : 0)
        .padding(.bottom, 18)
    }

    private func resumeButtons(_ book: Book, compact: Bool) -> some View {
        HStack(spacing: 8) {
            Button { openBook(book) } label: {
                Text("继续阅读")
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, minHeight: 38)
                    .foregroundStyle(AppPalette.twilight)
                    .background(LinearGradient(colors: [AppPalette.apricot, AppPalette.coral],
                                               startPoint: .leading, endPoint: .trailing), in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("shelf.resume")
            Button { openBook(book, startListening: true) } label: {
                HStack(spacing: 5) {
                    Image(systemName: "headphones")
                    if !compact { Text("续听") }
                }
                .padding(.horizontal, 10)
                .frame(minWidth: 44, minHeight: 38)
                .background(.white.opacity(0.14), in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.38)))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("续听")
            .accessibilityIdentifier("shelf.listen")
        }
        .frame(maxWidth: 220, alignment: .leading)
        .lineLimit(1)
        .font(.subheadline.weight(.semibold))
    }

    // MARK: - Empty State
    private var emptyShelfView: some View {
        VStack(spacing: 18) {
            DuskPanorama(compact: false)
                .frame(height: 152)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .padding(.horizontal, 16)

            Text("一卷书香，清风自来")
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(.primary)
            
            Text("搜索书名或作者，把喜欢的书加入书架。")
                .font(.system(size: 13))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
                .padding(.horizontal, 36)
            
            Button {
                showingSearch = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                    Text("去探索")
                }
                .font(.system(size: 15, weight: .semibold))
                .padding(.horizontal, 28)
                .padding(.vertical, 13)
                .background(
                    LinearGradient(
                        colors: [AppPalette.violet, AppPalette.indigo],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .foregroundColor(.white)
                .clipShape(Capsule())
                .shadow(color: AppPalette.inkAccent.opacity(0.3), radius: 8, x: 0, y: 4)
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
    }
    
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
        Button(role: .destructive) {
            storage.removeBookFromShelf(book)
        } label: {
            Label("移出书架", systemImage: "trash")
        }
    }
}

struct BookshelfGridItem: View {
    let book: Book
    
    private var progressFraction: Double {
        guard book.totalChapters > 0 else { return 0 }
        return min(1.0, max(0, Double(book.currentChapterIndex + 1) / Double(book.totalChapters)))
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                BookCoverView(
                    title: book.title,
                    author: book.author,
                    coverUrl: book.coverUrl,
                    cornerRadius: 9
                )
                
                if book.hasUnreadUpdate == true {
                    Text("更新")
                        .font(.system(size: 9, weight: .heavy))
                        .foregroundColor(.white)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 2)
                        .background(AppPalette.vermilion)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .shadow(color: AppPalette.vermilion.opacity(0.35), radius: 3, x: 0, y: 1.5)
                        .offset(x: -3, y: -3)
                }
            }
            
            if book.totalChapters > 0 {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(0.07))
                            .frame(height: 2.5)
                        Capsule()
                            .fill(AppPalette.primaryGradient)
                            .frame(width: max(2, geo.size.width * progressFraction), height: 2.5)
                    }
                }
                .frame(height: 2.5)
                .padding(.top, 1)
            }
            
            Text(book.title)
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(1)
                .foregroundColor(.primary)
            
            Text(book.currentChapterTitle ?? book.author)
                .font(.caption)
                .lineLimit(1)
                .foregroundColor(.secondary)
        }
    }
}

struct BookshelfListItem: View {
    let book: Book
    
    private var progressFraction: Double {
        guard book.totalChapters > 0 else { return 0 }
        return min(1.0, max(0, Double(book.currentChapterIndex + 1) / Double(book.totalChapters)))
    }
    
    var body: some View {
        HStack(spacing: 14) {
            BookCoverView(
                title: book.title,
                author: book.author,
                coverUrl: book.coverUrl,
                width: 58,
                height: 80,
                cornerRadius: 7
            )
            
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(book.title)
                        .font(.system(size: 15.5, weight: .bold))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    
                    if book.hasUnreadUpdate == true {
                        Text("有更新")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(AppPalette.vermilion)
                            .clipShape(Capsule())
                    }
                    
                    Spacer()
                    
                    Text(book.sourceName)
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(AppPalette.inkAccent.opacity(0.10))
                        .foregroundColor(AppPalette.inkAccent)
                        .clipShape(Capsule())
                        .lineLimit(1)
                }
                
                Text(book.author.isEmpty ? "佚名" : book.author)
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                
                HStack(spacing: 6) {
                    Image(systemName: "book.pages")
                        .font(.system(size: 10))
                        .foregroundColor(AppPalette.inkAccent.opacity(0.8))
                    Text(book.currentChapterTitle ?? "尚未开始阅读")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(AppPalette.inkAccent)
                        .lineLimit(1)
                }
                
                if book.totalChapters > 0 {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.primary.opacity(0.07))
                                .frame(height: 3.5)
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [AppPalette.violet, AppPalette.indigo],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: max(2, geo.size.width * progressFraction), height: 3.5)
                        }
                    }
                    .frame(height: 3.5)
                }
            }
            
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundColor(.secondary.opacity(0.45))
        }
        .padding(13)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(AppPalette.cardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(AppPalette.cardBorder, lineWidth: 0.8)
                )
                .shadow(color: Color.black.opacity(0.04), radius: 6, x: 0, y: 2)
        )
    }
}
