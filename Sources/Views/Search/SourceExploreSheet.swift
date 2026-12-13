import SwiftUI

/// Interactive discovery browser powered by each book source's Legado `exploreUrl` categories.
@MainActor
public struct SourceExploreSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var storage = StorageManager.shared

    @State private var selectedSourceURL: String = ""
    @State private var selectedCategoryID: String = ""
    @State private var books: [Book] = []
    @State private var currentPage: Int = 1
    @State private var isLoading: Bool = false
    @State private var errorMessage: String? = nil
    @State private var loadTask: Task<Void, Never>? = nil

    public init() {}

    private var explorableSources: [BookSource] {
        SourceHealthTracker.shared.prioritized(
            SourceExploreEngine.explorableSources(from: storage.bookSources)
        )
    }

    private var currentSource: BookSource? {
        explorableSources.first(where: { $0.bookSourceUrl == selectedSourceURL }) ?? explorableSources.first
    }

    private var categories: [ExploreCategory] {
        guard let src = currentSource else { return [] }
        return SourceExploreEngine.categories(for: src)
    }

    private var currentCategory: ExploreCategory? {
        categories.first(where: { $0.id == selectedCategoryID }) ?? categories.first
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if explorableSources.isEmpty {
                    emptySourcesView
                } else {
                    sourceSelectorStrip
                    if !categories.isEmpty {
                        categoryStrip
                    }
                    contentArea
                }
            }
            .background(AppAmbientBackdrop())
            .navigationTitle("书源 · 分类发现")
            .navigationBarTitleDisplayMode(.inline)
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
            .onAppear {
                bootstrapSelectionAndLoad()
            }
            .onDisappear {
                loadTask?.cancel()
                loadTask = nil
            }
        }
    }

    private var sourceSelectorStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(explorableSources) { source in
                    let active = (source.bookSourceUrl == currentSource?.bookSourceUrl)
                    let isAPI = (source.ruleSearch?.bookList).map { LegadoJSONPath.isJSONRule($0) } ?? false
                    Button {
                        guard selectedSourceURL != source.bookSourceUrl else { return }
                        selectedSourceURL = source.bookSourceUrl
                        selectedCategoryID = SourceExploreEngine.categories(for: source).first?.id ?? ""
                        loadPage(1, append: false)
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
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(
                            Group {
                                if active {
                                    AppPalette.primaryGradient
                                } else {
                                    LinearGradient(colors: [AppPalette.cardBackground, AppPalette.cardBackground], startPoint: .top, endPoint: .bottom)
                                }
                            }
                        )
                        .foregroundColor(active ? .white : .primary)
                        .clipShape(Capsule())
                        .overlay(
                            Capsule()
                                .stroke(active ? Color.clear : AppPalette.cardBorder, lineWidth: 0.8)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 6)
        }
    }

    private var categoryStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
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
            VStack(spacing: 14) {
                Spacer()
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 36))
                    .foregroundColor(AppPalette.vermilion.opacity(0.75))
                Text(error)
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
                Button("重新加载") {
                    loadPage(1, append: false)
                }
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 9)
                .background(AppPalette.primaryGradient)
                .clipShape(Capsule())
                Spacer()
            }
            .frame(maxWidth: .infinity)
        } else if books.isEmpty {
            VStack(spacing: 10) {
                Spacer()
                Image(systemName: "books.vertical")
                    .font(.system(size: 36))
                    .foregroundColor(AppPalette.inkAccent.opacity(0.5))
                Text("该分类暂无解析到书籍，可切换其他分类或书源")
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                Spacer()
            }
            .frame(maxWidth: .infinity)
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

                    Button {
                        loadPage(currentPage + 1, append: true)
                    } label: {
                        HStack(spacing: 8) {
                            if isLoading {
                                ProgressView().scaleEffect(0.8)
                            }
                            Text(isLoading ? "加载下一页中..." : "加载第 \(currentPage + 1) 页")
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundColor(AppPalette.inkAccent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(AppPalette.cardBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(AppPalette.cardBorder, lineWidth: 0.8)
                        )
                    }
                    .disabled(isLoading)
                    .padding(.top, 4)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
        }
    }

    private func exploreBookCard(_ book: Book) -> some View {
        HStack(alignment: .top, spacing: 12) {
            BookCoverView(title: book.title, author: book.author, coverUrl: book.coverUrl, width: 58, height: 80)

            VStack(alignment: .leading, spacing: 5) {
                Text(book.title)
                    .font(.system(size: 15, weight: .bold, design: .serif))
                    .foregroundColor(.primary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Text(book.author)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(AppPalette.inkAccent)
                        .lineLimit(1)
                    if let latest = book.latestChapter, !latest.isEmpty {
                        Text("· \(latest)")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }

                if let intro = book.intro?.trimmingCharacters(in: .whitespacesAndNewlines), !intro.isEmpty {
                    Text(intro)
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundColor(.secondary.opacity(0.4))
                .padding(.top, 4)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(AppPalette.cardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(AppPalette.cardBorder, lineWidth: 0.8)
                )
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

    private func bootstrapSelectionAndLoad() {
        guard let src = currentSource else { return }
        if selectedSourceURL.isEmpty {
            selectedSourceURL = src.bookSourceUrl
        }
        if selectedCategoryID.isEmpty, let firstCat = SourceExploreEngine.categories(for: src).first {
            selectedCategoryID = firstCat.id
        }
        if books.isEmpty {
            loadPage(1, append: false)
        }
    }

    private func loadPage(_ page: Int, append: Bool) {
        guard let source = currentSource, let category = currentCategory else { return }
        loadTask?.cancel()
        isLoading = true
        errorMessage = nil
        if !append { books = [] }
        let targetSource = source
        let targetCategory = category
        loadTask = Task {
            let started = Date()
            do {
                let fetched = try await SourceExploreEngine.fetchBooks(source: targetSource, category: targetCategory, page: page)
                try Task.checkCancellation()
                let elapsed = max(1, Int(Date().timeIntervalSince(started) * 1000))
                if !fetched.isEmpty {
                    SourceHealthTracker.shared.recordSuccess(sourceURL: targetSource.bookSourceUrl, latencyMs: elapsed)
                }
                if append {
                    var seen = Set(self.books.map(\.searchResultID))
                    let uniqueNew = fetched.filter { seen.insert($0.searchResultID).inserted }
                    self.books.append(contentsOf: uniqueNew)
                } else {
                    self.books = fetched
                }
                self.currentPage = page
                self.isLoading = false
            } catch is CancellationError {
                self.isLoading = false
            } catch {
                SourceHealthTracker.shared.recordFailure(sourceURL: targetSource.bookSourceUrl)
                self.isLoading = false
                if !append {
                    self.errorMessage = "加载失败：\(error.localizedDescription)"
                }
            }
        }
    }
}
