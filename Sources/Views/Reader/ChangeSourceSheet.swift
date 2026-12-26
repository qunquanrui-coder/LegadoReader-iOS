import SwiftUI

@MainActor
public struct ChangeSourceSheet: View {
    @Environment(\.dismiss) var dismiss
    @ObservedObject var storage = StorageManager.shared
    
    let currentBook: Book
    let preloadedCandidates: [Book]
    let onSelectNewSource: (Book) -> Void
    
    @StateObject private var searchSession = SourceSearchSession(
        batchSize: 40,
        concurrency: 10,
        minExactMatches: 5,
        onOutcome: { source, succeeded, elapsedMs in
            if succeeded {
                SourceHealthTracker.shared.recordSuccess(sourceURL: source.bookSourceUrl, latencyMs: elapsedMs)
            } else {
                SourceHealthTracker.shared.recordFailure(sourceURL: source.bookSourceUrl)
            }
        }
    )
    @State private var pendingCandidate: Book?
    private var validPreloadedCandidates: [Book] {
        preloadedCandidates.filter { SourceSearchPolicy.isCandidate($0, for: currentBook) }
    }

    private var alternativeBooks: [Book] {
        var seen = Set<String>()
        var combined: [Book] = []
        for item in validPreloadedCandidates {
            if seen.insert(item.searchResultID).inserted {
                combined.append(item)
            }
        }
        for item in searchSession.results {
            if seen.insert(item.searchResultID).inserted {
                combined.append(item)
            }
        }
        return combined
    }
    private var isSearching: Bool { searchSession.isSearching }
    private var statusText: String { searchSession.status }
    
