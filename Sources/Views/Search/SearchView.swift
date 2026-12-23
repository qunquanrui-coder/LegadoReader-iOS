import SwiftUI
import UIKit

@MainActor
public struct SearchView: View {
    @Environment(\.dismiss) var dismiss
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
    @State private var submittedKeyword = ""
    @State private var showingSourceExplore = false
    @State private var explorableSourceCount = 0
    @State private var showSearchDiagnostics = false
    @State private var exploreContainerWidth: CGFloat = 375
    @State private var topSafeAreaInset: CGFloat = 0
    @State private var trailingSafeAreaInset: CGFloat = 0
    private var searchResults: [Book] { sortResultsByRelevance(searchSession.results, keyword: submittedKeyword) }
    private var groupedSearchResults: [SearchResultGroup] {
        SearchResultGrouping.group(
            searchResults,
            quality: SearchResultGrouping.defaultQuality(healthScores: SourceHealthTracker.shared.healthScores())
        )
    }
    private var isSearching: Bool { searchSession.isSearching }
    private var searchProgress: String { searchSession.status }
    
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
        isSearching || !searchResults.isEmpty || !searchProgress.isEmpty || (showSuggestions && !suggestions.isEmpty && !searchText.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    public var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                AppPalette.canvasBackground
                    .ignoresSafeArea()

                if isShowingSearchMode {
                    searchModeBody
                } else {
                    exploreRecommendationsScrollView
                }

                if !showsCloseButton {
                    DuoRightStatusGlassPill(
                        trailingInset: trailingSafeAreaInset,
                        topInset: topSafeAreaInset
                    )
                }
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
                await recommendationEngine.refreshLiveRankingsIfNeeded()
            }
            .task(id: storage.bookSources.count * 10_000 + storage.bookSources.reduce(0) { $0 + (($1.enabled ?? true) ? 1 : 0) }) {
                let snapshot = storage.bookSources
                let count = await Task.detached(priority: .utility) {
                    SourceExploreEngine.explorableSources(from: snapshot).count
                }.value
                if !Task.isCancelled {
                    explorableSourceCount = count
                }
            }
            .onDisappear { searchSession.cancel(); suggestionTask?.cancel() }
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
    }

    // MARK: - Search / Results Compact Dark Header + PaperSheet (Matches 11-搜索结果)
    private var searchModeBody: some View {
        let wide = exploreContainerWidth >= 560
        let hPad: CGFloat = wide ? 28 : 16
        let contentTrailingPad = hPad + trailingSafeAreaInset

        return VStack(spacing: 0) {
            ImmersiveHeader(
                coverUrl: nil,
                fallbackSeed: "搜索结果",
                solidDarkOnly: true,
                minHeight: (wide ? 136 : 122) + (showsCloseButton ? 0 : topSafeAreaInset)
            ) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        if showsCloseButton {
                            GlassPillButton(title: "关闭", height: 36, accessibilityLabel: "关闭搜索") {
                                hideKeyboard()
                                dismiss()
                            }
                        }
                        Text("搜索结果")
                            .font(AppTypography.displayTitle(size: wide ? 26 : 22, relativeTo: .title2))
                            .foregroundColor(.white)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        if explorableSourceCount > 0 {
                            GlassPillButton(title: "书源分类", height: 36, accessibilityLabel: "打开书源分类发现") {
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
                .padding(.top, (showsCloseButton ? 12 : topSafeAreaInset + 10))
                .padding(.bottom, 30)
            }

            PaperSheet(cornerRadius: 28, overlap: 20) {
                VStack(spacing: 0) {
                    if showSuggestions && !suggestions.isEmpty && !searchText.trimmingCharacters(in: .whitespaces).isEmpty {
                        suggestionListView
                            .padding(.top, 12)
                            .padding(.trailing, trailingSafeAreaInset)
                    } else {
                        if isSearching || !searchProgress.isEmpty {
                            searchStatusPill
                                .padding(.leading, hPad)
                                .padding(.trailing, contentTrailingPad)
                                .padding(.top, 16)
                                .padding(.bottom, 8)
                        }

                        if searchResults.isEmpty && !isSearching {
                            ImmersiveEmptyStateView(
                                glyph: .search,
                                title: "暂未找到相关书籍",
                                subtitle: "可尝试更换关键词，或点击下方返回热读榜",
                                primaryActionTitle: "返回榜单",
                                primaryAction: {
                                    hideKeyboard()
                                    searchSession.clear()
                                    searchText = ""
                                    submittedKeyword = ""
                                    showSearchDiagnostics = false
                                }
                            )
                            .padding(.trailing, trailingSafeAreaInset)
                            Spacer(minLength: 0)
                        } else {
                            searchResultsScrollView(hPad: hPad, trailingPad: contentTrailingPad)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .ignoresSafeArea(edges: showsCloseButton ? [] : [.top, .trailing])
    }

    // MARK: - Immersive Search Input Row (White Capsule + Immersive Primary CTA)
    private var immersiveSearchBarRow: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                AppIconView(.search, size: 17)
                    .foregroundColor(AppPalette.secondaryInk)

                TextField("搜书名、作者或首字联想...", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .foregroundColor(AppPalette.primaryInk)
                    .focused($isSearchFieldFocused)
                    .submitLabel(.search)
                    .onChange(of: searchText) { newValue in
                        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                        if trimmed != submittedKeyword {
                            searchSession.clear()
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
                            .foregroundColor(AppPalette.secondaryInk.opacity(0.7))
                    }
                    .accessibilityLabel("清空搜索词")
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 44)
            .background(Capsule().fill(AppPalette.solidCardBackground))
            .overlay(Capsule().stroke(AppPalette.solidCardBorder.opacity(0.7), lineWidth: 0.8))

            Button {
                hideKeyboard()
                performSearch(keyword: searchText)
            } label: {
                Text("搜索")
                    .lineLimit(1)
            }
            .buttonStyle(.yunJuanImmersivePrimary)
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
                    .background(AppPalette.cardBackground)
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
                        .background(AppPalette.cardBackground)
                    }
                    .buttonStyle(.plain)
                    
                    Divider().padding(.leading, 48)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(AppPalette.cardBorder, lineWidth: 0.8)
            )
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .shadow(color: Color.black.opacity(0.05), radius: 8, x: 0, y: 3)
        }
        .scrollDismissesKeyboard(.immediately)
    }
    
    // MARK: - Search Status Card
    private var searchStatusPill: some View {
        let totalCount = max(1, searchSession.totalSearchableSources)
        let fraction = min(1.0, max(0.05, Double(searchSession.finished) / Double(totalCount)))
        let results = searchResults
        let groups = groupedSearchResults
        
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                if isSearching {
                    ProgressView()
                        .scaleEffect(0.78)
                } else {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundColor(AppPalette.celadon)
                        .font(.system(size: 13))
                }
                Text(searchProgress)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.primary.opacity(0.8))
                    .lineLimit(1)
                
                Spacer(minLength: 4)

                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        showSearchDiagnostics.toggle()
                    }
                    Haptics.light()
                } label: {
                    HStack(spacing: 2.5) {
                        Text("明细")
                        Image(systemName: showSearchDiagnostics ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .font(.system(size: 10.5, weight: .medium))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(AppPalette.subtleSurface.opacity(0.65))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                
                if !groups.isEmpty {
                    Text("\(groups.count) 本")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(AppPalette.inkAccent.opacity(0.14))
                        .foregroundColor(AppPalette.inkAccent)
                        .clipShape(Capsule())
                }
            }

            if showSearchDiagnostics {
                Text(searchSession.diagnosticDetail)
                    .font(.system(size: 11))
                    .foregroundColor(AppPalette.secondaryInk)
                    .transition(.opacity)
            }

            if isSearching || searchSession.hasMore || !results.isEmpty || !searchProgress.isEmpty {
                HStack(spacing: 8) {
                    if isSearching {
                        Button("停止搜索") { searchSession.cancel() }
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(AppPalette.vermilion.opacity(0.12))
                            .foregroundColor(AppPalette.vermilion)
                            .clipShape(Capsule())
                    } else if searchSession.hasMore {
                        Button("继续搜索") { searchSession.continueSearch() }
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(AppPalette.solidCardBackground)
                            .foregroundColor(AppPalette.inkAccent)
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(AppPalette.solidCardBorder, lineWidth: 1))
                    }
                    Spacer(minLength: 4)
                    if !results.isEmpty || (!isSearching && !searchProgress.isEmpty) {
                        Button {
                            hideKeyboard()
                            searchSession.clear()
                            searchText = ""
                            submittedKeyword = ""
                            showSearchDiagnostics = false
                        } label: {
                            Text(results.isEmpty ? "清空状态" : "返回榜单")
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(AppPalette.solidCardBackground)
                                .foregroundColor(AppPalette.inkAccent)
                                .clipShape(Capsule())
                                .overlay(Capsule().stroke(AppPalette.solidCardBorder, lineWidth: 1))
                        }
                    }
                }
            }
            
            if isSearching {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(AppPalette.solidCardBorder)
                            .frame(height: 3)
                        Capsule()
                            .fill(AppPalette.solidAccentFill)
                            .frame(width: max(12, geo.size.width * fraction), height: 3)
                    }
                }
                .frame(height: 3)
            }
        }
    }
    
    // MARK: - Explore & Popular Recommendations ScrollView (Matches 02-探索)
    private var exploreRecommendationsScrollView: some View {
        let wide = exploreContainerWidth >= 560
        let hPad: CGFloat = wide ? 28 : 16
        let contentTrailingPad = hPad + trailingSafeAreaInset
        let rankedBooks = recommendationEngine.books(for: selectedCategory)
        let topBook = rankedBooks.first

        return ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                ImmersiveHeader(
                    coverUrl: topBook?.coverUrl,
                    fallbackSeed: topBook?.title ?? "探索",
                    minHeight: (wide ? 420 : 340) + (showsCloseButton ? 0 : topSafeAreaInset)
                ) {
                    VStack(alignment: .leading, spacing: wide ? 18 : 14) {
                        HStack(spacing: 10) {
                            if showsCloseButton {
                                GlassPillButton(title: "关闭", height: 38, accessibilityLabel: "关闭探索") {
                                    hideKeyboard()
                                    dismiss()
                                }
                            }
                            Text("探索")
                                .font(AppTypography.displayTitle(size: wide ? 26 : 22, relativeTo: .title2))
                                .foregroundColor(.white)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            if explorableSourceCount > 0 {
                                GlassPillButton(title: "书源分类", height: 38, accessibilityLabel: "打开书源分类发现") {
                                    Haptics.light()
                                    hideKeyboard()
                                    showingSourceExplore = true
                                }
                            }
                        }

                        immersiveSearchBarRow

                        if rankedBooks.count >= 3 {
                            TopThreeSpotlightStrip(
                                books: Array(rankedBooks.prefix(3)),
                                containerWidth: max(280, exploreContainerWidth - trailingSafeAreaInset)
                            ) { item in
                                searchText = item.title
                                hideKeyboard()
                                performSearch(keyword: item.title)
                            }
                            .padding(.top, 4)
                        }
                    }
                    .padding(.leading, hPad)
                    .padding(.trailing, contentTrailingPad)
                    .padding(.top, showsCloseButton ? 14 : topSafeAreaInset + 10)
                    .padding(.bottom, 38)
                }

                PaperSheet(cornerRadius: 28, overlap: 20) {
                    VStack(alignment: .leading, spacing: 20) {
                        // 1. Hot Leaderboard Header + Category Pills + Rank 4+ List
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 8) {
                                Text("热读榜")
                                    .font(AppTypography.displayTitle(size: 20, relativeTo: .title3))
                                    .foregroundColor(AppPalette.primaryInk)
                                Text(recommendationEngine.liveStatusLabel)
                                    .font(.system(size: 11.5))
                                    .foregroundColor(AppPalette.secondaryInk)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Button {
                                    Task {
                                        await recommendationEngine.refreshLiveRankingsIfNeeded(force: true)
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        if recommendationEngine.isRefreshingRankings {
                                            ProgressView().scaleEffect(0.65)
                                        } else {
                                            AppIconView(.refresh, size: 14)
                                        }
                                        Text(recommendationEngine.isRefreshingRankings ? "同步中" : "刷新")
                                            .font(.system(size: 12.5, weight: .semibold))
                                    }
                                    .foregroundColor(AppPalette.inkAccent)
                                    .padding(.horizontal, 12)
                                    .frame(height: 32)
                                    .background(Capsule().fill(AppPalette.solidCardBackground))
                                    .overlay(Capsule().stroke(AppPalette.solidCardBorder, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                                .disabled(recommendationEngine.isRefreshingRankings)
                            }

                            // Category Selector Pills
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(NovelCategory.allCases) { category in
                                        let isSelected = (selectedCategory == category)
                                        Button {
                                            Haptics.light()
                                            withAnimation(.easeInOut(duration: 0.18)) {
                                                selectedCategory = category
                                            }
                                        } label: {
                                            Text(category.rawValue)
                                                .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                                                .lineLimit(1)
                                                .fixedSize(horizontal: true, vertical: false)
                                                .padding(.horizontal, 14)
                                                .padding(.vertical, 7)
                                                .background(Capsule().fill(isSelected ? AppPalette.solidAccentFill : AppPalette.solidCardBackground))
                                                .overlay(Capsule().stroke(isSelected ? Color.clear : AppPalette.solidCardBorder, lineWidth: 1))
                                                .foregroundColor(isSelected ? .white : AppPalette.primaryInk)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.vertical, 2)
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
                    .padding(.top, 22)
                    .padding(.bottom, 36)
                }
            }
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
    private func searchResultsScrollView(hPad: CGFloat, trailingPad: CGFloat) -> some View {
        let groups = groupedSearchResults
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
        guard !trimmed.isEmpty else {
            suggestions.removeAll()
            showSuggestions = false
            return
        }
        // Only show live autocomplete while typing before search results take over or when field is focused
        if isSearchFieldFocused {
            showSuggestions = true
        }
        suggestionTask = Task {
            try? await Task.sleep(nanoseconds: 120_000_000) // 120ms debounce
            guard !Task.isCancelled else { return }
            let fetched = await BookRecommendationEngine.shared.fetchSuggestions(for: trimmed)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self.suggestions = fetched
            }
        }
    }
    
    // MARK: - Relevance Sorting Engine (Exact Match Always Top #1)
    private func sortResultsByRelevance(_ books: [Book], keyword rawKeyword: String) -> [Book] {
        let kw = normalizeTitle(rawKeyword)
        guard !kw.isEmpty else { return books }
        
        // Known canonical author for the searched novel (from live rankings or curated database)
        let canonicalAuthor = recommendationEngine.canonicalAuthor(for: kw)
        
        return books.sorted { a, b in
            let scoreA = relevanceScore(for: a, keyword: kw, canonicalAuthor: canonicalAuthor)
            let scoreB = relevanceScore(for: b, keyword: kw, canonicalAuthor: canonicalAuthor)
            if scoreA != scoreB {
                return scoreA > scoreB
            }
            // Tie-breaker: shorter title first, then title alphabetical
            if a.title.count != b.title.count {
                return a.title.count < b.title.count
            }
            return a.sourceName < b.sourceName
        }
    }
    
    private func relevanceScore(for book: Book, keyword: String, canonicalAuthor: String?) -> Int {
        let cleanTitle = normalizeTitle(book.title)
        let cleanAuthor = book.author.trimmingCharacters(in: .whitespacesAndNewlines)
        var score = 0
        
        // 1. Title Matching Tiers
        if cleanTitle == keyword {
            // Exact title match (e.g. "剑来" == "剑来") -> Top priority!
            score += 10000
        } else if cleanTitle.hasPrefix(keyword) {
            // Prefix match (e.g. "剑来（精校版）" or "剑来：文圣薪火")
            // Penalize extra length so shorter/closer titles rank higher
            let extraChars = max(0, cleanTitle.count - keyword.count)
            score += max(4000, 6000 - extraChars * 80)
        } else if cleanTitle.contains(keyword) {
            // Contained match (e.g. "从剑来开始")
            let extraChars = max(0, cleanTitle.count - keyword.count)
            score += max(2000, 3500 - extraChars * 60)
        } else {
            // Fuzzy character overlap (e.g. "剑自雪中来" contains '剑' and '来' separately)
            var matchedChars = 0
            for ch in keyword where cleanTitle.contains(ch) {
                matchedChars += 1
            }
            score += matchedChars * 150
        }
        
        // 2. Author Matching Bonus
        if let canon = canonicalAuthor, !canon.isEmpty, cleanAuthor.contains(canon) {
            // Matches the famous original author (e.g. "烽火戏诸侯" for "剑来")
            score += 2500
        } else if cleanAuthor == keyword {
            // User searched for an author's name directly
            score += 5000
        } else if cleanAuthor.contains(keyword) {
            score += 1800
        }
        
        // 3. Metadata Completeness Bonus
        if !cleanAuthor.isEmpty && cleanAuthor != "佚名" {
            score += 120
        }
        if let last = book.latestChapter, !last.isEmpty {
            score += 80
        }
        if let cover = book.coverUrl, cover.hasPrefix("http") {
            score += 50
        }
        
        return score
    }
    
    private func normalizeTitle(_ text: String) -> String {
        return text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "《", with: "")
            .replacingOccurrences(of: "》", with: "")
            .lowercased()
    }
    
    // MARK: - Perform Multi-Source Concurrent Search
    private func performSearch(keyword rawKey: String) {
        let keyword = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return }
        hideKeyboard()
        showSearchDiagnostics = false
        storage.addSearchHistory(keyword)
        submittedKeyword = keyword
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
        let isWide = containerWidth >= 560
        let centerW: CGFloat = isWide ? 140 : min(116, max(92, floor(containerWidth * 0.30)))
        let centerH: CGFloat = round(centerW * 1.40)
        let sideW: CGFloat = isWide ? 110 : min(90, max(72, floor(containerWidth * 0.23)))
        let sideH: CGFloat = round(sideW * 1.40)

        HStack(alignment: .bottom, spacing: isWide ? 42 : 14) {
            ForEach(podiumEntries) { entry in
                let isFirst = entry.rank == 1
                let coverW = isFirst ? centerW : sideW
                let coverH = isFirst ? centerH : sideH
                Button {
                    onSelect(entry.book)
                } label: {
                    VStack(spacing: 8) {
                        ZStack(alignment: .top) {
                            Cover3D(
                                title: entry.book.title,
                                author: entry.book.author,
                                coverUrl: entry.book.coverUrl,
                                width: coverW,
                                height: coverH,
                                elevation: .hero
                            )
                            .padding(.top, 12)

                            Text("\(entry.rank)")
                                .font(.system(size: isFirst ? 14 : 12.5, weight: .bold, design: .rounded))
                                .foregroundColor(isFirst ? AppPalette.immersivePrimaryText : AppPalette.primaryInk)
                                .frame(width: isFirst ? 28 : 24, height: isFirst ? 28 : 24)
                                .background(
                                    Circle().fill(
                                        isFirst ? AppPalette.immersiveHighlight : Color.white.opacity(0.92)
                                    )
                                )
                                .shadow(color: Color.black.opacity(0.24), radius: 4, x: 0, y: 2)
                        }

                        Text(entry.book.title)
                            .font(AppTypography.bookTitle(size: isFirst ? 15 : 13.5, relativeTo: .subheadline))
                            .foregroundColor(.white)
                            .lineLimit(1)
                            .frame(maxWidth: coverW + 24)

                        Text("\(entry.book.author) · \(entry.book.rating)")
                            .font(.system(size: 11))
                            .foregroundColor(Color.white.opacity(0.72))
                            .lineLimit(1)
                            .frame(maxWidth: coverW + 30)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, isFirst ? 12 : 0)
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
                    .background(AppPalette.cardBackground)
                    .foregroundColor(.primary)
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .stroke(isHot ? AppPalette.gildedAmber.opacity(0.32) : AppPalette.cardBorder, lineWidth: 0.8)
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
            if let latest = group.primary.latestChapter, !latest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return latest
            }
            return group.variants.first(where: { !($0.latestChapter?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) })?.latestChapter
        }()
        self.displayIntro = {
            if let intro = group.primary.intro, !intro.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return intro
            }
            return group.variants.first(where: { !($0.intro?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) })?.intro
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
