import SwiftUI

public struct ChapterListView: View {
    @Environment(\.dismiss) var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let bookId: String?
    let sourceURL: String?
    let chapters: [Chapter]
    let currentIndex: Int
    let onSelectChapter: (Int) -> Void
    
    @State private var searchKeyword = ""
    @State private var isReversed = false
    @State private var cachedIndices: Set<Int> = []
    
    public init(
        bookId: String? = nil,
        sourceURL: String? = nil,
        chapters: [Chapter],
        currentIndex: Int,
        onSelectChapter: @escaping (Int) -> Void
    ) {
        self.bookId = bookId
        self.sourceURL = sourceURL
        self.chapters = chapters
        self.currentIndex = currentIndex
        self.onSelectChapter = onSelectChapter
    }
    
    private struct CacheIdentity: Equatable {
        let bookId: String
        let sourceURL: String
        let count: Int
        let firstURL: String
        let lastURL: String
    }

    private var displayedChapters: [Chapter] {
        let query = searchKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        let base: [Chapter]
        if query.isEmpty {
            base = chapters
        } else {
            base = chapters.filter { $0.title.localizedCaseInsensitiveContains(query) }
        }
        return isReversed ? base.reversed() : base
    }

    private var cacheIdentity: CacheIdentity {
        CacheIdentity(
            bookId: bookId ?? "",
            sourceURL: sourceURL ?? "",
            count: chapters.count,
            firstURL: chapters.first?.url ?? "",
            lastURL: chapters.last?.url ?? ""
        )
    }
    
