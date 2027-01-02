import SwiftUI
import UIKit

// MARK: - Native iOS System Dictionary Lookup Sheet (Zero Dependencies)
public struct SystemDictionarySheet: UIViewControllerRepresentable {
    public let term: String

    public init(term: String) {
        self.term = term
    }

    public func makeUIViewController(context: Context) -> UIReferenceLibraryViewController {
        UIReferenceLibraryViewController(term: term)
    }

    public func updateUIViewController(_ uiViewController: UIReferenceLibraryViewController, context: Context) {}
}

private struct ExportedNotesFile: Identifiable {
    let id = UUID()
    let url: URL
}

private struct NotesShareActivitySheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - Bookmarks & Annotations Sheet
@MainActor
public struct ReadingBookmarksAndNotesSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = ReadingNotesStore.shared

    let book: Book
    let onJump: (Int, Int) -> Void

    @State private var selectedTab = 0
    @State private var exportedFile: ExportedNotesFile? = nil
    @State private var pendingCleanupURL: URL? = nil
    @State private var exportNotice: String? = nil
    @State private var noticeTask: Task<Void, Never>? = nil

    public init(book: Book, onJump: @escaping (Int, Int) -> Void) {
        self.book = book
        self.onJump = onJump
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $selectedTab) {
                    Text("书签（\(store.bookmarks(for: book).count)）").tag(0)
                    Text("划线批注（\(store.highlights(for: book).count)）").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if selectedTab == 0 {
                    let list = store.bookmarks(for: book)
                    if list.isEmpty {
                        emptyState(icon: "bookmark", title: "暂无书签", subtitle: "阅读时点击右上角书签图标，或长按任意段落即可快速收藏位置。")
                    } else {
                        List {
                            ForEach(list) { bm in
                                Button {
                                    onJump(bm.chapterIndex, bm.paragraphIndex)
                                    dismiss()
                                } label: {
                                    VStack(alignment: .leading, spacing: 5) {
                                        HStack {
                                            Image(systemName: "bookmark.fill")
                                                .font(.caption)
                                                .foregroundColor(AppPalette.vermilion)
                                            Text(bm.chapterTitle)
                                                .font(.system(size: 14, weight: .bold, design: .serif))
                                                .foregroundColor(.primary)
                                                .lineLimit(1)
                                            Spacer()
                                            Text(bm.createdAt.formatted(date: .abbreviated, time: .shortened))
                                                .font(.caption2)
                                                .foregroundColor(.secondary)
                                        }
                                        Text(bm.excerpt)
                                            .font(.system(size: 12.5))
                                            .foregroundColor(.secondary)
                                            .lineLimit(2)
                                    }
                                    .padding(.vertical, 3)
                                }
                                .listRowBackground(AppPalette.solidCardBackground)
                            }
                            .onDelete { offsets in
                                let ids = offsets.compactMap { list.indices.contains($0) ? list[$0].id : nil }
                                for id in ids { store.deleteBookmark(id: id) }
                            }
                        }
                        .listStyle(.insetGrouped)
                        .scrollContentBackground(.hidden)
                    }
                } else {
                    let list = store.highlights(for: book)
                    if list.isEmpty {
                        emptyState(icon: "highlighter", title: "暂无划线与批注", subtitle: "在阅读页长按任意段落，即可添加鎏金/朱砂/青瓷高亮与随手批注。")
                    } else {
                        List {
                            ForEach(list) { item in
                                Button {
                                    onJump(item.chapterIndex, item.paragraphIndex)
                                    dismiss()
                                } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack(spacing: 6) {
                                            Circle()
                                                .fill(tintColor(item.tint))
                                                .frame(width: 8, height: 8)
                                            Text(item.chapterTitle)
                                                .font(.system(size: 13.5, weight: .bold, design: .serif))
                                                .foregroundColor(.primary)
                                                .lineLimit(1)
                                            Spacer()
                                            Text(item.tint.rawValue)
                                                .font(.caption2.weight(.semibold))
                                                .foregroundColor(tintColor(item.tint))
                                        }
                                        Text("“\(item.quote)”")
                                            .font(.system(size: 12.5))
                                            .foregroundColor(.primary.opacity(0.85))
                                            .lineLimit(3)
                                            .padding(.leading, 8)
                                            .overlay(alignment: .leading) {
                                                Rectangle()
                                                    .fill(tintColor(item.tint).opacity(0.65))
                                                    .frame(width: 2.5)
                                            }
                                        if !item.note.isEmpty {
                                            Text("批注：\(item.note)")
                                                .font(.system(size: 12, weight: .medium))
                                                .foregroundColor(AppPalette.inkAccent)
                                                .lineLimit(3)
                                        }
                                    }
                                    .padding(.vertical, 4)
                                }
                                .listRowBackground(AppPalette.solidCardBackground)
                            }
                            .onDelete { offsets in
                                let ids = offsets.compactMap { list.indices.contains($0) ? list[$0].id : nil }
                                for id in ids { store.deleteHighlight(id: id) }
                            }
                        }
                        .listStyle(.insetGrouped)
                        .scrollContentBackground(.hidden)
                    }
                }
            }
            .background(AppPalette.canvasBackground.ignoresSafeArea())
            .toolbarBackground(AppPalette.canvasBackground, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .navigationTitle("书签与批注")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    let bookBookmarks = store.bookmarks(for: book)
                    let bookHighlights = store.highlights(for: book)
                    if !bookBookmarks.isEmpty || !bookHighlights.isEmpty {
                        Menu {
                            Button {
                                exportNotes(asMarkdown: true, bookmarks: bookBookmarks, highlights: bookHighlights)
                            } label: {
                                Label("导出 Markdown (.md)", systemImage: "doc.richtext")
                            }
                            Button {
                                exportNotes(asMarkdown: false, bookmarks: bookBookmarks, highlights: bookHighlights)
                            } label: {
                                Label("导出纯文本 (.txt)", systemImage: "doc.plaintext")
                            }
                            Divider()
                            Button {
                                let md = ReadingNotesStore.exportMarkdown(
                                    bookTitle: book.title,
                                    author: book.author,
                                    bookmarks: bookBookmarks,
                                    highlights: bookHighlights
                                )
                                UIPasteboard.general.string = md
                                Haptics.light()
                                showNotice("已复制全部笔记到剪贴板")
                            } label: {
                                Label("复制 Markdown 文本", systemImage: "doc.on.doc")
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "square.and.arrow.up")
                                Text("导出")
                            }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(AppPalette.inkAccent)
                        }
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") { dismiss() }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(AppPalette.inkAccent)
                }
            }
            .overlay(alignment: .bottom) {
                if let notice = exportNotice {
                    Text(notice)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(AppPalette.solidAccentFill))
                        .padding(.bottom, 16)
                }
            }
            .sheet(item: $exportedFile, onDismiss: {
                if let url = pendingCleanupURL {
                    try? FileManager.default.removeItem(at: url)
                    pendingCleanupURL = nil
                }
            }) { item in
                NotesShareActivitySheet(url: item.url)
            }
            .onDisappear {
                noticeTask?.cancel()
                noticeTask = nil
                if let url = pendingCleanupURL {
                    try? FileManager.default.removeItem(at: url)
                    pendingCleanupURL = nil
                }
            }
        }
    }

    private func exportNotes(asMarkdown: Bool, bookmarks: [ReadingBookmark], highlights: [ReadingHighlight]) {
        let content = asMarkdown
            ? ReadingNotesStore.exportMarkdown(bookTitle: book.title, author: book.author, bookmarks: bookmarks, highlights: highlights)
            : ReadingNotesStore.exportPlainText(bookTitle: book.title, author: book.author, bookmarks: bookmarks, highlights: highlights)
        do {
            let url = try ReadingNotesStore.writeExportFile(
                content: content,
                suggestedFileName: book.title,
                fileExtension: asMarkdown ? "md" : "txt"
            )
            if let previous = pendingCleanupURL {
                try? FileManager.default.removeItem(at: previous)
            }
            pendingCleanupURL = url
            exportedFile = ExportedNotesFile(url: url)
        } catch {
            showNotice("导出失败：\(error.localizedDescription)")
        }
    }

    private func showNotice(_ message: String) {
        exportNotice = message
        noticeTask?.cancel()
        noticeTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            exportNotice = nil
        }
    }

    private func tintColor(_ tint: HighlightTint) -> Color {
        switch tint {
        case .amber: return AppPalette.gildedAmber
        case .vermilion: return AppPalette.vermilion
        case .celadon: return AppPalette.celadon
        }
    }

    private func emptyState(icon: String, title: String, subtitle: String) -> some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: icon)
                .font(.system(size: 38))
                .foregroundColor(AppPalette.inkAccent.opacity(0.5))
            Text(title)
                .font(.system(size: 15, weight: .bold, design: .serif))
            Text(subtitle)
                .font(.system(size: 12.5))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)
            Spacer()
        }
    }
}

