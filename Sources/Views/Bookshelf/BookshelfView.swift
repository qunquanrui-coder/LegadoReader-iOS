import SwiftUI
import UniformTypeIdentifiers

public enum BookshelfSortOrder: String, CaseIterable {
    case recent = "最近"
    case title = "书名"
}

public struct BookshelfView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var storage = StorageManager.shared
    @ObservedObject var speech = SpeechSynthesizerManager.shared
    @State private var selectedBook: Book?
    @State private var openWithAutoListen = false
    @State private var showingSearch = false
    @State private var isGridView = true
    @State private var sortOrder: BookshelfSortOrder = .recent
    @State private var selectedGroup: String = "全部"
    @State private var showLocalBookImporter = false
    @State private var isImportingLocalBook = false
    @State private var localImportAlert: String? = nil
    @State private var isCheckingUpdates = false
    @State private var updateStatusBanner: String? = nil
    @State private var shelfContainerWidth: CGFloat = 375
    @State private var bookPendingRemoval: Book? = nil
    
    // Adaptive column count per shelf row (3 on standard iPhone / Duo outer cover, 4-6 on unfolded Duo inner screen)
    private var shelfColumnCount: Int {
        let usable = max(240, shelfContainerWidth - 32)
        if usable < 430 { return 3 }
        return max(3, min(6, Int((usable + 16) / 132)))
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
                updateStatusBanner = "追更完成：发现 \(outcome.updated) 本藏书有新章节！"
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
        NavigationStack {
            ScrollView(showsIndicators: false) {
                if storage.bookshelf.isEmpty {
                    emptyShelfView
                } else {
                    VStack(alignment: .leading, spacing: 22) {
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

                        // Top Hero "Continue Reading" Card — always binds to the most recently read book
                        if let recentBook = storage.mostRecentBook {
                            continueReadingCard(book: recentBook)
                                .padding(.horizontal, 16)
                                .padding(.top, updateStatusBanner == nil ? 8 : 0)
                        }
                        
                        // Fused Studio Ribbon: Group Filter Pills (left) + Segmented Grid/List & Sort Capsule (right)
                        HStack(spacing: 8) {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 7) {
                                    ForEach(availableShelfGroups, id: \.self) { group in
                                        let active = (selectedGroup == group)
                                        Button {
                                            withAnimation(.easeInOut(duration: 0.18)) {
                                                selectedGroup = group
                                            }
                                        } label: {
                                            Text(group)
                                                .font(.system(size: 12, weight: active ? .bold : .medium, design: .serif))
                                                .lineLimit(1)
                                                .fixedSize(horizontal: true, vertical: false)
                                                .padding(.horizontal, 12.5)
                                                .padding(.vertical, 6)
                                                .background(
                                                    Group {
                                                        if active {
                                                            OrientalGildedButtonSurface(isCapsule: true)
                                                        } else {
                                                            OrientalPaperButtonSurface(isCapsule: true)
                                                        }
                                                    }
                                                )
                                                .foregroundColor(active ? .white : .secondary)
                                        }
                                        .buttonStyle(OrientalTactilePressStyle())
                                    }
                                }
                                .padding(.vertical, 5)
                            }

                            // Compact sort button
                            Button {
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                    sortOrder = (sortOrder == .recent) ? .title : .recent
                                }
                            } label: {
                                Image(systemName: "arrow.up.arrow.down")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundColor(.primary.opacity(0.8))
                                    .frame(width: 30, height: 30)
                                    .background(AppPalette.cardBackground)
                                    .clipShape(Circle())
                                    .overlay(Circle().stroke(AppPalette.cardBorder, lineWidth: 0.9))
                            }
                            .accessibilityLabel("排序：\(sortOrder.rawValue)")

                            // Fused Segmented Grid / List Capsule Toggle (matches v5.0 studio shelf bar)
                            HStack(spacing: 0) {
                                Button {
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                        isGridView = true
                                    }
                                } label: {
                                    Image(systemName: "square.grid.2x2")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundColor(isGridView ? .white : .secondary)
                                        .frame(width: 30, height: 28)
                                        .background(
                                            Group {
                                                if isGridView {
                                                    OrientalGildedButtonSurface(isCapsule: true)
                                                } else {
                                                    Color.clear
                                                }
                                            }
                                        )
                                }
                                .accessibilityLabel("宫格书架")

                                Button {
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                        isGridView = false
                                    }
                                } label: {
                                    Image(systemName: "list.bullet")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundColor(!isGridView ? .white : .secondary)
                                        .frame(width: 30, height: 28)
                                        .background(
                                            Group {
                                                if !isGridView {
                                                    OrientalGildedButtonSurface(isCapsule: true)
                                                } else {
                                                    Color.clear
                                                }
                                            }
                                        )
                                }
                                .accessibilityLabel("列表视图")
                            }
                            .padding(2)
                            .background(AppPalette.cardBackground)
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(AppPalette.cardBorder, lineWidth: 0.9))
                        }
                        .padding(.horizontal, 16)

                        if sortedShelfBooks.isEmpty {
                            VStack(spacing: 10) {
                                Image(systemName: "tray")
                                    .font(.system(size: 28))
                                    .foregroundColor(AppPalette.inkAccent.opacity(0.5))
                                Text("「\(selectedGroup)」分组暂无藏书")
                                    .font(.system(size: 14, weight: .semibold, design: .serif))
                                    .foregroundColor(.secondary)
                                if selectedGroup == "本地" {
                                    Button {
                                        showLocalBookImporter = true
                                    } label: {
                                        Label("导入本地 .txt / .epub", systemImage: "doc.badge.plus")
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .padding(.horizontal, 16)
                                            .padding(.vertical, 8)
                                            .background(OrientalGildedButtonSurface(isCapsule: true))
                                            .foregroundColor(.white)
                                    }
                                    .buttonStyle(OrientalTactilePressStyle())
                                    .disabled(isImportingLocalBook)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 44)
                        } else if isGridView {
                            let cols = shelfColumnCount
                            let rows = chunkedShelfRows(columns: cols)
                            LazyVStack(spacing: 20) {
                                ForEach(Array(rows.enumerated()), id: \.offset) { _, rowBooks in
                                    VStack(spacing: 0) {
                                        HStack(alignment: .bottom, spacing: 14) {
                                            ForEach(rowBooks) { book in
                                                BookshelfGridCoverCell(book: book)
                                                    .frame(maxWidth: .infinity)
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
                                        .padding(.horizontal, 6)
                                        .zIndex(1)

                                        BookshelfLedgeView()
                                            .padding(.top, 0)

                                        HStack(alignment: .top, spacing: 14) {
                                            ForEach(rowBooks) { book in
                                                BookshelfGridCaptionCell(book: book)
                                                    .frame(maxWidth: .infinity, alignment: .leading)
                                                    .onTapGesture {
                                                        openBook(book)
                                                    }
                                            }
                                            if rowBooks.count < cols {
                                                ForEach(0..<(cols - rowBooks.count), id: \.self) { _ in
                                                    Color.clear
                                                        .frame(maxWidth: .infinity)
                                                }
                                            }
                                        }
                                        .padding(.horizontal, 6)
                                        .padding(.top, 8)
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
            .background(
                GeometryReader { geo in
                    AppAmbientBackdrop()
                        .onAppear {
                            if geo.size.width > 0 { shelfContainerWidth = geo.size.width }
                        }
                        .onChange(of: geo.size.width) { newWidth in
                            if newWidth > 0 { shelfContainerWidth = newWidth }
                        }
                }
            )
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
            .navigationTitle("云卷 · 书架")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    HStack(spacing: 6) {
                        Button {
                            showLocalBookImporter = true
                        } label: {
                            HStack(spacing: 3.5) {
                                if isImportingLocalBook {
                                    ProgressView().scaleEffect(0.65)
                                } else {
                                    Image(systemName: "doc.badge.plus")
                                        .font(.system(size: 11.5, weight: .semibold))
                                }
                                Text("导入")
                                    .font(.system(size: 12.5, weight: .semibold))
                            }
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(AppPalette.cardBackground)
                            .foregroundColor(AppPalette.celadon)
                            .clipShape(Capsule())
                            .overlay(
                                Capsule()
                                    .stroke(AppPalette.cardBorder, lineWidth: 0.9)
                            )
                        }
                        .disabled(isImportingLocalBook)

                        Button {
                            Haptics.selection()
                            let current = storage.readerConfig.effectiveAppGlassTheme
                            let wantDark = (colorScheme != .dark)
                            let nextTheme = (current.isDark == wantDark) ? current : current.oppositeTonePeer
                            storage.readerConfig.selectGlassTheme(nextTheme, followSystem: false)
                            storage.saveConfig()
                        } label: {
                            Image(systemName: colorScheme == .dark ? "sun.max.fill" : "moon.stars.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(AppPalette.gildedAmber)
                                .frame(width: 30, height: 30)
                                .appleFloatingGlass(in: Circle(), interactive: true)
                        }
                        .accessibilityLabel(colorScheme == .dark ? "切换浅色琉璃主题" : "切换深色磨玻璃主题")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 8) {
                        if !storage.bookshelf.isEmpty {
                            Button {
                                Task { await performShelfUpdateCheck() }
                            } label: {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(AppPalette.inkAccent)
                                    .frame(width: 30, height: 30)
                                    .background(AppPalette.cardBackground)
                                    .clipShape(Circle())
                                    .overlay(
                                        Circle()
                                            .stroke(AppPalette.cardBorder, lineWidth: 0.9)
                                    )
                            }
                            .disabled(isCheckingUpdates)
                            .accessibilityLabel("追更检查")
                        }

                        Button {
                            showingSearch = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "magnifyingglass")
                                Text("搜书")
                            }
                            .font(.system(size: 12.5, weight: .semibold))
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(AppPalette.cardBackground)
                            .foregroundColor(AppPalette.inkAccent)
                            .clipShape(Capsule())
                            .overlay(
                                Capsule()
                                    .stroke(AppPalette.cardBorder, lineWidth: 0.9)
                            )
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
            .alert("本地导入提示", isPresented: Binding(
                get: { localImportAlert != nil },
                set: { if !$0 { localImportAlert = nil } }
            )) {
                Button("好的", role: .cancel) { localImportAlert = nil }
            } message: {
                Text(localImportAlert ?? "")
            }
            .alert("移出书架？", isPresented: Binding(
                get: { bookPendingRemoval != nil },
                set: { if !$0 { bookPendingRemoval = nil } }
            )) {
                Button("确认移出", role: .destructive) {
                    if let target = bookPendingRemoval {
                        bookPendingRemoval = nil
                        storage.removeBookFromShelf(target)
                        Haptics.medium()
                    }
                }
                Button("取消", role: .cancel) {
                    bookPendingRemoval = nil
                }
            } message: {
                if let target = bookPendingRemoval {
                    Text("将《\(target.title)》移出书架并清理其本地离线缓存，此操作不可撤销。")
                }
            }
            .sheet(isPresented: $showingSearch) {
                SearchView(showsCloseButton: true)
            }
            .fullScreenCover(item: $selectedBook) { book in
                ReaderView(book: book, startListeningImmediately: openWithAutoListen)
            }
        }
    }

    private func handleLocalBookImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let err):
            localImportAlert = "选择文件失败：\(err.localizedDescription)"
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
                        $0.id == book.id || ($0.title == book.title && $0.author == book.author)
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
                    localImportAlert = "导入成功：《\(saved.title)》共解析 \(parsed.chapters.count) 章，已加入本地书架。"
                } catch {
                    isImportingLocalBook = false
                    localImportAlert = error.localizedDescription
                }
            }
        }
    }
    
    // MARK: - Detached Mini TTS Player Bar
    private var speechBadgeText: String {
        if !speech.activeSpeakerLabel.isEmpty {
            return speech.activeSpeakerLabel
        }
        switch speech.expressiveStyle {
        case .multiRoleDrama: return "剧场分角"
        case .emotionalSingleVoice: return "情感演绎"
        case .flat: return speech.selectedVoice.shortName
        }
    }

    private var miniTTSPlayerBar: some View {
        let eqBarCount = shelfContainerWidth >= 480 ? 21 : (shelfContainerWidth >= 380 ? 15 : 11)
        let titleLine = [speech.currentBookTitle, speech.currentChapterTitle]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")

        return HStack(spacing: 8) {
            // Left Active Role Pill ([🔊 女声 · 林婉儿]) capped cleanly for narrow Duo outer screen
            HStack(spacing: 4) {
                Image(systemName: speech.isPaused ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(Color(red: 0.94, green: 0.82, blue: 0.58))
                Text(speechBadgeText)
                    .font(.system(size: 10.5, weight: .semibold, design: .serif))
                    .foregroundColor(Color(red: 0.96, green: 0.92, blue: 0.84))
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(Color.white.opacity(0.09))
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(Color(red: 0.86, green: 0.74, blue: 0.50).opacity(0.28), lineWidth: 0.7)
            )
            .frame(maxWidth: shelfContainerWidth < 380 ? 94 : 116, alignment: .leading)
            .onTapGesture {
                if let ctx = speech.context {
                    openBook(ctx.book)
                } else if let recent = storage.mostRecentBook {
                    openBook(recent)
                }
            }

            // Center Full-Width Symmetric Golden Audio Spectrum + Subtle Book Title
            VStack(spacing: 2) {
                WideSpeechEqualizerView(
                    isActive: speech.isSpeaking && !speech.isPaused && !speech.isLoadingAudio,
                    barCount: eqBarCount
                )
                .id(eqBarCount)
                if !titleLine.isEmpty {
                    Text(titleLine)
                        .font(.system(size: 9.5, weight: .medium, design: .serif))
                        .foregroundColor(Color(red: 0.88, green: 0.82, blue: 0.72).opacity(0.76))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .onTapGesture {
                if let ctx = speech.context {
                    openBook(ctx.book)
                } else if let recent = storage.mostRecentBook {
                    openBook(recent)
                }
            }

            // Right Clean Playback Controls (Pause/Play, Next, Close)
            HStack(spacing: 5) {
                Button {
                    speech.resumeOrPause()
                } label: {
                    Image(systemName: speech.isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundColor(Color(red: 0.97, green: 0.93, blue: 0.85))
                        .frame(width: 30, height: 30)
                        .background(Color.white.opacity(0.11))
                        .clipShape(Circle())
                }
                .contentShape(Circle())

                Button {
                    speech.skipNext()
                } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Color(red: 0.92, green: 0.86, blue: 0.76))
                        .frame(width: 28, height: 28)
                        .background(Color.white.opacity(0.08))
                        .clipShape(Circle())
                }
                .contentShape(Circle())

                Button {
                    speech.stop()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(Color(red: 0.82, green: 0.76, blue: 0.68).opacity(0.85))
                        .frame(width: 26, height: 26)
                        .background(Color.white.opacity(0.07))
                        .clipShape(Circle())
                }
                .contentShape(Circle())
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(AudioDockObsidianSurface(isCapsule: true))
    }
    
    // MARK: - Hero Continue Reading Banner
    private func continueReadingCard(book: Book) -> some View {
        let savedPos = storage.getSavedReadingPosition(for: book)
        let chapIdx = max(book.currentChapterIndex, savedPos.chapterIndex)
        let paraNum = (savedPos.chapterIndex == chapIdx ? savedPos.paragraphIndex : (book.currentParagraphIndex ?? 0)) + 1
        let progressFraction: Double = book.totalChapters > 0
            ? min(1.0, max(0.02, Double(chapIdx + 1) / Double(book.totalChapters)))
            : 0.08
        let progressPercent: Int = book.totalChapters > 0
            ? min(100, max(1, Int((Double(chapIdx + 1) / Double(book.totalChapters)) * 100)))
            : 0

        return HStack(spacing: 13) {
                BookCoverView(
                    title: book.title,
                    author: book.author,
                    coverUrl: book.coverUrl,
                    width: 72,
                    height: 100,
                    cornerRadius: 9,
                    badgeText: progressPercent > 0 ? "\(progressPercent)%" : nil
                )
                
                VStack(alignment: .leading, spacing: 6.5) {
                    HStack(spacing: 6) {
                        HStack(spacing: 3) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 9, weight: .bold))
                            Text("正在品读")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(AppPalette.vermilion.opacity(0.12))
                        .foregroundColor(AppPalette.vermilion)
                        .clipShape(Capsule())
                        
                        Text(book.sourceName)
                            .font(.system(size: 10, weight: .medium))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(AppPalette.celadon.opacity(0.13))
                            .foregroundColor(AppPalette.celadon)
                            .clipShape(Capsule())
                            .lineLimit(1)

                        Spacer(minLength: 0)
                        OrientalSealBadge("云卷")
                    }
                    
                    Text(book.title)
                        .font(.system(size: 17.5, weight: .bold, design: .serif))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    
                    HStack(spacing: 5) {
                        Image(systemName: "bookmark.fill")
                            .font(.system(size: 10))
                            .foregroundColor(AppPalette.inkAccent)
                        Text(book.currentChapterTitle ?? "点击开始阅读第一章")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    
                    // Visual Reading Progress Bar + Compact Chapter Counter (zero truncation on narrow Duo cover screen)
                    HStack(spacing: 8) {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(AppPalette.inkAccent.opacity(0.14))
                                    .frame(height: 4.5)
                                Capsule()
                                    .fill(AppPalette.primaryGradient)
                                    .frame(width: max(12, geo.size.width * progressFraction), height: 4.5)
                            }
                        }
                        .frame(height: 4.5)
                        
                        Text(book.totalChapters > 0 ? "\(chapIdx + 1)/\(book.totalChapters)章" : "第\(paraNum)段")
                            .font(.system(size: 10.5, weight: .medium, design: .rounded))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.vertical, 1)
                    
                    HStack(alignment: .center, spacing: 8) {
                        Button {
                            openBook(book, startListening: true)
                        } label: {
                            HStack(spacing: 3.5) {
                                Image(systemName: "headphones")
                                    .font(.system(size: 10.5, weight: .bold))
                                Text("续听")
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                            }
                            .font(.system(size: 11.5, weight: .semibold))
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6.5)
                            .background(OrientalPaperButtonSurface(isCapsule: true))
                            .foregroundColor(AppPalette.inkAccent)
                        }
                        .buttonStyle(OrientalTactilePressStyle())
                        
                        Button {
                            openBook(book, startListening: false)
                        } label: {
                            HStack(spacing: 4) {
                                Text("继续阅读")
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                                Image(systemName: "arrow.right")
                                    .font(.system(size: 9.5, weight: .bold))
                            }
                            .font(.system(size: 11.5, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6.5)
                            .background(OrientalGildedButtonSurface(isCapsule: true))
                            .foregroundColor(.white)
                        }
                        .buttonStyle(OrientalTactilePressStyle())
                    }
                }
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(AppPalette.cardBackground)
                    .overlay(OrientalFiligreeFrame(cornerRadius: 18))
                    .shadow(color: Color.black.opacity(0.08), radius: 14, x: 0, y: 6)
            )
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .onTapGesture {
                openBook(book, startListening: false)
            }
    }
    
    // MARK: - Empty State
    private var emptyShelfView: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 90)
            
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [AppPalette.gildedAmber.opacity(0.18), AppPalette.celadon.opacity(0.12)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 110, height: 110)
                
                Image(systemName: "books.vertical.fill")
                    .font(.system(size: 46))
                    .foregroundStyle(AppPalette.primaryGradient)
            }
            
            Text("一卷云舒，清风自来")
                .font(.system(size: 20, weight: .bold, design: .serif))
                .foregroundColor(.primary)
            
            Text("随应用提供 \(storage.bundledSourceCount) 个内置书源\n可按书名或作者搜索，站点可用性以联网结果为准")
                .font(.system(size: 13))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
                .padding(.horizontal, 36)
            
            HStack(spacing: 12) {
                Button {
                    showingSearch = true
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "magnifyingglass")
                        Text("探索全网小说")
                    }
                    .font(.system(size: 14.5, weight: .semibold))
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                    .background(OrientalGildedButtonSurface(isCapsule: true))
                    .foregroundColor(.white)
                }
                .buttonStyle(OrientalTactilePressStyle())

                Button {
                    showLocalBookImporter = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "doc.badge.plus")
                        Text("导入本地书")
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(OrientalPaperButtonSurface(isCapsule: true))
                    .foregroundColor(AppPalette.inkAccent)
                }
                .buttonStyle(OrientalTactilePressStyle())
                .disabled(isImportingLocalBook)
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
            bookPendingRemoval = book
        } label: {
            Label("移出书架", systemImage: "trash")
        }
    }
}