    public var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                VStack(spacing: 0) {
                    // Top Summary Pill Bar
                    HStack(spacing: 8) {
                        HStack(spacing: 4) {
                            Image(systemName: "text.book.closed")
                                .font(.system(size: 11, weight: .semibold))
                            Text("共 \(chapters.count) 章")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(AppPalette.inkAccent.opacity(0.12))
                        .foregroundColor(AppPalette.inkAccent)
                        .clipShape(Capsule())
                        
                        if !cachedIndices.isEmpty {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.down.circle.fill")
                                    .font(.system(size: 11))
                                Text("已缓存 \(cachedIndices.count) 章")
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(AppPalette.celadon.opacity(0.13))
                            .foregroundColor(AppPalette.celadon)
                            .clipShape(Capsule())
                        }
                        
                        Spacer()
                        
                        if !chapters.isEmpty {
                            let pct = min(100, max(1, Int((Double(currentIndex + 1) / Double(chapters.count)) * 100)))
                            Text("阅读进度 \(pct)%")
                                .font(.system(size: 11, weight: .medium, design: .rounded))
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 2)

                    // Search & Quick Action Bar
                    HStack(spacing: 10) {
                        HStack {
                            Image(systemName: "magnifyingglass")
                                .foregroundColor(AppPalette.inkAccent)
                                .font(.system(size: 14, weight: .semibold))
                            TextField("快速检索章节...", text: $searchKeyword)
                                .textFieldStyle(.plain)
                                .font(.system(size: 14))
                                .submitLabel(.search)
                            if !searchKeyword.isEmpty {
                                Button {
                                    searchKeyword = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundColor(.secondary)
                                }
                                .accessibilityLabel("清空搜索")
                            }
                        }
                        .padding(9)
                        .background(AppPalette.solidCardBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(AppPalette.solidCardBorder, lineWidth: 1)
                        )
                        
                        Button {
                            if !searchKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                               !displayedChapters.contains(where: { $0.index == currentIndex }) {
                                searchKeyword = ""
                            }
                            DispatchQueue.main.async {
                                scrollToCurrentChapter(proxy: proxy, animated: true)
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "location.fill")
                                Text("当前")
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 9)
                            .background(AppPalette.inkAccent.opacity(0.14))
                            .foregroundColor(AppPalette.inkAccent)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        
                        Button {
                            isReversed.toggle()
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "arrow.up.arrow.down")
                                Text(isReversed ? "倒序" : "正序")
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 9)
                            .background(AppPalette.solidCardBackground)
                            .foregroundColor(AppPalette.primaryInk)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(AppPalette.solidCardBorder, lineWidth: 1)
                            )
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    
                    Divider()
                    
                    List {
                        ForEach(displayedChapters, id: \.index) { ch in
                            let isCurrent = (ch.index == currentIndex)
                            VStack(spacing: 0) {
                                Button {
                                    onSelectChapter(ch.index)
                                    dismiss()
                                } label: {
                                    HStack(spacing: 10) {
                                        if isCurrent {
                                            Image(systemName: "location.fill")
                                                .font(.system(size: 13, weight: .bold))
                                                .foregroundColor(AppPalette.inkAccent)
                                        }
                                        
                                        Text(ch.title)
                                            .font(.system(size: 15, weight: isCurrent ? .bold : .regular))
                                            .foregroundColor(isCurrent ? AppPalette.inkAccent : .primary)
                                            .lineLimit(1)
                                        
                                        Spacer()
                                        
                                        if cachedIndices.contains(ch.index) {
                                            Text("已缓存")
                                                .font(.system(size: 10, weight: .medium))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(AppPalette.celadon.opacity(0.14))
                                                .foregroundColor(AppPalette.celadon)
                                                .cornerRadius(4)
                                        }
                                        
                                        if isCurrent {
                                            Text("当前阅读")
                                                .font(.system(size: 11, weight: .bold))
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 3)
                                                .background(AppPalette.inkAccent.opacity(0.15))
                                                .foregroundColor(AppPalette.inkAccent)
                                                .cornerRadius(6)
                                        }
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 13)
                                    .contentShape(Rectangle())
                                    .background(isCurrent ? AppPalette.inkAccent.opacity(0.10) : Color.clear)
                                    .overlay(alignment: .leading) {
                                        if isCurrent {
                                            Rectangle()
                                                .fill(AppPalette.inkAccent)
                                                .frame(width: 3)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                                
                                Divider()
                                    .padding(.leading, 16)
                            }
                            .id(ch.index)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .scrollDismissesKeyboard(.immediately)
                    .task(id: cacheIdentity) {
                        cachedIndices = []
                        guard let bid = bookId else { return }
                        let cacheDir = StorageManager.shared.cacheDirectoryURL
                        let source = sourceURL
                        let currentChapters = chapters
                        let indices: Set<Int>
                        if source == LocalBookStorage.localSourceURL {
                            indices = Set(currentChapters.map(\.index))
                        } else {
                            let cacheTask = Task.detached(priority: .userInitiated) {
                                ChapterContentCache(directory: cacheDir).cachedChapterIndices(
                                    bookId: bid,
                                    sourceURL: source,
                                    chapters: currentChapters
                                )
                            }
                            indices = await withTaskCancellationHandler {
                                await cacheTask.value
                            } onCancel: {
                                cacheTask.cancel()
                            }
                        }
                        guard !Task.isCancelled else { return }
                        cachedIndices = indices
                    }
                    .task(id: currentIndex) {
                        scrollToCurrentChapter(proxy: proxy, animated: false)
                        try? await Task.sleep(nanoseconds: 120_000_000)
                        guard !Task.isCancelled else { return }
                        scrollToCurrentChapter(proxy: proxy, animated: false)
                    }
                }
                .background(AppPalette.canvasBackground.ignoresSafeArea())
                .toolbarBackground(AppPalette.canvasBackground, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .navigationTitle("目录 (\(chapters.count)章)")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("完成") {
                            dismiss()
                        }
                        .fontWeight(.semibold)
                        .foregroundColor(AppPalette.inkAccent)
                    }
                }
            }
        }
        .tint(AppPalette.inkAccent)
    }
    
    private func scrollToCurrentChapter(proxy: ScrollViewProxy, animated: Bool) {
        guard currentIndex >= 0 && currentIndex < chapters.count else { return }
        if animated && !reduceMotion {
            withAnimation(.easeInOut(duration: 0.25)) {
                proxy.scrollTo(currentIndex, anchor: .center)
            }
        } else {
            withAnimation(.none) {
                proxy.scrollTo(currentIndex, anchor: .center)
            }
        }
    }
}