// MARK: - Library-Wide Bookmarks & Highlights Overview Sheet (Accessible from Settings "我的书房")
@MainActor
public struct GlobalReadingNotesSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = ReadingNotesStore.shared
    @ObservedObject private var storage = StorageManager.shared

    @State private var filterTab = 0 // 0: All, 1: Highlights, 2: Bookmarks
    @State private var searchText = ""
    @State private var exportedFile: ExportedNotesFile? = nil
    @State private var pendingCleanupURL: URL? = nil
    @State private var toastMessage: String? = nil
    @State private var toastTask: Task<Void, Never>? = nil

    public init() {}

    private var filteredGroups: [ReadingNotesStore.BookNotesGroup] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.groupedNotes(bookshelf: storage.bookshelf).compactMap { group in
            let bms: [ReadingBookmark]
            let hls: [ReadingHighlight]
            if query.isEmpty {
                bms = (filterTab == 1) ? [] : group.bookmarks
                hls = (filterTab == 2) ? [] : group.highlights
            } else {
                let titleMatch = group.title.localizedCaseInsensitiveContains(query)
                    || group.author.localizedCaseInsensitiveContains(query)
                bms = (filterTab == 1) ? [] : group.bookmarks.filter {
                    titleMatch
                        || $0.chapterTitle.localizedCaseInsensitiveContains(query)
                        || $0.excerpt.localizedCaseInsensitiveContains(query)
                }
                hls = (filterTab == 2) ? [] : group.highlights.filter {
                    titleMatch
                        || $0.chapterTitle.localizedCaseInsensitiveContains(query)
                        || $0.quote.localizedCaseInsensitiveContains(query)
                        || $0.note.localizedCaseInsensitiveContains(query)
                }
            }
            guard !bms.isEmpty || !hls.isEmpty else { return nil }
            let latest = max(bms.first?.createdAt ?? .distantPast, hls.first?.createdAt ?? .distantPast)
            return ReadingNotesStore.BookNotesGroup(
                id: group.id,
                title: group.title,
                author: group.author,
                isLocal: group.isLocal,
                bookmarks: bms,
                highlights: hls,
                latestDate: latest
            )
        }
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundColor(AppPalette.inkAccent)
                            .font(.system(size: 14, weight: .semibold))
                        TextField("搜索书名、摘录、批注或章节…", text: $searchText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 14))
                        if !searchText.isEmpty {
                            Button {
                                searchText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(.secondary)
                            }
                            .accessibilityLabel("清空搜索")
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(AppPalette.solidCardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .stroke(AppPalette.solidCardBorder, lineWidth: 1)
                    )

                    Picker("", selection: $filterTab) {
                        Text("全部（\(store.totalNotesCount)）").tag(0)
                        Text("批注（\(store.highlights.count)）").tag(1)
                        Text("书签（\(store.bookmarks.count)）").tag(2)
                    }
                    .pickerStyle(.segmented)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if filteredGroups.isEmpty {
                    VStack(spacing: 10) {
                        Spacer()
                        Image(systemName: store.totalNotesCount == 0 ? "books.vertical" : "magnifyingglass")
                            .font(.system(size: 36))
                            .foregroundColor(AppPalette.inkAccent.opacity(0.45))
                        Text(store.totalNotesCount == 0 ? "书房暂无书签与批注" : "未找到匹配的笔记")
                            .font(.system(size: 15, weight: .bold, design: .serif))
                        Text(store.totalNotesCount == 0
                             ? "在阅读正文时点击右上角书签或长按任意段落即可摘录批注，并支持随时导出归档。"
                             : "换个关键词试试看。")
                            .font(.system(size: 12.5))
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 36)
                        Spacer()
                    }
                } else {
                    List {
                        ForEach(filteredGroups) { group in
                            Section {
                                ForEach(group.highlights) { item in
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack(spacing: 6) {
                                            Circle()
                                                .fill(globalTintColor(item.tint))
                                                .frame(width: 8, height: 8)
                                            Text(item.chapterTitle)
                                                .font(.system(size: 13, weight: .bold, design: .serif))
                                                .foregroundColor(.primary)
                                                .lineLimit(1)
                                            Spacer()
                                            Text(item.createdAt.formatted(date: .abbreviated, time: .shortened))
                                                .font(.caption2)
                                                .foregroundColor(.secondary)
                                        }
                                        Text("“\(item.quote)”")
                                            .font(.system(size: 12.5))
                                            .foregroundColor(.primary.opacity(0.88))
                                            .padding(.leading, 8)
                                            .overlay(alignment: .leading) {
                                                Rectangle()
                                                    .fill(globalTintColor(item.tint).opacity(0.65))
                                                    .frame(width: 2.5)
                                            }
                                        if !item.note.isEmpty {
                                            Text("批注：\(item.note)")
                                                .font(.system(size: 12, weight: .medium))
                                                .foregroundColor(AppPalette.inkAccent)
                                        }
                                    }
                                    .padding(.vertical, 4)
                                    .contextMenu {
                                        Button {
                                            UIPasteboard.general.string = item.note.isEmpty ? item.quote : "\(item.quote)\n批注：\(item.note)"
                                            Haptics.light()
                                            showToast("已复制摘录")
                                        } label: {
                                            Label("复制摘录", systemImage: "doc.on.doc")
                                        }
                                        Button(role: .destructive) {
                                            store.deleteHighlight(id: item.id)
                                        } label: {
                                            Label("删除批注", systemImage: "trash")
                                        }
                                    }
                                    .listRowBackground(AppPalette.solidCardBackground)
                                }
                                .onDelete { offsets in
                                    let ids = offsets.compactMap { group.highlights.indices.contains($0) ? group.highlights[$0].id : nil }
                                    for id in ids { store.deleteHighlight(id: id) }
                                }

                                ForEach(group.bookmarks) { bm in
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack {
                                            Image(systemName: "bookmark.fill")
                                                .font(.caption)
                                                .foregroundColor(AppPalette.vermilion)
                                            Text(bm.chapterTitle)
                                                .font(.system(size: 13, weight: .bold, design: .serif))
                                                .lineLimit(1)
                                            Spacer()
                                            Text(bm.createdAt.formatted(date: .abbreviated, time: .shortened))
                                                .font(.caption2)
                                                .foregroundColor(.secondary)
                                        }
                                        Text(bm.excerpt)
                                            .font(.system(size: 12))
                                            .foregroundColor(.secondary)
                                            .lineLimit(2)
                                    }
                                    .padding(.vertical, 3)
                                    .contextMenu {
                                        Button {
                                            UIPasteboard.general.string = bm.excerpt
                                            Haptics.light()
                                            showToast("已复制书签摘录")
                                        } label: {
                                            Label("复制摘录", systemImage: "doc.on.doc")
                                        }
                                        Button(role: .destructive) {
                                            store.deleteBookmark(id: bm.id)
                                        } label: {
                                            Label("删除书签", systemImage: "trash")
                                        }
                                    }
                                    .listRowBackground(AppPalette.solidCardBackground)
                                }
                                .onDelete { offsets in
                                    let ids = offsets.compactMap { group.bookmarks.indices.contains($0) ? group.bookmarks[$0].id : nil }
                                    for id in ids { store.deleteBookmark(id: id) }
                                }
                            } header: {
                                HStack(spacing: 6) {
                                    Text("《\(group.title)》")
                                        .font(.system(size: 13, weight: .bold, design: .serif))
                                        .foregroundColor(AppPalette.primaryInk)
                                    if !group.author.isEmpty {
                                        Text(group.author)
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    Text("\(group.totalCount) 条")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundColor(.secondary)
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                    .scrollContentBackground(.hidden)
                }
            }
            .background(AppPalette.canvasBackground.ignoresSafeArea())
            .toolbarBackground(AppPalette.canvasBackground, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .navigationTitle("全部书签与批注")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if store.totalNotesCount > 0 {
                        Menu {
                            Button {
                                exportAll(asMarkdown: true)
                            } label: {
                                Label("导出全部为 Markdown (.md)", systemImage: "doc.richtext")
                            }
                            Button {
                                exportAll(asMarkdown: false)
                            } label: {
                                Label("导出全部为纯文本 (.txt)", systemImage: "doc.plaintext")
                            }
                            Divider()
                            Button {
                                UIPasteboard.general.string = store.exportAllMarkdown(bookshelf: storage.bookshelf)
                                Haptics.light()
                                showToast("已复制全部笔记到剪贴板")
                            } label: {
                                Label("复制全部 Markdown", systemImage: "doc.on.doc")
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "square.and.arrow.up")
                                Text("导出")
                            }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(AppPalette.inkAccent)
                        }
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(AppPalette.inkAccent)
                }
            }
            .overlay(alignment: .bottom) {
                if let toast = toastMessage {
                    Text(toast)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(AppPalette.solidAccentFill))
                        .padding(.bottom, 16)
                }
            }
            .sheet(item: $exportedFile, onDismiss: {
                if let url = pendingCleanupURL {
                    try? FileManager.default.removeItem(at: url)
                    pendingCleanupURL = nil
                }
            }) { item in
                NotesShareActivitySheet(url: item.url)
            }
            .onDisappear {
                toastTask?.cancel()
                toastTask = nil
                if let url = pendingCleanupURL {
                    try? FileManager.default.removeItem(at: url)
                    pendingCleanupURL = nil
                }
            }
        }
    }

    private func exportAll(asMarkdown: Bool) {
        let content = asMarkdown
            ? store.exportAllMarkdown(bookshelf: storage.bookshelf)
            : store.exportAllPlainText(bookshelf: storage.bookshelf)
        do {
            let url = try ReadingNotesStore.writeExportFile(
                content: content,
                suggestedFileName: "全部藏书笔记",
                fileExtension: asMarkdown ? "md" : "txt"
            )
            if let previous = pendingCleanupURL {
                try? FileManager.default.removeItem(at: previous)
            }
            pendingCleanupURL = url
            exportedFile = ExportedNotesFile(url: url)
        } catch {
            showToast("导出失败：\(error.localizedDescription)")
        }
    }

    private func showToast(_ text: String) {
        toastMessage = text
        toastTask?.cancel()
        toastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            toastMessage = nil
        }
    }

    private func globalTintColor(_ tint: HighlightTint) -> Color {
        switch tint {
        case .amber: return AppPalette.gildedAmber
        case .vermilion: return AppPalette.vermilion
        case .celadon: return AppPalette.celadon
        }
    }
}

