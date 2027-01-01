import SwiftUI
import UIKit

@MainActor
public struct SearchView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) var dismiss
    @Environment(\.appGlassTheme) private var glassTheme
    @ObservedObject var storage = StorageManager.shared
    @ObservedObject var recommendationEngine = BookRecommendationEngine.shared
    
    @State private var searchText = ""
    @StateObject private var searchSession = SourceSearchSession(
        batchSize: 40,
        concurrency: 10,
        minExactMatches: 3,
        onOutcome: { source, succeeded, elapsedMs in
            if succeeded {
                SourceHealthTracker.shared.recordSuccess(sourceURL: source.bookSourceUrl, latencyMs: elapsedMs)
            } else {
                SourceHealthTracker.shared.recordFailure(sourceURL: source.bookSourceUrl)
            }
        }
    )
    private struct ExplorableSourceKey: Equatable {
        let url: String
        let enabled: Bool
        let exploreLen: Int
        let listLen: Int
    }

    @State private var submittedKeyword = ""
    @State private var showingSourceExplore = false
    @State private var explorableSourceCount = 0
    @State private var showSearchDiagnostics = false
    @State private var exploreContainerWidth: CGFloat = 375
    @State private var topSafeAreaInset: CGFloat = 0
    @State private var trailingSafeAreaInset: CGFloat = 0
    @State private var cachedGroupedResults: [SearchResultGroup] = []
    @State private var hasExactSearchMatch = false
    @State private var groupingTask: Task<Void, Never>? = nil
    @State private var groupingGeneration = UUID()
    private var isSearching: Bool { searchSession.isSearching }
    private var searchProgress: String { searchSession.status }

    private var explorableSourcesTaskKey: [ExplorableSourceKey] {
        storage.bookSources.map { src in
            ExplorableSourceKey(
                url: src.bookSourceUrl,
                enabled: src.enabled ?? true,
                exploreLen: src.exploreUrl?.count ?? 0,
                listLen: (src.ruleExplore?.bookList ?? src.ruleSearch?.bookList)?.count ?? 0
            )
        }
    }
    
    // Real-time search suggestions (Auto-complete)
    @State private var suggestions: [SearchSuggestion] = []
    @State private var showSuggestions = false
    @State private var suggestionTask: Task<Void, Never>? = nil
    
    // Popular novel recommendation category
    @State private var selectedCategory: NovelCategory = .trending
    
    // Keyboard focus state
    @FocusState private var isSearchFieldFocused: Bool
    private let showsCloseButton: Bool
    
    public init(showsCloseButton: Bool = false) {
        self.showsCloseButton = showsCloseButton
    }
    
    private var isShowingSearchMode: Bool {
        isSearching || !searchSession.results.isEmpty || !searchProgress.isEmpty || (showSuggestions && !suggestions.isEmpty && !searchText.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    public var body: some View {
        let _ = glassTheme
        let wide = exploreContainerWidth >= 560
        let hPad: CGFloat = wide ? 28 : 16
        let contentTrailingPad = hPad + trailingSafeAreaInset

        NavigationStack {
            ZStack(alignment: .top) {
                AppPalette.canvasBackground.ignoresSafeArea()

                VStack(spacing: 0) {
                    // Persistent top header + search bar hoisted above mode switch so TextField
                    // keeps stable identity and never drops keyboard or Chinese IME focus mid-typing.
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 10) {
                            if showsCloseButton {
                                EditorialGlassPillButton(title: "关闭", height: 38, accessibilityLabel: "关闭探索") {
                                    hideKeyboard()
                                    dismiss()
                                }
                            }
                            Text(isShowingSearchMode ? "搜索结果" : "探索")
                                .font(AppTypography.displayTitle(size: wide ? 30 : 25, relativeTo: .largeTitle))
                                .foregroundColor(AppPalette.primaryInk)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            if explorableSourceCount > 0 {
                                EditorialGlassPillButton(title: "书源分类", glyph: .explore, height: 38, accessibilityLabel: "打开书源分类发现") {
                                    Haptics.light()
                                    hideKeyboard()
                                    showingSourceExplore = true
                                }
                            }
                        }

                        immersiveSearchBarRow
                    }
                    .padding(.leading, hPad)
                    .padding(.trailing, contentTrailingPad)
                    .padding(.top, showsCloseButton ? 14 : topSafeAreaInset + 12)
                    .padding(.bottom, 12)

                    if isShowingSearchMode {
                        searchModeBody(hPad: hPad, contentTrailingPad: contentTrailingPad)
                    } else {
                        exploreRecommendationsScrollView(wide: wide, hPad: hPad, contentTrailingPad: contentTrailingPad)
                    }
                }
                .ignoresSafeArea(edges: showsCloseButton ? [] : [.top, .trailing])
            }
            .background(
                GeometryReader { geo in
                    Color.clear
                        .onAppear {
                            if geo.size.width > 0 { exploreContainerWidth = geo.size.width }
                            topSafeAreaInset = geo.safeAreaInsets.top
                            trailingSafeAreaInset = showsCloseButton ? 0 : geo.safeAreaInsets.trailing
                        }
                        .onChange(of: geo.size.width) { newWidth in
                            if newWidth > 0 { exploreContainerWidth = newWidth }
                        }
                        .onChange(of: geo.safeAreaInsets.top) { newTop in
                            topSafeAreaInset = newTop
                        }
                        .onChange(of: geo.safeAreaInsets.trailing) { newTrailing in
                            trailingSafeAreaInset = showsCloseButton ? 0 : newTrailing
                        }
                }
            )
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .task {
                #if DEBUG
                let args = ProcessInfo.processInfo.arguments
                if args.contains("--ui-testing") || args.contains("--ui-testing-full") {
                    return
                }
                #endif
                await recommendationEngine.refreshLiveRankingsIfNeeded()
            }
            .task(id: explorableSourcesTaskKey) {
                let snapshot = storage.bookSources
                let count = await Task.detached(priority: .utility) {
                    SourceExploreEngine.explorableSources(from: snapshot).count
                }.value
                if !Task.isCancelled {
                    explorableSourceCount = count
                }
            }
            .onChange(of: searchSession.results.count) { _ in
                scheduleGroupedResultsRebuild(immediate: !searchSession.isSearching)
            }
            .onChange(of: searchSession.isSearching) { searching in
                if !searching {
                    scheduleGroupedResultsRebuild(immediate: true)
                }
            }
            .onChange(of: submittedKeyword) { _ in
                scheduleGroupedResultsRebuild(immediate: true)
            }
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button {
                        hideKeyboard()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "keyboard.chevron.compact.down")
                            Text("收起键盘")
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(AppPalette.inkAccent)
                    }
                }
            }
            .sheet(isPresented: $showingSourceExplore) {
                SourceExploreSheet()
            }
        }
        .onDisappear {
            searchSession.cancel()
            suggestionTask?.cancel()
            groupingTask?.cancel()
            groupingTask = nil
        }
    }

    // MARK: - Scheme C Editorial Search / Results View
    private func searchModeBody(hPad: CGFloat, contentTrailingPad: CGFloat) -> some View {
        VStack(spacing: 0) {
            if showSuggestions && !suggestions.isEmpty && !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                suggestionListView
                    .padding(.top, 6)
                    .padding(.trailing, trailingSafeAreaInset)
            } else {
                let groups = cachedGroupedResults
                if isSearching || !searchProgress.isEmpty {
                    searchStatusPill(resultCount: groups.count)
                        .padding(.leading, hPad)
                        .padding(.trailing, contentTrailingPad)
                        .padding(.top, 4)
                        .padding(.bottom, 8)
                }

                if !isSearching && !groups.isEmpty && !hasExactSearchMatch && !submittedKeyword.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "info.circle")
                            .font(.system(size: 12))
                        Text("未在已查书源中找到《\(submittedKeyword)》的完全匹配结果，以下为相似推荐")
                            .font(.system(size: 12))
                            .lineLimit(2)
                        Spacer(minLength: 0)
                    }
                    .foregroundColor(AppPalette.secondaryInk)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(AppPalette.subtleSurface)
                    )
                    .padding(.leading, hPad)
                    .padding(.trailing, contentTrailingPad)
                    .padding(.bottom, 6)
                }

                if groups.isEmpty && !isSearching {
                    let unavailable = searchSession.totalSearchableSources == 0
                    let failed = searchSession.finished > 0 && searchSession.failures == searchSession.finished
                    ImmersiveEmptyStateView(
                        glyph: .search,
                        title: unavailable ? "没有可搜索的书源" : (failed ? "书源请求失败" : "暂未找到相关书籍"),
                        subtitle: unavailable ? "请在书源页启用支持搜索的书源。"
                            : (failed ? "检查网络连接，或展开明细查看失败数量。" : "试试更短的书名，或输入作者名。"),
                        primaryActionTitle: failed && !unavailable ? "重新搜索" : "返回榜单",
                        primaryAction: {
                            if failed && !unavailable {
                                performSearch(keyword: submittedKeyword)
                                return
                            }
                            hideKeyboard()
                            searchSession.clear()
                            cachedGroupedResults = []
                            hasExactSearchMatch = false
                            searchText = ""
                            submittedKeyword = ""
                            showSearchDiagnostics = false
                        }
                    )
                    .padding(.trailing, trailingSafeAreaInset)
                    Spacer(minLength: 0)
                } else {
                    searchResultsScrollView(groups: groups, hPad: hPad, trailingPad: contentTrailingPad)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: - Editorial Liquid Glass Search Input Row
    private var immersiveSearchBarRow: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                AppIconView(.search, size: 17)
                    .foregroundColor(AppPalette.secondaryInk)

                TextField("书名或作者", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(AppTypography.body(size: 15, relativeTo: .body))
                    .foregroundColor(AppPalette.primaryInk)
                    .focused($isSearchFieldFocused)
                    .submitLabel(.search)
                    .onChange(of: searchText) { newValue in
                        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                        if trimmed == submittedKeyword && !submittedKeyword.isEmpty {
                            return
                        }
                        if trimmed != submittedKeyword {
                            searchSession.clear()
                            cachedGroupedResults = []
                            hasExactSearchMatch = false
                            showSearchDiagnostics = false
                            if trimmed.isEmpty { submittedKeyword = "" }
                        }
                        handleSearchTextChanged(newValue)
                    }
                    .onSubmit {
                        hideKeyboard()
                        performSearch(keyword: searchText)
                    }

                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                        submittedKeyword = ""
                        showSearchDiagnostics = false
                        suggestions.removeAll()
                        showSuggestions = false
                        searchSession.clear()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(AppPalette.secondaryInk)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("清空搜索词")
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 44)
            .paperPanel(radius: 22)

            Button {
                hideKeyboard()
                performSearch(keyword: searchText)
            } label: {
                Text("搜索")
                    .lineLimit(1)
            }
            .buttonStyle(.yunJuanPrimary)
            .disabled(searchText.trimmingCharacters(in: .whitespaces).isEmpty || isSearching)
        }
    }
    
    // MARK: - Live Auto-complete Suggestion List
    private var suggestionListView: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                // Direct search row for current input
                Button {
                    hideKeyboard()
                    performSearch(keyword: searchText)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "magnifyingglass.circle.fill")
                            .font(.system(size: 20))
                            .foregroundColor(AppPalette.inkAccent)
                        Text("直接全网搜索「\(searchText.trimmingCharacters(in: .whitespaces))」")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(AppPalette.inkAccent)
                        Spacer()
                        Image(systemName: "arrow.up.left")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 13)
                    .background(AppPalette.solidCardBackground)
                }
                .buttonStyle(.plain)
                
                Divider().padding(.leading, 48)
                
                ForEach(suggestions) { item in
                    Button {
                        searchText = item.title
                        hideKeyboard()
                        performSearch(keyword: item.title)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: item.tag != nil ? "flame.fill" : "book.closed.fill")
                                .font(.system(size: 14))
                                .foregroundColor(item.tag != nil ? AppPalette.gildedAmber : AppPalette.inkAccent.opacity(0.8))
                                .frame(width: 22)
                            
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                    .font(.system(size: 15, weight: .medium, design: .serif))
                                    .foregroundColor(.primary)
                                    .lineLimit(1)
                                
                                if let author = item.author, !author.isEmpty {
                                    Text("作者：\(author)")
                                        .font(.system(size: 11))
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            
                            Spacer()
                            
                            if let tag = item.tag, !tag.isEmpty {
                                Text(tag)
                                    .font(.system(size: 10, weight: .semibold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(AppPalette.gildedAmber.opacity(0.14))
                                    .foregroundColor(AppPalette.gildedAmber)
                                    .clipShape(Capsule())
                            }
                            
                            Image(systemName: "arrow.up.backward")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary.opacity(0.6))
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                        .background(AppPalette.solidCardBackground)
                    }
                    .buttonStyle(.plain)
                    
                    Divider().padding(.leading, 48)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(AppPalette.solidCardBorder, lineWidth: 1)
            )
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .shadow(color: Color.black.opacity(0.05), radius: 8, x: 0, y: 3)
        }
        .scrollDismissesKeyboard(.immediately)
    }
    
    // MARK: - Search Status Card
    private func searchStatusPill(resultCount: Int) -> some View {
        let totalCount = max(1, searchSession.totalSearchableSources)
        let fraction = min(1.0, max(0.0, Double(searchSession.finished) / Double(totalCount)))
        let hasResults = resultCount > 0
        
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                if isSearching {
                    ProgressView()
                        .scaleEffect(0.78)
                } else {
                    Image(systemName: !hasResults ? "magnifyingglass" : "checkmark.circle.fill")
                        .foregroundColor(!hasResults ? AppPalette.secondaryInk : AppPalette.celadon)
                        .font(.system(size: 13))
                }
                Text(searchProgress)
                    .font(.footnote)
                    .foregroundColor(AppPalette.primaryInk)
                    .lineLimit(2)
                
                Spacer(minLength: 4)

                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                        showSearchDiagnostics.toggle()
                    }
                    Haptics.light()
                } label: {
                    HStack(spacing: 2.5) {
                        Text("明细")
                        Image(systemName: showSearchDiagnostics ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(AppPalette.subtleSurface.opacity(0.65))
                    .clipShape(Capsule())
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel(showSearchDiagnostics ? "收起书源明细" : "展开书源明细")
                .buttonStyle(.plain)
                
                if hasResults {
                    Text("\(resultCount) 本")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(AppPalette.inkAccent.opacity(0.14))
                        .foregroundColor(AppPalette.inkAccent)
                        .clipShape(Capsule())
                        .accessibilityLabel("找到 \(resultCount) 本书")
                }
            }

            if showSearchDiagnostics {
                Text(searchSession.diagnosticDetail)
                    .font(.system(size: 11))
                    .foregroundColor(AppPalette.secondaryInk)
                    .transition(.opacity)
            }

            if isSearching || searchSession.hasMore || hasResults || !searchProgress.isEmpty {
                HStack(spacing: 8) {
                    if isSearching || searchSession.hasMore {
                        Button {
                            if isSearching {
                                searchSession.cancel()
                            } else {
                                searchSession.continueSearch()
                            }
                        } label: {
                            Text(isSearching ? "停止搜索" : "继续搜索")
                                .font(.footnote.weight(.semibold))
                                .padding(.horizontal, 12)
                                .frame(minHeight: 44)
                                .foregroundColor(AppPalette.inkAccent)
                                .paperPanel(radius: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer(minLength: 4)
                    if hasResults || (!isSearching && !searchProgress.isEmpty) {
                        Button {
                            hideKeyboard()
                            searchSession.clear()
                            searchText = ""
                            submittedKeyword = ""
                            showSearchDiagnostics = false
                        } label: {
                            Text(hasResults ? "返回榜单" : "清空状态")
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 44)
                                .background(AppPalette.solidCardBackground)
                                .foregroundColor(AppPalette.inkAccent)
                                .clipShape(Capsule())
                                .overlay(Capsule().stroke(AppPalette.solidCardBorder, lineWidth: 1))
                        }
                    }
                }
            }
            
            if isSearching {
                if searchSession.totalSearchableSources > 0 {
                    ProgressView(value: fraction)
                        .tint(AppPalette.celadon)
                        .accessibilityLabel("书源搜索进度")
                } else {
                    Text("正在准备书源…")
                        .font(.caption)
                        .foregroundColor(AppPalette.secondaryInk)
                }
            }
        }
    }
    
    // MARK: - Scheme C Editorial Explore & Popular Recommendations
    private func exploreRecommendationsScrollView(wide: Bool, hPad: CGFloat, contentTrailingPad: CGFloat) -> some View {
        let rankedBooks = recommendationEngine.books(for: selectedCategory)

        return ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: wide ? 20 : 14) {
                // Category Selector Pills
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(NovelCategory.allCases) { category in
                            let isSelected = (selectedCategory == category)
                            EditorialGlassPillButton(
                                title: category.rawValue,
                                height: 36,
                                isSelected: isSelected,
                                accessibilityLabel: category.rawValue
                            ) {
                                Haptics.light()
                                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                                    selectedCategory = category
                                }
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }

                // 1. Hot Leaderboard Header + Top 3 Editorial Cards + Rank 4+ List
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        Text("热读榜")
                            .font(AppTypography.displayTitle(size: 20, relativeTo: .title3))
                            .foregroundColor(AppPalette.primaryInk)
                        Text(recommendationEngine.liveStatusLabel)
                            .font(AppTypography.label(size: 11.5, bold: false, relativeTo: .caption))
                            .foregroundColor(AppPalette.secondaryInk)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        EditorialGlassPillButton(
                            title: recommendationEngine.isRefreshingRankings ? "同步中" : "刷新",
                            glyph: recommendationEngine.isRefreshingRankings ? nil : .refresh,
                            height: 34,
                            accessibilityLabel: "刷新榜单"
                        ) {
                            Task {
                                await recommendationEngine.refreshLiveRankingsIfNeeded(force: true)
                            }
                        }
                        .disabled(recommendationEngine.isRefreshingRankings)
                    }

                    if rankedBooks.count >= 3 {
                        TopThreeSpotlightStrip(
                            books: Array(rankedBooks.prefix(3)),
                            containerWidth: max(260, exploreContainerWidth - hPad * 2)
                        ) { item in
                            searchText = item.title
                            hideKeyboard()
                            performSearch(keyword: item.title)
                        }
                    }

                    let listStartIndex = rankedBooks.count >= 3 ? 3 : 0
                    LazyVStack(spacing: 11) {
                        ForEach(Array(rankedBooks.dropFirst(listStartIndex).enumerated()), id: \.element.id) { offset, item in
                            RecommendedNovelRow(rank: listStartIndex + offset + 1, novel: item) {
                                searchText = item.title
                                hideKeyboard()
                                performSearch(keyword: item.title)
                            }
                        }
                    }
                }

                // 2. Search History
                if !storage.searchHistory.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("搜索历史")
                                .font(AppTypography.bookTitle(size: 15, relativeTo: .headline))
                                .foregroundColor(AppPalette.primaryInk)
                            Spacer()
                            Button("清空") {
                                storage.clearSearchHistory()
                            }
                            .font(.caption)
                            .foregroundColor(AppPalette.secondaryInk)
                        }

                                FlowLayoutChips(items: storage.searchHistory) { kw in
                                    searchText = kw
                                    hideKeyboard()
                                    performSearch(keyword: kw)
                                }
                            }
                        }

                        // 3. Hot Search Chips
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 6) {
                                Text("大家都在搜")
                                    .font(AppTypography.bookTitle(size: 15, relativeTo: .headline))
                                    .foregroundColor(AppPalette.primaryInk)
                                Spacer()
                                Text("热榜实时词")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundColor(AppPalette.secondaryInk)
                            }

                            FlowLayoutChips(items: recommendationEngine.dynamicHotKeywords, highlightTopThree: true) { kw in
                                searchText = kw
                                hideKeyboard()
                                performSearch(keyword: kw)
                            }
                        }

                        // 4. Source Explore Quick Card
                        if explorableSourceCount > 0 {
                            Button {
                                hideKeyboard()
                                showingSourceExplore = true
                            } label: {
                                HStack(spacing: 12) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .fill(AppPalette.inkAccent.opacity(0.12))
                                            .frame(width: 40, height: 40)
                                        AppIconView(.explore, size: 20)
                                            .foregroundColor(AppPalette.inkAccent)
                                    }
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text("按书源逛分类书城")
                                                .font(AppTypography.bookTitle(size: 15, relativeTo: .headline))
                                                .foregroundColor(AppPalette.primaryInk)
                                            Text("\(explorableSourceCount) 源")
                                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 2)
                                                .background(Capsule().fill(AppPalette.inkAccent.opacity(0.14)))
                                                .foregroundColor(AppPalette.inkAccent)
                                        }
                                        Text("直接浏览各书源自带的玄幻、都市、完本与排行频道")
                                            .font(.system(size: 12))
                                            .foregroundColor(AppPalette.secondaryInk)
                                            .lineLimit(1)
                                    }
                                    Spacer()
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
                            .buttonStyle(.plain)
                        }
            }
            .padding(.leading, hPad)
            .padding(.trailing, contentTrailingPad)
            .padding(.bottom, 36)
        }
        .ignoresSafeArea(edges: showsCloseButton ? [] : [.top, .trailing])
        .scrollDismissesKeyboard(.immediately)
        .simultaneousGesture(
            TapGesture().onEnded {
                if isSearchFieldFocused {
                    hideKeyboard()
                }
            }
        )
    }

    // MARK: - Search Results ScrollView
    private func searchResultsScrollView(groups: [SearchResultGroup], hPad: CGFloat, trailingPad: CGFloat) -> some View {
        return ScrollView(showsIndicators: false) {
            LazyVStack(spacing: 12) {
                ForEach(groups) { group in
                    NavigationLink {
                        BookDetailView(book: group.primary, initialSourceVariants: group.variants)
                    } label: {
                        SearchResultCard(group: group, searchKeyword: submittedKeyword.isEmpty ? searchText : submittedKeyword)
                    }
                    .buttonStyle(.plain)
                    .simultaneousGesture(
                        TapGesture().onEnded {
                            hideKeyboard()
                        }
                    )
                }

                if isSearching && groups.isEmpty {
                    VStack(spacing: 12) {
                        ForEach(0..<4, id: \.self) { _ in
                            HStack(spacing: 14) {
                                ImmersiveSkeletonBlock(width: 62, height: 86, cornerRadius: 8)
                                VStack(alignment: .leading, spacing: 10) {
                                    ImmersiveSkeletonBlock(width: 140, height: 16, cornerRadius: 6)
                                    ImmersiveSkeletonBlock(width: 90, height: 12, cornerRadius: 6)
                                    ImmersiveSkeletonBlock(width: nil, height: 12, cornerRadius: 6)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(14)
                            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(AppPalette.solidCardBackground))
                            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(AppPalette.solidCardBorder, lineWidth: 1))
                        }
                    }
                    .padding(.top, 6)
                }
            }
            .padding(.leading, hPad)
            .padding(.trailing, trailingPad)
            .padding(.top, 6)
            .padding(.bottom, 36)
        }
        .scrollDismissesKeyboard(.immediately)
    }
    
    // MARK: - Helper: Dismiss Keyboard Reliably
    private func hideKeyboard() {
        isSearchFieldFocused = false
        showSuggestions = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
    
    // MARK: - Live Autocomplete Handler
    private func handleSearchTextChanged(_ newValue: String) {
        suggestionTask?.cancel()
        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, isSearchFieldFocused else {
            suggestions.removeAll()
            showSuggestions = false
            return
        }
        showSuggestions = true
        suggestionTask = Task {
            try? await Task.sleep(nanoseconds: 120_000_000) // 120ms debounce
            guard !Task.isCancelled else { return }
            let fetched = await BookRecommendationEngine.shared.fetchSuggestions(for: trimmed)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard self.isSearchFieldFocused else { return }
                self.suggestions = fetched
            }
        }
    }

    // MARK: - Off-Main-Thread Grouped Search Results Cache
    private func scheduleGroupedResultsRebuild(immediate: Bool) {
        groupingTask?.cancel()
        let snapshot = searchSession.results
        let keyword = submittedKeyword
        guard !snapshot.isEmpty else {
            cachedGroupedResults = []
            hasExactSearchMatch = false
            return
        }
        let gen = UUID()
        groupingGeneration = gen
        let healthScores = SourceHealthTracker.shared.healthScores()
        let canonicalAuthor = recommendationEngine.canonicalAuthor(for: SearchResultGrouping.normalizedTitle(keyword))
        groupingTask = Task {
            if !immediate {
                try? await Task.sleep(nanoseconds: 140_000_000)
                guard !Task.isCancelled else { return }
            }
            let computed = await Task.detached(priority: .userInitiated) { () -> ([SearchResultGroup], Bool) in
                let sorted = Self.sortResultsByRelevance(snapshot, keyword: keyword, canonicalAuthor: canonicalAuthor)
                let groups = SearchResultGrouping.group(
                    sorted,
                    quality: SearchResultGrouping.defaultQuality(healthScores: healthScores)
                )
                let normKw = SearchResultGrouping.normalizedTitle(keyword)
                let hasExact = !normKw.isEmpty && groups.contains { g in
                    SearchResultGrouping.normalizedTitle(g.primary.title) == normKw
                        || SearchResultGrouping.normalizedAuthor(g.primary.author) == normKw
                }
                return (groups, hasExact)
            }.value
            guard !Task.isCancelled, self.groupingGeneration == gen else { return }
            self.cachedGroupedResults = computed.0
            self.hasExactSearchMatch = computed.1
        }
    }

    // MARK: - Relevance Sorting Engine (Exact Match Always Top #1)
    nonisolated static func sortResultsByRelevance(_ books: [Book], keyword rawKeyword: String, canonicalAuthor: String? = nil) -> [Book] {
        let kw = SearchResultGrouping.normalizedTitle(rawKeyword)
        guard !kw.isEmpty else { return books }
        let ranked = books.map { book in
            (book: book, score: relevanceScore(for: book, keyword: kw, canonicalAuthor: canonicalAuthor),
             length: book.title.count)
        }
        return ranked.sorted { a, b in
            if a.score != b.score { return a.score > b.score }
            if a.length != b.length { return a.length < b.length }
            return a.book.sourceName < b.book.sourceName
        }.map { $0.book }
    }

    nonisolated static func longestCommonSubstringLength(_ a: String, _ b: String) -> Int {
        let lhs = Array(a)
        let rhs = Array(b)
        guard !lhs.isEmpty, !rhs.isEmpty else { return 0 }
        var prev = Array(repeating: 0, count: rhs.count + 1)
        var best = 0
        for chA in lhs {
            var curr = Array(repeating: 0, count: rhs.count + 1)
            for j in 0..<rhs.count where chA == rhs[j] {
                let len = prev[j] + 1
                curr[j + 1] = len
                if len > best { best = len }
            }
            prev = curr
        }
        return best
    }

    nonisolated static func relevanceScore(for book: Book, keyword: String, canonicalAuthor: String?) -> Int {
        let cleanTitle = SearchResultGrouping.normalizedTitle(book.title)
        let cleanAuthor = SearchResultGrouping.normalizedAuthor(book.author)
        var score = 0
        
        // 1. Title Matching Tiers
        if cleanTitle == keyword {
            score += 10_000
        } else if cleanTitle.hasPrefix(keyword) {
            let extraChars = max(0, cleanTitle.count - keyword.count)
            score += max(4_000, 6_000 - extraChars * 80)
        } else if cleanTitle.contains(keyword) {
            let extraChars = max(0, cleanTitle.count - keyword.count)
            score += max(2_000, 3_500 - extraChars * 60)
        } else {
            let titleChars = Set(cleanTitle)
            let uniqueMatched = Set(keyword).reduce(0) { $0 + (titleChars.contains($1) ? 1 : 0) }
            let lcs = longestCommonSubstringLength(cleanTitle, keyword)
            score += uniqueMatched * 200 + lcs * 350
        }
        
        // 2. Author Matching Bonus
        if let canon = canonicalAuthor, !canon.isEmpty,
           cleanAuthor.contains(SearchResultGrouping.normalizedAuthor(canon)) {
            score += 2_500
        } else if cleanAuthor == keyword {
            score += 5_000
        } else if cleanAuthor.contains(keyword) {
            score += 1_800
        }
        
        // 3. Metadata Completeness Tie-Breaker (strictly capped <= 100 so 0-overlap books never outrank real matches)
        if !cleanAuthor.isEmpty && !["佚名", "未知", "未知作者", "暂无"].contains(cleanAuthor) {
            score += 40
        }
        if let last = book.latestChapter, !last.isEmpty {
            score += 35
        }
        if let cover = book.coverUrl, cover.hasPrefix("http") {
            score += 25
        }
        
        return score
    }
    
    // MARK: - Perform Multi-Source Concurrent Search
    private func performSearch(keyword rawKey: String) {
        let keyword = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return }
        suggestionTask?.cancel()
        suggestionTask = nil
        hideKeyboard()
        showSearchDiagnostics = false
        storage.addSearchHistory(keyword)
        submittedKeyword = keyword
        cachedGroupedResults = []
        hasExactSearchMatch = false
        let prioritizedSources = SourceHealthTracker.shared.prioritized(storage.bookSources)
        searchSession.start(keyword: keyword, sources: prioritizedSources)
    }

}

