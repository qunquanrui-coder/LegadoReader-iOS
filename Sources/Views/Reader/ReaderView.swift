import SwiftUI
import UIKit
import NaturalLanguage

public enum ChapterCacheScope {
    case nextCount(Int)
    case allRemaining
    case entireBook
}

/// Mutable reference box used to throttle progress writes without triggering SwiftUI re-renders
final class ProgressSaveThrottle {
    var lastSave: Date = .distantPast
    var pending: DispatchWorkItem?
}

private struct AnnotatedParagraphTarget: Identifiable {
    let id = UUID()
    let index: Int
    let text: String
}

private struct QuickDictionaryTarget: Identifiable {
    let id = UUID()
    let term: String
}

@MainActor
public struct ReaderView: View {
    @Environment(\.dismiss) var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var storage = StorageManager.shared
    @ObservedObject var speech = SpeechSynthesizerManager.shared
    @ObservedObject private var notesStore = ReadingNotesStore.shared

    @State var book: Book
    @State private var chapters: [Chapter] = []
    @State private var currentChapterIndex: Int
    @State private var currentParagraphIndex: Int
    @State private var currentCharacterOffset: Int = 0
    @State private var currentPageIndex: Int = 0
    @State private var currentSpreadIndex: Int = 0
    @State private var chapterTurnBackward: Bool?
    @State private var showDuoSidebarTOC: Bool = false
    @State private var currentContent: String = ""
    @State private var isLoading = true
    @State private var loadingStatusMessage: String? = nil
    @State private var errorMessage: String?
    @State private var showHUD = false
    @State private var showMorePopoverMenu = false
    @State private var moreMenuExpandedCache = false
    @State private var moreMenuExpandedAutoRead = false
    @State private var showTTSBar = false
    @State private var showChapterList = false
    @State private var showSettings = false
    @State private var showChangeSource = false
    @State private var showBookmarksAndNotes = false
    @State private var showInBookSearch = false
    @State private var showTTSIntelligence = false
    private enum PendingSheetAfterFullScreenTTS {
        case ttsIntelligence
        case chapterList
    }

    @State private var showFullScreenTTS = false
    @State private var pendingSheetAfterFullScreenTTS: PendingSheetAfterFullScreenTTS? = nil
    @State private var annotatingParagraph: AnnotatedParagraphTarget? = nil
    @State private var quickActionParagraph: AnnotatedParagraphTarget? = nil
    @State private var quickDictionaryTarget: QuickDictionaryTarget? = nil
    @State private var suppressPageTapUntil: TimeInterval = 0
    @State private var pagerTapCancelToken: Int = 0

    // Hands-free Auto-Read & Reading Stats State
    @State private var isAutoReading = false
    @State private var autoReadIntervalSeconds: Double = 6.0
    @State private var autoReadTask: Task<Void, Never>? = nil
    @State private var autoScrollTargetParagraph: Int? = nil
    @State private var readingStatsTask: Task<Void, Never>? = nil

    private var isLocalBook: Bool {
        LocalBookStorage.isLocalBook(book)
    }

    // Batch / Full-Book Caching State
    @State private var cacheProgressText: String? = nil
    @State private var isCachingChapters = false
    @State private var activeCacheTask: Task<Void, Never>? = nil
    @State private var chapterLoadTask: Task<Void, Never>?
    @State private var loadTokens = LoadTokenSet()
    @State private var prefetchTask: Task<Void, Never>?
    @State private var tocLoadTask: Task<Void, Never>?
    @State private var tocRefreshTask: Task<Void, Never>?
    // TTS hand-off state: chapter/book switches stop the old audio before the new chapter
    // becomes current, then resume on the new text (keeping the previous pause state).
    @State private var pendingTTSCarryOver = false
    @State private var pendingTTSPaused = false
    @State private var pendingTTSSession: Int = 0
    @State private var pendingListenStart = false
    /// Content URL of the chapter currently held in `formattedParagraphs`. While a new chapter
    /// is still loading this stays on the previous chapter, so 听书 must not start on it.
    @State private var loadedContentChapterURL: String?
    /// Whether the current chapter list was fetched completely (drives "全本缓存完成" wording).
    @State private var isTocComplete: Bool = true

    // Intra-Chapter Paragraph Restoration State
    @State private var targetRestoreParagraph: Int? = nil
    @State private var isRestoringPosition: Bool = false
    @State private var visibleParagraphIndices: Set<Int> = []
    @State private var restoreToastMessage: String? = nil
    @State private var shouldAutoStartListenOnOpen: Bool

    public init(book: Book, startListeningImmediately: Bool = false) {
        let saved = StorageManager.shared.getSavedReadingPosition(for: book)
        let isLocal = LocalBookStorage.isLocalBook(book)
        var initialBook = StorageManager.shared.bookshelf.first(where: { $0.id == book.id })
            ?? StorageManager.shared.bookshelf.first(where: {
                $0.title == book.title && $0.author == book.author && LocalBookStorage.isLocalBook($0) == isLocal
            })
            ?? book
        initialBook.currentChapterIndex = saved.chapterIndex
        initialBook.currentParagraphIndex = saved.paragraphIndex
        initialBook.currentCharacterOffset = saved.characterOffset
        _book = State(initialValue: initialBook)
        _currentChapterIndex = State(initialValue: saved.chapterIndex)
        _currentParagraphIndex = State(initialValue: saved.paragraphIndex)
        _currentCharacterOffset = State(initialValue: saved.characterOffset)
        _targetRestoreParagraph = State(initialValue: saved.paragraphIndex > 0 || saved.characterOffset > 0 ? saved.paragraphIndex : nil)
        _isRestoringPosition = State(initialValue: saved.paragraphIndex > 0 || saved.characterOffset > 0)
        _shouldAutoStartListenOnOpen = State(initialValue: startListeningImmediately)
    }

    private var currentChapter: Chapter? {
        guard currentChapterIndex >= 0 && currentChapterIndex < chapters.count else { return nil }
        return chapters[currentChapterIndex]
    }

    /// Cached paragraphs of the current chapter — rebuilt only when content or purify/convert config changes,
    /// instead of re-running regex splitting & Chinese conversion on every SwiftUI render.
    @State private var formattedParagraphs: [String] = []
    @State private var paragraphCache = ReaderParagraphCache()
    @State private var reflowQueue = ReaderReflowQueue()
    @State private var cacheRunID = UUID()
    @State private var bookWriteToken: BookWriteToken?
    /// Cached screen-sized pages for horizontal / Duo modes — rebuilt only when paragraphs, viewport, or font config changes.
    @State private var readerPages: [ReaderPage] = []
    private var paginatedPages: [[PaginatedParagraph]] { readerPages.map { $0.items } }
    @State private var readingAreaSize: CGSize = .zero
    @State private var latestViewportSize: CGSize = .zero
    @State private var pendingReflowSize: CGSize? = nil
    @State private var scrubbingChapterIndex: Double? = nil
    @State private var speechAttachmentToken: UUID? = nil
    @State private var readingLayout: ReaderPresentation = .scroll
    @State private var readingLayoutReady = false
    @State private var layoutRestoration = ReaderLayoutRestoration()
    @State private var chapterLanding = ReaderChapterLanding()
    @State private var lastFormattingConfig: ReaderConfig?
    /// Actual measured page viewport size from GeometryReader (single page width & height)
    @State private var pageViewportSize: CGSize = .zero
    /// Asymmetric trailing safe-area inset detected on iPhone Duo outer cover screen.
    @State private var measuredCoverTrailingInset: CGFloat = 0
    /// Reference holder for progress-save throttling (mutating it never triggers a re-render).
    @State private var progressSaver = ProgressSaveThrottle()

    private func updateCoverTrailingInset(from safeGeo: GeometryProxy) {
        let fullSize = CGSize(
            width: safeGeo.size.width + safeGeo.safeAreaInsets.leading + safeGeo.safeAreaInsets.trailing,
            height: safeGeo.size.height + safeGeo.safeAreaInsets.top + safeGeo.safeAreaInsets.bottom
        )
        let detected = ReaderLayoutPolicy.outerCoverAsymmetricTrailingInset(
            windowSize: fullSize,
            leadingInset: safeGeo.safeAreaInsets.leading,
            trailingInset: safeGeo.safeAreaInsets.trailing
        )
        if abs(detected - measuredCoverTrailingInset) > 0.5 {
            measuredCoverTrailingInset = detected
        }
    }

    private var activeViewportSize: CGSize {
        latestViewportSize.width > 0 && latestViewportSize.height > 0 ? latestViewportSize : readingAreaSize
    }

    private func applyChapterContent(_ text: String) {
        currentContent = text
        let viewport = activeViewportSize
        if viewport.width > 0 && viewport.height > 0 {
            // New content can require a different fallback even when the window hasn't resized.
            updateReaderViewport(viewport, force: true)
        } else {
            formattedParagraphs = paragraphCache.paragraphs(from: currentContent, config: storage.readerConfig)
        }
    }

    private var spineWidth: CGFloat { storage.readerConfig.effectiveShowDuoSpine ? 18 : 1 }
    private var typographyProfile: ReaderViewportProfile { ReaderLayoutPolicy.typographyProfile(availableWidth: activeViewportSize.width) }
    private var typography: ReaderTypography { storage.readerConfig.typography(for: typographyProfile) }
    private var pageStyle: ReaderPageStyle { ReaderPageStyle(config: storage.readerConfig.applyingTypography(for: typographyProfile)) }
    private var isDuoSpreadActive: Bool { readingLayout == .spread }

    private func updateReaderViewport(_ size: CGSize, force: Bool = false) {
        guard size.width > 0, size.height > 0 else { return }
        latestViewportSize = size
        let changed = abs(size.width - readingAreaSize.width) > 1 || abs(size.height - readingAreaSize.height) > 1
        let nextProfile = ReaderLayoutPolicy.typographyProfile(availableWidth: size.width)
        let nextTypography = storage.readerConfig.typography(for: nextProfile)
        let nextLayout = ReaderLayoutPolicy.presentation(size: size,
            preferred: storage.readerConfig.effectivePageTurnMode,
            autoSpread: storage.readerConfig.effectiveAutoDuoSpread,
            fontSize: nextTypography.fontSize, spineWidth: spineWidth)
        let spreadTransition = (readingLayout == .spread) != (nextLayout == .spread)
        if !changed && !spreadTransition && !force && readingLayoutReady {
            if pendingReflowSize != nil {
                reflowQueue.cancel()
                pendingReflowSize = nil
                finishReaderLayout()
            }
            return
        }
        if changed && !spreadTransition && !force && readingLayoutReady {
            scheduleReaderReflow(size)
            return
        }
        reflowQueue.cancel()
        pendingReflowSize = nil
        // Suppress outgoing-view callbacks before replacing/reflowing its content.
        isRestoringPosition = true
        progressSaver.pending?.cancel()
        progressSaver.pending = nil
        let anchor = ReaderTextAnchor(chapterURL: currentChapter?.url ?? loadedContentChapterURL ?? "",
                                      paragraphIndex: currentParagraphIndex, characterOffset: currentCharacterOffset)
        layoutRestoration.begin(anchor)
        targetRestoreParagraph = anchor.paragraphIndex
        visibleParagraphIndices.removeAll()
        readingAreaSize = size
        readingLayout = nextLayout
        pageViewportSize = CGSize(width: readingLayout == .spread ? (size.width - spineWidth) / 2 : size.width,
                                  height: max(0, size.height - 22))
        rebuildLayout()
        finishReaderLayout()
    }

    private func scheduleReaderReflow(_ size: CGSize) {
        let chapterURL = currentChapter?.url
        let text = currentContent
        let anchor = layoutRestoration.anchor ?? ReaderTextAnchor(chapterURL: chapterURL ?? "",
            paragraphIndex: currentParagraphIndex, characterOffset: currentCharacterOffset)
        pendingReflowSize = size
        isRestoringPosition = true
        progressSaver.pending?.cancel()
        progressSaver.pending = nil
        layoutRestoration.begin(anchor)
        targetRestoreParagraph = anchor.paragraphIndex
        let config = storage.readerConfig.applyingTypography(for: ReaderLayoutPolicy.typographyProfile(availableWidth: size.width))
        let layout = ReaderLayoutPolicy.presentation(size: size, preferred: config.effectivePageTurnMode,
            autoSpread: config.effectiveAutoDuoSpread, fontSize: config.fontSize, spineWidth: spineWidth)
        let viewport = CGSize(width: layout == .spread ? (size.width - spineWidth) / 2 : size.width,
                              height: max(0, size.height - 22))
        let work = ReaderPageWork(size: size, viewport: viewport, presentation: layout, config: config,
            paragraphs: formattedParagraphs,
            title: currentChapter.map { config.effectiveChineseConversion.convert($0.title) } ?? "")
        reflowQueue.request(work) { finished, pages in
            guard self.currentChapter?.url == chapterURL, self.currentContent == text,
                  abs(finished.size.width - self.latestViewportSize.width) <= 1,
                  abs(finished.size.height - self.latestViewportSize.height) <= 1,
                  self.bookWriteToken.map({ self.storage.acceptsBookWrite($0) }) ?? true else { return }
            self.pendingReflowSize = nil
            self.readingAreaSize = finished.size
            self.readingLayout = finished.presentation
            self.pageViewportSize = finished.viewport
            self.readerPages = pages
            self.visibleParagraphIndices.removeAll()
            self.finishReaderLayout()
        }
    }

    private func finishReaderLayout() {
        if readingLayout != .scroll && !formattedParagraphs.isEmpty && readerPages.isEmpty {
            readingLayout = .scroll
        }
        if readingLayout != .spread && showDuoSidebarTOC {
            showDuoSidebarTOC = false
        }
        readingLayoutReady = true
        if !formattedParagraphs.isEmpty {
            let paragraph = min(max(0, currentParagraphIndex), formattedParagraphs.count - 1)
            let offset = paragraph == currentParagraphIndex
                ? min(max(0, currentCharacterOffset), (formattedParagraphs[paragraph] as NSString).length) : 0
            if paragraph != currentParagraphIndex || offset != currentCharacterOffset {
                currentParagraphIndex = paragraph
                currentCharacterOffset = offset
                targetRestoreParagraph = paragraph
                layoutRestoration.begin(ReaderTextAnchor(chapterURL: currentChapter?.url ?? "",
                                                         paragraphIndex: paragraph, characterOffset: offset))
            }
        }
        let landedAtChapterEnd = applyPendingChapterLanding()
        restorePageFromParagraphIfNeeded()
        if readingLayout != .scroll && !(readingLayout == .spread && showDuoSidebarTOC) { finishPaginatedRestoration() }
        if landedAtChapterEnd, let chapter = currentChapter {
            saveProgress(force: true)
            resumeTTSIfNeeded(autoContinueTTS: pendingTTSCarryOver, chapter: chapter)
        }
    }

    private func rebuildLayout() {
        formattedParagraphs = paragraphCache.paragraphs(from: currentContent, config: storage.readerConfig)
        guard readingLayout != .scroll else { readerPages = []; return }
        let title = currentChapter.map { storage.readerConfig.effectiveChineseConversion.convert($0.title) } ?? ""
        readerPages = ReaderPaginator.paginate(paragraphs: formattedParagraphs, chapterTitle: title,
                                               style: pageStyle, viewport: pageViewportSize)
    }

    private func applyPendingChapterLanding() -> Bool {
        guard !isLoading, let chapterURL = currentChapter?.url, loadedContentChapterURL == chapterURL,
              let target = chapterLanding.consume(chapterURL: chapterURL, paragraphs: formattedParagraphs,
                  pages: readerPages, presentation: readingLayout, viewportReady: readingLayoutReady) else { return false }
        currentParagraphIndex = target.anchor.paragraphIndex
        currentCharacterOffset = target.anchor.characterOffset
        currentPageIndex = target.pageIndex
        currentSpreadIndex = target.spreadIndex
        targetRestoreParagraph = target.anchor.paragraphIndex
        layoutRestoration.begin(target.anchor)
        isRestoringPosition = true
        return true
    }

