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
    
    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // MARK: - Top Search Bar with Keyboard Control
                searchBarHeader
                
                // MARK: - Real-Time Search Auto-complete Suggestions Overlay
                if showSuggestions && !suggestions.isEmpty && !searchText.trimmingCharacters(in: .whitespaces).isEmpty {
                    suggestionListView
                        .transition(.opacity.combined(with: .move(edge: .top)))
                } else {
                    // Progress Pill when searching or showing results
                    if isSearching || !searchProgress.isEmpty {
                        searchStatusPill
                    }
                    
                    // Main Content: Explore Recommendations OR Search Results
                    if searchResults.isEmpty && !isSearching {
                        exploreRecommendationsScrollView
                    } else {
                        searchResultsScrollView
                    }
                }
            }
            .background(AppAmbientBackdrop())
            .navigationTitle("探索 · 书海")
            .navigationBarTitleDisplayMode(showsCloseButton ? .inline : .large)
            .toolbarBackground(AppPalette.canvasBackground, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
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
                if showsCloseButton {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button("关闭") {
                            hideKeyboard()
                            dismiss()
                        }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(AppPalette.inkAccent)
                    }
                }
                if explorableSourceCount > 0 {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button {
                            Haptics.light()
                            hideKeyboard()
                            showingSourceExplore = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "safari")
                                Text("书源分类")
                            }
                            .font(.system(size: 13, weight: .semibold))
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundColor(AppPalette.inkAccent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5.5)
                            .appleToolbarGlass(in: Capsule())
                        }
                    }
                }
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
    
    // MARK: - Search Bar Header
    private var searchBarHeader: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(AppPalette.inkAccent)
                    .font(.system(size: 15, weight: .semibold))
                
                TextField("输入书名、作者或首字联想...", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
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
                            .foregroundColor(.secondary.opacity(0.7))
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .appleGlassCard(cornerRadius: 14, showShadow: false)
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(isSearchFieldFocused ? AppPalette.inkAccent.opacity(0.65) : Color.clear, lineWidth: 1.2)
            )
            
            if isSearchFieldFocused && searchText.trimmingCharacters(in: .whitespaces).isEmpty {
                Button {
                    hideKeyboard()
                } label: {
                    Text("取消")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 6)
                }
            } else {
                Button {
                    hideKeyboard()
                    performSearch(keyword: searchText)
                } label: {
                    Text("搜索")
                        .font(.system(size: 14, weight: .semibold))
                        .padding(.horizontal, 15)
                        .padding(.vertical, 10)
                        .background(OrientalGildedButtonSurface(cornerRadius: 12))
                        .foregroundColor(.white)
                }
                .buttonStyle(OrientalTactilePressStyle())
                .disabled(searchText.trimmingCharacters(in: .whitespaces).isEmpty || isSearching)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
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
                    let countLabel = results.count > groups.count
                        ? "\(groups.count) 本 · \(results.count) 源"
                        : "\(groups.count) 本"
                    Text(countLabel)
                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(AppPalette.inkAccent.opacity(0.14))
                        .foregroundColor(AppPalette.inkAccent)
                        .clipShape(Capsule())
                }
            }

            if showSearchDiagnostics {
                Text(searchSession.diagnosticDetail)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .transition(.opacity)
            }

            if isSearching || searchSession.hasMore || !results.isEmpty || !searchProgress.isEmpty {
                HStack(spacing: 8) {
                    if isSearching {
                        Button("停止搜索") { searchSession.cancel() }
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3.5)
                            .background(AppPalette.vermilion.opacity(0.12))
                            .foregroundColor(AppPalette.vermilion)
                            .clipShape(Capsule())
                    } else if searchSession.hasMore {
                        Button("继续搜索更多源") { searchSession.continueSearch() }
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3.5)
                            .background(AppPalette.inkAccent.opacity(0.12))
                            .foregroundColor(AppPalette.inkAccent)
                            .clipShape(Capsule())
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
                                .font(.system(size: 11, weight: .semibold))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 3.5)
                                .background(AppPalette.inkAccent.opacity(0.12))
                                .foregroundColor(AppPalette.inkAccent)
                                .clipShape(Capsule())
                        }
                    }
                }
            }
            
            if isSearching {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(0.07))
                            .frame(height: 3.5)
                        Capsule()
                            .fill(AppPalette.primaryGradient)
                            .frame(width: max(12, geo.size.width * fraction), height: 3.5)
                    }
                }
                .frame(height: 3.5)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .appleGlassCard(cornerRadius: 16, showShadow: true)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }
    
    // MARK: - Explore & Popular Recommendations ScrollView
    private var exploreRecommendationsScrollView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                // 1. Search History
                if !storage.searchHistory.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            HStack(spacing: 5) {
                                Image(systemName: "clock.arrow.circlepath")
                                    .foregroundColor(AppPalette.inkAccent)
                                    .font(.system(size: 13, weight: .semibold))
                                Text("搜索历史")
                                    .font(.system(size: 15, weight: .bold, design: .serif))
                            }
                            Spacer()
                            Button("清空") {
                                storage.clearSearchHistory()
                            }
                            .font(.caption)
                            .foregroundColor(.secondary)
                        }
                        
                        FlowLayoutChips(items: storage.searchHistory) { kw in
                            searchText = kw
                            hideKeyboard()
                            performSearch(keyword: kw)
                        }
                    }
                }
                
                // 2. Quick Hot Search Chips (Dynamic Live Hot Titles)
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .foregroundColor(AppPalette.gildedAmber)
                        Text("大家都在搜")
                            .font(.system(size: 15.5, weight: .bold, design: .serif))
                        Spacer()
                        Text("热榜实时词")
                            .font(.system(size: 10.5, weight: .semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(AppPalette.gildedAmber.opacity(0.14))
                            .foregroundColor(AppPalette.gildedAmber)
                            .clipShape(Capsule())
                    }
                    
                    FlowLayoutChips(items: recommendationEngine.dynamicHotKeywords, highlightTopThree: true) { kw in
                        searchText = kw
                        hideKeyboard()
                        performSearch(keyword: kw)
                    }
                }
                
                // 3. Latest Live High-Rated Novel Leaderboards
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 7) {
                            Image(systemName: "flame.fill")
                                .foregroundStyle(AppPalette.warmGoldGradient)
                            Text("全网最新高分热门榜")
                                .font(.system(size: 18, weight: .bold, design: .serif))
                            Spacer()
                            
                            Button {
                                Task {
                                    await recommendationEngine.refreshLiveRankingsIfNeeded(force: true)
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    if recommendationEngine.isRefreshingRankings {
                                        ProgressView()
                                            .scaleEffect(0.65)
                                    } else {
                                        Image(systemName: "arrow.clockwise")
                                            .font(.system(size: 10.5, weight: .bold))
                                    }
                                    Text(recommendationEngine.isRefreshingRankings ? "同步中" : "刷新榜单")
                                        .font(.system(size: 11, weight: .semibold))
                                }
                                .padding(.horizontal, 11)
                                .padding(.vertical, 5.5)
                                .background(OrientalPaperButtonSurface(isCapsule: true))
                                .foregroundColor(AppPalette.inkAccent)
                            }
                            .buttonStyle(OrientalTactilePressStyle())
                            .disabled(recommendationEngine.isRefreshingRankings)
                        }
                        
                        HStack(spacing: 6) {
                            Circle()
                                .fill(recommendationEngine.lastRefreshedAt != nil ? AppPalette.celadon : AppPalette.gildedAmber)
                                .frame(width: 6, height: 6)
                            Text(recommendationEngine.liveStatusLabel)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(.secondary)
                            Text("·")
                                .foregroundColor(.secondary)
                            Text(selectedCategory.subtitle)
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                    }
                    
                    // Category Selector Pills
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 9) {
                            ForEach(NovelCategory.allCases) { category in
                                let isSelected = (selectedCategory == category)
                                Button {
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                                        selectedCategory = category
                                    }
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: category.iconName)
                                            .font(.system(size: 11.5, weight: .semibold))
                                        Text(category.rawValue)
                                            .font(.system(size: 12.5, weight: .semibold))
                                    }
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 8)
                                    .background(
                                        Group {
                                            if isSelected {
                                                OrientalGildedButtonSurface(isCapsule: true)
                                            } else {
                                                OrientalPaperButtonSurface(isCapsule: true)
                                            }
                                        }
                                    )
                                    .foregroundColor(isSelected ? .white : .primary)
                                }
                                .buttonStyle(OrientalTactilePressStyle())
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    
                    // Top 3 Editorial Spotlight Podium + Ranked Novel List for Selected Category
                    let rankedBooks = recommendationEngine.books(for: selectedCategory)
                    if rankedBooks.count >= 3 {
                        TopThreeSpotlightStrip(books: Array(rankedBooks.prefix(3))) { item in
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
                
                // 4. Source Explore Quick Card + Active Sources Status Footer
                if explorableSourceCount > 0 {
                    Button {
                        hideKeyboard()
                        showingSourceExplore = true
                    } label: {
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(AppPalette.gildedAmber.opacity(0.16))
                                    .frame(width: 40, height: 40)
                                Image(systemName: "safari.fill")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundColor(AppPalette.inkAccent)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text("按书源逛分类书城")
                                        .font(.system(size: 14, weight: .bold, design: .serif))
                                        .foregroundColor(.primary)
                                    OrientalSealBadge("\(explorableSourceCount) 源")
                                }
                                Text("直接浏览各书源自带的玄幻、都市、完本、排行分类频道")
                                    .font(.system(size: 11.5))
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.secondary.opacity(0.5))
                        }
                        .padding(13)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(AppPalette.cardBackground)
                                .overlay(OrientalFiligreeFrame(cornerRadius: 14))
                        )
                    }
                    .buttonStyle(.plain)
                }

                HStack(spacing: 12) {
                    Image(systemName: "bolt.shield.fill")
                        .font(.title2)
                        .foregroundStyle(AppPalette.primaryGradient)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("多书源并发引擎 + 健康度优先调度已开启")
                            .font(.system(size: 13, weight: .semibold))
                        Text("已启用 \(storage.bookSources.filter { $0.enabled ?? true }.count) 个书源，高速 JSON API 与实测快源将自动优先响应")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                }
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(AppPalette.cardBackground)
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(AppPalette.cardBorder, lineWidth: 0.8)
                        )
                )
            }
            .padding(16)
        }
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
    private var searchResultsScrollView: some View {
        let groups = groupedSearchResults
        return ScrollView {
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
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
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

// MARK: - Top 3 Editorial Staggered Podium (琅琊展台: NO.2 left, elevated NO.1 center, NO.3 right)
struct TopThreeSpotlightStrip: View {
    @Environment(\.appGlassTheme) private var glassTheme
    let books: [RecommendedBook]
    let onSelect: (RecommendedBook) -> Void
    
    private func medalColors(for rank: Int) -> [Color] {
        switch rank {
        case 1: return [Color(red: 0.84, green: 0.62, blue: 0.24), Color(red: 0.62, green: 0.42, blue: 0.14)]
        case 2: return [Color(red: 0.78, green: 0.49, blue: 0.20), Color(red: 0.58, green: 0.34, blue: 0.12)]
        default: return [Color(red: 0.34, green: 0.56, blue: 0.45), Color(red: 0.22, green: 0.41, blue: 0.33)]
        }
    }

    private struct PodiumEntry: Identifiable {
        let rank: Int
        let book: RecommendedBook
        var id: String { "\(rank)_\(book.id)" }
    }

    /// Staggered podium order: [NO.2, NO.1 (center elevated), NO.3]
    private var podiumEntries: [PodiumEntry] {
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
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("琅琊展台")
                    .font(.system(size: 13, weight: .bold, design: .serif))
                    .foregroundColor(AppPalette.inkAccent)
                OrientalSealBadge("前三")
                Spacer()
            }

            HStack(alignment: .bottom, spacing: 9) {
                ForEach(podiumEntries) { entry in
                    let rank = entry.rank
                    let book = entry.book
                    let isChampion = (rank == 1)
                    Button {
                        onSelect(book)
                    } label: {
                        VStack(spacing: 6) {
                            if isChampion {
                                Image(systemName: "crown.fill")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(
                                        LinearGradient(
                                            colors: [Color(red: 0.94, green: 0.76, blue: 0.34), Color(red: 0.72, green: 0.49, blue: 0.16)],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    )
                                    .padding(.bottom, -2)
                            }

                            Text("NO.\(rank)")
                                .font(.system(size: 9.5, weight: .heavy, design: .rounded))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .foregroundColor(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2.5)
                                .background(
                                    LinearGradient(
                                        colors: medalColors(for: rank),
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .clipShape(Capsule())

                            BookCoverView(
                                title: book.title,
                                author: book.author,
                                coverUrl: book.coverUrl,
                                cornerRadius: 8
                            )
                            .padding(.horizontal, isChampion ? 2 : 5)

                            Text(book.title)
                                .font(.system(size: isChampion ? 13 : 12, weight: .bold, design: .serif))
                                .foregroundColor(.primary)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)

                            Text(book.author)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundColor(.secondary)
                                .lineLimit(1)

                            Text(book.rating)
                                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .foregroundColor(isChampion ? AppPalette.inkAccent : AppPalette.gildedAmber)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background((isChampion ? AppPalette.inkAccent : AppPalette.gildedAmber).opacity(0.13))
                                .clipShape(Capsule())
                        }
                        .padding(.horizontal, 8)
                        .padding(.top, isChampion ? 11 : 9)
                        .padding(.bottom, isChampion ? 12 : 9)
                        .frame(maxWidth: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                .fill(AppPalette.cardBackground)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                                        .stroke(
                                            isChampion ? AppPalette.gildedAmber.opacity(0.55) : AppPalette.cardBorder,
                                            lineWidth: isChampion ? 1.3 : 0.8
                                        )
                                )
                                .shadow(
                                    color: isChampion ? AppPalette.inkAccent.opacity(0.16) : Color.black.opacity(0.04),
                                    radius: isChampion ? 10 : 5,
                                    x: 0,
                                    y: isChampion ? 5 : 2
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - Recommended Novel Leaderboard Card
struct RecommendedNovelRow: View {
    @Environment(\.appGlassTheme) private var glassTheme
    let rank: Int
    let novel: RecommendedBook
    let onSelect: () -> Void
    
    private var rankBadgeColors: [Color] {
        switch rank {
        case 1: return [Color(red: 0.95, green: 0.35, blue: 0.25), Color(red: 0.85, green: 0.18, blue: 0.18)]
        case 2: return [Color(red: 0.95, green: 0.55, blue: 0.20), Color(red: 0.88, green: 0.40, blue: 0.12)]
        case 3: return [Color(red: 0.92, green: 0.70, blue: 0.18), Color(red: 0.82, green: 0.55, blue: 0.10)]
        default: return [AppPalette.inkAccent.opacity(0.82), AppPalette.plumAccent.opacity(0.82)]
        }
    }
    
    var body: some View {
        let _ = glassTheme
        Button(action: onSelect) {
            HStack(alignment: .top, spacing: 13) {
                ZStack(alignment: .topLeading) {
                    BookCoverView(
                        title: novel.title,
                        author: novel.author,
                        coverUrl: novel.coverUrl,
                        width: 64,
                        height: 88,
                        cornerRadius: 8
                    )
                    
                    // Rank Badge
                    Text("TOP \(rank)")
                        .font(.system(size: 8.5, weight: .heavy, design: .rounded))
                        .foregroundColor(.white)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 2)
                        .background(
                            LinearGradient(
                                colors: rankBadgeColors,
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .offset(x: -3, y: -3)
                }
                
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .center, spacing: 5) {
                        Text(novel.title)
                            .font(.system(size: 15.5, weight: .bold, design: .serif))
                            .foregroundColor(.primary)
                            .lineLimit(1)
                        
                        Spacer(minLength: 4)
                        
                        Text(novel.rating)
                            .font(.system(size: 10.5, weight: .bold, design: .rounded))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundColor(AppPalette.gildedAmber)
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 2)
                            .background(AppPalette.gildedAmber.opacity(0.13))
                            .clipShape(Capsule())
                    }
                    
                    HStack(spacing: 6) {
                        Text(novel.author)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                        
                        Text("·")
                            .foregroundColor(.secondary)
                        
                        Text(novel.tagline)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(AppPalette.inkAccent.opacity(0.85))
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        if novel.isLive {
                            Text("实时")
                                .font(.system(size: 9, weight: .bold))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .foregroundColor(AppPalette.celadon)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(AppPalette.celadon.opacity(0.13))
                                .clipShape(Capsule())
                        }
                    }
                    
                    Text(novel.intro)
                        .font(.system(size: 12))
                        .foregroundColor(.secondary.opacity(0.88))
                        .lineLimit(2)
                        .lineSpacing(2)
                        .multilineTextAlignment(.leading)
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(AppPalette.cardBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(AppPalette.cardBorder, lineWidth: 0.8)
                    )
                    .shadow(color: Color.black.opacity(0.04), radius: 5, x: 0, y: 2)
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
        HStack(alignment: .top, spacing: 14) {
            BookCoverView(
                title: book.title,
                author: book.author,
                coverUrl: displayCoverUrl,
                width: 66,
                height: 92,
                cornerRadius: 7
            )
            
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 6) {
                    Text(book.title)
                        .font(.system(size: 16, weight: .bold, design: .serif))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    
                    if isExactMatch {
                        Text("最佳匹配")
                            .font(.system(size: 9, weight: .bold))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(AppPalette.celadon.opacity(0.15))
                            .foregroundColor(AppPalette.celadon)
                            .clipShape(Capsule())
                    }
                    
                    Spacer(minLength: 4)

                    if sourceCount > 1 {
                        Text("\(sourceCount) 源")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(AppPalette.gildedAmber.opacity(0.18))
                            .foregroundColor(AppPalette.gildedAmber)
                            .clipShape(Capsule())
                    }
                    
                    Text(book.sourceName)
                        .font(.system(size: 10, weight: .semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(AppPalette.celadon.opacity(0.12))
                        .foregroundColor(AppPalette.celadon)
                        .clipShape(Capsule())
                }
                
                HStack(spacing: 4) {
                    Image(systemName: "person.fill")
                        .font(.system(size: 10))
                    Text(book.author)
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundColor(.secondary)
                
                if let lastChapter = displayLatestChapter, !lastChapter.isEmpty {
                    Text("最新：\(lastChapter)")
                        .font(.system(size: 11))
                        .foregroundColor(AppPalette.gildedAmber)
                        .lineLimit(1)
                }
                
                if let intro = displayIntro, !intro.isEmpty {
                    Text(intro)
                        .font(.system(size: 12))
                        .foregroundColor(.secondary.opacity(0.85))
                        .lineLimit(2)
                        .lineSpacing(2)
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(AppPalette.cardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(isExactMatch ? AppPalette.inkAccent.opacity(0.35) : AppPalette.cardBorder, lineWidth: isExactMatch ? 1.1 : 0.8)
                )
                .shadow(color: Color.black.opacity(0.04), radius: 6, x: 0, y: 2)
        )
    }
}
