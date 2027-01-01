import SwiftUI
import UIKit
import NaturalLanguage

extension ReaderView {
    // MARK: - Logic
    /// True when the TTS engine is idle, or is currently reading/transitioning THIS exact book (distinguishing local vs online peers)
    var ownsSpeech: Bool {
        guard (speech.isSpeaking || speech.isSuspendedForTransition), let ctx = speech.context else { return true }
        return isSameSpeechBook(ctx.book, as: book)
    }

    func isSameSpeechBook(_ lhs: Book, as rhs: Book) -> Bool {
        lhs.id == rhs.id
            || (lhs.title == rhs.title
                && lhs.author == rhs.author
                && LocalBookStorage.isLocalBook(lhs) == LocalBookStorage.isLocalBook(rhs))
    }

    /// Explicit "listen here" intent (听书 button / play in the floating TTS bar).
    /// Takes ownership away from any other book or chapter before new audio is loaded.
    func beginListeningHere() {
        stopAutoRead()
        showHUD = false
        showTTSBar = true
        if errorMessage != nil {
            showTTSBar = false
            return
        }
        pendingListenStart = false
        if speech.isSpeaking || speech.isSuspendedForTransition {
            let sameChapter = !chapters.isEmpty && speech.context?.book.id == book.id
                && speech.context?.chapterIndex == currentChapterIndex
            if !sameChapter {
                // Another book (or another chapter) is being read aloud: stop it first.
                speech.stop()
            } else if speech.isSpeaking {
                setupSpeechCallbacks(force: true)
                if speech.isPaused {
                    speech.togglePlayPause(paragraphs: formattedParagraphs, currentIndex: currentParagraphIndex)
                }
                return
            }
        }
        // While the next chapter is still fetching, `formattedParagraphs` may still contain the
        // previous chapter — starting TTS now would read it under the new chapter's title/progress.
        guard !isLoading, PlaybackTransitionPolicy.canStartListening(loadedChapterURL: loadedContentChapterURL,
                                                         currentChapterURL: currentChapter?.url,
                                                         hasParagraphs: !formattedParagraphs.isEmpty)
        else {
            pendingTTSSession = speech.sessionStopCount
            pendingListenStart = true
            return
        }
        pendingTTSCarryOver = false
        pendingTTSPaused = false
        setupSpeechCallbacks(force: true)
        speech.startReading(
            paragraphs: formattedParagraphs,
            fromIndex: max(0, min(currentParagraphIndex, formattedParagraphs.count - 1)),
            bookTitle: book.title,
            chapterTitle: currentChapter?.title,
            ignoreTransitionPause: true
        )
        pendingListenStart = false
    }

