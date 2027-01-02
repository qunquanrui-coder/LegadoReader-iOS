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
    struct Snapshot: Equatable {
        let bookId: String
        let chapterIndex: Int
        let paragraphIndex: Int
        let characterOffset: Int
        let totalChapters: Int
    }

    var lastSave: Date = .distantPast
    var pending: DispatchWorkItem?
    var lastCommitted: Snapshot?
}

struct AnnotatedParagraphTarget: Identifiable {
    let id = UUID()
    let index: Int
    let text: String
}

struct QuickDictionaryTarget: Identifiable {
    let id = UUID()
    let term: String
}

/// Active window-scene brightness helper (avoids deprecated `UIScreen.main` on iOS 26/27 SDK).
@MainActor
enum ReaderScreenBrightness {
    static func activeScreen() -> UIScreen? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first(where: { $0.activationState == .foregroundActive })?.screen
        ?? UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.screen
    }

    static var current: CGFloat {
        get { activeScreen()?.brightness ?? 0.5 }
        set {
            guard newValue.isFinite else { return }
            activeScreen()?.brightness = min(1.0, max(0.0, newValue))
        }
    }
}

@MainActor
public struct ReaderView: View {
    @Environment(\.dismiss) var dismiss
    @Environment(\.scenePhase) var scenePhase
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @ObservedObject var storage = StorageManager.shared
    @ObservedObject var speech = SpeechSynthesizerManager.shared
    @ObservedObject var notesStore = ReadingNotesStore.shared

    @State var book: Book
    @State var chapters: [Chapter] = []
    @State var currentChapterIndex: Int
    @State var hasExplicitChapterSelection: Bool
    @State var currentParagraphIndex: Int
    @State var currentCharacterOffset: Int = 0
    @State var currentPageIndex: Int = 0
    @State var currentSpreadIndex: Int = 0
    @State var chapterTurnBackward: Bool?
    @State var showDuoSidebarTOC: Bool = false
    @State var currentContent: String = ""
    @State var isLoading = true
    @State var loadingStatusMessage: String? = nil
    @State var errorMessage: String?
    @State var showHUD = false
    @State var showMorePopoverMenu = false
    @State var moreMenuExpandedCache = false
    @State var moreMenuExpandedAutoRead = false
    @State var showTTSBar = false
    @State var showChapterList = false
    @State var showSettings = false
    @State var showChangeSource = false
    @State var showBookmarksAndNotes = false
    @State var showInBookSearch = false
    @State var showTTSIntelligence = false
    enum PendingSheetAfterFullScreenTTS {
        case ttsIntelligence
        case chapterList
    }

    @State var showFullScreenTTS = false
    @State var pendingSheetAfterFullScreenTTS: PendingSheetAfterFullScreenTTS? = nil
    @State var annotatingParagraph: AnnotatedParagraphTarget? = nil
    @State var quickActionParagraph: AnnotatedParagraphTarget? = nil
    @State var quickDictionaryTarget: QuickDictionaryTarget? = nil
    @State var suppressPageTapUntil: TimeInterval = 0
    @State var pagerTapCancelToken: Int = 0

    // Hands-free Auto-Read & Reading Stats State
    @State var isAutoReading = false
    @State var autoReadIntervalSeconds: Double = 6.0
    @State var autoReadTask: Task<Void, Never>? = nil
    @State var autoScrollTargetParagraph: Int? = nil
    @State var readingStatsTask: Task<Void, Never>? = nil

    var isLocalBook: Bool {
        LocalBookStorage.isLocalBook(book)
    }