// MARK: - In-Book Keyword Search Sheet
@MainActor
public struct InBookSearchSheet: View {
    @Environment(\.dismiss) private var dismiss

    let book: Book
    let chapters: [Chapter]
    let onJump: (Int, Int) -> Void

    @State private var query = ""
    @State private var submittedQuery = ""
    @State private var hits: [InBookSearchHit] = []
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var searchTask: Task<Void, Never>? = nil

    public init(book: Book, chapters: [Chapter], onJump: @escaping (Int, Int) -> Void) {
        self.book = book
        self.chapters = chapters
        self.onJump = onJump
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundColor(AppPalette.inkAccent)
                        TextField("在已缓存/本地章节中检索人物、伏笔或词句...", text: $query)
                            .textFieldStyle(.plain)
                            .submitLabel(.search)
                            .onSubmit { runSearch() }
                        if !query.isEmpty {
                            Button {
                                searchTask?.cancel()
                                searchTask = nil
                                isSearching = false
                                query = ""
                                submittedQuery = ""
                                hits = []
                                hasSearched = false
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(.secondary)
                            }
                            .accessibilityLabel("清空搜索")
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(AppPalette.solidCardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .stroke(AppPalette.solidCardBorder, lineWidth: 1)
                    )

                    Button {
                        runSearch()
                    } label: {
                        Text("检索")
                            .lineLimit(1)
                    }
                    .buttonStyle(YunJuanPillButtonStyle(.primary, horizontalPadding: 16))
                    .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSearching)
                }
                .padding(14)