    /// Attaches this reader page to the TTS engine. When another book is being read aloud in the
    /// background, the reader leaves it alone unless `force` is set (user tapped 听书 here).
    func setupSpeechCallbacks(force: Bool = false) {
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

    /// A suspended transition can still own a keep-alive player and a sleep timer.
    /// Never stop a session that took over while this chapter was loading.
    func cancelPendingListening() {
        guard pendingTTSCarryOver || pendingListenStart else { return }
        if pendingTTSCarryOver, !speech.isSpeaking, speech.sessionStopCount == pendingTTSSession,
           let context = speech.context, isSameSpeechBook(context.book, as: book) {
            speech.stop()
        }
        pendingListenStart = false
        pendingTTSCarryOver = false
        pendingTTSPaused = false
        showTTSBar = false
        showFullScreenTTS = false
    }

    func initializeReader() {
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
        cancelPendingListening()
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
            applyToc(cachedToc.chapters, restorePosition: true)
            isTocComplete = cachedToc.complete
            isLoading = false
            loadCurrentChapterContent()
            if !LocalBookStorage.isLocalBook(requestedBook) {
                refreshTocInBackground(book: requestedBook, source: source, loadID: loadID)
            }
            return
        }

        if LocalBookStorage.isLocalBook(requestedBook) {
            self.cancelPendingListening()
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
                        self.cancelPendingListening()
                        self.errorMessage = "当前书源未能解析出目录，请点击「切换书源」"
                        self.isLoading = false
                        return
                    }
                    self.applyToc(result.chapters, restorePosition: true)
                    self.isTocComplete = result.complete
                    let tocChapters = result.chapters
                    let tocComplete = result.complete
                    let storeRef = self.storage
                    Task.detached(priority: .utility) {
                        _ = storeRef.saveCachedToc(for: requestedBook, chapters: tocChapters, complete: tocComplete, writeToken: writeToken)
                    }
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
                    self.cancelPendingListening()
                    self.errorMessage = "目录拉取失败，请点击「切换书源」或重试"
                    self.isLoading = false
                }
            }
        }
    }

    /// Installs a chapter list and re-locates the chapter that was being read.
    /// Returns true when the chapter at the current index now points at different content.
    @discardableResult
    func applyToc(_ newChapters: [Chapter], restorePosition: Bool = false) -> Bool {
        guard !newChapters.isEmpty else { return false }
        let previousURL = currentChapter?.url
        let previousTitle = currentChapter?.title
        let previousIndex = currentChapterIndex

        chapters = newChapters
        book.totalChapters = newChapters.count

        // Source switch: re-locate by title in the new site's chapter numbering.
        if restorePosition, !hasExplicitChapterSelection,
           let relocateTitle = storage.pendingRelocation(for: book) {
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

    func showTOCNotice(_ message: String) {
        toastDismissTask?.cancel()
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            restoreToastMessage = message
        }
        toastDismissTask = Task {
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                if self.restoreToastMessage == message {
                    self.restoreToastMessage = nil
                }
            }
        }
    }

    /// Silently refreshes the TOC when the reader opened from the persisted snapshot.
    /// Failures keep the offline copy and never surface an error banner.
    func refreshTocInBackground(book requestedBook: Book, source: BookSource, loadID: UUID) {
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
                    let tocChapters = result.chapters
                    let tocComplete = result.complete
                    let storeRef = self.storage
                    Task.detached(priority: .utility) {
                        _ = storeRef.saveCachedToc(for: requestedBook, chapters: tocChapters, complete: tocComplete, writeToken: writeToken)
                    }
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

    func jumpToLocation(chapterIndex: Int, paragraphIndex: Int) {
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

    func startAutoRead(interval: Double) {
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

    func stopAutoRead() {
        autoReadTask?.cancel()
        autoReadTask = nil
        isAutoReading = false
        autoScrollTargetParagraph = nil
    }

    func startReadingStatsTracking() {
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

    func switchChapter(to newIndex: Int, proxy: ScrollViewProxy?, autoContinueTTS: Bool = false,
                               pageTurnBackward: Bool? = nil, initialParagraphIndex: Int = 0) {
        guard newIndex >= 0 && newIndex < chapters.count else { return }
        guard newIndex != currentChapterIndex else { return }
        // Flush a debounced edit while the previous chapter and its anchor still match.
        if progressSaver.pending != nil { saveProgress(force: true) }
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

    func loadCurrentChapterContent(forceRefresh: Bool = false, autoContinueTTS: Bool = false) {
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
            self.cancelPendingListening()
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
                                                                         referer: requestedBook.bookUrl, nextChapterURL: nextURL,
                                                                         bookTitle: requestedBook.title)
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
                    self.cancelPendingListening()
                    self.loadingStatusMessage = nil
                    self.errorMessage = "正文抓取失败: \(primaryError.localizedDescription)"
                    self.isLoading = false
                }
            }
        }
    }

    /// Restarts TTS after a chapter switch (or after an explicit 听书 tap that happened
    /// before the chapter text existed). Never starts playback the user did not ask for.
    func resumeTTSIfNeeded(autoContinueTTS: Bool, chapter: Chapter) {
        // Loading can finish while the window is changing. Wait for its real geometry
        // before resuming the paused listening session at the reverse-turn destination.
        guard chapterLanding.pendingChapterURL != chapter.url else { return }
        if pendingListenStart {
            guard speech.sessionStopCount == pendingTTSSession, !speech.isSpeaking,
                  !formattedParagraphs.isEmpty else {
                cancelPendingListening()
                return
            }
            pendingListenStart = false
            pendingTTSCarryOver = false
            pendingTTSPaused = false
            setupSpeechCallbacks(force: true)
            speech.startReading(paragraphs: formattedParagraphs,
                                fromIndex: max(0, min(currentParagraphIndex, formattedParagraphs.count - 1)),
                                bookTitle: book.title, chapterTitle: chapter.title,
                                ignoreTransitionPause: true)
            return
        }
        // Resume only if this load was a chapter-switch carry-over AND the user did not stop
        // listening while the chapter was loading (which clears pendingTTSCarryOver).
        guard PlaybackTransitionPolicy.shouldResume(carryOverRequested: autoContinueTTS,
                                                    carryOverPending: pendingTTSCarryOver,
                                                    hasParagraphs: !formattedParagraphs.isEmpty,
                                                    sessionUnchanged: !speech.isSpeaking && speech.sessionStopCount == pendingTTSSession)
        else {
            cancelPendingListening()
            return
        }
        let wasPaused = pendingTTSPaused
        pendingTTSCarryOver = false
        pendingTTSPaused = false
        setupSpeechCallbacks(force: true)
        speech.startReading(paragraphs: formattedParagraphs,
                            fromIndex: max(0, min(currentParagraphIndex, formattedParagraphs.count - 1)),
                            bookTitle: book.title,
                            chapterTitle: chapter.title,
                            initiallyPaused: wasPaused)
    }

    func restorePageFromParagraphIfNeeded() {
        guard !readerPages.isEmpty else { return }
        currentPageIndex = ReaderPageLocator.pageIndex(paragraphIndex: targetRestoreParagraph ?? currentParagraphIndex,
                                                       characterOffset: currentCharacterOffset, pages: readerPages)
        currentSpreadIndex = currentPageIndex / 2
    }

    func prefetchNextChapter() {
        guard !isLocalBook else { return }
        let nextIdx = currentChapterIndex + 1
        guard nextIdx < chapters.count else { return }

        let nextCh = chapters[nextIdx]
        let requestedBook = book
        let writeToken = storage.bookWriteToken(for: requestedBook)
        let followingURL = nextIdx + 1 < chapters.count ? chapters[nextIdx + 1].url : nil
        let source = storage.bookSources.first(where: { $0.bookSourceUrl == book.sourceUrl })
            ?? BookSource(bookSourceName: book.sourceName, bookSourceUrl: book.sourceUrl)
        let storeRef = storage

        prefetchTask?.cancel()
        prefetchTask = Task.detached(priority: .utility) {
            guard !Task.isCancelled else { return }
            guard !storeRef.isChapterCached(bookId: requestedBook.id, chapterIndex: nextCh.index,
                                            chapterURL: nextCh.url, sourceURL: requestedBook.sourceUrl) else { return }
            if let content = try? await ChapterContentLoader.shared.load(chapter: nextCh, source: source,
                                                                        referer: requestedBook.bookUrl, nextChapterURL: followingURL,
                                                                        bookTitle: requestedBook.title),
               !Task.isCancelled {
                storeRef.saveChapterCache(bookId: requestedBook.id, chapterIndex: nextCh.index, content: content, writeToken: writeToken)
            }
        }
    }

    // MARK: - Concurrent Chapter Caching (30 / 100 / Remaining / Full Book)
    func startCaching(scope: ChapterCacheScope) {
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
        let bookTitle = book.title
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
                                                                                       referer: bookUrl, nextChapterURL: nextURL,
                                                                                       bookTitle: bookTitle)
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

    func saveProgress(force: Bool = false) {
        guard let ch = currentChapter,
              ReaderProgressPolicy.canSave(loadedURL: loadedContentChapterURL, selectedURL: ch.url,
                  hasParagraphs: !formattedParagraphs.isEmpty, isLoading: isLoading,
                  hasError: errorMessage != nil, pendingLandingURL: chapterLanding.pendingChapterURL)
        else { return }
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

        let snapshot = ProgressSaveThrottle.Snapshot(
            bookId: bookId,
            chapterIndex: chIdx,
            paragraphIndex: paraIdx,
            characterOffset: offset,
            totalChapters: totalCh
        )
        if progressSaver.lastCommitted == snapshot && progressSaver.pending == nil {
            return
        }

        let commitSave = { [weak progressSaver] in
            progressSaver?.lastCommitted = snapshot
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
                progressSaver?.pending = nil
                progressSaver?.lastSave = Date()
                commitSave()
            }
            progressSaver.pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
        }
    }
}