// MARK: - Top 3 Spotlight Strip (Compact capped covers 120-140pt so rank 4+ shows above the fold)
struct TopThreeSpotlightStrip: View {
    @Environment(\.appGlassTheme) private var glassTheme
    let books: [RecommendedBook]
    var containerWidth: CGFloat = 375
    let onSelect: (RecommendedBook) -> Void

    private struct PodiumEntry: Identifiable {
        let rank: Int
        let book: RecommendedBook
        var id: String { "\(rank)_\(book.id)" }
    }

    private var podiumEntries: [PodiumEntry] {
        // Order for stepped podium: #2 left, #1 center elevated, #3 right (matches 02-探索.png)
        guard books.count >= 3 else {
            return books.enumerated().map { PodiumEntry(rank: $0.offset + 1, book: $0.element) }
        }
        return [
            PodiumEntry(rank: 2, book: books[1]),
            PodiumEntry(rank: 1, book: books[0]),
            PodiumEntry(rank: 3, book: books[2])
        ]
    }

    var body: some View {
        let _ = glassTheme
        let isWide = containerWidth >= 520
        let interSpacing: CGFloat = isWide ? 20 : 8
        let cardPadH: CGFloat = isWide ? 10 : 6
        let maxSlotWidth = max(60, floor((containerWidth - interSpacing * 2) / 3) - cardPadH * 2)
        let centerW: CGFloat = isWide ? min(136, maxSlotWidth) : min(94, maxSlotWidth)
        let centerH: CGFloat = round(centerW * 1.40)
        let sideW: CGFloat = isWide ? min(110, maxSlotWidth) : min(76, maxSlotWidth)
        let sideH: CGFloat = round(sideW * 1.40)

        HStack(alignment: .bottom, spacing: interSpacing) {
            ForEach(podiumEntries) { entry in
                let isFirst = entry.rank == 1
                let coverW = isFirst ? centerW : sideW
                let coverH = isFirst ? centerH : sideH
                Button {
                    onSelect(entry.book)
                } label: {
                    VStack(spacing: 7) {
                        ZStack(alignment: .top) {
                            Cover3D(
                                title: entry.book.title,
                                author: entry.book.author,
                                coverUrl: entry.book.coverUrl,
                                width: coverW,
                                height: coverH,
                                elevation: .hero
                            )
                            .padding(.top, 10)

                            Text("\(entry.rank)")
                                .font(AppTypography.label(size: isFirst ? 12.5 : 11.5, bold: true, relativeTo: .caption))
                                .foregroundColor(isFirst ? .white : AppPalette.primaryInk)
                                .frame(width: isFirst ? 24 : 22, height: isFirst ? 24 : 22)
                                .background(
                                    Circle().fill(
                                        isFirst ? AppPalette.solidAccentFill : AppPalette.solidCardBackground
                                    )
                                )
                                .overlay(
                                    Circle().stroke(
                                        isFirst ? Color.clear : AppPalette.solidCardBorder,
                                        lineWidth: 1
                                    )
                                )
                                .shadow(color: Color.black.opacity(0.14), radius: 4, x: 0, y: 2)
                        }

                        Text(entry.book.title)
                            .font(AppTypography.bookTitle(size: isFirst ? 14 : 12.5, relativeTo: .subheadline))
                            .foregroundColor(AppPalette.primaryInk)
                            .lineLimit(1)

                        Text("\(entry.book.author) · \(entry.book.rating)")
                            .font(AppTypography.label(size: 10.5, bold: false, relativeTo: .caption2))
                            .foregroundColor(AppPalette.secondaryInk)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, isWide ? 12 : 9)
                    .padding(.horizontal, cardPadH)
                    .paperPanel(radius: isWide ? 20 : 16)
                    .padding(.bottom, isFirst ? (isWide ? 8 : 4) : 0)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Recommended Novel Leaderboard Card (Rank Number on Paper Left of Cover3D)
struct RecommendedNovelRow: View {
    @Environment(\.appGlassTheme) private var glassTheme
    let rank: Int
    let novel: RecommendedBook
    let onSelect: () -> Void

    var body: some View {
        let _ = glassTheme
        Button(action: onSelect) {
            HStack(alignment: .center, spacing: 14) {
                Text("\(rank)")
                    .font(AppTypography.displayTitle(size: 18, relativeTo: .headline))
                    .foregroundColor(AppPalette.inkAccent)
                    .frame(width: 26, alignment: .center)
                    .monospacedDigit()

                Cover3D(
                    title: novel.title,
                    author: novel.author,
                    coverUrl: novel.coverUrl,
                    width: 56,
                    height: 78,
                    elevation: .compact
                )

                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .center, spacing: 6) {
                        Text(novel.title)
                            .font(AppTypography.bookTitle(size: 16, relativeTo: .headline))
                            .foregroundColor(AppPalette.primaryInk)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        Text(novel.rating)
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundColor(AppPalette.inkAccent)
                    }

                    HStack(spacing: 6) {
                        Text(novel.author)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(AppPalette.secondaryInk)
                            .lineLimit(1)

                        Text("·")
                            .foregroundColor(AppPalette.secondaryInk.opacity(0.5))

                        Text(novel.tagline)
                            .font(.system(size: 12))
                            .foregroundColor(AppPalette.secondaryInk)
                            .lineLimit(1)
                    }

                    if let cleanIntro = BookDisplaySanitizer.cleanIntro(novel.intro) {
                        Text(cleanIntro)
                            .font(.system(size: 12))
                            .foregroundColor(AppPalette.secondaryInk.opacity(0.88))
                            .lineLimit(1)
                    }
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(AppPalette.solidCardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(AppPalette.solidCardBorder, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

struct FlowLayoutChips: View {
    @Environment(\.appGlassTheme) private var glassTheme
    let items: [String]
    var highlightTopThree: Bool = false
    let onTap: (String) -> Void
    
    private let columns = [
        GridItem(.adaptive(minimum: 98), spacing: 9)
    ]
    
    var body: some View {
        let _ = glassTheme
        LazyVGrid(columns: columns, alignment: .leading, spacing: 9) {
            ForEach(Array(items.enumerated()), id: \.element) { idx, item in
                let isHot = highlightTopThree && idx < 3
                Button {
                    onTap(item)
                } label: {
                    HStack(spacing: 4) {
                        if isHot {
                            Image(systemName: "flame.fill")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(idx == 0 ? AppPalette.vermilion : AppPalette.gildedAmber)
                        }
                        Text(item)
                            .font(.system(size: 12.5, weight: isHot ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .padding(.horizontal, 10)
                    .background(AppPalette.solidCardBackground)
                    .foregroundColor(AppPalette.primaryInk)
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .stroke(isHot ? AppPalette.gildedAmber.opacity(0.36) : AppPalette.solidCardBorder, lineWidth: 1)
                    )
                    .shadow(color: Color.black.opacity(0.03), radius: 2, x: 0, y: 1)
                }
            }
        }
    }
}

struct SearchResultCard: View {
    @Environment(\.appGlassTheme) private var glassTheme
    let book: Book
    let sourceCount: Int
    let displayCoverUrl: String?
    let displayLatestChapter: String?
    let displayIntro: String?
    var searchKeyword: String = ""

    init(book: Book, searchKeyword: String = "") {
        self.book = book
        self.sourceCount = 1
        self.displayCoverUrl = book.coverUrl
        self.displayLatestChapter = book.latestChapter
        self.displayIntro = book.intro
        self.searchKeyword = searchKeyword
    }

    init(group: SearchResultGroup, searchKeyword: String = "") {
        self.book = group.primary
        self.sourceCount = group.sourceCount
        self.displayCoverUrl = {
            if let cover = group.primary.coverUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
               cover.lowercased().hasPrefix("http") {
                return cover
            }
            return group.variants.first(where: {
                $0.coverUrl?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("http") == true
            })?.coverUrl
        }()
        self.displayLatestChapter = {
            if let latest = BookDisplaySanitizer.cleanLatestChapter(group.primary.latestChapter) {
                return latest
            }
            return group.variants.compactMap { BookDisplaySanitizer.cleanLatestChapter($0.latestChapter) }.first
        }()
        self.displayIntro = {
            if let intro = BookDisplaySanitizer.cleanIntro(group.primary.intro) {
                return intro
            }
            return group.variants.compactMap { BookDisplaySanitizer.cleanIntro($0.intro) }.first
        }()
        self.searchKeyword = searchKeyword
    }
    
    private var isExactMatch: Bool {
        let cleanBook = SearchResultGrouping.normalizedTitle(book.title)
        let cleanKey = SearchResultGrouping.normalizedTitle(searchKeyword)
        return !cleanKey.isEmpty && cleanBook == cleanKey
    }
    
    var body: some View {
        let _ = glassTheme
        let cleanedLatest = BookDisplaySanitizer.cleanLatestChapter(displayLatestChapter)
        let cleanedIntro = BookDisplaySanitizer.cleanIntro(displayIntro)
        HStack(alignment: .top, spacing: 14) {
            Cover3D(
                title: book.title,
                author: book.author,
                coverUrl: displayCoverUrl,
                width: 62,
                height: 86,
                elevation: .compact
            )
            
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .center, spacing: 6) {
                    Text(book.title)
                        .font(AppTypography.bookTitle(size: 16.5, relativeTo: .headline))
                        .foregroundColor(AppPalette.primaryInk)
                        .lineLimit(1)
                    
                    if isExactMatch {
                        Text("最佳匹配")
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(AppPalette.solidCardBackground))
                            .overlay(Capsule().stroke(AppPalette.solidCardBorder, lineWidth: 1))
                            .foregroundColor(AppPalette.inkAccent)
                    }
                    
                    Spacer(minLength: 4)

                    if sourceCount > 1 {
                        Text("\(sourceCount) 源")
                            .font(.system(size: 10.5, weight: .bold, design: .rounded))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(AppPalette.inkAccent.opacity(0.14))
                            .foregroundColor(AppPalette.inkAccent)
                            .clipShape(Capsule())
                    }
                    
                    Text(book.sourceName)
                        .font(.system(size: 10.5, weight: .medium))
                        .lineLimit(1)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(AppPalette.subtleSurface)
                        .foregroundColor(AppPalette.secondaryInk)
                        .clipShape(Capsule())
                }
                
                Text(book.author.isEmpty ? "佚名" : book.author)
                    .font(.system(size: 12.5))
                    .foregroundColor(AppPalette.secondaryInk)
                    .lineLimit(1)
                
                if let lastChapter = cleanedLatest {
                    Text("最新：\(lastChapter)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(AppPalette.inkAccent)
                        .lineLimit(1)
                }
                
                if let intro = cleanedIntro {
                    Text(intro)
                        .font(.system(size: 12))
                        .foregroundColor(AppPalette.secondaryInk.opacity(0.88))
                        .lineLimit(2)
                        .lineSpacing(2)
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(AppPalette.solidCardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(isExactMatch ? AppPalette.inkAccent.opacity(0.45) : AppPalette.solidCardBorder, lineWidth: isExactMatch ? 1.2 : 1)
        )
    }
}