                if isSearching {
                    VStack(spacing: 10) {
                        Spacer()
                        ProgressView().tint(AppPalette.inkAccent)
                        Text("正在检索本地及已缓存章节...")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Spacer()
                    }
                } else if hasSearched && hits.isEmpty {
                    VStack(spacing: 10) {
                        Spacer()
                        Image(systemName: "doc.text.magnifyingglass")
                            .font(.system(size: 36))
                            .foregroundColor(AppPalette.inkAccent.opacity(0.5))
                        Text("未在已缓存章节中找到「\(submittedQuery)」")
                            .font(.system(size: 14, weight: .semibold, design: .serif))
                        Text("提示：可先在书籍详情页离线缓存更多章节以扩大全文检索范围。")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                        Spacer()
                    }
                } else {
                    List(hits) { hit in
                        Button {
                            onJump(hit.chapterIndex, hit.paragraphIndex)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(hit.chapterTitle)
                                        .font(.system(size: 13.5, weight: .bold, design: .serif))
                                        .foregroundColor(AppPalette.inkAccent)
                                        .lineLimit(1)
                                    Spacer()
                                    Text("第 \(hit.paragraphIndex + 1) 段")
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                                Text(hit.snippet)
                                    .font(.system(size: 12.5))
                                    .foregroundColor(.primary)
                                    .lineLimit(3)
                            }
                            .padding(.vertical, 3)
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
            .navigationTitle("书内全文搜索")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") {
                        searchTask?.cancel()
                        dismiss()
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(AppPalette.inkAccent)
                }
            }
            .onDisappear { searchTask?.cancel() }
        }
    }

    private func runSearch() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        searchTask?.cancel()
        submittedQuery = q
        isSearching = true
        hasSearched = true
        searchTask = Task {
            let result = await ReadingNotesStore.searchInBook(book: book, chapters: chapters, query: q)
            guard !Task.isCancelled else { return }
            self.hits = result
            self.isSearching = false
        }
    }
}

