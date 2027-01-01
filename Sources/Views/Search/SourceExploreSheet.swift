import SwiftUI

/// Interactive discovery browser powered by each book source's Legado `exploreUrl` categories.
/// Computes explorable sources and categories off the main thread and renders pills lazily for 300+ source libraries.
@MainActor
public struct SourceExploreSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var storage = StorageManager.shared

    @State private var explorableSources: [BookSource] = []
    @State private var categories: [ExploreCategory] = []
    @State private var isPreparingSources: Bool = true
    @State private var sourceFilterText: String = ""
    @State private var selectedSourceURL: String = ""
    @State private var selectedCategoryID: String = ""
    @State private var books: [Book] = []
    @State private var currentPage: Int = 1
    @State private var hasMorePages: Bool = true
    @State private var loadGeneration = UUID()
    @State private var isLoading: Bool = false
    @State private var errorMessage: String? = nil
    @State private var loadMoreErrorMessage: String? = nil
    @State private var loadTask: Task<Void, Never>? = nil

    public init() {}

    private var visibleSources: [BookSource] {
        let query = sourceFilterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return explorableSources }
        return explorableSources.filter {
            $0.bookSourceName.localizedCaseInsensitiveContains(query) ||
            $0.hostDisplayName.localizedCaseInsensitiveContains(query)
        }
    }

    private var currentSource: BookSource? {
        explorableSources.first(where: { $0.bookSourceUrl == selectedSourceURL }) ?? explorableSources.first
    }

    private var currentCategory: ExploreCategory? {
        categories.first(where: { $0.id == selectedCategoryID }) ?? categories.first
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if isPreparingSources {
                    VStack(spacing: 12) {
                        Spacer()
                        ProgressView()
                            .tint(AppPalette.inkAccent)
                        Text("正在整理支持分类发现的书源...")
                            .font(.system(size: 13))
                            .foregroundColor(.secondary)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity)
                } else if explorableSources.isEmpty {
                    emptySourcesView
                } else {
                    if explorableSources.count > 12 {
                        sourceFilterBar
                    }
                    sourceSelectorStrip
                    if !categories.isEmpty {
                        categoryStrip
                    }
                    contentArea
                }
            }
            .background(AppPalette.canvasBackground.ignoresSafeArea())
            .navigationTitle("书源 · 分类发现")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(AppPalette.canvasBackground, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") {
                        loadTask?.cancel()
                        dismiss()
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(AppPalette.inkAccent)
                }
            }
            .task {
                await prepareSourcesAndLoadInitial()
            }
            .onDisappear {
                loadTask?.cancel()
                loadTask = nil
            }
        }
    }

    private var sourceFilterBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(AppPalette.inkAccent)
            TextField("筛选 \(explorableSources.count) 个分类书源...", text: $sourceFilterText)
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
            if !sourceFilterText.isEmpty {
                Button {
                    sourceFilterText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.secondary.opacity(0.7))
                }
                .accessibilityLabel("清空筛选")
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(AppPalette.solidCardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(AppPalette.solidCardBorder, lineWidth: 1)
        )
        .padding(.horizontal, 16)
        .padding(.top, 10)
    }

    private var sourceSelectorStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 8) {
                ForEach(visibleSources) { source in
                    let active = (source.bookSourceUrl == currentSource?.bookSourceUrl)
                    let isAPI = (source.ruleExplore?.bookList ?? source.ruleSearch?.bookList).map { LegadoJSONPath.isJSONRule($0) } ?? false
                    Button {
                        selectSource(source)
                    } label: {
                        HStack(spacing: 5) {
                            if isAPI {
                                Text("API")
                                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                                    .padding(.horizontal, 4.5)
                                    .padding(.vertical, 1.5)
                                    .background(active ? Color.white.opacity(0.24) : AppPalette.celadon.opacity(0.16))
                                    .foregroundColor(active ? .white : AppPalette.celadon)
                                    .clipShape(Capsule())
                            }
                            Text(source.bookSourceName)
                                .font(.system(size: 12.5, weight: .semibold, design: .serif))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(active ? AppPalette.solidAccentFill : AppPalette.solidCardBackground))
                        .overlay(Capsule().stroke(active ? Color.clear : AppPalette.solidCardBorder, lineWidth: 1))
                        .foregroundColor(active ? .white : AppPalette.primaryInk)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 6)
        }
        .frame(height: 46)
    }

    private var categoryStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 7) {
                ForEach(categories) { cat in
                    let active = (cat.id == currentCategory?.id)
                    Button {
                        guard selectedCategoryID != cat.id else { return }
                        selectedCategoryID = cat.id
                        loadPage(1, append: false)
                    } label: {
                        Text(cat.title)
                            .font(.system(size: 12, weight: active ? .bold : .medium))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5.5)
                            .background(active ? AppPalette.gildedAmber.opacity(0.20) : Color.primary.opacity(0.04))
                            .foregroundColor(active ? AppPalette.inkAccent : .secondary)
                            .clipShape(Capsule())
                            .overlay(
                                Capsule()
                                    .stroke(active ? AppPalette.gildedAmber.opacity(0.55) : Color.clear, lineWidth: 0.9)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
        }
        .frame(height: 38)
    }

    @ViewBuilder
    private var contentArea: some View {
        if isLoading && books.isEmpty {
            VStack(spacing: 12) {
                Spacer()
                ProgressView()
                    .tint(AppPalette.inkAccent)
                Text("正在从「\(currentSource?.bookSourceName ?? "")」加载分类书单...")
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                Spacer()
            }
            .frame(maxWidth: .infinity)
        } else if let error = errorMessage, books.isEmpty {
            ImmersiveEmptyStateView(
                glyph: .refresh,
                title: "分类加载失败",
                subtitle: error,
                primaryActionTitle: "重新加载",
                primaryAction: { loadPage(1, append: false) }
            )
        } else if books.isEmpty {
            ImmersiveEmptyStateView(
                glyph: .explore,
                title: "该分类暂无书籍",
                subtitle: "可切换其他分类或书源浏览"
            )
        } else {
            ScrollView {
                LazyVStack(spacing: 11) {
                    ForEach(books, id: \.searchResultID) { book in
                        NavigationLink {
                            BookDetailView(book: book)
                        } label: {
                            exploreBookCard(book)
                        }
                        .buttonStyle(.plain)
                    }

                    if let loadMoreError = loadMoreErrorMessage {
                        Text(loadMoreError)
                            .font(.caption)
                            .foregroundColor(AppPalette.vermilion)
                            .multilineTextAlignment(.center)
                            .padding(.top, 4)
                    }

                    if hasMorePages {
                        Button {
                            loadPage(currentPage + 1, append: true)
                        } label: {
                            HStack(spacing: 8) {
                                if isLoading {
                                    ProgressView().scaleEffect(0.8)
                                }
                                Text(isLoading ? "加载下一页中..." : (loadMoreErrorMessage != nil ? "重试第 \(currentPage + 1) 页" : "加载第 \(currentPage + 1) 页"))
                            }
                        }
                        .buttonStyle(.yunJuanSecondary)
                        .disabled(isLoading)
                        .padding(.top, 4)
                    } else {
                        Text("已显示全部结果")
                            .font(AppTypography.label(size: 12, bold: false, relativeTo: .caption))
                            .foregroundColor(AppPalette.secondaryInk)
                            .padding(.top, 6)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
        }
    }

    private func exploreBookCard(_ book: Book) -> some View {
        let cleanedLatest = BookDisplaySanitizer.cleanLatestChapter(book.latestChapter)
        let cleanedIntro = BookDisplaySanitizer.cleanIntro(book.intro)
        return HStack(alignment: .top, spacing: 12) {
            Cover3D(title: book.title, author: book.author, coverUrl: book.coverUrl, width: 58, height: 80, elevation: .compact)

            VStack(alignment: .leading, spacing: 5) {
                Text(book.title)
                    .font(AppTypography.bookTitle(size: 15.5, relativeTo: .headline))
                    .foregroundColor(AppPalette.primaryInk)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Text(book.author.isEmpty ? "佚名" : book.author)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(AppPalette.inkAccent)
                        .lineLimit(1)
                    if let latest = cleanedLatest {
                        Text("· \(latest)")
                            .font(.system(size: 11.5))
                            .foregroundColor(AppPalette.secondaryInk)
                            .lineLimit(1)
                    }
                }

                if let intro = cleanedIntro {
                    Text(intro)
                        .font(.system(size: 12))
                        .foregroundColor(AppPalette.secondaryInk)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundColor(AppPalette.secondaryInk.opacity(0.45))
                .padding(.top, 4)
        }
        .padding(13)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(AppPalette.solidCardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(AppPalette.solidCardBorder, lineWidth: 1)
        )
    }

    private var emptySourcesView: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "safari")
                .font(.system(size: 42))
                .foregroundColor(AppPalette.inkAccent.opacity(0.55))
            Text("暂无支持分类发现的已启用书源")
                .font(.system(size: 15, weight: .semibold, design: .serif))
            Text("可在「书源 · 藏经」补充内置精选源或导入支持 exploreUrl 的书源。")
                .font(.system(size: 12.5))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private func prepareSourcesAndLoadInitial() async {
        let snapshot = storage.bookSources
        let computed = await Task.detached(priority: .userInitiated) { () -> ([BookSource], [ExploreCategory]) in
            let sources = SourceHealthTracker.shared.prioritized(
                SourceExploreEngine.explorableSources(from: snapshot)
            )
            let firstCategories = sources.first.map { SourceExploreEngine.categories(for: $0) } ?? []
            return (sources, firstCategories)
        }.value
        guard !Task.isCancelled else { return }
        explorableSources = computed.0
        categories = computed.1
        isPreparingSources = false
        if let firstSource = computed.0.first {
            selectedSourceURL = firstSource.bookSourceUrl
            selectedCategoryID = computed.1.first?.id ?? ""
            loadPage(1, append: false)
        }
    }

    private func selectSource(_ source: BookSource) {
        guard selectedSourceURL != source.bookSourceUrl else { return }
        selectedSourceURL = source.bookSourceUrl
        let nextCategories = SourceExploreEngine.categories(for: source)
        categories = nextCategories
        selectedCategoryID = nextCategories.first?.id ?? ""
        loadPage(1, append: false)
    }

    private func loadPage(_ page: Int, append: Bool) {
        loadTask?.cancel()
        loadTask = nil
        let generation = UUID()
        loadGeneration = generation
        errorMessage = nil
        loadMoreErrorMessage = nil
        if !append {
            books = []
            hasMorePages = true
        }
        guard let source = currentSource, let category = currentCategory else {
            isLoading = false
            return
        }
        isLoading = true
        let targetSource = source
        let targetCategory = category
        loadTask = Task {
            let started = Date()
            do {
                let fetched = try await SourceExploreEngine.fetchBooks(source: targetSource, category: targetCategory, page: page)
                try Task.checkCancellation()
                guard self.loadGeneration == generation else { return }
                let elapsed = max(1, Int(Date().timeIntervalSince(started) * 1000))
                if !fetched.isEmpty {
                    SourceHealthTracker.shared.recordSuccess(sourceURL: targetSource.bookSourceUrl, latencyMs: elapsed)
                }
                if append {
                    var seen = Set(self.books.map(\.searchResultID))
                    let uniqueNew = fetched.filter { seen.insert($0.searchResultID).inserted }
                    if uniqueNew.isEmpty {
                        self.hasMorePages = false
                    } else {
                        self.books.append(contentsOf: uniqueNew)
                        self.currentPage = page
                    }
                } else {
                    var seen = Set<String>()
                    let uniqueFetched = fetched.filter { seen.insert($0.searchResultID).inserted }
                    self.books = uniqueFetched
                    self.currentPage = page
                    self.hasMorePages = !uniqueFetched.isEmpty
                }
                self.isLoading = false
            } catch is CancellationError {
                return
            } catch let urlErr as URLError where urlErr.code == .cancelled {
                return
            } catch {
                guard self.loadGeneration == generation else { return }
                SourceHealthTracker.shared.recordFailure(sourceURL: targetSource.bookSourceUrl)
                self.isLoading = false
                if !append {
                    self.errorMessage = "加载失败：\(error.localizedDescription)"
                } else {
                    self.loadMoreErrorMessage = "加载第 \(page) 页失败：\(error.localizedDescription)"
                    self.hasMorePages = true
                }
            }
        }
    }
}