    private var liveSpokenParagraph: Int? {
        guard speech.isSpeaking, !speech.isPaused, speech.context?.book.id == book.id,
              speech.context?.chapterIndex == currentChapterIndex else { return nil }
        return min(speech.currentParagraphIndex, max(0, formattedParagraphs.count - 1))
    }

    private func finishPaginatedRestoration() {
        let token = layoutRestoration.token
        let chapterURL = currentChapter?.url
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            guard self.readingLayout != .scroll,
                  let anchor = self.layoutRestoration.finish(token, chapterURL: chapterURL, liveParagraphIndex: self.liveSpokenParagraph),
                  self.currentChapter?.url == chapterURL else { return }
            self.currentParagraphIndex = min(anchor.paragraphIndex, max(0, self.formattedParagraphs.count - 1))
            self.currentCharacterOffset = anchor.characterOffset
            self.targetRestoreParagraph = nil
            self.restorePageFromParagraphIfNeeded()
            self.isRestoringPosition = false
            self.saveProgress(force: true)
        }
    }

    private var readingArea: some View {
        GeometryReader { geo in
            Group {
                if !readingLayoutReady { Color.clear }
                else if readingLayout == .spread { duoBookSpreadReaderView }
                else if readingLayout == .page && !readerPages.isEmpty { horizontalPageReaderView }
                else { verticalScrollReaderView }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .onAppear { updateReaderViewport(geo.size, force: chapterLanding.pendingChapterURL != nil) }
            .onChange(of: geo.size) { size in updateReaderViewport(size) }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("reader.area.\(readingLayout.rawValue)")
        }
    }

    public var body: some View {
        ZStack {
            // Theme Background
            storage.readerConfig.theme.backgroundColor
                .ignoresSafeArea()

            // Measure real window safeAreaInsets to detect iPhone Duo outer cover screen asymmetric trailing inset
            GeometryReader { safeGeo in
                Color.clear
                    .onAppear { updateCoverTrailingInset(from: safeGeo) }
                    .onChange(of: safeGeo.size) { _ in updateCoverTrailingInset(from: safeGeo) }
                    .onChange(of: safeGeo.safeAreaInsets) { _ in updateCoverTrailingInset(from: safeGeo) }
            }
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                // Symmetrical Running Header: Left = Chapter Title, Right = Book Title + Bookmark
                let activeReaderAccent = AppPalette.readerAccent(isDarkTheme: storage.readerConfig.theme.isDark)
                let convertedChapter = storage.readerConfig.effectiveChineseConversion.convert(currentChapter?.title ?? book.title)
                let convertedBookTitle = storage.readerConfig.effectiveChineseConversion.convert(book.title)
                HStack(spacing: 10) {
                    Text(convertedChapter)
                        .font(.system(size: 11, design: storage.readerConfig.fontDesign.swiftUIDesign))
                        .foregroundColor(storage.readerConfig.theme.textColor.opacity(0.46))
                        .lineLimit(1)
                    Spacer(minLength: 12)
                    if speech.isSpeaking && ownsSpeech {
                        HStack(spacing: 4) {
                            Image(systemName: "waveform")
                            let speaker = speech.activeSpeakerLabel.isEmpty ? speech.selectedVoice.shortName : speech.activeSpeakerLabel
                            Text(speech.isPaused ? "听书已暂停" : "正在演绎 · \(speaker)")
                        }
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(activeReaderAccent)
                        .lineLimit(1)
                    } else if isAutoReading {
                        HStack(spacing: 4) {
                            Image(systemName: "play.circle.fill")
                            Text("自动阅读中（\(Int(autoReadIntervalSeconds))秒/步 · 轻点暂停）")
                        }
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(activeReaderAccent)
                        .lineLimit(1)
                    } else if let cacheMsg = cacheProgressText {
                        Text(cacheMsg)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(activeReaderAccent)
                            .lineLimit(1)
                    } else if convertedBookTitle != convertedChapter {
                        Text(convertedBookTitle)
                            .font(.system(size: 11, design: storage.readerConfig.fontDesign.swiftUIDesign))
                            .foregroundColor(storage.readerConfig.theme.textColor.opacity(0.46))
                            .lineLimit(1)
                    }

                    // Always-accessible subtle running-header bookmark toggle
                    let headerBookmarked = notesStore.isBookmarked(
                        book: book,
                        chapterIndex: currentChapterIndex,
                        paragraphIndex: currentParagraphIndex
                    )
                    Button {
                        let excerpt = formattedParagraphs.indices.contains(currentParagraphIndex)
                            ? formattedParagraphs[currentParagraphIndex]
                            : (currentChapter?.title ?? book.title)
                        let added = notesStore.toggleBookmark(
                            book: book,
                            chapterIndex: currentChapterIndex,
                            chapterTitle: currentChapter?.title ?? "第 \(currentChapterIndex + 1) 章",
                            paragraphIndex: currentParagraphIndex,
                            excerpt: excerpt
                        )
                        showTOCNotice(added ? "已添加书签" : "已移除书签")
                    } label: {
                        Group {
                            if headerBookmarked {
                                Image(systemName: "bookmark.fill")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(AppPalette.vermilion)
                            } else {
                                AppIconView(.bookmark, size: 13)
                                    .foregroundColor(storage.readerConfig.theme.textColor.opacity(0.48))
                            }
                        }
                        .padding(.leading, 6)
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isLoading || chapters.isEmpty)
                    .accessibilityLabel(headerBookmarked ? "取消书签" : "添加书签")
                }
                .padding(.leading, 24)
                .padding(.trailing, 24 + measuredCoverTrailingInset)
                .padding(.vertical, 6)

                // Main Reading Area: Vertical Scroll, Horizontal Slide, OR iPhone Duo Dual-Page Book Spread
                ZStack {
                    if isLoading {
                        loadingStateView
                    } else if let error = errorMessage {
                        errorStateView(error)
                    } else {
                        readingArea
                            .id(loadedContentChapterURL)
                            .transition(chapterPageTransition)
                    }
                }
                .background(
                    GeometryReader { containerGeo in
                        Color.clear
                            .onAppear {
                                if containerGeo.size.width > 0 && containerGeo.size.height > 0 {
                                    latestViewportSize = containerGeo.size
                                }
                            }
                            .onChange(of: containerGeo.size) { newSize in
                                guard newSize.width > 0, newSize.height > 0 else { return }
                                latestViewportSize = newSize
                            }
                    }
                )
                .clipped()
                .animation(chapterTurnBackward == nil || reduceMotion ? nil : .easeInOut(duration: 0.28),
                           value: loadedContentChapterURL)

                // Subtle Bottom Footer: Left = Clock & Battery, Right = Page/Position & Percentage
                HStack(spacing: 8) {
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        HStack(spacing: 5) {
                            Text(Self.shortClockFormatter.string(from: context.date))
                                .font(.system(size: 10, weight: .medium, design: .rounded))
                            if let batteryPct = Self.currentBatteryPercentage() {
                                Text("· \(batteryPct)%")
                                    .font(.system(size: 9.5, weight: .regular, design: .rounded))
                            }
                        }
                        .foregroundColor(storage.readerConfig.theme.textColor.opacity(0.42))
                    }
                    Spacer()
                    if !chapters.isEmpty {
                        let pct = min(100.0, Double(currentChapterIndex + 1) / Double(chapters.count) * 100.0)
                        if isDuoSpreadActive && !showDuoSidebarTOC && !readerPages.isEmpty {
                            let totalPages = readerPages.count
                            let leftPage = min(currentSpreadIndex * 2 + 1, totalPages)
                            let rightPage = min(leftPage + 1, totalPages)
                            let pageLabel = rightPage > leftPage
                                ? String(format: "第 %d–%d/%d 页 · %.1f%%", leftPage, rightPage, totalPages, pct)
                                : String(format: "第 %d/%d 页 · %.1f%%", leftPage, totalPages, pct)
                            Text(pageLabel)
                                .font(.system(size: 10, weight: .medium, design: .rounded))
                                .foregroundColor(storage.readerConfig.theme.textColor.opacity(0.45))
                                .lineLimit(1)
                                .layoutPriority(1)
                        } else if readingLayout == .page && !readerPages.isEmpty {
                            let totalPages = readerPages.count
                            let curPage = min(currentPageIndex + 1, totalPages)
                            Text(String(format: "第 %d/%d 页 · %.1f%%", curPage, totalPages, pct))
                                .font(.system(size: 10, weight: .medium, design: .rounded))
                                .foregroundColor(storage.readerConfig.theme.textColor.opacity(0.45))
                                .lineLimit(1)
                                .layoutPriority(1)
                        } else if !formattedParagraphs.isEmpty {
                            let totalParas = formattedParagraphs.count
                            let curPara = min(currentParagraphIndex + 1, totalParas)
                            Text(String(format: "第 %d/%d 段 · %.1f%%", curPara, totalParas, pct))
                                .font(.system(size: 10, weight: .medium, design: .rounded))
                                .foregroundColor(storage.readerConfig.theme.textColor.opacity(0.45))
                                .lineLimit(1)
                                .layoutPriority(1)
                        } else {
                            Text(String(format: "第 %d/%d 章 · %.1f%%", currentChapterIndex + 1, chapters.count, pct))
                                .font(.system(size: 10, weight: .medium, design: .rounded))
                                .foregroundColor(storage.readerConfig.theme.textColor.opacity(0.45))
                                .lineLimit(1)
                                .layoutPriority(1)
                        }
                    }
                }
                .padding(.leading, 24)
                .padding(.trailing, 24 + measuredCoverTrailingInset)
                .padding(.vertical, 6)
            }
            .ignoresSafeArea(.container, edges: measuredCoverTrailingInset > 0 ? .trailing : [])

            // Top Toast Pill when Restoring Intra-Chapter Paragraph (stays clear of Duo top-right status ring)
            if let toast = restoreToastMessage {
                VStack {
                    HStack(spacing: 6) {
                        Image(systemName: "location.fill")
                            .font(.system(size: 11))
                        Text(toast)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(AppPalette.primaryGradient)
                    .foregroundColor(.white)
                    .clipShape(Capsule())
                    .shadow(color: Color.black.opacity(0.15), radius: 6, x: 0, y: 3)
                    .padding(.horizontal, 16)
                    .padding(.top, 42)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            // Unified Top & Bottom Floating HUD + TTS Stack (zero overlap on any height or Dynamic Type)
            let showingTTS = showTTSBar || (speech.isSpeaking && ownsSpeech)
            if showHUD || showingTTS {
                VStack(spacing: 10) {
                    if showHUD {
                        topBar
                            .padding(.trailing, measuredCoverTrailingInset)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    Spacer()
                    if showingTTS {
                        ttsControlOverlay
                            .padding(.bottom, showHUD ? 0 : 18)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    if showHUD {
                        bottomBar
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .ignoresSafeArea(.container, edges: measuredCoverTrailingInset > 0 ? .trailing : [])
            }

            // In-App Liquid Glass "More" Floating Menu (replaces system Menu to avoid iPhone Duo top-right clock/battery conflict & .glassEffect topBar collapse)
            if showHUD && showMorePopoverMenu {
                Color.black.opacity(0.001)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(.easeOut(duration: 0.18)) {
                            closeMorePopoverMenu()
                        }
                    }

                VStack(alignment: .trailing, spacing: 0) {
                    HStack {
                        Spacer(minLength: 16)
                        readerMorePopoverCard
                    }
                    .padding(.top, measuredCoverTrailingInset > 0 ? 64 : 74)
                    .padding(.trailing, 16 + measuredCoverTrailingInset)
                    Spacer()
                }
                .ignoresSafeArea(.container, edges: measuredCoverTrailingInset > 0 ? .trailing : [])
                .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .topTrailing)))
            }

            // In-Page Floating Obsidian Quick-Action Bar ([ 批注 | 书签 | 词典 | 听书 ]) rendered ABOVE HUD/TTS stack
            if let target = quickActionParagraph {
                VStack {
                    Spacer()
                    floatingParagraphActionBar(for: target)
                        .padding(.bottom, showingTTS ? (activeViewportSize.width < 460 ? 186 : 152) : 54)
                        .transition(.scale(scale: 0.92).combined(with: .opacity))
                }
                .padding(.horizontal, 12)
            }
        }
        .preferredColorScheme(storage.readerConfig.theme.isDark ? .dark : .light)
        .tint(AppPalette.readerAccent(isDarkTheme: storage.readerConfig.theme.isDark))
        .statusBar(hidden: true)
        .onAppear {
            UIDevice.current.isBatteryMonitoringEnabled = true
            UIApplication.shared.isIdleTimerDisabled = storage.readerConfig.effectiveKeepScreenAwake
            lastFormattingConfig = storage.readerConfig
            setupSpeechCallbacks()
            initializeReader()
            startReadingStatsTracking()
            if shouldAutoStartListenOnOpen {
                shouldAutoStartListenOnOpen = false
                beginListeningHere()
            }
        }
        .onDisappear {
            stopAutoRead()
            readingStatsTask?.cancel()
            readingStatsTask = nil
            UIDevice.current.isBatteryMonitoringEnabled = false
            UIApplication.shared.isIdleTimerDisabled = false
            reflowQueue.cancel()
            pendingReflowSize = nil
            cacheRunID = UUID()
            progressSaver.pending?.cancel()
            progressSaver.pending = nil
            saveProgress(force: true)
            // A dismissed reader must never commit a late load into shared progress or speech.
            // Invalidate identities as well as cancelling: transports may complete despite cancellation.
            loadTokens.invalidateAll()
            layoutRestoration.cancel()
            chapterLanding.cancel()
            chapterLoadTask?.cancel()
            chapterLoadTask = nil
            tocLoadTask?.cancel()
            tocLoadTask = nil
            tocRefreshTask?.cancel()
            tocRefreshTask = nil
            prefetchTask?.cancel()
            prefetchTask = nil
            activeCacheTask?.cancel()
            activeCacheTask = nil
            isCachingChapters = false
            // Cancel any pending "start listening on the new chapter" intent: the page is gone.
            pendingListenStart = false
            pendingTTSCarryOver = false
            pendingTTSPaused = false
            // Hand TTS over to the engine so it keeps reading & auto-advancing chapters after the page closes
            if let token = speechAttachmentToken {
                speech.detachReader(token: token)
                speechAttachmentToken = nil
            } else if let ctx = speech.context,
                      ctx.book.title == book.title && ctx.book.author == book.author {
                speech.detachReader()
            }
        }
        .onChange(of: showHUD) { visible in
            if !visible {
                closeMorePopoverMenu()
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase != .active {
                stopAutoRead()
                readingStatsTask?.cancel()
                readingStatsTask = nil
                saveProgress(force: true)
            } else {
                startReadingStatsTracking()
            }
        }
        .onReceive(storage.$bookshelf) { shelf in
            let isLocal = LocalBookStorage.isLocalBook(book)
            if bookWriteToken != nil, !shelf.contains(where: {
                $0.id == book.id || ($0.title == book.title && $0.author == book.author && LocalBookStorage.isLocalBook($0) == isLocal)
            }) {
                dismiss()
            }
        }
        .onChange(of: storage.readerConfig) { config in
            UIApplication.shared.isIdleTimerDisabled = config.effectiveKeepScreenAwake
            let previous = lastFormattingConfig
            lastFormattingConfig = config
            guard let previous else {
                updateReaderViewport(activeViewportSize, force: true)
                return
            }
            if previous.effectiveChineseConversion != config.effectiveChineseConversion
                || previous.effectivePurifyRules != config.effectivePurifyRules {
                currentCharacterOffset = 0
                updateReaderViewport(activeViewportSize, force: true)
                return
            }
            let layoutChanged = previous.fontSize != config.fontSize
                || previous.lineSpacing != config.lineSpacing
                || previous.compactTypography != config.compactTypography
                || previous.wideTypography != config.wideTypography
                || previous.fontDesign != config.fontDesign
                || previous.customFontPostScriptName != config.customFontPostScriptName
                || previous.effectivePageTurnMode != config.effectivePageTurnMode
                || previous.effectiveAutoDuoSpread != config.effectiveAutoDuoSpread
                || previous.effectiveShowDuoSpine != config.effectiveShowDuoSpine
                || previous.effectivePageTransitionStyle != config.effectivePageTransitionStyle
            if layoutChanged {
                updateReaderViewport(activeViewportSize, force: true)
            }
        }
        .sheet(isPresented: $showChapterList) {
            ChapterListView(
                bookId: book.id,
                sourceURL: book.sourceUrl,
                chapters: chapters,
                currentIndex: currentChapterIndex,
                onSelectChapter: { newIndex in
                    switchChapter(to: newIndex, proxy: nil)
                }
            )
            .preferredColorScheme(readerColorScheme)
            .statusBar(hidden: true)
        }
        .sheet(isPresented: $showSettings) {
            ReaderSettingsSheet(initialTypographyProfile: typographyProfile)
                .preferredColorScheme(readerColorScheme)
                .statusBar(hidden: true)
        }
        .sheet(isPresented: $showBookmarksAndNotes) {
            ReadingBookmarksAndNotesSheet(book: book) { targetChapter, targetParagraph in
                jumpToLocation(chapterIndex: targetChapter, paragraphIndex: targetParagraph)
            }
            .preferredColorScheme(readerColorScheme)
            .statusBar(hidden: true)
        }
        .sheet(isPresented: $showInBookSearch) {
            InBookSearchSheet(book: book, chapters: chapters) { targetChapter, targetParagraph in
                jumpToLocation(chapterIndex: targetChapter, paragraphIndex: targetParagraph)
            }
            .preferredColorScheme(readerColorScheme)
            .statusBar(hidden: true)
        }
        .sheet(isPresented: $showTTSIntelligence) {
            TTSIntelligenceSheet(currentBookTitle: book.title)
                .preferredColorScheme(readerColorScheme)
                .statusBar(hidden: true)
        }
        .fullScreenCover(isPresented: $showFullScreenTTS, onDismiss: {
            if let pending = pendingSheetAfterFullScreenTTS {
                pendingSheetAfterFullScreenTTS = nil
                switch pending {
                case .ttsIntelligence:
                    showTTSIntelligence = true
                case .chapterList:
                    showChapterList = true
                }
            }
        }) {
            fullScreenListeningSheet
                .preferredColorScheme(.dark)
                .statusBar(hidden: true)
        }
        .sheet(item: $annotatingParagraph) { target in
            ParagraphAnnotationSheet(
                book: book,
                chapterIndex: currentChapterIndex,
                chapterTitle: currentChapter?.title ?? "第 \(currentChapterIndex + 1) 章",
                paragraphIndex: target.index,
                paragraphText: target.text,
                onSpeakFromHere: {
                    currentParagraphIndex = target.index
                    currentCharacterOffset = 0
                    beginListeningHere()
                }
            )
            .preferredColorScheme(readerColorScheme)
            .statusBar(hidden: true)
        }
        .sheet(item: $quickDictionaryTarget) { target in
            SystemDictionarySheet(term: target.term)
                .preferredColorScheme(readerColorScheme)
                .statusBar(hidden: true)
        }
        .sheet(isPresented: $showChangeSource) {
            ChangeSourceSheet(currentBook: book) { newBook in
                reflowQueue.cancel()
                pendingReflowSize = nil
                cacheRunID = UUID()
                chapterLoadTask?.cancel()
                loadTokens.beginChapterLoad()
                prefetchTask?.cancel()
                activeCacheTask?.cancel()
                isCachingChapters = false
                cacheProgressText = nil
                // Stop any active or suspended TTS belonging to the old source
                if speech.isSpeaking || pendingTTSCarryOver,
                   let ctx = speech.context,
                   ctx.book.title == book.title && ctx.book.author == book.author {
                    speech.stop()
                }
                showTTSBar = false
                showFullScreenTTS = false
                pendingTTSCarryOver = false
                pendingTTSPaused = false
                pendingListenStart = false
                // Clear stale old-source TOC and content so failed fetches never show old chapters
                chapters = []
                currentContent = ""
                formattedParagraphs = []
                readerPages = []
                loadedContentChapterURL = nil
                self.book = newBook
                self.currentCharacterOffset = 0
                initializeReader()
            }
            .preferredColorScheme(readerColorScheme)
            .statusBar(hidden: true)
        }
    }

    private var readerColorScheme: ColorScheme {
        storage.readerConfig.theme.isDark ? .dark : .light
    }

    private static let shortClockFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm"
        return fmt
    }()

    private static func currentBatteryPercentage() -> Int? {
        let level = UIDevice.current.batteryLevel
        guard level >= 0 else { return nil }
        return min(100, max(0, Int((level * 100).rounded())))
    }

    // MARK: - Loading & Error Views
    private var loadingStateView: some View {
        let activeReaderAccent = AppPalette.readerAccent(isDarkTheme: storage.readerConfig.theme.isDark)
        return VStack(spacing: 14) {
            Spacer()
            VStack(spacing: 12) {
                ProgressView()
                    .tint(activeReaderAccent)
                Text(loadingStatusMessage ?? "正在展卷加载章节正文...")
                    .font(.system(size: 13.5, weight: .medium, design: .serif))
                    .foregroundColor(storage.readerConfig.theme.textColor.opacity(0.68))
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 22)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(storage.readerConfig.theme.textColor.opacity(0.04))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(storage.readerConfig.theme.textColor.opacity(0.08), lineWidth: 0.8)
                    )
            )
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorStateView(_ error: String) -> some View {
        VStack(spacing: 16) {
            Spacer()
            VStack(spacing: 14) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 32))
                    .foregroundColor(AppPalette.gildedAmber)
                Text(error)
                    .foregroundColor(storage.readerConfig.theme.textColor.opacity(0.85))
                    .font(.system(size: 14, design: .serif))
                    .multilineTextAlignment(.center)

                HStack(spacing: 12) {
                    Button("重试加载") {
                        if chapters.isEmpty {
                            initializeReader()
                        } else {
                            loadCurrentChapterContent(forceRefresh: true)
                        }
                    }
                    .buttonStyle(.bordered)

                    if !chapters.isEmpty {
                        Button("查看目录") {
                            showChapterList = true
                        }
                        .buttonStyle(.bordered)
                    }

                    if !isLocalBook {
                        Button {
                            showChangeSource = true
                        } label: {
                            Text("切换书源")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(AppPalette.primaryGradient)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                }
            }
            .padding(24)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(storage.readerConfig.theme.textColor.opacity(0.04))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(storage.readerConfig.theme.textColor.opacity(0.10), lineWidth: 0.8)
                    )
            )
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 24)
    }

    // MARK: - 1. Vertical Scroll Reader View (LazyVStack for Exact Paragraph Tracking & Restoration)
    private var verticalScrollReaderView: some View {
        ScrollViewReader { scrollProxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: typography.lineSpacing + 14) {
                    Color.clear
                        .frame(height: 1)
                        .id("chapterTop")

                    if let chapter = currentChapter {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                Text("第 \(currentChapterIndex + 1) 卷章")
                                    .font(.system(size: 10, weight: .bold, design: .serif))
                                    .foregroundColor(AppPalette.vermilion)
                                    .padding(.horizontal, 6.5)
                                    .padding(.vertical, 2.5)
                                    .background(
                                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                                            .fill(AppPalette.vermilion.opacity(0.09))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                    .stroke(AppPalette.vermilion.opacity(0.45), lineWidth: 0.7)
                                            )
                                    )
                                Text(book.sourceName)
                                    .font(.system(size: 11, weight: .medium, design: .serif))
                                    .foregroundColor(storage.readerConfig.theme.textColor.opacity(0.45))
                                    .lineLimit(1)
                                Spacer()
                            }

                            Text(storage.readerConfig.effectiveChineseConversion.convert(chapter.title))
                                .font(storage.readerConfig.swiftUIFont(size: typography.fontSize + 5, weight: .bold))
                                .foregroundColor(storage.readerConfig.theme.textColor)
                            
                            HStack(spacing: 8) {
                                Rectangle()
                                    .fill(
                                        LinearGradient(
                                            colors: [AppPalette.readerAccent(isDarkTheme: storage.readerConfig.theme.isDark).opacity(0.55), Color.clear],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                    )
                                    .frame(width: 68, height: 1.2)
                                Circle()
                                    .fill(AppPalette.readerAccent(isDarkTheme: storage.readerConfig.theme.isDark).opacity(0.4))
                                    .frame(width: 3, height: 3)
                                Spacer()
                            }
                        }
                        .padding(.top, 8)
                        .padding(.bottom, 8)
                    }

                    ForEach(Array(formattedParagraphs.enumerated()), id: \.offset) { idx, paragraph in
                        let isSpoken = speech.isSpeaking && ownsSpeech && speech.currentParagraphIndex == idx
                        let spokenAccent = AppPalette.readerAccent(isDarkTheme: storage.readerConfig.theme.isDark)
                        let savedHighlight = notesStore.highlight(for: book, chapterIndex: currentChapterIndex, paragraphIndex: idx)
                        let isSelectedForQuickAction = quickActionParagraph?.index == idx
                        let highlightFill: Color = {
                            if isSpoken { return spokenAccent.opacity(0.13) }
                            if isSelectedForQuickAction { return Color(red: 0.94, green: 0.79, blue: 0.36).opacity(storage.readerConfig.theme.isDark ? 0.28 : 0.32) }
                            guard let hl = savedHighlight else { return Color.clear }
                            switch hl.tint {
                            case .amber: return Color(red: 0.94, green: 0.79, blue: 0.36).opacity(storage.readerConfig.theme.isDark ? 0.22 : 0.28)
                            case .vermilion: return AppPalette.vermilion.opacity(0.18)
                            case .celadon: return AppPalette.celadon.opacity(0.20)
                            }
                        }()
                        VStack(alignment: .leading, spacing: 4) {
                            Text(paragraph)
                                .font(storage.readerConfig.swiftUIFont(size: typography.fontSize))
                                .lineSpacing(typography.lineSpacing)
                                .foregroundColor(isSpoken ? spokenAccent : storage.readerConfig.theme.textColor)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if let hl = savedHighlight, !hl.note.isEmpty {
                                HStack(spacing: 4) {
                                    Image(systemName: "note.text")
                                        .font(.system(size: 10))
                                    Text(hl.note)
                                        .font(.system(size: 11.5, weight: .medium))
                                        .lineLimit(2)
                                }
                                .foregroundColor(spokenAccent.opacity(0.9))
                                .padding(.top, 2)
                            }
                        }
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(highlightFill)
                                .padding(.horizontal, -6)
                                .padding(.vertical, -4)
                        )
                        .contentShape(Rectangle())
                        .onLongPressGesture(minimumDuration: 0.42) {
                            stopAutoRead()
                            showHUD = false
                            suppressPageTapUntil = ProcessInfo.processInfo.systemUptime + 0.55
                            withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                                quickActionParagraph = AnnotatedParagraphTarget(index: idx, text: paragraph)
                            }
                        }
                        .id("para_\(idx)")
                            .onAppear {
                                visibleParagraphIndices.insert(idx)
                                if !isRestoringPosition, let topIdx = visibleParagraphIndices.min() {
                                    if topIdx != currentParagraphIndex {
                                        currentParagraphIndex = topIdx
                                        currentCharacterOffset = 0
                                        saveProgress()
                                    }
                                }
                            }
                            .onDisappear {
                                visibleParagraphIndices.remove(idx)
                                if !isRestoringPosition, let topIdx = visibleParagraphIndices.min() {
                                    if topIdx != currentParagraphIndex {
                                        currentParagraphIndex = topIdx
                                        currentCharacterOffset = 0
                                        saveProgress()
                                    }
                                }
                            }
                    }

                    // Chapter Bottom Navigation Bar
                    HStack(spacing: 16) {
                        Button {
                            if currentChapterIndex > 0 {
                                switchChapter(to: currentChapterIndex - 1, proxy: scrollProxy)
                            }
                        } label: {
                            Text("上一章")
                                .font(.system(size: 14, weight: .medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(storage.readerConfig.theme.textColor.opacity(0.08))
                                .foregroundColor(storage.readerConfig.theme.textColor)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .disabled(currentChapterIndex <= 0)

                        Button {
                            if currentChapterIndex < chapters.count - 1 {
                                switchChapter(to: currentChapterIndex + 1, proxy: scrollProxy)
                            }
                        } label: {
                            Text("下一章")
                                .font(.system(size: 14, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(AppPalette.primaryGradient)
                                .foregroundColor(.white)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .disabled(currentChapterIndex >= chapters.count - 1)
                    }
                    .padding(.top, 28)
                    .padding(.bottom, 50)
                }
                .padding(.horizontal, 20)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if quickActionParagraph != nil {
                    withAnimation(.easeOut(duration: 0.18)) { quickActionParagraph = nil }
                    return
                }
                if isAutoReading {
                    stopAutoRead()
                    showTOCNotice("已暂停自动阅读")
                    return
                }
                withAnimation(.easeInOut(duration: 0.2)) {
                    showHUD.toggle()
                }
            }
            .onAppear {
                restoreParagraphScrollIfNeeded(proxy: scrollProxy)
            }
            .onChange(of: currentContent) { _ in
                restoreParagraphScrollIfNeeded(proxy: scrollProxy)
            }
            .onChange(of: layoutRestoration.token) { _ in
                restoreParagraphScrollIfNeeded(proxy: scrollProxy)
            }
            .onChange(of: autoScrollTargetParagraph) { target in
                if let target {
                    withAnimation(.easeInOut(duration: 0.45)) {
                        scrollProxy.scrollTo("para_\(target)", anchor: .top)
                    }
                }
            }
            .onChange(of: speech.currentParagraphIndex) { newIdx in
                if speech.isSpeaking && ownsSpeech {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        scrollProxy.scrollTo("para_\(newIdx)", anchor: .center)
                    }
                }
            }
        }
    }

    private func restoreParagraphScrollIfNeeded(proxy: ScrollViewProxy) {
        guard !formattedParagraphs.isEmpty else { return }
        guard let target = targetRestoreParagraph else { return }
        let clamped = min(max(0, target), formattedParagraphs.count - 1)
        let chapterURL = currentChapter?.url
        // Initial reopening and fold transitions both use an identity-bound restoration.
        if layoutRestoration.anchor == nil {
            layoutRestoration.begin(ReaderTextAnchor(chapterURL: chapterURL ?? "", paragraphIndex: clamped))
        }
        let token = layoutRestoration.token
        isRestoringPosition = true
        currentParagraphIndex = clamped
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
            guard self.currentChapter?.url == chapterURL,
                  self.layoutRestoration.accepts(token, chapterURL: chapterURL) else { return }
            let initialTargetId = (clamped == 0 && self.liveSpokenParagraph == nil) ? "chapterTop" : "para_\(clamped)"
            withAnimation(.none) { proxy.scrollTo(initialTargetId, anchor: .top) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
            guard self.currentChapter?.url == chapterURL,
                  self.layoutRestoration.accepts(token, chapterURL: chapterURL) else { return }
            let restoredParagraph = self.liveSpokenParagraph ?? clamped
            let finalTargetId = (restoredParagraph == 0 && self.liveSpokenParagraph == nil) ? "chapterTop" : "para_\(restoredParagraph)"
            withAnimation(.none) { proxy.scrollTo(finalTargetId, anchor: .top) }
            self.currentParagraphIndex = restoredParagraph
            self.currentCharacterOffset = 0
            self.targetRestoreParagraph = nil
            _ = self.layoutRestoration.finish(token, chapterURL: chapterURL, liveParagraphIndex: self.liveSpokenParagraph)
            self.isRestoringPosition = false
            self.saveProgress(force: true)
        }
    }

    // MARK: - Paginated reading with shared TextKit typography & In-Page Highlights
    private var currentChapterHighlightMap: [Int: HighlightTint] {
        var map: [Int: HighlightTint] = [:]
        for item in notesStore.highlights(for: book) where item.chapterIndex == currentChapterIndex {
            map[item.paragraphIndex] = item.tint
        }
        return map
    }

    private func pageContent(_ page: ReaderPage, number: Int) -> some View {
        VStack(spacing: 0) {
            MeasuredReaderPage(
                page: page,
                style: pageStyle,
                size: pageViewportSize,
                textColor: storage.readerConfig.theme.textColor,
                highlightedParagraph: speech.isSpeaking && ownsSpeech ? speech.currentParagraphIndex : nil,
                isDarkTheme: storage.readerConfig.theme.isDark,
                savedHighlights: currentChapterHighlightMap,
                selectedParagraphIndex: quickActionParagraph?.index,
                onLongPressParagraph: { paraIdx in
                    guard formattedParagraphs.indices.contains(paraIdx) else { return }
                    stopAutoRead()
                    showHUD = false
                    suppressPageTapUntil = ProcessInfo.processInfo.systemUptime + 0.55
                    pagerTapCancelToken &+= 1
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                        quickActionParagraph = AnnotatedParagraphTarget(index: paraIdx, text: formattedParagraphs[paraIdx])
                    }
                }
            )
            // Centered per-page number fits inside the existing 22pt reserved height -> zero pagination shift
            Text("第 \(number) 页")
                .font(.system(size: 10, design: .rounded))
                .foregroundColor(storage.readerConfig.theme.textColor.opacity(0.42))
                .frame(height: 22)
        }
        .background(storage.readerConfig.theme.backgroundColor)
    }

    @ViewBuilder
    private func floatingParagraphActionBar(for target: AnnotatedParagraphTarget) -> some View {
        let isBookmarked = notesStore.isBookmarked(book: book, chapterIndex: currentChapterIndex, paragraphIndex: target.index)
        let cleanText = target.text.replacingOccurrences(of: "　", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        HStack(spacing: 0) {
            floatingActionSegment(title: "批注", icon: "highlighter") {
                quickActionParagraph = nil
                annotatingParagraph = target
            }
            floatingActionDivider
            floatingActionSegment(title: isBookmarked ? "已签" : "书签", icon: isBookmarked ? "bookmark.fill" : "bookmark") {
                let added = notesStore.toggleBookmark(
                    book: book,
                    chapterIndex: currentChapterIndex,
                    chapterTitle: currentChapter?.title ?? "第 \(currentChapterIndex + 1) 章",
                    paragraphIndex: target.index,
                    excerpt: cleanText
                )
                withAnimation(.easeOut(duration: 0.18)) { quickActionParagraph = nil }
                showTOCNotice(added ? "已添加书签" : "已移除书签")
            }
            floatingActionDivider
            floatingActionSegment(title: "词典", icon: "character.book.closed") {
                quickActionParagraph = nil
                if let lookupWord = Self.bestDictionaryLookupTerm(in: cleanText) {
                    quickDictionaryTarget = QuickDictionaryTarget(term: lookupWord)
                } else {
                    annotatingParagraph = target
                }
            }
            floatingActionDivider
            floatingActionSegment(title: "听书", icon: "headphones") {
                quickActionParagraph = nil
                currentParagraphIndex = target.index
                currentCharacterOffset = 0
                beginListeningHere()
            }
            floatingActionDivider
            Button {
                withAnimation(.easeOut(duration: 0.18)) { quickActionParagraph = nil }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(Color(red: 0.85, green: 0.80, blue: 0.72).opacity(0.8))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭快捷操作栏")
        }
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(AppPalette.deepInkHUD)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.white.opacity(0.16), lineWidth: 0.9)
        )
        .shadow(color: Color.black.opacity(0.32), radius: 12, x: 0, y: 4)
    }

    private var floatingActionDivider: some View {
        Rectangle()
            .fill(Color(red: 0.86, green: 0.74, blue: 0.50).opacity(0.24))
            .frame(width: 0.8, height: 18)
    }

    private func floatingActionSegment(title: String, icon: String, action: @escaping () -> Void) -> some View {
        let compact = activeViewportSize.width < 360
        return Button(action: action) {
            HStack(spacing: compact ? 2.5 : 4) {
                Image(systemName: icon)
                    .font(.system(size: compact ? 10.5 : 11.5, weight: .semibold))
                Text(title)
                    .font(.system(size: compact ? 12 : 13, weight: .semibold, design: .serif))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .foregroundColor(Color(red: 0.96, green: 0.92, blue: 0.85))
            .padding(.horizontal, compact ? 9 : 13)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private static func bestDictionaryLookupTerm(in text: String) -> String? {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        var checked = 0
        var matched: String? = nil
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let token = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard token.count >= 2 else { return true }
            checked += 1
            if UIReferenceLibraryViewController.dictionaryHasDefinition(forTerm: token) {
                matched = token
                return false
            }
            return checked < 10
        }
        return matched
    }

    private func selectPage(_ pageIndex: Int, spread: Bool = false) {
        if quickActionParagraph != nil { quickActionParagraph = nil }
        guard !isRestoringPosition, readerPages.indices.contains(pageIndex) else { return }
        let searchRange = spread ? pageIndex..<min(readerPages.count, pageIndex + 2) : pageIndex..<(pageIndex + 1)
        if let first = readerPages[searchRange].lazy.flatMap(\.items).first {
            currentParagraphIndex = first.index
            currentCharacterOffset = first.characterOffset
            saveProgress()
        } else if readerPages[pageIndex].title != nil {
            currentParagraphIndex = 0
            currentCharacterOffset = 0
            saveProgress()
        }
    }

    private func turnPage(backward: Bool, spread: Bool) {
        guard !isLoading, !isRestoringPosition else { return }
        if showHUD { withAnimation { showHUD = false }; return }
        let index = spread ? currentSpreadIndex : currentPageIndex
        let count = spread ? (readerPages.count + 1) / 2 : readerPages.count
        if backward && index > 0 {
            if spread { currentSpreadIndex -= 1 } else { currentPageIndex -= 1 }
            selectPage(spread ? currentSpreadIndex * 2 : currentPageIndex, spread: spread)
        } else if !backward && index + 1 < count {
            if spread { currentSpreadIndex += 1 } else { currentPageIndex += 1 }
            selectPage(spread ? currentSpreadIndex * 2 : currentPageIndex, spread: spread)
        } else if backward && currentChapterIndex > 0 {
            switchChapter(to: currentChapterIndex - 1, proxy: nil, pageTurnBackward: true)
        } else if !backward && currentChapterIndex + 1 < chapters.count {
            switchChapter(to: currentChapterIndex + 1, proxy: nil, pageTurnBackward: false)
        }
    }

    private var chapterPageTransition: AnyTransition {
        guard let backward = chapterTurnBackward, !reduceMotion else { return .identity }
        return .asymmetric(insertion: .move(edge: backward ? .leading : .trailing).combined(with: .opacity),
                           removal: .move(edge: backward ? .trailing : .leading).combined(with: .opacity))
    }

    private func handlePageTap(_ region: ReaderPageTapRegion, spread: Bool) {
        guard ProcessInfo.processInfo.systemUptime >= suppressPageTapUntil else { return }
        if quickActionParagraph != nil {
            withAnimation(.easeOut(duration: 0.18)) { quickActionParagraph = nil }
            return
        }
        if isAutoReading {
            stopAutoRead()
            showTOCNotice("已暂停自动阅读")
            return
        }
        switch region {
        case .backward: turnPage(backward: true, spread: spread)
        case .center: withAnimation { showHUD.toggle() }
        case .forward: turnPage(backward: false, spread: spread)
        }
    }

    private func pagerSelection(spread: Bool) -> Binding<Int> {
        let token = layoutRestoration.token
        let chapterURL = currentChapter?.url
        return Binding(get: { spread ? self.currentSpreadIndex : self.currentPageIndex }, set: { index in
            // Only a completed swipe from the current chapter/layout may commit progress.
            guard !self.isRestoringPosition, !self.isLoading,
                  self.layoutRestoration.token == token, self.currentChapter?.url == chapterURL else { return }
            if spread { self.currentSpreadIndex = index } else { self.currentPageIndex = index }
            self.selectPage(spread ? index * 2 : index, spread: spread)
        })
    }

    private var horizontalPageReaderView: some View {
        AnimatedReaderPager(selection: pagerSelection(spread: false), count: readerPages.count,
                            identity: AnyHashable(layoutRestoration.token), animateChanges: !isRestoringPosition,
                            tapMode: storage.readerConfig.effectiveTapMode,
                            transitionStyle: storage.readerConfig.effectivePageTransitionStyle,
                            tapCancelToken: pagerTapCancelToken,
                            onTap: { handlePageTap($0, spread: false) },
                            onBoundarySwipe: { turnPage(backward: $0, spread: false) }) { index in
            if readerPages.indices.contains(index) {
                pageContent(readerPages[index], number: index + 1)
            }
        }
        .onAppear { restorePageFromParagraphIfNeeded(); finishPaginatedRestoration() }
    }

    private var duoBookSpreadReaderView: some View {
        Group {
            if showDuoSidebarTOC {
                let sidebarAccent = AppPalette.readerAccent(isDarkTheme: storage.readerConfig.theme.isDark)
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Text("目录")
                                .font(.headline)
                                .foregroundColor(storage.readerConfig.theme.textColor)
                            Spacer()
                            Button("收起") { setDuoSidebar(false) }
                                .foregroundColor(sidebarAccent)
                        }.padding(12)
                        Divider()
                        ScrollViewReader { proxy in
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 0) {
                                    ForEach(chapters) { chapter in
                                        Button {
                                            switchChapter(to: chapter.index, proxy: nil)
                                        } label: {
                                            Text(chapter.title)
                                                .font(.system(size: 13, weight: chapter.index == currentChapterIndex ? .bold : .regular))
                                                .foregroundColor(chapter.index == currentChapterIndex ? sidebarAccent : storage.readerConfig.theme.textColor)
                                                .lineLimit(2)
                                                .padding(12)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                        }
                                        .id(chapter.index)
                                    }
                                }
                            }
                            .onAppear { proxy.scrollTo(currentChapterIndex, anchor: .center) }
                            .onChange(of: currentChapterIndex) { proxy.scrollTo($0, anchor: .center) }
                        }
                    }
                    .frame(width: ReaderLayoutPolicy.sidebarWidth(availableWidth: readingAreaSize.width))
                    Divider()
                    verticalScrollReaderView
                }
            } else {
                AnimatedReaderPager(selection: pagerSelection(spread: true), count: (readerPages.count + 1) / 2,
                                    identity: AnyHashable(layoutRestoration.token), animateChanges: !isRestoringPosition,
                                    tapMode: storage.readerConfig.effectiveTapMode,
                                    transitionStyle: storage.readerConfig.effectivePageTransitionStyle,
                                    tapCancelToken: pagerTapCancelToken,
                                    onTap: { handlePageTap($0, spread: true) },
                                    onBoundarySwipe: { turnPage(backward: $0, spread: true) }) { spread in
                    if readerPages.indices.contains(spread * 2) {
                        HStack(spacing: 0) {
                            pageContent(readerPages[spread * 2], number: spread * 2 + 1)
                            if storage.readerConfig.effectiveShowDuoSpine { duoCenterHingeCrease }
                            else { storage.readerConfig.theme.textColor.opacity(0.1).frame(width: 1) }
                            if spread * 2 + 1 < readerPages.count {
                                pageContent(readerPages[spread * 2 + 1], number: spread * 2 + 2)
                            } else {
                                Text("本章完").font(.caption)
                                    .foregroundColor(storage.readerConfig.theme.textColor.opacity(0.4))
                                    .frame(width: pageViewportSize.width, height: readingAreaSize.height)
                            }
                        }
                        .background(storage.readerConfig.theme.backgroundColor)
                    }
                }
                .onAppear { restorePageFromParagraphIfNeeded(); finishPaginatedRestoration() }
            }
        }
    }

    private func setDuoSidebar(_ visible: Bool) {
        // Lock progress before the outgoing subtree can send visibility callbacks.
        isRestoringPosition = true
        showDuoSidebarTOC = visible
        updateReaderViewport(activeViewportSize, force: true)
    }

    private var duoCenterHingeCrease: some View {
        let isDark = storage.readerConfig.theme.isDark
        return ZStack {
            LinearGradient(
                colors: isDark ? [
                    Color.clear,
                    Color.black.opacity(0.22),
                    Color.black.opacity(0.52),
                    Color(red: 0.84, green: 0.68, blue: 0.42).opacity(0.14),
                    Color.black.opacity(0.24),
                    Color.clear
                ] : [
                    Color.clear,
                    Color(red: 0.34, green: 0.24, blue: 0.12).opacity(0.06),
                    Color(red: 0.24, green: 0.16, blue: 0.08).opacity(0.18),
                    Color.white.opacity(0.26),
                    Color(red: 0.34, green: 0.24, blue: 0.12).opacity(0.09),
                    Color.clear
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            Rectangle()
                .fill(isDark ? Color.black.opacity(0.45) : Color(red: 0.38, green: 0.27, blue: 0.14).opacity(0.16))
                .frame(width: 0.8)
        }
        .frame(width: 18)
    }

    // MARK: - Floating TTS Control Bar (with Neural Voice Actor Selector)
    private var ttsModeSubtitle: String {
        switch speech.expressiveStyle {
        case .multiRoleDrama:
            return "多角色剧场 · 旁白:\(speech.selectedVoice.shortName) / 男女对白自动分角"
        case .emotionalSingleVoice:
            return "情感演绎 · 对白与情绪语调自适应"
        case .flat:
            return "标准播讲 · \(speech.selectedVoice.shortName)"
        }
    }

    private var readerHUDPrimaryInk: Color {
        storage.readerConfig.theme.isDark ? Color.white : Color(red: 0.118, green: 0.098, blue: 0.086)
    }

    private var readerHUDSecondaryInk: Color {
        storage.readerConfig.theme.isDark ? Color.white.opacity(0.68) : Color(red: 0.420, green: 0.373, blue: 0.337)
    }

    private var readerHUDChipFill: Color {
        storage.readerConfig.theme.isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.06)
    }

    private var readerHUDChipStroke: Color {
        storage.readerConfig.theme.isDark ? Color.white.opacity(0.20) : Color.black.opacity(0.08)
    }

    private var readerHUDAccent: Color {
        AppPalette.readerAccent(isDarkTheme: storage.readerConfig.theme.isDark)
    }

    private var readerHUDSolidAccent: Color {
        AppPalette.readerSolidAccentFill(isDarkTheme: storage.readerConfig.theme.isDark)
    }

    private var ttsControlOverlay: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    ZStack {
                        Circle()
                            .fill(readerHUDChipFill)
                            .frame(width: 28, height: 28)
                        SpeechWaveformView(
                            isActive: speech.isSpeaking && !speech.isPaused && ownsSpeech,
                            barColor: readerHUDAccent,
                            barCount: 4
                        )
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("智能剧场 · 第 \(min(speech.currentParagraphIndex + 1, max(1, formattedParagraphs.count)))/\(max(1, formattedParagraphs.count)) 段")
                                .font(AppTypography.label(size: 12, bold: true, relativeTo: .caption))
                                .foregroundColor(readerHUDPrimaryInk)
                                .lineLimit(1)
                            if !speech.activeSpeakerLabel.isEmpty {
                                Text(speech.activeSpeakerLabel)
                                    .font(.system(size: 9.5, weight: .bold))
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(readerHUDAccent.opacity(0.16))
                                    .foregroundColor(readerHUDAccent)
                                    .clipShape(Capsule())
                            }
                        }
                        Text(ttsModeSubtitle)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(readerHUDSecondaryInk)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if case .endOfChapter = speech.sleepTimerMode {
                    Text("播完本章")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(readerHUDAccent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(readerHUDChipFill)
                        .clipShape(Capsule())
                } else if let mins = speech.sleepTimerMinutes {
                    Text("定时 \(mins)m")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(readerHUDAccent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(readerHUDChipFill)
                        .clipShape(Capsule())
                }
                Button {
                    showFullScreenTTS = true
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(readerHUDPrimaryInk)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(readerHUDChipFill))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("全屏听书")

                Button {
                    speech.stop()
                    showTTSBar = false
                    showFullScreenTTS = false
                    pendingListenStart = false
                    pendingTTSCarryOver = false
                    pendingTTSPaused = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(readerHUDSecondaryInk)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(readerHUDChipFill))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭听书")
            }

            if activeViewportSize.width < 460 {
                HStack(spacing: 16) { ttsPlaybackControls; Spacer() }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) { ttsSettingsControls }
                }
            } else {
                HStack(spacing: 12) { ttsPlaybackControls; Spacer(); ttsSettingsControls }
            }
        }
        .padding(14)
        .appleOpaqueReaderHUD(cornerRadius: 20)
        .padding(.horizontal, 16)
    }

    /// Optional full-screen immersive listening player (`09-听书.png` style) expanded from the floating TTS bar.
    private var fullScreenListeningSheet: some View {
        let totalParas = max(1, formattedParagraphs.count)
        let curPara = min(speech.currentParagraphIndex, totalParas - 1)
        let progress = Double(curPara + 1) / Double(totalParas)
        let currentLine = formattedParagraphs.indices.contains(curPara) ? formattedParagraphs[curPara] : ""
        let nextLine = formattedParagraphs.indices.contains(curPara + 1) ? formattedParagraphs[curPara + 1] : ""

        return GeometryReader { geo in
            let wide = geo.size.width >= 560
            let safeTop = max(16, geo.safeAreaInsets.top + 10)
            let safeBottom = max(20, geo.safeAreaInsets.bottom + 12)
            let safeTrailing = max(geo.safeAreaInsets.trailing, measuredCoverTrailingInset)
            let horizontalPad: CGFloat = wide ? 36 : 20

            ZStack {
                ImmersiveHeader(
                    coverUrl: book.coverUrl,
                    fallbackSeed: book.title,
                    minHeight: geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom
                ) {
                    Color.clear
                }
                .ignoresSafeArea()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 20) {
                        HStack {
                            GlassPillButton(title: "收起", glyph: .back, height: 38, accessibilityLabel: "收起全屏听书") {
                                showFullScreenTTS = false
                            }
                            Spacer()
                            if case .endOfChapter = speech.sleepTimerMode {
                                Text("播完本章停止")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(AppPalette.immersiveHighlight)
                            } else if let mins = speech.sleepTimerMinutes {
                                Text("定时 \(mins) 分钟")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(AppPalette.immersiveHighlight)
                            }
                        }

                        Spacer(minLength: 8)

                        if wide {
                            HStack(alignment: .center, spacing: 36) {
                                Cover3D(
                                    title: book.title,
                                    author: book.author,
                                    coverUrl: book.coverUrl,
                                    width: min(200, max(120, geo.size.height * 0.38)),
                                    height: min(280, max(168, geo.size.height * 0.53)),
                                    elevation: .hero
                                )
                                fullScreenTTSDetailsColumn(
                                    currentLine: currentLine,
                                    nextLine: nextLine,
                                    progress: progress
                                )
                            }
                        } else {
                            VStack(spacing: 22) {
                                Cover3D(
                                    title: book.title,
                                    author: book.author,
                                    coverUrl: book.coverUrl,
                                    width: 150,
                                    height: 210,
                                    elevation: .hero
                                )
                                fullScreenTTSDetailsColumn(
                                    currentLine: currentLine,
                                    nextLine: nextLine,
                                    progress: progress
                                )
                            }
                        }

                        Spacer(minLength: 8)
                    }
                    .padding(.top, safeTop)
                    .padding(.bottom, safeBottom)
                    .padding(.leading, horizontalPad)
                    .padding(.trailing, horizontalPad + safeTrailing)
                    .frame(minHeight: geo.size.height)
                }
                .ignoresSafeArea()
            }
        }
    }

    private func fullScreenTTSDetailsColumn(
        currentLine: String,
        nextLine: String,
        progress: Double
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(storage.readerConfig.effectiveChineseConversion.convert(book.title))
                .font(AppTypography.displayTitle(size: 30, relativeTo: .title))
                .foregroundColor(.white)
                .lineLimit(2)

            if let ch = currentChapter {
                Text(storage.readerConfig.effectiveChineseConversion.convert(ch.title))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(AppPalette.immersiveHighlight)
                    .lineLimit(1)
            }

            VStack(alignment: .leading, spacing: 8) {
                if !currentLine.isEmpty {
                    Text(currentLine)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(.white)
                        .lineLimit(3)
                }
                if !nextLine.isEmpty {
                    Text(nextLine)
                        .font(.system(size: 14))
                        .foregroundColor(Color.white.opacity(0.55))
                        .lineLimit(2)
                }
            }
            .padding(.vertical, 6)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.22))
                        .frame(height: 4)
                    Capsule()
                        .fill(AppPalette.immersiveHighlight)
                        .frame(width: max(12, geo.size.width * progress), height: 4)
                }
            }
            .frame(height: 4)

            HStack(spacing: 12) {
                GlassPillButton(title: "上一章", height: 44, accessibilityLabel: "上一章") {
                    if currentChapterIndex > 0 {
                        switchChapter(to: currentChapterIndex - 1, proxy: nil, autoContinueTTS: true)
                    }
                }
                .disabled(currentChapterIndex <= 0)

                Button {
                    if speech.isSpeaking && ownsSpeech {
                        speech.togglePlayPause(paragraphs: formattedParagraphs, currentIndex: currentParagraphIndex)
                    } else {
                        beginListeningHere()
                    }
                } label: {
                    Text((speech.isSpeaking && !speech.isPaused) ? "暂停" : "播放")
                        .frame(minWidth: 72)
                }
                .buttonStyle(.yunJuanImmersivePrimary)

                GlassPillButton(title: "下一章", height: 44, accessibilityLabel: "下一章") {
                    if currentChapterIndex < chapters.count - 1 {
                        switchChapter(to: currentChapterIndex + 1, proxy: nil, autoContinueTTS: true)
                    }
                }
                .disabled(currentChapterIndex >= chapters.count - 1)
            }
            .padding(.top, 4)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    Menu {
                        Button("关闭定时") { speech.setSleepTimerMode(.off) }
                        Button("15 分钟后停止") { speech.setSleepTimerMode(.minutes(15)) }
                        Button("30 分钟后停止") { speech.setSleepTimerMode(.minutes(30)) }
                        Button("60 分钟后停止") { speech.setSleepTimerMode(.minutes(60)) }
                        Divider()
                        Button("播完本章停止") { speech.setSleepTimerMode(.endOfChapter) }
                    } label: {
                        Text("定时")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 16)
                            .frame(height: 40)
                            .background(Capsule().fill(Color.white.opacity(0.16)))
                            .overlay(Capsule().stroke(Color.white.opacity(0.28), lineWidth: 1))
                    }

                    Menu {
                        ForEach([Float(0.8), Float(1.0), Float(1.25), Float(1.5)], id: \.self) { rate in
                            Button(String(format: "%.2gx 语速", rate)) { speech.setRate(rate) }
                        }
                    } label: {
                        Text(String(format: "语速 %.2gx", speech.speechRateMultiplier))
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 16)
                            .frame(height: 40)
                            .background(Capsule().fill(Color.white.opacity(0.16)))
                            .overlay(Capsule().stroke(Color.white.opacity(0.28), lineWidth: 1))
                    }

                    GlassPillButton(title: "声线工坊", height: 40, accessibilityLabel: "打开声线工坊") {
                        pendingSheetAfterFullScreenTTS = .ttsIntelligence
                        showFullScreenTTS = false
                    }

                    GlassPillButton(title: "目录", height: 40, accessibilityLabel: "打开章节目录") {
                        pendingSheetAfterFullScreenTTS = .chapterList
                        showFullScreenTTS = false
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var ttsPlaybackControls: some View {
        Button {
            speech.skipPrevious()
        } label: {
            Image(systemName: "backward.end.fill")
                .font(.system(size: 15))
                .foregroundColor(readerHUDPrimaryInk)
                .frame(width: 34, height: 34)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("上一段")

        Button {
            if speech.isSpeaking && ownsSpeech {
                speech.togglePlayPause(paragraphs: formattedParagraphs, currentIndex: currentParagraphIndex)
            } else {
                beginListeningHere()
            }
        } label: {
            ZStack {
                Circle()
                    .fill(readerHUDSolidAccent)
                    .frame(width: 38, height: 38)
                if speech.isLoadingAudio {
                    ProgressView()
                        .tint(.white)
                        .scaleEffect(0.75)
                } else {
                    Image(systemName: (speech.isSpeaking && !speech.isPaused) ? "pause.fill" : "play.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.white)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel((speech.isSpeaking && !speech.isPaused) ? "暂停听书" : "播放听书")

        Button {
            speech.skipNext()
        } label: {
            Image(systemName: "forward.end.fill")
                .font(.system(size: 15))
                .foregroundColor(readerHUDPrimaryInk)
                .frame(width: 34, height: 34)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("下一段")
    }

    @ViewBuilder
    private var ttsSettingsControls: some View {
        Menu {
            ForEach(SpeechExpressiveStyle.allCases) { style in
                Button {
                    speech.setExpressiveStyle(style)
                } label: {
                    HStack {
                        Text(style.displayName)
                        if speech.expressiveStyle == style {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "theatermasks.fill")
                    .font(.system(size: 10))
                Text(speech.expressiveStyle.shortName)
                    .font(.system(size: 11, weight: .semibold))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(readerHUDChipFill)
            .foregroundColor(readerHUDPrimaryInk)
            .clipShape(Capsule())
        }

        Menu {
            ForEach(NeuralVoiceActor.allCases) { actor in
                Button {
                    speech.setVoice(actor)
                } label: {
                    HStack {
                        Text(actor.displayName)
                        if speech.selectedVoice == actor {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "person.wave.2.fill")
                    .font(.system(size: 10))
                Text(speech.selectedVoice.shortName)
                    .font(.system(size: 11, weight: .semibold))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(readerHUDChipFill)
            .foregroundColor(readerHUDAccent)
            .clipShape(Capsule())
        }

        Menu {
            ForEach([Float(0.8), Float(1.0), Float(1.25), Float(1.5)], id: \.self) { rate in
                Button(String(format: "%.2gx 语速", rate)) {
                    speech.setRate(rate)
                }
            }
        } label: {
            Text(String(format: "%.2gx", speech.speechRateMultiplier))
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(readerHUDChipFill)
                .foregroundColor(readerHUDPrimaryInk)
                .clipShape(Capsule())
        }

        Menu {
            Button("关闭定时") { speech.setSleepTimerMode(.off) }
            Button("15 分钟后停止") { speech.setSleepTimerMode(.minutes(15)) }
            Button("30 分钟后停止") { speech.setSleepTimerMode(.minutes(30)) }
            Button("60 分钟后停止") { speech.setSleepTimerMode(.minutes(60)) }
            Divider()
            Button("播完本章停止") { speech.setSleepTimerMode(.endOfChapter) }
        } label: {
            Image(systemName: "timer")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(readerHUDPrimaryInk)
                .frame(width: 30, height: 30)
                .background(Circle().fill(readerHUDChipFill))
        }

        Button {
            showTTSIntelligence = true
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 10))
                Text("工坊")
                    .font(.system(size: 11, weight: .bold))
            }
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Capsule().fill(readerHUDSolidAccent))
            .foregroundColor(.white)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Top HUD Bar (Apple Books Floating Liquid Glass)
    private var topBar: some View {
        let isFloatingCoverPill = measuredCoverTrailingInset > 0
        let showBookmarkText = !isFloatingCoverPill && activeViewportSize.width >= 420
        let isCurrentBookmarked = notesStore.isBookmarked(
            book: book,
            chapterIndex: currentChapterIndex,
            paragraphIndex: currentParagraphIndex
        )
        return HStack(spacing: 10) {
            Button {
                saveProgress(force: true)
                dismiss()
            } label: {
                AppIconView(.back, size: AppIconSize.button)
                    .foregroundColor(readerHUDPrimaryInk)
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("返回")

            VStack(alignment: .leading, spacing: 2) {
                Text(storage.readerConfig.effectiveChineseConversion.convert(book.title))
                    .font(AppTypography.bookTitle(size: 15.5, relativeTo: .headline))
                    .foregroundColor(readerHUDPrimaryInk)
                    .lineLimit(1)
                if let ch = currentChapter {
                    Text(storage.readerConfig.effectiveChineseConversion.convert(ch.title))
                        .font(AppTypography.label(size: 11.5, bold: false, relativeTo: .caption))
                        .foregroundColor(readerHUDSecondaryInk)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            // Bookmark quick toggle
            Button {
                Haptics.light()
                let excerpt = formattedParagraphs.indices.contains(currentParagraphIndex)
                    ? formattedParagraphs[currentParagraphIndex]
                    : (currentChapter?.title ?? book.title)
                let added = notesStore.toggleBookmark(
                    book: book,
                    chapterIndex: currentChapterIndex,
                    chapterTitle: currentChapter?.title ?? "第 \(currentChapterIndex + 1) 章",
                    paragraphIndex: currentParagraphIndex,
                    excerpt: excerpt
                )
                showTOCNotice(added ? "已添加书签" : "已移除书签")
            } label: {
                Group {
                    if showBookmarkText {
                        HStack(spacing: 5) {
                            if isCurrentBookmarked {
                                Image(systemName: "bookmark.fill")
                                    .font(.system(size: 12, weight: .semibold))
                            } else {
                                AppIconView(.bookmark, size: 15)
                            }
                            Text(isCurrentBookmarked ? "已签" : "书签")
                                .font(AppTypography.label(size: 13, bold: true, relativeTo: .footnote))
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundColor(isCurrentBookmarked ? readerHUDAccent : readerHUDPrimaryInk)
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .background(Capsule().fill(readerHUDChipFill))
                        .overlay(Capsule().stroke(readerHUDChipStroke, lineWidth: 0.9))
                    } else {
                        Group {
                            if isCurrentBookmarked {
                                Image(systemName: "bookmark.fill")
                                    .font(.system(size: 14, weight: .semibold))
                            } else {
                                AppIconView(.bookmark, size: 17)
                            }
                        }
                        .foregroundColor(isCurrentBookmarked ? readerHUDAccent : readerHUDPrimaryInk)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(readerHUDChipFill))
                        .overlay(Circle().stroke(readerHUDChipStroke, lineWidth: 0.9))
                    }
                }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isCurrentBookmarked ? "取消书签" : "添加书签")

            // More Button: toggles in-app Liquid Glass popover (avoids system Menu colliding with Duo clock/battery status area)
            Button {
                Haptics.light()
                withAnimation(.easeOut(duration: 0.18)) {
                    if showMorePopoverMenu {
                        closeMorePopoverMenu()
                    } else {
                        moreMenuExpandedCache = false
                        moreMenuExpandedAutoRead = false
                        showMorePopoverMenu = true
                    }
                }
            } label: {
                AppIconView(.more, size: AppIconSize.button)
                    .foregroundColor(showMorePopoverMenu ? readerHUDAccent : readerHUDPrimaryInk)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(showMorePopoverMenu ? readerHUDAccent.opacity(0.16) : readerHUDChipFill))
                    .overlay(Circle().stroke(showMorePopoverMenu ? readerHUDAccent.opacity(0.45) : readerHUDChipStroke, lineWidth: 0.9))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("更多")
        }
        .padding(.horizontal, isFloatingCoverPill ? 12 : 16)
        .padding(.vertical, isFloatingCoverPill ? 6 : 8)
        .appleOpaqueReaderHUD(cornerRadius: isFloatingCoverPill ? 24 : 26)
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private func closeMorePopoverMenu() {
        showMorePopoverMenu = false
        moreMenuExpandedCache = false
        moreMenuExpandedAutoRead = false
    }

    private func morePopoverActionRow(
        title: String,
        systemImage: String,
        isDestructive: Bool = false,
        trailingChevronExpanded: Bool? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            Haptics.light()
            action()
        } label: {
            HStack(spacing: 11) {
                Image(systemName: systemImage)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(isDestructive ? AppPalette.vermilion : readerHUDPrimaryInk)
                    .frame(width: 20)
                Text(title)
                    .font(AppTypography.label(size: 14, bold: false, relativeTo: .subheadline))
                    .foregroundColor(isDestructive ? AppPalette.vermilion : readerHUDPrimaryInk)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                if let expanded = trailingChevronExpanded {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(readerHUDSecondaryInk)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func morePopoverSubRow(
        title: String,
        systemImage: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            Haptics.light()
            closeMorePopoverMenu()
            action()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(readerHUDAccent)
                    .frame(width: 18)
                Text(title)
                    .font(AppTypography.label(size: 13, bold: false, relativeTo: .footnote))
                    .foregroundColor(readerHUDPrimaryInk)
                    .lineLimit(1)
                Spacer(minLength: 6)
            }
            .padding(.leading, 34)
            .padding(.trailing, 16)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var readerMorePopoverCard: some View {
        let noteTotal = notesStore.bookmarks(for: book).count + notesStore.highlights(for: book).count
        let remainingChapters = max(0, chapters.count - currentChapterIndex)
        let cardWidth: CGFloat = min(256, max(210, activeViewportSize.width - 36))
        let maxCardHeight: CGFloat = min(460, max(240, activeViewportSize.height - 170))
        let menuItems = VStack(alignment: .leading, spacing: 0) {
                if isDuoSpreadActive && !isLoading && errorMessage == nil {
                    morePopoverActionRow(
                        title: showDuoSidebarTOC ? "返回双页阅读" : "展开侧边目录栏",
                        systemImage: showDuoSidebarTOC ? "books.vertical.fill" : "sidebar.left"
                    ) {
                        closeMorePopoverMenu()
                        withAnimation(.easeInOut(duration: 0.2)) {
                            setDuoSidebar(!showDuoSidebarTOC)
                            showHUD = false
                        }
                    }
                    Divider().opacity(0.35).padding(.horizontal, 14)
                }

                if !isLocalBook {
                    if isCachingChapters {
                        morePopoverActionRow(
                            title: "停止离线缓存",
                            systemImage: "stop.circle.fill",
                            isDestructive: true
                        ) {
                            closeMorePopoverMenu()
                            cacheRunID = UUID()
                            activeCacheTask?.cancel()
                            isCachingChapters = false
                            cacheProgressText = "已暂停缓存"
                        }
                    } else {
                        morePopoverActionRow(
                            title: "离线缓存",
                            systemImage: "arrow.down.circle",
                            trailingChevronExpanded: moreMenuExpandedCache
                        ) {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                moreMenuExpandedCache.toggle()
                                if moreMenuExpandedCache { moreMenuExpandedAutoRead = false }
                            }
                        }
                        if moreMenuExpandedCache {
                            VStack(alignment: .leading, spacing: 0) {
                                morePopoverSubRow(title: "缓存后 30 章", systemImage: "arrow.down.circle") {
                                    startCaching(scope: .nextCount(30))
                                }
                                morePopoverSubRow(title: "缓存后 100 章", systemImage: "arrow.down.circle.fill") {
                                    startCaching(scope: .nextCount(100))
                                }
                                morePopoverSubRow(title: "缓存后续全部（\(remainingChapters)章）", systemImage: "tray.and.arrow.down.fill") {
                                    startCaching(scope: .allRemaining)
                                }
                                morePopoverSubRow(title: "全本完整缓存（共\(chapters.count)章）", systemImage: "books.vertical.fill") {
                                    startCaching(scope: .entireBook)
                                }
                            }
                            .padding(.bottom, 4)
                            .background(readerHUDChipFill.opacity(0.65))
                        }
                    }

                    morePopoverActionRow(
                        title: "刷新当前章节",
                        systemImage: "arrow.clockwise"
                    ) {
                        closeMorePopoverMenu()
                        if chapters.isEmpty {
                            initializeReader()
                        } else {
                            loadCurrentChapterContent(forceRefresh: true)
                        }
                    }
                    Divider().opacity(0.35).padding(.horizontal, 14)
                }

                morePopoverActionRow(
                    title: "书签与批注（\(noteTotal)）",
                    systemImage: "books.vertical"
                ) {
                    closeMorePopoverMenu()
                    showBookmarksAndNotes = true
                }

                morePopoverActionRow(
                    title: "书内全文搜索",
                    systemImage: "magnifyingglass"
                ) {
                    closeMorePopoverMenu()
                    showInBookSearch = true
                }

                if formattedParagraphs.indices.contains(currentParagraphIndex) {
                    morePopoverActionRow(
                        title: "摘录当前段 / 词典查词",
                        systemImage: "highlighter"
                    ) {
                        closeMorePopoverMenu()
                        annotatingParagraph = AnnotatedParagraphTarget(
                            index: currentParagraphIndex,
                            text: formattedParagraphs[currentParagraphIndex]
                        )
                    }
                }

                Divider().opacity(0.35).padding(.horizontal, 14)

                if isAutoReading {
                    morePopoverActionRow(
                        title: "停止自动阅读",
                        systemImage: "pause.circle",
                        isDestructive: true
                    ) {
                        closeMorePopoverMenu()
                        stopAutoRead()
                    }
                } else {
                    morePopoverActionRow(
                        title: "开启自动阅读（解放双手）",
                        systemImage: "play.circle",
                        trailingChevronExpanded: moreMenuExpandedAutoRead
                    ) {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            moreMenuExpandedAutoRead.toggle()
                            if moreMenuExpandedAutoRead { moreMenuExpandedCache = false }
                        }
                    }
                    if moreMenuExpandedAutoRead {
                        VStack(alignment: .leading, spacing: 0) {
                            morePopoverSubRow(title: "较快（4 秒/步）", systemImage: "hare") {
                                startAutoRead(interval: 4.0)
                            }
                            morePopoverSubRow(title: "舒适（6 秒/步）", systemImage: "figure.walk") {
                                startAutoRead(interval: 6.0)
                            }
                            morePopoverSubRow(title: "悠闲（10 秒/步）", systemImage: "cup.and.saucer") {
                                startAutoRead(interval: 10.0)
                            }
                            morePopoverSubRow(title: "慢读（15 秒/步）", systemImage: "tortoise") {
                                startAutoRead(interval: 15.0)
                            }
                        }
                        .padding(.bottom, 4)
                        .background(readerHUDChipFill.opacity(0.65))
                    }
                }
            }
            .padding(.vertical, 6)

        return ViewThatFits(in: .vertical) {
            menuItems
            ScrollView(showsIndicators: false) {
                menuItems
            }
            .frame(maxHeight: maxCardHeight)
        }
        .frame(width: cardWidth)
        .appleOpaqueReaderHUD(cornerRadius: 22)
        .shadow(color: Color.black.opacity(storage.readerConfig.theme.isDark ? 0.42 : 0.16), radius: 20, x: 0, y: 10)
    }

    // MARK: - Bottom HUD Bar (Apple Books Floating Liquid Glass)
    @ViewBuilder
    private func bottomHUDItem(
        glyph: AppIconGlyph,
        title: String,
        isActive: Bool = false,
        activeColor: Color? = nil,
        horizontal: Bool
    ) -> some View {
        let fg: Color = isActive ? (activeColor ?? readerHUDAccent) : readerHUDPrimaryInk
        if horizontal {
            HStack(spacing: 6) {
                AppIconView(glyph, size: 17)
                Text(title)
                    .font(AppTypography.label(size: 13.5, bold: isActive, relativeTo: .footnote))
            }
            .foregroundColor(fg)
            .fixedSize(horizontal: true, vertical: false)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        } else {
            VStack(spacing: 4) {
                AppIconView(glyph, size: AppIconSize.button)
                Text(title)
                    .font(AppTypography.label(size: 11, bold: isActive, relativeTo: .caption2))
            }
            .foregroundColor(fg)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
    }

    private var bottomBar: some View {
        let isWideHUD = activeViewportSize.width >= 560
        let displayIndex = scrubbingChapterIndex.map { max(0, min(max(0, chapters.count - 1), Int($0.rounded()))) } ?? currentChapterIndex
        let displayPct = chapters.isEmpty ? 0 : min(100, Int((Double(displayIndex + 1) / Double(chapters.count)) * 100))
        let displayChapterTitle = chapters.indices.contains(displayIndex)
            ? storage.readerConfig.effectiveChineseConversion.convert(chapters[displayIndex].title)
            : (currentChapter.map { storage.readerConfig.effectiveChineseConversion.convert($0.title) } ?? "")

        return VStack(spacing: isWideHUD ? 10 : 8) {
            if !isWideHUD && !chapters.isEmpty {
                HStack(spacing: 6) {
                    Text(displayChapterTitle)
                        .font(AppTypography.label(size: 12, bold: true, relativeTo: .caption))
                        .foregroundColor(readerHUDPrimaryInk)
                        .lineLimit(1)
                    Spacer()
                    Text("\(displayIndex + 1)/\(chapters.count) · \(displayPct)%")
                        .font(AppTypography.label(size: 11.5, bold: true, relativeTo: .caption))
                        .foregroundColor(readerHUDAccent)
                        .monospacedDigit()
                }
                .padding(.horizontal, 18)
            }

            HStack(spacing: 12) {
                Button {
                    if currentChapterIndex > 0 {
                        switchChapter(to: currentChapterIndex - 1, proxy: nil)
                    }
                } label: {
                    Text("上一章")
                        .font(AppTypography.label(size: 13, bold: true, relativeTo: .footnote))
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundColor(readerHUDPrimaryInk)
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .background(Capsule().fill(readerHUDChipFill))
                        .overlay(Capsule().stroke(readerHUDChipStroke, lineWidth: 0.9))
                }
                .buttonStyle(.plain)
                .disabled(currentChapterIndex <= 0)
                .opacity(currentChapterIndex <= 0 ? 0.38 : 1)

                if chapters.count > 1 {
                    Slider(
                        value: Binding(
                            get: { scrubbingChapterIndex ?? Double(currentChapterIndex) },
                            set: { newVal in
                                scrubbingChapterIndex = newVal
                            }
                        ),
                        in: 0...Double(max(1, chapters.count - 1)),
                        step: 1,
                        onEditingChanged: { editing in
                            if !editing, let pending = scrubbingChapterIndex {
                                let target = max(0, min(chapters.count - 1, Int(pending.rounded())))
                                scrubbingChapterIndex = nil
                                if target != currentChapterIndex {
                                    switchChapter(to: target, proxy: nil)
                                }
                            }
                        }
                    )
                    .tint(readerHUDAccent)
                } else {
                    Spacer()
                }

                Button {
                    if currentChapterIndex < chapters.count - 1 {
                        switchChapter(to: currentChapterIndex + 1, proxy: nil)
                    }
                } label: {
                    Text("下一章")
                        .font(AppTypography.label(size: 13, bold: true, relativeTo: .footnote))
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundColor(readerHUDPrimaryInk)
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .background(Capsule().fill(readerHUDChipFill))
                        .overlay(Capsule().stroke(readerHUDChipStroke, lineWidth: 0.9))
                }
                .buttonStyle(.plain)
                .disabled(currentChapterIndex >= chapters.count - 1)
                .opacity(currentChapterIndex >= chapters.count - 1 ? 0.38 : 1)

                if isWideHUD && !chapters.isEmpty {
                    Text("\(displayIndex + 1)/\(chapters.count) · \(displayPct)%")
                        .font(AppTypography.label(size: 12, bold: false, relativeTo: .caption))
                        .foregroundColor(readerHUDSecondaryInk)
                        .monospacedDigit()
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .padding(.horizontal, 16)

            Rectangle()
                .fill(readerHUDChipStroke)
                .frame(height: 0.7)

            HStack {
                Spacer()
                Button {
                    showChapterList = true
                } label: {
                    bottomHUDItem(glyph: .toc, title: "目录", horizontal: isWideHUD)
                }
                .buttonStyle(.plain)
                Spacer()
                Button {
                    Haptics.medium()
                    beginListeningHere()
                } label: {
                    bottomHUDItem(
                        glyph: .listen,
                        title: "听书",
                        isActive: speech.isSpeaking && ownsSpeech,
                        horizontal: isWideHUD
                    )
                }
                .buttonStyle(.plain)
                Spacer()
                if isLocalBook {
                    Button {
                        showBookmarksAndNotes = true
                    } label: {
                        bottomHUDItem(glyph: .bookmark, title: "批注", horizontal: isWideHUD)
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        showChangeSource = true
                    } label: {
                        bottomHUDItem(glyph: .swap, title: "换源", horizontal: isWideHUD)
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Button {
                    if isAutoReading {
                        stopAutoRead()
                    } else {
                        startAutoRead(interval: autoReadIntervalSeconds)
                    }
                } label: {
                    bottomHUDItem(
                        glyph: .auto,
                        title: isAutoReading ? "暂停" : "自动",
                        isActive: isAutoReading,
                        horizontal: isWideHUD
                    )
                }
                .buttonStyle(.plain)
                Spacer()
                Button {
                    Haptics.selection()
                    if storage.readerConfig.theme.isDark {
                        storage.readerConfig.theme = .sepia
                    } else {
                        storage.readerConfig.theme = .darkGray
                    }
                    storage.saveConfig()
                } label: {
                    bottomHUDItem(
                        glyph: .night,
                        title: storage.readerConfig.theme.isDark ? "日间" : "夜间",
                        isActive: storage.readerConfig.theme.isDark,
                        horizontal: isWideHUD
                    )
                }
                .buttonStyle(.plain)
                Spacer()
                Button {
                    Haptics.light()
                    showSettings = true
                } label: {
                    bottomHUDItem(glyph: .type, title: "排版", horizontal: isWideHUD)
                }
                .buttonStyle(.plain)
                Spacer()
            }
            .padding(.bottom, 2)
        }
        .padding(.top, 14)
        .padding(.bottom, 8)
        .appleOpaqueReaderHUD(cornerRadius: 26)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    // MARK: - Logic
    /// True when the TTS engine is idle, or is currently reading THIS book
    private var ownsSpeech: Bool {
        guard speech.isSpeaking, let ctx = speech.context else { return true }
        return ctx.book.title == book.title && ctx.book.author == book.author
    }

    /// Explicit "listen here" intent (听书 button / play in the floating TTS bar).
    /// Takes ownership away from any other book or chapter before new audio is loaded.
    private func beginListeningHere() {
        stopAutoRead()
        showHUD = false
        showTTSBar = true
        pendingTTSCarryOver = false
        pendingTTSPaused = false
        guard !chapters.isEmpty else {
            // TOC still loading: remember the intent and start as soon as the chapter exists.
            pendingListenStart = true
            return
        }
        if speech.isSpeaking {
            let sameChapter = speech.context?.book.id == book.id
                && speech.context?.chapterIndex == currentChapterIndex
            if !sameChapter {
                // Another book (or another chapter) is being read aloud: stop it first.
                speech.stop()
            } else {
                setupSpeechCallbacks(force: true)
                if speech.isPaused {
                    speech.togglePlayPause(paragraphs: formattedParagraphs, currentIndex: currentParagraphIndex)
                }
                return
            }
        }
        // While the next chapter is still fetching, `formattedParagraphs` may still contain the
        // previous chapter — starting TTS now would read it under the new chapter's title/progress.
        guard PlaybackTransitionPolicy.canStartListening(loadedChapterURL: loadedContentChapterURL,
                                                         currentChapterURL: currentChapter?.url,
                                                         hasParagraphs: !formattedParagraphs.isEmpty)
        else {
            pendingListenStart = true
            return
        }
        setupSpeechCallbacks(force: true)
        speech.startReading(
            paragraphs: formattedParagraphs,
            fromIndex: max(0, min(currentParagraphIndex, formattedParagraphs.count - 1)),
            bookTitle: book.title,
            chapterTitle: currentChapter?.title
        )
        pendingListenStart = false
    }

    /// Attaches this reader page to the TTS engine. When another book is being read aloud in the
    /// background, the reader leaves it alone unless `force` is set (user tapped 听书 here).
    private func setupSpeechCallbacks(force: Bool = false) {
        if !force {
            guard ownsSpeech else { return }
            // Same book, but the engine is further ahead in the background: stay a passive
            // observer instead of stealing its context (the callbacks below would mis-map indices).
            if speech.isSpeaking, let ctx = speech.context, ctx.chapterIndex != currentChapterIndex {
                return
            }
        }
        if !chapters.isEmpty {
            speech.setContext(book: book, chapters: chapters, chapterIndex: currentChapterIndex)
        }
        speech.updateNowPlayingMetadata(
            bookTitle: book.title,
            chapterTitle: currentChapter?.title ?? book.title
        )
        speechAttachmentToken = speech.attachReader(
            onParagraphChanged: { idx in
                // Only the chapter that is actually being spoken may write progress. This stops
                // stale audio from another book/chapter from corrupting the current position.
                guard self.speech.context?.book.id == self.book.id,
                      self.speech.context?.chapterIndex == self.currentChapterIndex else { return }
                self.currentParagraphIndex = idx
                self.currentCharacterOffset = 0
                self.saveProgress()
                let pages = self.paginatedPages
                if let pageIdx = pages.firstIndex(where: { $0.contains(where: { $0.index == idx }) }) {
                    self.currentPageIndex = pageIdx
                    self.currentSpreadIndex = pageIdx / 2
                }
            },
            onChapterFinished: {
                guard !self.chapters.isEmpty,
                      self.speech.context?.book.id == self.book.id,
                      self.speech.context?.chapterIndex == self.currentChapterIndex else { return }
                if self.currentChapterIndex + 1 < self.chapters.count {
                    self.switchChapter(to: self.currentChapterIndex + 1, proxy: nil, autoContinueTTS: true)
                } else {
                    self.speech.stop()
                }
            }
        )
    }

    private func initializeReader() {
        reflowQueue.cancel()
        cacheRunID = UUID()
        chapterTurnBackward = nil
        chapterLanding.cancel()
        tocLoadTask?.cancel()
        tocRefreshTask?.cancel()
        chapterLoadTask?.cancel()
        loadTokens.beginChapterLoad()
        prefetchTask?.cancel()
        activeCacheTask?.cancel()
        pendingListenStart = false
        pendingTTSCarryOver = false
        pendingTTSPaused = false
        let loadID = loadTokens.beginTocLoad()
        let requestedBook = book
        isLoading = true
        loadingStatusMessage = nil
        errorMessage = nil

        storage.markBookAsRecentlyRead(book)
        let writeToken = storage.bookWriteToken(for: requestedBook)
        bookWriteToken = writeToken

        let source = storage.bookSources.first(where: { $0.bookSourceUrl == book.sourceUrl })
            ?? BookSource(bookSourceName: book.sourceName, bookSourceUrl: book.sourceUrl)

        // 1) Offline-first: a persisted TOC is enough to open every already-cached chapter.
        if let cachedToc = storage.loadCachedToc(for: requestedBook) {
            applyToc(cachedToc.chapters, consumeRelocation: true)
            isTocComplete = cachedToc.complete
            isLoading = false
            loadCurrentChapterContent()
            if !LocalBookStorage.isLocalBook(requestedBook) {
                refreshTocInBackground(book: requestedBook, source: source, loadID: loadID)
            }
            return
        }

        if LocalBookStorage.isLocalBook(requestedBook) {
            self.errorMessage = "未找到该本地藏书的离线文件，请重新导入"
            self.isLoading = false
            return
        }

        // 2) No local TOC yet: fetch it once from the network, then persist it for offline use.
        tocLoadTask = Task {
            do {
                let result = try await LegadoParser.shared.fetchToc(bookUrl: requestedBook.bookUrl, source: source)
                try Task.checkCancellation()
                await MainActor.run {
                    guard self.loadTokens.isCurrentTocLoad(loadID), self.book.bookUrl == requestedBook.bookUrl,
                          self.storage.acceptsBookWrite(writeToken) else { return }
                    if result.chapters.isEmpty {
                        self.errorMessage = "当前书源未能解析出目录，请点击「切换书源」"
                        self.isLoading = false
                        return
                    }
                    self.applyToc(result.chapters, consumeRelocation: true)
                    self.isTocComplete = result.complete
                    self.storage.saveCachedToc(for: requestedBook, chapters: result.chapters, complete: result.complete, writeToken: writeToken)
                    self.loadCurrentChapterContent()
                    if !result.complete {
                        self.showTOCNotice("目录可能不完整（已获取 \(result.chapters.count) 章）")
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                await MainActor.run {
                    guard self.loadTokens.isCurrentTocLoad(loadID) else { return }
                    self.errorMessage = "目录拉取失败，请点击「切换书源」或重试"
                    self.isLoading = false
                }
            }
        }
    }

    /// Installs a chapter list and re-locates the chapter that was being read.
    /// Returns true when the chapter at the current index now points at different content.
    @discardableResult
    private func applyToc(_ newChapters: [Chapter], consumeRelocation: Bool = false) -> Bool {
        guard !newChapters.isEmpty else { return false }
        let previousURL = currentChapter?.url
        let previousTitle = currentChapter?.title
        let previousIndex = currentChapterIndex

        chapters = newChapters
        book.totalChapters = newChapters.count

        // Source switch: re-locate by title in the new site's chapter numbering.
        if consumeRelocation, let relocateTitle = storage.consumePendingRelocation(for: book) {
            chapterLanding.cancel()
            currentCharacterOffset = 0
            let matched = ChapterTextFormatter.bestMatchIndex(title: relocateTitle, in: newChapters, nearIndex: previousIndex)
            currentChapterIndex = matched ?? min(max(0, previousIndex), newChapters.count - 1)
            currentPageIndex = 0
            currentSpreadIndex = 0
            visibleParagraphIndices.removeAll()
            targetRestoreParagraph = currentParagraphIndex > 0 ? currentParagraphIndex : nil
            isRestoringPosition = currentParagraphIndex > 0
            showTOCNotice(matched != nil ? "换源成功，已定位到「\(chapters[currentChapterIndex].title)」"
                                         : "新书源未找到同名章节，已定位到相近位置")
            return true
        }

        let resolved = ChapterTextFormatter.resolvedChapterIndex(
            in: newChapters,
            preferredURL: previousURL,
            preferredTitle: previousTitle,
            fallbackIndex: previousIndex
        )
        currentChapterIndex = resolved
        if previousURL == nil && resolved != previousIndex {
            currentParagraphIndex = 0
            currentCharacterOffset = 0
            targetRestoreParagraph = nil
        }
        let movedToDifferentChapter = previousURL.map { $0 != newChapters[resolved].url } ?? false
        if movedToDifferentChapter {
            chapterLanding.cancel()
            currentCharacterOffset = 0
            currentPageIndex = 0
            currentSpreadIndex = 0
            visibleParagraphIndices.removeAll()
            targetRestoreParagraph = nil
            isRestoringPosition = false
        }
        return movedToDifferentChapter
    }

    private func showTOCNotice(_ message: String) {
        withAnimation { restoreToastMessage = message }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
            withAnimation { self.restoreToastMessage = nil }
        }
    }

    /// Silently refreshes the TOC when the reader opened from the persisted snapshot.
    /// Failures keep the offline copy and never surface an error banner.
    private func refreshTocInBackground(book requestedBook: Book, source: BookSource, loadID: UUID) {
        let writeToken = storage.bookWriteToken(for: requestedBook)
        tocRefreshTask?.cancel()
        tocRefreshTask = Task {
            do {
                let result = try await LegadoParser.shared.fetchToc(bookUrl: requestedBook.bookUrl, source: source)
                try Task.checkCancellation()
                guard !result.chapters.isEmpty else { return }
                await MainActor.run {
                    guard self.loadTokens.isCurrentTocLoad(loadID), self.storage.acceptsBookWrite(writeToken),
                          TocUpdatePolicy.matchesRequest(currentSourceUrl: self.book.sourceUrl,
                                                         currentBookUrl: self.book.bookUrl,
                                                         requestedSourceUrl: requestedBook.sourceUrl,
                                                         requestedBookUrl: requestedBook.bookUrl),
                          TocUpdatePolicy.shouldAcceptRefresh(resultComplete: result.complete,
                                                              localChapterCount: self.chapters.count)
                    else { return }
                    self.isTocComplete = result.complete
                    let chapterChanged = self.applyToc(result.chapters)
                    self.storage.saveCachedToc(for: requestedBook, chapters: result.chapters, complete: result.complete, writeToken: writeToken)
                    if chapterChanged {
                        self.loadCurrentChapterContent()
                    } else {
                        self.setupSpeechCallbacks()
                    }
                }
            } catch {
                // Offline / site down: keep using the cached TOC.
            }
        }
    }

    private func jumpToLocation(chapterIndex: Int, paragraphIndex: Int) {
        quickActionParagraph = nil
        stopAutoRead()
        guard chapters.indices.contains(chapterIndex) else { return }
        let safePara = max(0, paragraphIndex)
        if chapterIndex == currentChapterIndex {
            let clamped = min(safePara, max(0, formattedParagraphs.count - 1))
            currentParagraphIndex = clamped
            currentCharacterOffset = 0
            targetRestoreParagraph = clamped
            layoutRestoration.begin(ReaderTextAnchor(chapterURL: currentChapter?.url ?? "", paragraphIndex: clamped))
            if readingLayout != .scroll && !(readingLayout == .spread && showDuoSidebarTOC) {
                restorePageFromParagraphIfNeeded()
                finishPaginatedRestoration()
            }
            saveProgress(force: true)
        } else {
            switchChapter(to: chapterIndex, proxy: nil, initialParagraphIndex: safePara)
        }
    }

    private func startAutoRead(interval: Double) {
        autoReadIntervalSeconds = interval
        stopAutoRead()
        showHUD = false
        isAutoReading = true
        showTOCNotice("已开启自动阅读（\(Int(interval))秒/步，轻点屏幕暂停）")
        autoReadTask = Task {
            while !Task.isCancelled {
                let nanos = UInt64(max(2.0, interval) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanos)
                guard !Task.isCancelled else { break }
                await MainActor.run {
                    guard self.isAutoReading, !self.isLoading, !self.showHUD else { return }
                    let isScrollMode = (self.readingLayout == .scroll) || (self.readingLayout == .spread && self.showDuoSidebarTOC)
                    if isScrollMode {
                        let lastIdx = max(0, self.formattedParagraphs.count - 1)
                        if self.currentParagraphIndex < lastIdx {
                            let nextPara = min(lastIdx, self.currentParagraphIndex + 2)
                            self.currentParagraphIndex = nextPara
                            self.autoScrollTargetParagraph = nextPara
                            self.saveProgress()
                        } else if self.currentChapterIndex + 1 < self.chapters.count {
                            self.switchChapter(to: self.currentChapterIndex + 1, proxy: nil)
                        } else {
                            self.stopAutoRead()
                            self.showTOCNotice("已读至全书末尾，自动阅读结束")
                        }
                    } else {
                        let isSpread = self.isDuoSpreadActive
                        let idx = isSpread ? self.currentSpreadIndex : self.currentPageIndex
                        let count = isSpread ? (self.readerPages.count + 1) / 2 : self.readerPages.count
                        if idx + 1 < count || self.currentChapterIndex + 1 < self.chapters.count {
                            self.turnPage(backward: false, spread: isSpread)
                        } else {
                            self.stopAutoRead()
                            self.showTOCNotice("已读至全书末尾，自动阅读结束")
                        }
                    }
                }
            }
        }
    }

    private func stopAutoRead() {
        autoReadTask?.cancel()
        autoReadTask = nil
        isAutoReading = false
        autoScrollTargetParagraph = nil
    }

    private func startReadingStatsTracking() {
        readingStatsTask?.cancel()
        readingStatsTask = Task {
            var activeReadingSeconds = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled else { break }
                let isListeningNow = (self.speech.isSpeaking && !self.speech.isPaused) || self.pendingTTSCarryOver
                guard self.scenePhase == .active, !isListeningNow else { continue }
                activeReadingSeconds += 5
                if activeReadingSeconds >= 30 {
                    let flush = activeReadingSeconds
                    activeReadingSeconds = 0
                    ReadingStatsStore.shared.recordReading(seconds: flush)
                }
            }
        }
    }

    private func switchChapter(to newIndex: Int, proxy: ScrollViewProxy?, autoContinueTTS: Bool = false,
                               pageTurnBackward: Bool? = nil, initialParagraphIndex: Int = 0) {
        guard newIndex >= 0 && newIndex < chapters.count else { return }
        guard newIndex != currentChapterIndex else { return }
        quickActionParagraph = nil
        reflowQueue.cancel()
        chapterTurnBackward = pageTurnBackward
        // If this book is being read aloud, stop the old chapter's audio before the new
        // chapter becomes current; otherwise stale audio would keep writing its paragraph
        // index into the newly selected chapter. Playback resumes once the text is loaded.
        var resumeTTS = autoContinueTTS
        if speech.isSpeaking && ownsSpeech {
            pendingTTSCarryOver = true
            // Reading backwards lands at the chapter tail. Keep listening paused there;
            // resuming automatically from the chapter start would undo the visual landing.
            pendingTTSPaused = speech.isPaused || pageTurnBackward == true
            pendingTTSSession = speech.sessionStopCount
            resumeTTS = true
            speech.suspendForChapterTransition(keepAlive: !pendingTTSPaused)
            showTTSBar = true
        } else if pendingTTSCarryOver && speech.sessionStopCount == pendingTTSSession {
            pendingTTSPaused = pendingTTSPaused || pageTurnBackward == true
            resumeTTS = true
        }
        layoutRestoration.cancel()
        chapterLanding.cancel()
        if pageTurnBackward == true { chapterLanding.requestEnd(chapterURL: chapters[newIndex].url) }
        currentChapterIndex = newIndex
        let safePara = max(0, initialParagraphIndex)
        currentParagraphIndex = safePara
        currentCharacterOffset = 0
        currentPageIndex = 0
        currentSpreadIndex = 0
        targetRestoreParagraph = safePara > 0 ? safePara : nil
        isRestoringPosition = safePara > 0
        visibleParagraphIndices.removeAll()
        if let proxy = proxy {
            proxy.scrollTo("chapterTop", anchor: .top)
        }
        loadCurrentChapterContent(autoContinueTTS: resumeTTS)
    }

    private func loadCurrentChapterContent(forceRefresh: Bool = false, autoContinueTTS: Bool = false) {
        guard let chapter = currentChapter else { return }
        chapterLoadTask?.cancel()
        let loadID = loadTokens.beginChapterLoad()
        let requestedBook = book
        let writeToken = storage.bookWriteToken(for: requestedBook)

        if (!forceRefresh || isLocalBook),
           let cached = storage.getCachedChapter(bookId: book.id, chapterIndex: chapter.index,
                                                 chapterURL: chapter.url, sourceURL: book.sourceUrl) {
            self.loadedContentChapterURL = chapter.url
            self.isLoading = false
            self.loadingStatusMessage = nil
            self.errorMessage = nil
            self.applyChapterContent(cached)
            self.restorePageFromParagraphIfNeeded()
            self.saveProgress(force: true)
            self.setupSpeechCallbacks()
            self.prefetchNextChapter()
            self.resumeTTSIfNeeded(autoContinueTTS: autoContinueTTS, chapter: chapter)
            return
        }

        if isLocalBook {
            self.loadingStatusMessage = nil
            self.errorMessage = "未找到该章节的本地离线内容，请重新导入文件"
            self.isLoading = false
            return
        }

        let source = storage.bookSources.first(where: { $0.bookSourceUrl == book.sourceUrl })
            ?? BookSource(bookSourceName: book.sourceName, bookSourceUrl: book.sourceUrl)

        isLoading = true
        loadingStatusMessage = nil
        errorMessage = nil

        let nextURL = currentChapterIndex + 1 < chapters.count ? chapters[currentChapterIndex + 1].url : nil
        let allowAutoFailover = storage.readerConfig.effectiveAutoFailoverSource
        let failoverCandidates = allowAutoFailover
            ? SourceHealthTracker.shared.prioritized(storage.bookSources)
            : []
        chapterLoadTask = Task {
            let startedAt = Date()
            do {
                let content = try await ChapterContentLoader.shared.load(chapter: chapter, source: source,
                                                                         referer: requestedBook.bookUrl, nextChapterURL: nextURL)
                try Task.checkCancellation()
                let elapsedMs = max(1, Int(Date().timeIntervalSince(startedAt) * 1000))
                SourceHealthTracker.shared.recordSuccess(sourceURL: source.bookSourceUrl, latencyMs: elapsedMs)

                await MainActor.run {
                    guard self.loadTokens.isCurrentChapterLoad(loadID), self.currentChapter?.url == chapter.url,
                          self.book.bookUrl == requestedBook.bookUrl, self.storage.acceptsBookWrite(writeToken) else { return }
                    self.loadedContentChapterURL = chapter.url
                    self.isLoading = false
                    self.loadingStatusMessage = nil
                    self.errorMessage = nil
                    self.applyChapterContent(content.text)
                    self.storage.saveChapterCache(bookId: requestedBook.id, chapterIndex: chapter.index, content: content, writeToken: writeToken)
                    self.restorePageFromParagraphIfNeeded()
                    self.saveProgress(force: true)
                    self.setupSpeechCallbacks()
                    self.prefetchNextChapter()
                    self.resumeTTSIfNeeded(autoContinueTTS: autoContinueTTS, chapter: chapter)
                }
            } catch is CancellationError {
                return
            } catch let primaryError {
                if Task.isCancelled || (primaryError as? URLError)?.code == .cancelled { return }
                SourceHealthTracker.shared.recordFailure(sourceURL: source.bookSourceUrl)

                if allowAutoFailover && !failoverCandidates.isEmpty {
                    let borrowed: BorrowedChapter? = try? await ChapterFailoverService.borrow(
                        book: requestedBook,
                        chapter: chapter,
                        chapterIndex: chapter.index,
                        sources: failoverCandidates,
                        excluding: source.bookSourceUrl,
                        progress: { [loadID] status in
                            guard self.loadTokens.isCurrentChapterLoad(loadID) else { return }
                            self.loadingStatusMessage = status
                        }
                    )
                    if Task.isCancelled { return }
                    if let borrowed {
                        let borrowedContent = CompleteChapterContent(
                            text: borrowed.text,
                            chapterURL: chapter.url,
                            sourceURL: requestedBook.sourceUrl,
                            pageCount: 1
                        )
                        await MainActor.run {
                            guard self.loadTokens.isCurrentChapterLoad(loadID), self.currentChapter?.url == chapter.url,
                                  self.book.bookUrl == requestedBook.bookUrl, self.storage.acceptsBookWrite(writeToken) else { return }
                            self.loadedContentChapterURL = chapter.url
                            self.isLoading = false
                            self.loadingStatusMessage = nil
                            self.errorMessage = nil
                            self.applyChapterContent(borrowedContent.text)
                            self.storage.saveChapterCache(bookId: requestedBook.id, chapterIndex: chapter.index, content: borrowedContent, writeToken: writeToken)
                            self.restorePageFromParagraphIfNeeded()
                            self.saveProgress(force: true)
                            self.setupSpeechCallbacks()
                            self.prefetchNextChapter()
                            self.resumeTTSIfNeeded(autoContinueTTS: autoContinueTTS, chapter: chapter)
                            self.showTOCNotice("已自动从「\(borrowed.sourceName)」补全本章正文")
                        }
                        return
                    }
                }

                await MainActor.run {
                    guard self.loadTokens.isCurrentChapterLoad(loadID) else { return }
                    let wasCarryOver = self.pendingTTSCarryOver
                    self.pendingTTSCarryOver = false
                    self.pendingTTSPaused = false
                    self.pendingListenStart = false
                    if wasCarryOver {
                        // The switch belonged to an active listening session but the text failed
                        // to load: end that session instead of leaving a half-paused player.
                        self.speech.stop()
                        self.showTTSBar = false
                    }
                    self.loadingStatusMessage = nil
                    self.errorMessage = "正文抓取失败: \(primaryError.localizedDescription)"
                    self.isLoading = false
                }
            }
        }
    }

    /// Restarts TTS after a chapter switch (or after an explicit 听书 tap that happened
    /// before the chapter text existed). Never starts playback the user did not ask for.
    private func resumeTTSIfNeeded(autoContinueTTS: Bool, chapter: Chapter) {
        // Loading can finish while the window is changing. Wait for its real geometry
        // before resuming the paused listening session at the reverse-turn destination.
        guard chapterLanding.pendingChapterURL != chapter.url else { return }
        if pendingListenStart {
            pendingListenStart = false
            speech.stop()
            setupSpeechCallbacks(force: true)
            guard !formattedParagraphs.isEmpty else { return }
            speech.startReading(paragraphs: formattedParagraphs,
                                fromIndex: max(0, min(currentParagraphIndex, formattedParagraphs.count - 1)),
                                bookTitle: book.title, chapterTitle: chapter.title)
            return
        }
        // Resume only if this load was a chapter-switch carry-over AND the user did not stop
        // listening while the chapter was loading (which clears pendingTTSCarryOver).
        guard PlaybackTransitionPolicy.shouldResume(carryOverRequested: autoContinueTTS,
                                                    carryOverPending: pendingTTSCarryOver,
                                                    hasParagraphs: !formattedParagraphs.isEmpty,
                                                    sessionUnchanged: speech.sessionStopCount == pendingTTSSession)
        else {
            pendingTTSCarryOver = false
            pendingTTSPaused = false
            return
        }
        let wasPaused = pendingTTSPaused
        pendingTTSCarryOver = false
        pendingTTSPaused = false
        speech.startReading(paragraphs: formattedParagraphs,
                            fromIndex: max(0, min(currentParagraphIndex, formattedParagraphs.count - 1)),
                            bookTitle: book.title,
                            chapterTitle: chapter.title,
                            initiallyPaused: wasPaused)
    }

    private func restorePageFromParagraphIfNeeded() {
        guard !readerPages.isEmpty else { return }
        currentPageIndex = ReaderPageLocator.pageIndex(paragraphIndex: targetRestoreParagraph ?? currentParagraphIndex,
                                                       characterOffset: currentCharacterOffset, pages: readerPages)
        currentSpreadIndex = currentPageIndex / 2
    }

    private func prefetchNextChapter() {
        guard !isLocalBook else { return }
        let nextIdx = currentChapterIndex + 1
        guard nextIdx < chapters.count else { return }

        let nextCh = chapters[nextIdx]
        let requestedBook = book
        let writeToken = storage.bookWriteToken(for: requestedBook)
        guard !storage.isChapterCached(bookId: book.id, chapterIndex: nextCh.index,
                                       chapterURL: nextCh.url, sourceURL: book.sourceUrl) else { return }
        let followingURL = nextIdx + 1 < chapters.count ? chapters[nextIdx + 1].url : nil
        let source = storage.bookSources.first(where: { $0.bookSourceUrl == book.sourceUrl })
            ?? BookSource(bookSourceName: book.sourceName, bookSourceUrl: book.sourceUrl)

        prefetchTask?.cancel()
        prefetchTask = Task {
            if let content = try? await ChapterContentLoader.shared.load(chapter: nextCh, source: source,
                                                                        referer: requestedBook.bookUrl, nextChapterURL: followingURL),
               !Task.isCancelled {
                storage.saveChapterCache(bookId: requestedBook.id, chapterIndex: nextCh.index, content: content, writeToken: writeToken)
            }
        }
    }

    // MARK: - Concurrent Chapter Caching (30 / 100 / Remaining / Full Book)
    private func startCaching(scope: ChapterCacheScope) {
        guard !chapters.isEmpty else { return }
        let startIdx: Int
        let endIdx: Int
        switch scope {
        case .nextCount(let count):
            startIdx = currentChapterIndex
            endIdx = min(chapters.count - 1, currentChapterIndex + count - 1)
        case .allRemaining:
            startIdx = currentChapterIndex
            endIdx = chapters.count - 1
        case .entireBook:
            startIdx = 0
            endIdx = chapters.count - 1
        }
        guard startIdx <= endIdx else { return }

        let completeTOC = chapters
        let targetChapters = Array(chapters[startIdx...endIdx])
        let total = targetChapters.count
        // Completeness is part of the download snapshot: a TOC refresh during the run must not
        // let this (possibly partial) download report a complete book.
        let tocCompleteSnapshot = isTocComplete
        let source = storage.bookSources.first(where: { $0.bookSourceUrl == book.sourceUrl })
            ?? BookSource(bookSourceName: book.sourceName, bookSourceUrl: book.sourceUrl)
        let bookId = book.id
        let bookUrl = book.bookUrl
        let writeToken = storage.bookWriteToken(for: book)

        showHUD = false
        isCachingChapters = true
        cacheProgressText = "正在高速缓存 0/\(total) 章..."

        activeCacheTask?.cancel()
        let runID = UUID()
        cacheRunID = runID
        activeCacheTask = Task {
            var completed = 0
            let batchSize = 6
            for chunkStart in stride(from: 0, to: total, by: batchSize) {
                guard !Task.isCancelled, StorageManager.shared.acceptsBookWrite(writeToken) else { break }
                let chunkEnd = min(total, chunkStart + batchSize)
                let slice = Array(targetChapters[chunkStart..<chunkEnd])

                let savedCount = await withTaskGroup(of: Bool.self) { group -> Int in
                    for ch in slice {
                        group.addTask {
                            guard !Task.isCancelled, StorageManager.shared.acceptsBookWrite(writeToken) else { return false }
                            if StorageManager.shared.isChapterCached(bookId: bookId, chapterIndex: ch.index,
                                                                      chapterURL: ch.url, sourceURL: source.bookSourceUrl) { return true }
                            let nextURL = ch.index + 1 < completeTOC.count ? completeTOC[ch.index + 1].url : nil
                            do {
                                let content = try await ChapterContentLoader.shared.load(chapter: ch, source: source,
                                                                                       referer: bookUrl, nextChapterURL: nextURL)
                                try Task.checkCancellation()
                                return StorageManager.shared.saveChapterCache(bookId: bookId, chapterIndex: ch.index, content: content, writeToken: writeToken)
                            } catch { return false }
                        }
                    }
                    var saved = 0
                    for await success in group { if success { saved += 1 } }
                    return saved
                }
                guard !Task.isCancelled else { return }
                completed += savedCount
                let currentDone = completed
                let pct = Int(Double(currentDone) / Double(max(1, total)) * 100.0)
                await MainActor.run {
                    guard self.cacheRunID == runID, !Task.isCancelled,
                          self.storage.acceptsBookWrite(writeToken) else { return }
                    self.cacheProgressText = "已成功缓存 \(currentDone)/\(total) 章 (\(pct)%)"
                }
            }
            guard !Task.isCancelled else { return }
            let savedTotal = completed
            await MainActor.run {
                guard self.cacheRunID == runID, !Task.isCancelled,
                      self.storage.acceptsBookWrite(writeToken) else { return }
                self.isCachingChapters = false
                if TocUpdatePolicy.isFullCacheComplete(savedCount: savedTotal, totalCount: total,
                                                       tocComplete: tocCompleteSnapshot) {
                    self.cacheProgressText = "缓存完成（\(total) 章完整就绪）"
                } else if savedTotal == total {
                    self.cacheProgressText = "已缓存当前获取的 \(total) 章，但目录尚不完整，无法确认全本"
                } else {
                    self.cacheProgressText = "缓存未完成：成功 \(savedTotal)/\(total) 章，请重试失败章节"
                }
            }
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            await MainActor.run {
                if self.cacheRunID == runID, !Task.isCancelled, !self.isCachingChapters {
                    self.cacheProgressText = nil
                }
            }
        }
    }

    private func saveProgress(force: Bool = false) {
        guard let ch = currentChapter else { return }
        let bookId = book.id
        let bookTitle = book.title
        let bookAuthor = book.author
        let chIdx = currentChapterIndex
        let chTitle = ch.title
        let totalCh = chapters.count
        // Layout callbacks must not roll progress back while the new view finds its anchor.
        if isRestoringPosition && !force { return }
        let anchor = layoutRestoration.anchor.flatMap { $0.chapterURL == ch.url ? $0 : nil }
        let liveParagraph = liveSpokenParagraph
        let paraIdx = liveParagraph ?? anchor?.paragraphIndex ?? currentParagraphIndex
        let offset = liveParagraph != nil ? 0 : (anchor?.characterOffset ?? currentCharacterOffset)
        let writeToken = bookWriteToken

        let commitSave = {
            StorageManager.shared.updateBookProgress(
                bookId: bookId,
                bookTitle: bookTitle,
                bookAuthor: bookAuthor,
                chapterIndex: chIdx,
                chapterTitle: chTitle,
                totalChapters: totalCh,
                paragraphIndex: paraIdx,
                characterOffset: offset,
                writeToken: writeToken
            )
        }

        progressSaver.pending?.cancel()
        progressSaver.pending = nil

        let now = Date()
        if force || now.timeIntervalSince(progressSaver.lastSave) >= 1.2 {
            progressSaver.lastSave = now
            commitSave()
        } else {
            let work = DispatchWorkItem { [weak progressSaver] in
                progressSaver?.lastSave = Date()
                commitSave()
            }
            progressSaver.pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
        }
    }
}