struct BookshelfGridCoverCell: View {
    let book: Book

    private var badgeLabel: String? {
        if book.totalChapters > 0 {
            let pct = min(100, max(1, Int((Double(book.currentChapterIndex + 1) / Double(book.totalChapters)) * 100)))
            return "\(pct)%"
        }
        return book.currentChapterIndex > 0 ? "第\(book.currentChapterIndex + 1)章" : nil
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            BookCoverView(
                title: book.title,
                author: book.author,
                coverUrl: book.coverUrl,
                cornerRadius: 9,
                badgeText: badgeLabel
            )

            if book.hasUnreadUpdate == true {
                Text("更新")
                    .font(.system(size: 9, weight: .heavy))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundColor(.white)
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 2)
                    .background(AppPalette.solidVermilionBadge)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .shadow(color: AppPalette.solidVermilionBadge.opacity(0.35), radius: 3, x: 0, y: 1.5)
                    .offset(x: 3, y: -4)
            } else if book.isPinned == true {
                Image(systemName: "pin.fill")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(.white)
                    .padding(4)
                    .background(AppPalette.gildedAmber)
                    .clipShape(Circle())
                    .shadow(color: AppPalette.gildedAmber.opacity(0.35), radius: 3, x: 0, y: 1.5)
                    .offset(x: 3, y: -4)
            } else if LocalBookStorage.isLocalBook(book) {
                Text("本地")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(AppPalette.celadon)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .offset(x: 3, y: -4)
            }
        }
    }
}