    // Batch / Full-Book Caching State
    @State var cacheProgressText: String? = nil
    @State var isCachingChapters = false
    @State var activeCacheTask: Task<Void, Never>? = nil
    @State var chapterLoadTask: Task<Void, Never>?
    @State var loadTokens = LoadTokenSet()
    @State var prefetchTask: Task<Void, Never>?
    @State var tocLoadTask: Task<Void, Never>?
    @State var tocRefreshTask: Task<Void, Never>?
    // TTS hand-off state: chapter/book switches stop the old audio before the new chapter
    // becomes current, then resume on the new text (keeping the previous pause state).
    @State var pendingTTSCarryOver = false
    @State var pendingTTSPaused = false
    @State var pendingTTSSession: Int = 0
    @State var pendingListenStart = false
    /// Content URL of the chapter currently held in `formattedParagraphs`. While a new chapter
    /// is still loading this stays on the previous chapter, so 听书 must not start on it.
    @State var loadedContentChapterURL: String?
    /// Whether the current chapter list was fetched completely (drives "全本缓存完成" wording).
    @State var isTocComplete: Bool = true

    // Intra-Chapter Paragraph Restoration State
    @State var targetRestoreParagraph: Int? = nil
    @State var isRestoringPosition: Bool = false
    @State var visibleParagraphIndices: Set<Int> = []
    @State var restoreToastMessage: String? = nil
    @State var toastDismissTask: Task<Void, Never>? = nil
    @State var dictionaryLookupTask: Task<Void, Never>? = nil
    @State var isDismissing = false
    @State var didSaveOnDismiss = false
    @State var shouldAutoStartListenOnOpen: Bool
    @State var savedSystemBrightness: CGFloat? = nil

    public init(book: Book, startListeningImmediately: Bool = false, initialChapterIndex: Int? = nil) {
        var saved = StorageManager.shared.getSavedReadingPosition(for: book)
        // Selecting a chapter is a navigation request. Commit it only after its text loads.
        if let initialChapterIndex { saved = (initialChapterIndex, 0, 0) }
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
        _hasExplicitChapterSelection = State(initialValue: initialChapterIndex != nil)
        _currentParagraphIndex = State(initialValue: saved.paragraphIndex)
        _currentCharacterOffset = State(initialValue: saved.characterOffset)
        _targetRestoreParagraph = State(initialValue: saved.paragraphIndex > 0 || saved.characterOffset > 0 ? saved.paragraphIndex : nil)
        _isRestoringPosition = State(initialValue: saved.paragraphIndex > 0 || saved.characterOffset > 0)
        _shouldAutoStartListenOnOpen = State(initialValue: startListeningImmediately)
    }

    var currentChapter: Chapter? {
        guard currentChapterIndex >= 0 && currentChapterIndex < chapters.count else { return nil }
        return chapters[currentChapterIndex]
    }

    /// Cached paragraphs of the current chapter — rebuilt only when content or purify/convert config changes,
    /// instead of re-running regex splitting & Chinese conversion on every SwiftUI render.
    @State var formattedParagraphs: [String] = []
    @State var paragraphCache = ReaderParagraphCache()
    @State var reflowQueue = ReaderReflowQueue()
    @State var cacheRunID = UUID()
    @State var bookWriteToken: BookWriteToken?
    /// Cached screen-sized pages for horizontal / Duo modes — rebuilt only when paragraphs, viewport, or font config changes.
    @State var readerPages: [ReaderPage] = []
    var paginatedPages: [[PaginatedParagraph]] { readerPages.map { $0.items } }
    @State var readingAreaSize: CGSize = .zero
    @State var latestViewportSize: CGSize = .zero
    @State var pendingReflowSize: CGSize? = nil
    @State var scrubbingChapterIndex: Double? = nil
    @State var speechAttachmentToken: UUID? = nil
    @State var readingLayout: ReaderPresentation = .scroll
    @State var readingLayoutReady = false
    @State var layoutRestoration = ReaderLayoutRestoration()
    @State var chapterLanding = ReaderChapterLanding()
    @State var lastFormattingConfig: ReaderConfig?
    /// Actual measured page viewport size from GeometryReader (single page width & height)
    @State var pageViewportSize: CGSize = .zero
    /// Asymmetric trailing safe-area inset detected on iPhone Duo outer cover screen.
    @State var measuredCoverTrailingInset: CGFloat = 0
    /// Reference holder for progress-save throttling (mutating it never triggers a re-render).
    @State var progressSaver = ProgressSaveThrottle()