// MARK: - Paragraph Action & Annotation Sheet (Long-Press Any Paragraph in Reader)
@MainActor
public struct ParagraphAnnotationSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = ReadingNotesStore.shared

    let book: Book
    let chapterIndex: Int
    let chapterTitle: String
    let paragraphIndex: Int
    let paragraphText: String
    let onSpeakFromHere: () -> Void

    @State private var noteText = ""
    @State private var selectedTint: HighlightTint = .amber
    @State private var dictionaryTerm = ""
    @State private var showDictionary = false
    @State private var copiedFeedback = false
    @State private var copyFeedbackTask: Task<Void, Never>? = nil

    public init(
        book: Book,
        chapterIndex: Int,
        chapterTitle: String,
        paragraphIndex: Int,
        paragraphText: String,
        onSpeakFromHere: @escaping () -> Void
    ) {
        self.book = book
        self.chapterIndex = chapterIndex
        self.chapterTitle = chapterTitle
        self.paragraphIndex = paragraphIndex
        self.paragraphText = paragraphText
        self.onSpeakFromHere = onSpeakFromHere
    }

    private var cleanQuote: String {
        paragraphText.replacingOccurrences(of: "　", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section("选中段落") {
                    Text(cleanQuote)
                        .font(.system(size: 14, design: .serif))
                        .lineSpacing(4)
                        .lineLimit(5)
                }
                .listRowBackground(AppPalette.solidCardBackground)

                Section("快捷操作") {
                    HStack(spacing: 8) {
                        quickActionPill(icon: "headphones", title: "从此听书", color: AppPalette.vermilion) {
                            dismiss()
                            onSpeakFromHere()
                        }
                        quickActionPill(
                            icon: store.isBookmarked(book: book, chapterIndex: chapterIndex, paragraphIndex: paragraphIndex) ? "bookmark.fill" : "bookmark",
                            title: store.isBookmarked(book: book, chapterIndex: chapterIndex, paragraphIndex: paragraphIndex) ? "已签" : "加书签",
                            color: AppPalette.inkAccent
                        ) {
                            _ = store.toggleBookmark(
                                book: book,
                                chapterIndex: chapterIndex,
                                chapterTitle: chapterTitle,
                                paragraphIndex: paragraphIndex,
                                excerpt: cleanQuote
                            )
                        }
                        quickActionPill(icon: copiedFeedback ? "checkmark" : "doc.on.doc", title: copiedFeedback ? "已复制" : "复制", color: AppPalette.celadon) {
                            UIPasteboard.general.string = cleanQuote
                            copiedFeedback = true
                            copyFeedbackTask?.cancel()
                            copyFeedbackTask = Task { @MainActor in
                                try? await Task.sleep(nanoseconds: 1_500_000_000)
                                guard !Task.isCancelled else { return }
                                copiedFeedback = false
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .listRowBackground(AppPalette.solidCardBackground)

                Section("系统词典查字词（离线原生）") {
                    HStack(spacing: 8) {
                        TextField("输入段落中的生僻词或成语...", text: $dictionaryTerm)
                        Button("查词") {
                            let target = dictionaryTerm.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !target.isEmpty else { return }
                            showDictionary = true
                        }
                        .buttonStyle(.borderless)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(AppPalette.inkAccent)
                        .disabled(dictionaryTerm.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .listRowBackground(AppPalette.solidCardBackground)

                Section("高亮颜色与读书批注") {
                    HStack(spacing: 10) {
                        ForEach(HighlightTint.allCases, id: \.self) { tint in
                            let active = (selectedTint == tint)
                            Button {
                                selectedTint = tint
                            } label: {
                                Text(tint.rawValue)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 7)
                                    .background(active ? tintColor(tint).opacity(0.22) : AppPalette.subtleSurface)
                                    .foregroundColor(active ? tintColor(tint) : .secondary)
                                    .clipShape(Capsule())
                                    .overlay(
                                        Capsule()
                                            .stroke(active ? tintColor(tint) : Color.clear, lineWidth: 1.2)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    TextField("写下你的随手批注或感悟（可选）...", text: $noteText, axis: .vertical)
                        .lineLimit(2...5)

                    HStack {
                        Button("保存高亮与批注") {
                            store.saveHighlight(
                                book: book,
                                chapterIndex: chapterIndex,
                                chapterTitle: chapterTitle,
                                paragraphIndex: paragraphIndex,
                                quote: cleanQuote,
                                note: noteText,
                                tint: selectedTint
                            )
                            dismiss()
                        }
                        .buttonStyle(.borderless)
                        .fontWeight(.semibold)
                        .foregroundColor(AppPalette.inkAccent)

                        Spacer()

                        if let existing = store.highlight(for: book, chapterIndex: chapterIndex, paragraphIndex: paragraphIndex) {
                            Button("移除高亮", role: .destructive) {
                                store.deleteHighlight(id: existing.id)
                                dismiss()
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
                .listRowBackground(AppPalette.solidCardBackground)
            }
            .scrollContentBackground(.hidden)
            .background(AppPalette.canvasBackground.ignoresSafeArea())
            .toolbarBackground(AppPalette.canvasBackground, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .navigationTitle("段落批注与工具")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") { dismiss() }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(AppPalette.inkAccent)
                }
            }
            .onAppear {
                if let existing = store.highlight(for: book, chapterIndex: chapterIndex, paragraphIndex: paragraphIndex) {
                    noteText = existing.note
                    selectedTint = existing.tint
                }
                // Pre-fill first 2–4 Chinese characters (stripped of leading/trailing punctuation/quotes)
                if dictionaryTerm.isEmpty {
                    let punctuation = CharacterSet(charactersIn: "「」『』“”‘’《》【】（）()[]，。！？、；：…—,.!?;:\"' \t\r\n")
                    let stripped = cleanQuote.trimmingCharacters(in: punctuation)
                    dictionaryTerm = String((stripped.isEmpty ? cleanQuote : stripped).prefix(4))
                }
            }
            .onDisappear {
                copyFeedbackTask?.cancel()
                copyFeedbackTask = nil
            }
            .sheet(isPresented: $showDictionary) {
                SystemDictionarySheet(term: dictionaryTerm.trimmingCharacters(in: .whitespacesAndNewlines))
                    .statusBar(hidden: true)
            }
        }
        .tint(AppPalette.inkAccent)
    }

    private func tintColor(_ tint: HighlightTint) -> Color {
        switch tint {
        case .amber: return AppPalette.gildedAmber
        case .vermilion: return AppPalette.vermilion
        case .celadon: return AppPalette.celadon
        }
    }

    private func quickActionPill(icon: String, title: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(color.opacity(0.13))
            .foregroundColor(color)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Single BookSource Inspector, Quick Editor & Live Tester
@MainActor
public struct SourceDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var storage = StorageManager.shared

    let sourceURL: String

    @State private var name = ""
    @State private var group = ""
    @State private var searchUrl = ""
    @State private var enabled = true
    @State private var testKeyword = "剑来"
    @State private var isTesting = false
    @State private var testSummary = ""
    @State private var testTask: Task<Void, Never>? = nil

    public init(sourceURL: String) {
        self.sourceURL = sourceURL
    }

    private var liveSource: BookSource? {
        storage.bookSources.first(where: { $0.bookSourceUrl == sourceURL })
    }

    public var body: some View {
        NavigationStack {
            Form {
                if let src = liveSource {
                    Section("基础信息") {
                        TextField("书源名称", text: $name)
                        TextField("分组标签", text: $group)
                        Text(src.bookSourceUrl)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(.secondary)
                        Toggle("启用此书源", isOn: $enabled)
                            .tint(AppPalette.inkAccent)
                    }
                    .listRowBackground(AppPalette.solidCardBackground)

                    Section("规则概览") {
                        TextField("搜索地址模板 (searchUrl)", text: $searchUrl, axis: .vertical)
                            .font(.system(size: 12, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                        LabeledContent("搜索列表规则") {
                            Text(src.ruleSearch?.bookList ?? "未配置")
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundColor(.secondary)
                                .lineLimit(2)
                        }
                        LabeledContent("正文规则") {
                            Text(src.ruleContent?.content ?? "自动探测")
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundColor(.secondary)
                                .lineLimit(2)
                        }
                        if let reason = SourceSearchPolicy.unsupportedReason(src) {
                            Text("兼容性提示：\(reason)")
                                .font(.caption)
                                .foregroundColor(AppPalette.vermilion)
                        } else {
                            let isJSON = (src.ruleSearch?.bookList).map(LegadoJSONPath.isJSONRule) ?? false
                            Text(isJSON ? "引擎支持：原生 JSONPath API 极速解析" : "引擎支持：HTML/CSS 规则完备")
                                .font(.caption)
                                .foregroundColor(AppPalette.celadon)
                        }
                    }
                    .listRowBackground(AppPalette.solidCardBackground)

                    Section("单源实网诊断") {
                        HStack(spacing: 8) {
                            TextField("测试书名", text: $testKeyword)
                            Button {
                                runSingleTest(src)
                            } label: {
                                if isTesting {
                                    ProgressView().scaleEffect(0.8)
                                } else {
                                    Text("立即测搜")
                                        .fontWeight(.semibold)
                                        .foregroundColor(AppPalette.inkAccent)
                                }
                            }
                            .buttonStyle(.borderless)
                            .disabled(isTesting || testKeyword.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                        if !testSummary.isEmpty {
                            Text(testSummary)
                                .font(.caption)
                                .foregroundColor(testSummary.hasPrefix("成功") ? AppPalette.celadon : AppPalette.vermilion)
                        }
                    }
                    .listRowBackground(AppPalette.solidCardBackground)
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppPalette.canvasBackground.ignoresSafeArea())
            .toolbarBackground(AppPalette.canvasBackground, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .navigationTitle("书源规则详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") {
                        testTask?.cancel()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("保存") {
                        saveChanges()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .foregroundColor(AppPalette.inkAccent)
                }
            }
            .onAppear {
                if let src = liveSource {
                    name = src.bookSourceName
                    group = src.bookSourceGroup ?? ""
                    searchUrl = src.searchUrl ?? ""
                    enabled = src.enabled ?? true
                }
            }
            .onDisappear { testTask?.cancel() }
        }
    }

    private func saveChanges() {
        guard let idx = storage.bookSources.firstIndex(where: { $0.bookSourceUrl == sourceURL }) else { return }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanName.isEmpty { storage.bookSources[idx].bookSourceName = cleanName }
        storage.bookSources[idx].bookSourceGroup = group.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextSearchUrl = searchUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if (storage.bookSources[idx].searchUrl ?? "") != nextSearchUrl {
            storage.bookSources[idx].searchUrl = nextSearchUrl
            storage.bookSources[idx].respondTime = nil
        }
        storage.bookSources[idx].enabled = enabled
        storage.saveBookSources()
    }

    private func runSingleTest(_ source: BookSource) {
        var candidate = source
        candidate.searchUrl = searchUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        let kw = testKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        isTesting = true
        testSummary = ""
        testTask?.cancel()
        testTask = Task {
            let started = Date()
            do {
                let books = try await SourceSearchService.search(source: candidate, keyword: kw)
                try Task.checkCancellation()
                let ms = max(1, Int(Date().timeIntervalSince(started) * 1000))
                if books.isEmpty {
                    self.testSummary = "已联通（\(ms)ms），但未返回《\(kw)》的匹配结果。"
                } else {
                    SourceHealthTracker.shared.recordSuccess(sourceURL: source.bookSourceUrl, latencyMs: ms)
                    self.testSummary = "成功（\(ms)ms）：解析到 \(books.count) 本结果，首条为《\(books[0].title)》（\(books[0].author)）。"
                }
            } catch is CancellationError {
                // ignore
            } catch let urlErr as URLError where urlErr.code == .cancelled {
                // ignore
            } catch {
                SourceHealthTracker.shared.recordFailure(sourceURL: source.bookSourceUrl)
                self.testSummary = "失败：\(error.localizedDescription)"
            }
            self.isTesting = false
        }
    }
}