struct BookshelfGridCaptionCell: View {
    let book: Book

    private var progressFraction: Double {
        guard book.totalChapters > 0 else { return 0 }
        return min(1.0, max(0.04, Double(book.currentChapterIndex + 1) / Double(book.totalChapters)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3.5) {
            if book.totalChapters > 0 {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(0.08))
                            .frame(height: 2.5)
                        Capsule()
                            .fill(AppPalette.primaryGradient)
                            .frame(width: max(8, geo.size.width * progressFraction), height: 2.5)
                    }
                }
                .frame(height: 2.5)
            }

            Text(book.title)
                .font(.system(size: 13, weight: .bold, design: .serif))
                .lineLimit(1)
                .foregroundColor(.primary)

            Text(book.currentChapterTitle ?? book.author)
                .font(.system(size: 10.5))
                .lineLimit(1)
                .foregroundColor(.secondary)
        }
    }
}

struct BookshelfGridItem: View {
    let book: Book
    
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            BookshelfGridCoverCell(book: book)
            BookshelfGridCaptionCell(book: book)
        }
    }
}

struct BookshelfListItem: View {
    let book: Book
    
    private var progressFraction: Double {
        guard book.totalChapters > 0 else { return 0 }
        return min(1.0, max(0.03, Double(book.currentChapterIndex + 1) / Double(book.totalChapters)))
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
                    if book.isPinned == true {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(AppPalette.gildedAmber)
                    }
                    Text(book.title)
                        .font(.system(size: 15.5, weight: .bold, design: .serif))
                        .foregroundColor(.primary)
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
                    
                    Spacer()
                    
                    Text(book.sourceName)
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(AppPalette.celadon.opacity(0.13))
                        .foregroundColor(AppPalette.celadon)
                        .clipShape(Capsule())
                        .lineLimit(1)
                }
                
                Text(book.author.isEmpty ? "佚名" : book.author)
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                
                HStack(spacing: 6) {
                    Image(systemName: "text.book.closed")
                        .font(.system(size: 10))
                        .foregroundColor(AppPalette.inkAccent.opacity(0.85))
                    Text(book.currentChapterTitle ?? "尚未开始阅读")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(AppPalette.inkAccent)
                        .lineLimit(1)
                }
                
                if book.totalChapters > 0 {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(AppPalette.inkAccent.opacity(0.14))
                                .frame(height: 3.5)
                            Capsule()
                                .fill(AppPalette.primaryGradient)
                                .frame(width: max(8, geo.size.width * progressFraction), height: 3.5)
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