    public init(currentBook: Book, preloadedCandidates: [Book] = [], onSelectNewSource: @escaping (Book) -> Void) {
        self.currentBook = currentBook
        self.preloadedCandidates = preloadedCandidates
        self.onSelectNewSource = onSelectNewSource
    }
    
    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !statusText.isEmpty {
                    let totalCount = max(1, searchSession.totalSearchableSources)
                    let fraction = min(1.0, max(0.0, Double(searchSession.finished) / Double(totalCount)))
                    VStack(spacing: 6) {
                        HStack(spacing: 8) {
                            if isSearching {
                                ProgressView().scaleEffect(0.8)
                            } else {
                                Image(systemName: alternativeBooks.isEmpty ? "magnifyingglass" : "checkmark.circle.fill")
                                    .foregroundColor(AppPalette.celadon)
                                    .font(.caption)
                            }
                            Text(statusText)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                            Spacer()
                            if isSearching {
                                Button("停止") { searchSession.cancel() }
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(AppPalette.vermilion)
                            } else if searchSession.hasMore {
                                Button("继续搜索") { searchSession.continueSearch() }
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(AppPalette.inkAccent)
                            }
                        }
                        if isSearching {
                            ProgressView(value: fraction)
                                .tint(AppPalette.celadon)
                                .accessibilityLabel("换源搜索进度")
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .paperPanel(radius: 14)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                }
                
                if alternativeBooks.isEmpty && !isSearching {
                    ImmersiveEmptyStateView(
                        glyph: .swap,
                        title: "未找到可用书源",
                        subtitle: "未在其他启用书源中找到《\(currentBook.title)》",
                        primaryActionTitle: "重新搜索",
                        primaryAction: { searchAlternatives() }
                    )
                } else {
                    List(alternativeBooks, id: \.searchResultID) { item in
                        let isCurrentVariant = item.sourceUrl == currentBook.sourceUrl && item.bookUrl == currentBook.bookUrl
                        let needsConfirmation = SourceSearchPolicy.needsAuthorConfirmation(item, for: currentBook)
                        Button {
                            if isCurrentVariant {
                                dismiss()
                                return
                            }
                            if needsConfirmation || replacedShelfBook(for: item) != nil {
                                pendingCandidate = item
                            } else { select(item) }
                        } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack(spacing: 6) {
                                        Text(item.sourceName)
                                            .font(.system(size: 15, weight: .semibold, design: .serif))
                                            .foregroundColor(.primary)
                                            .lineLimit(1)
                                        
                                        if isCurrentVariant {
                                            Text("当前书源")
                                                .font(.system(size: 10, weight: .bold))
                                                .lineLimit(1)
                                                .fixedSize(horizontal: true, vertical: false)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(AppPalette.inkAccent.opacity(0.15))
                                                .foregroundColor(AppPalette.inkAccent)
                                                .clipShape(Capsule())
                                        }
                                    }
                                    
                                    Text(item.title)
                                        .font(.subheadline)
                                        .foregroundColor(.primary)
                                    Text(item.author.isEmpty ? "作者未知" : item.author)
                                        .font(.caption)
                                        .foregroundColor(AppPalette.secondaryInk)
                                    if !isCurrentVariant && needsConfirmation {
                                        Label("需核对作者", systemImage: "person.crop.circle.badge.questionmark")
                                            .font(.caption.weight(.medium))
                                            .foregroundColor(AppPalette.inkAccent)
                                    }
                                    if let record = SourceHealthTracker.shared.record(for: item.sourceUrl),
                                       record.averageLatencyMs > 0 && record.averageLatencyMs < 90000 {
                                        Text("历史平均响应 \(record.averageLatencyMs) 毫秒")
                                            .font(.caption.monospacedDigit())
                                            .foregroundColor(AppPalette.secondaryInk)
                                    }

                                    if let latest = BookDisplaySanitizer.cleanLatestChapter(item.latestChapter) {
                                        Text("最新：\(latest)")
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                                Image(systemName: isCurrentVariant ? "checkmark.circle.fill" : "chevron.right")
                                    .foregroundColor(isCurrentVariant ? AppPalette.inkAccent : .secondary.opacity(0.5))
                            }
                            .padding(.vertical, 4)
                        }
                        .listRowBackground(AppPalette.solidCardBackground)
                    }
                    .listStyle(.insetGrouped)
                    .scrollContentBackground(.hidden)
                }
            }
            .background(AppPalette.canvasBackground.ignoresSafeArea())
            .toolbarBackground(AppPalette.canvasBackground, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .navigationTitle("切换书源 · \(currentBook.title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") {
                        dismiss()
                    }
                }
            }
            .onDisappear { searchSession.cancel() }
            .alert(item: $pendingCandidate) { candidate in
                replacementAlert(for: candidate)
            }
            .onAppear {
                searchAlternatives()
            }
        }
        .tint(AppPalette.inkAccent)
    }
    
    private func replacedShelfBook(for candidate: Book) -> Book? {
        guard let shelf = storage.shelfBook(matching: currentBook),
              shelf.sourceUrl != candidate.sourceUrl || shelf.bookUrl != candidate.bookUrl else { return nil }
        return shelf
    }

    private func replacementAlert(for candidate: Book) -> Alert {
        let original = replacedShelfBook(for: candidate)
        var messages: [String] = []
        if SourceSearchPolicy.needsAuthorConfirmation(candidate, for: currentBook) {
            let author = candidate.author.isEmpty ? "未知" : candidate.author
            messages.append("《\(candidate.title)》的作者为「\(author)」。请核对是否为同一部作品。")
        }
        if let original {
            messages.append("从「\(original.sourceName)」切换到「\(candidate.sourceName)」会清理原书源的离线缓存，并尝试按章节名恢复进度。")
        }
        let confirm: Alert.Button = original == nil
            ? .default(Text("确认切换")) { select(candidate) }
            : .destructive(Text("确认换源")) { select(candidate) }
        return Alert(title: Text(original == nil ? "作者信息不完整" : "切换书源并替换缓存？"),
                     message: Text(messages.joined(separator: "\n")),
                     primaryButton: .cancel(Text("取消")), secondaryButton: confirm)
    }

    private func select(_ item: Book) {
        guard SourceSearchPolicy.isCandidate(item, for: currentBook) else { return }
        Haptics.medium()
        if storage.shelfBook(matching: currentBook) != nil {
            onSelectNewSource(storage.replaceBookSource(for: currentBook, with: item))
        } else {
            // Browsing variants of an unshelved search result must not write a reading position.
            onSelectNewSource(StorageManager.bookByReplacingSource(of: currentBook, with: item))
        }
        dismiss()
    }

    private func searchAlternatives() {
        let preloadedSourceURLs = Set(validPreloadedCandidates.map(\.sourceUrl))
        let ranked = SourceHealthTracker.shared.prioritized(storage.bookSources)
            .filter { ($0.enabled ?? true) && !preloadedSourceURLs.contains($0.bookSourceUrl) && SourceSearchPolicy.unsupportedReason($0) == nil }
        guard !ranked.isEmpty else { return }
        searchSession.start(keyword: currentBook.title, sources: ranked, matching: currentBook)
    }
}