    func updateCoverTrailingInset(from safeGeo: GeometryProxy) {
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

    var activeViewportSize: CGSize {
        latestViewportSize.width > 0 && latestViewportSize.height > 0 ? latestViewportSize : readingAreaSize
    }

    func applyChapterContent(_ text: String) {
        currentContent = text
        let viewport = activeViewportSize
        if viewport.width > 0 && viewport.height > 0 {
            // New content can require a different fallback even when the window hasn't resized.
            updateReaderViewport(viewport, force: true)
        } else {
            formattedParagraphs = paragraphCache.paragraphs(from: currentContent, config: storage.readerConfig)
        }
    }

    var spineWidth: CGFloat { storage.readerConfig.effectiveShowDuoSpine ? 18 : 1 }
    var typographyProfile: ReaderViewportProfile { ReaderLayoutPolicy.typographyProfile(availableWidth: activeViewportSize.width) }
    var typography: ReaderTypography { storage.readerConfig.typography(for: typographyProfile) }
    var pageStyle: ReaderPageStyle { ReaderPageStyle(config: storage.readerConfig.applyingTypography(for: typographyProfile)) }
    var isDuoSpreadActive: Bool { readingLayout == .spread }

    func updateReaderViewport(_ size: CGSize, force: Bool = false) {
        guard !isDismissing, size.width > 0, size.height > 0 else { return }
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

    func scheduleReaderReflow(_ size: CGSize) {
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

    func finishReaderLayout() {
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

    func rebuildLayout() {
        formattedParagraphs = paragraphCache.paragraphs(from: currentContent, config: storage.readerConfig)
        guard readingLayout != .scroll else { readerPages = []; return }
        let title = currentChapter.map { storage.readerConfig.effectiveChineseConversion.convert($0.title) } ?? ""
        readerPages = ReaderPaginator.paginate(paragraphs: formattedParagraphs, chapterTitle: title,
                                               style: pageStyle, viewport: pageViewportSize)
    }

    func applyPendingChapterLanding() -> Bool {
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

    var liveSpokenParagraph: Int? {
        guard speech.isSpeaking, !speech.isPaused, speech.context?.book.id == book.id,
              speech.context?.chapterIndex == currentChapterIndex else { return nil }
        return min(speech.currentParagraphIndex, max(0, formattedParagraphs.count - 1))
    }

    func finishPaginatedRestoration() {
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

    var readingArea: some View {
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
            .accessibilityIdentifier(readingLayoutReady ? "reader.area.\(readingLayout.rawValue)" : "reader.preparing")
        }
    }

    @ViewBuilder
    private var readerControlsOverlay: some View {
        let showingTTS = showTTSBar || (speech.isSpeaking && ownsSpeech)
        if showHUD || showingTTS || quickActionParagraph != nil {
            VStack(spacing: 10) {
                if showHUD {
                    topBar
                        .transition(reduceMotion ? AnyTransition.identity : .move(edge: .top).combined(with: .opacity))
                }
                Spacer(minLength: 0)
                if let target = quickActionParagraph {
                    floatingParagraphActionBar(for: target)
                        .padding(.horizontal, 12)
                        .padding(.bottom, showingTTS ? 0 : 54)
                        .transition(reduceMotion ? AnyTransition.identity : .scale(scale: 0.92).combined(with: .opacity))
                }
                if showingTTS {
                    listeningControls
                        .padding(.bottom, showHUD ? 0 : 18)
                        .transition(reduceMotion ? AnyTransition.identity : .move(edge: .bottom).combined(with: .opacity))
                }
                if showHUD {
                    bottomBar
                        .transition(reduceMotion ? AnyTransition.identity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(.trailing, measuredCoverTrailingInset)
            .ignoresSafeArea(.container, edges: measuredCoverTrailingInset > 0 ? .trailing : [])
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
                        .foregroundColor(storage.readerConfig.theme.textColor.opacity(0.74))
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
                            .foregroundColor(storage.readerConfig.theme.textColor.opacity(0.74))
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
                                    .foregroundColor(storage.readerConfig.theme.textColor.opacity(0.74))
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
                        .foregroundColor(storage.readerConfig.theme.textColor.opacity(0.74))
                    }
                    Spacer()
                    if !chapters.isEmpty {
                        let pct = currentReadingProgressPercent(displayIndex: currentChapterIndex, isScrubbing: false)
                        if isDuoSpreadActive && !showDuoSidebarTOC && !readerPages.isEmpty {
                            let totalPages = readerPages.count
                            let leftPage = min(currentSpreadIndex * 2 + 1, totalPages)
                            let rightPage = min(leftPage + 1, totalPages)
                            let pageLabel = rightPage > leftPage
                                ? String(format: "第 %d–%d/%d 页 · %.1f%%", leftPage, rightPage, totalPages, pct)
                                : String(format: "第 %d/%d 页 · %.1f%%", leftPage, totalPages, pct)
                            Text(pageLabel)
                                .font(.system(size: 10, weight: .medium, design: .rounded))
                                .foregroundColor(storage.readerConfig.theme.textColor.opacity(0.74))
                                .lineLimit(1)
                                .layoutPriority(1)
                        } else if readingLayout == .page && !readerPages.isEmpty {
                            let totalPages = readerPages.count
                            let curPage = min(currentPageIndex + 1, totalPages)
                            Text(String(format: "第 %d/%d 页 · %.1f%%", curPage, totalPages, pct))
                                .font(.system(size: 10, weight: .medium, design: .rounded))
                                .foregroundColor(storage.readerConfig.theme.textColor.opacity(0.74))
                                .lineLimit(1)
                                .layoutPriority(1)
                        } else if !formattedParagraphs.isEmpty {
                            let totalParas = formattedParagraphs.count
                            let curPara = min(currentParagraphIndex + 1, totalParas)
                            Text(String(format: "第 %d/%d 段 · %.1f%%", curPara, totalParas, pct))
                                .font(.system(size: 10, weight: .medium, design: .rounded))
                                .foregroundColor(storage.readerConfig.theme.textColor.opacity(0.74))
                                .lineLimit(1)
                                .layoutPriority(1)
                        } else {
                            Text(String(format: "第 %d/%d 章 · %.1f%%", currentChapterIndex + 1, chapters.count, pct))
                                .font(.system(size: 10, weight: .medium, design: .rounded))
                                .foregroundColor(storage.readerConfig.theme.textColor.opacity(0.74))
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
                .transition(reduceMotion ? AnyTransition.identity : .move(edge: .top).combined(with: .opacity))
            }

            // Tap-outside scrim for "More" popover sits BELOW HUD bars so topBar buttons stay hittable & accessible
            if showHUD && showMorePopoverMenu {
                Color.black.opacity(0.001)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
                    .onTapGesture {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                            closeMorePopoverMenu()
                        }
                    }
            }

            nightDimmingAndKeyboardOverlay
            readerControlsOverlay

            // In-App Liquid Glass "More" Floating Menu (replaces system Menu to avoid iPhone Duo top-right clock/battery conflict & .glassEffect topBar collapse)
            if showHUD && showMorePopoverMenu {
                VStack(alignment: .trailing, spacing: 0) {
                    HStack {
                        Spacer(minLength: 16)
                        readerMorePopoverCard
                    }
                    .padding(.top, measuredCoverTrailingInset > 0 ? 70 : 78)
                    .padding(.trailing, 16 + measuredCoverTrailingInset)
                    Spacer()
                }
                .ignoresSafeArea(.container, edges: measuredCoverTrailingInset > 0 ? .trailing : [])
                .transition(reduceMotion ? AnyTransition.identity : .opacity.combined(with: .scale(scale: 0.94, anchor: .topTrailing)))
            }

        }
        .preferredColorScheme(storage.readerConfig.theme.isDark ? .dark : .light)
        .tint(AppPalette.readerAccent(isDarkTheme: storage.readerConfig.theme.isDark))
        .statusBar(hidden: true)
        .onAppear {
            UIDevice.current.isBatteryMonitoringEnabled = true
            UIApplication.shared.isIdleTimerDisabled = storage.readerConfig.effectiveKeepScreenAwake
            applyReaderBrightnessIfNeeded(config: storage.readerConfig)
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
            isDismissing = true
            restoreSystemBrightnessIfNeeded()
            stopAutoRead()
            readingStatsTask?.cancel()
            readingStatsTask = nil
            UIDevice.current.isBatteryMonitoringEnabled = false
            UIApplication.shared.isIdleTimerDisabled = false
            reflowQueue.cancel()
            pendingReflowSize = nil
            cacheRunID = UUID()
            // Cancel background caching/network work BEFORE flushing final progress so
            // main-thread dismissal does not contend with in-flight writes.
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
            toastDismissTask?.cancel()
            toastDismissTask = nil
            dictionaryLookupTask?.cancel()
            dictionaryLookupTask = nil
            isCachingChapters = false
            progressSaver.pending?.cancel()
            progressSaver.pending = nil
            if !didSaveOnDismiss {
                saveProgress(force: true)
                didSaveOnDismiss = true
            }
            WebDAVSyncManager.shared.scheduleAutoSync(storage: storage)
            // Cancel any pending "start listening on the new chapter" intent: the page is gone.
            cancelPendingListening()
            // Hand TTS over to the engine so it keeps reading & auto-advancing chapters after the page closes
            if let token = speechAttachmentToken {
                speech.detachReader(token: token)
                speechAttachmentToken = nil
            } else if let ctx = speech.context,
                      isSameSpeechBook(ctx.book, as: book) {
                speech.detachReader()
            }
        }
        .onChange(of: showHUD) { visible in
            if !visible {
                closeMorePopoverMenu()
            }
        }
        .onChange(of: readingLayout) { _ in
            closeMorePopoverMenu()
        }
        .onChange(of: activeViewportSize) { _ in
            closeMorePopoverMenu()
        }
        .onChange(of: scenePhase) { phase in
            if phase == .background {
                restoreSystemBrightnessIfNeeded()
                stopAutoRead()
                readingStatsTask?.cancel()
                readingStatsTask = nil
                saveProgress(force: true)
            } else if phase == .inactive {
                stopAutoRead()
                readingStatsTask?.cancel()
                readingStatsTask = nil
                saveProgress(force: true)
            } else {
                applyReaderBrightnessIfNeeded(config: storage.readerConfig)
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
            applyReaderBrightnessIfNeeded(config: config)
            let previous = lastFormattingConfig
            lastFormattingConfig = config
            guard let previous else {
                updateReaderViewport(activeViewportSize, force: true)
                return
            }
            if previous.effectiveChineseConversion != config.effectiveChineseConversion
                || previous.effectivePurifyRules != config.effectivePurifyRules
                || previous.effectiveFirstLineIndent != config.effectiveFirstLineIndent {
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
                || previous.effectiveHorizontalMargin != config.effectiveHorizontalMargin
                || previous.paragraphSpacing != config.paragraphSpacing
                || previous.effectiveJustifiedAlignment != config.effectiveJustifiedAlignment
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
                   isSameSpeechBook(ctx.book, as: book) {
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
                self.hasExplicitChapterSelection = false
                self.currentCharacterOffset = 0
                initializeReader()
            }
            .preferredColorScheme(readerColorScheme)
            .statusBar(hidden: true)
        }
    }

    var readerColorScheme: ColorScheme {
        storage.readerConfig.theme.isDark ? .dark : .light
    }

    static let shortClockFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm"
        return fmt
    }()

    static func currentBatteryPercentage() -> Int? {
        let level = UIDevice.current.batteryLevel
        guard level >= 0 else { return nil }
        return min(100, max(0, Int((level * 100).rounded())))
    }

    @ViewBuilder
    private var nightDimmingAndKeyboardOverlay: some View {
        let dimLevel = storage.readerConfig.effectiveNightDimLevel
        if dimLevel > 0.005 {
            Color.black
                .opacity(dimLevel)
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        if canAcceptKeyboardTurnShortcuts {
            ZStack {
                Button("") { handleKeyboardPageTurn(forward: true) }
                    .keyboardShortcut(.rightArrow, modifiers: [])
                Button("") { handleKeyboardPageTurn(forward: true) }
                    .keyboardShortcut(.space, modifiers: [])
                Button("") { handleKeyboardPageTurn(forward: false) }
                    .keyboardShortcut(.leftArrow, modifiers: [])
            }
            .frame(width: 0, height: 0)
            .opacity(0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    var canAcceptKeyboardTurnShortcuts: Bool {
        !isLoading
            && errorMessage == nil
            && !showSettings
            && !showChapterList
            && !showBookmarksAndNotes
            && !showInBookSearch
            && !showTTSIntelligence
            && !showChangeSource
            && !showFullScreenTTS
            && annotatingParagraph == nil
            && quickDictionaryTarget == nil
    }

    func applyReaderBrightnessIfNeeded(config: ReaderConfig) {
        if config.effectiveFollowSystemBrightness {
            restoreSystemBrightnessIfNeeded()
            return
        }
        guard !isDismissing, scenePhase == .active else { return }
        if savedSystemBrightness == nil {
            savedSystemBrightness = ReaderScreenBrightness.current
        }
        ReaderScreenBrightness.current = CGFloat(config.effectiveCustomBrightness)
    }

    func restoreSystemBrightnessIfNeeded() {
        if let original = savedSystemBrightness {
            ReaderScreenBrightness.current = original
            savedSystemBrightness = nil
        }
    }

    func handleKeyboardPageTurn(forward: Bool) {
        guard !isLoading, !isRestoringPosition, !formattedParagraphs.isEmpty else { return }
        if showMorePopoverMenu {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { closeMorePopoverMenu() }
            return
        }
        if quickActionParagraph != nil {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { quickActionParagraph = nil }
            return
        }
        if isAutoReading {
            stopAutoRead()
        }
        if showHUD {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { showHUD = false }
        }
        if readingLayout == .spread && !showDuoSidebarTOC && !readerPages.isEmpty {
            turnPage(backward: !forward, spread: true)
        } else if readingLayout == .page && !readerPages.isEmpty {
            turnPage(backward: !forward, spread: false)
        } else {
            if forward {
                let nextPara = min(max(0, formattedParagraphs.count - 1), currentParagraphIndex + 6)
                if nextPara > currentParagraphIndex {
                    currentParagraphIndex = nextPara
                    currentCharacterOffset = 0
                    autoScrollTargetParagraph = nextPara
                    saveProgress()
                } else if currentChapterIndex + 1 < chapters.count {
                    switchChapter(to: currentChapterIndex + 1, proxy: nil)
                }
            } else {
                let prevPara = max(0, currentParagraphIndex - 6)
                if prevPara < currentParagraphIndex {
                    currentParagraphIndex = prevPara
                    currentCharacterOffset = 0
                    autoScrollTargetParagraph = prevPara
                    saveProgress()
                } else if currentChapterIndex > 0 {
                    switchChapter(to: currentChapterIndex - 1, proxy: nil)
                }
            }
        }
    }

}
