import SwiftUI
import UIKit
import NaturalLanguage

extension ReaderView {
    // MARK: - Loading & Error Views
    var loadingStateView: some View {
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

    func errorStateView(_ error: String) -> some View {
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
    var verticalScrollReaderView: some View {
        let paragraphGap = storage.readerConfig.effectiveParagraphSpacing(forLineSpacing: typography.lineSpacing)
        let horizontalMargin = storage.readerConfig.effectiveHorizontalMargin
        return ScrollViewReader { scrollProxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: paragraphGap) {
                    Color.clear
                        .frame(height: 1)
                        .id("chapterTop")

                    if let chapter = currentChapter {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                Text(book.sourceName)
                                    .lineLimit(1)
                                Spacer()
                                Text("第 \(currentChapterIndex + 1) 章")
                                    .monospacedDigit()
                            }
                            .font(.caption)
                            .foregroundColor(storage.readerConfig.theme.textColor.opacity(0.74))

                            Rectangle()
                                .fill(storage.readerConfig.theme.textColor.opacity(0.14))
                                .frame(height: 0.5)
                                .accessibilityHidden(true)

                            Text(storage.readerConfig.effectiveChineseConversion.convert(chapter.title))
                                .font(storage.readerConfig.swiftUIFont(size: typography.fontSize + 5, weight: .bold))
                                .foregroundColor(storage.readerConfig.theme.textColor)
                                .accessibilityAddTraits(.isHeader)
                                .padding(.top, 12)
                        }
                        .padding(.top, 8)
                        .padding(.bottom, 16)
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
                            withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.85)) {
                                quickActionParagraph = AnnotatedParagraphTarget(index: idx, text: paragraph)
                            }
                        }
                        .id("para_\(idx)")
                            .onAppear {
                                guard !isDismissing else { return }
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
                                guard !isDismissing else { return }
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
                .padding(.horizontal, horizontalMargin)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if quickActionParagraph != nil {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { quickActionParagraph = nil }
                    return
                }
                if isAutoReading {
                    stopAutoRead()
                    showTOCNotice("已暂停自动阅读")
                    return
                }
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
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
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.45)) {
                        scrollProxy.scrollTo("para_\(target)", anchor: .top)
                    }
                }
            }
            .onChange(of: speech.currentParagraphIndex) { newIdx in
                if speech.isSpeaking && ownsSpeech {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
                        scrollProxy.scrollTo("para_\(newIdx)", anchor: .center)
                    }
                }
            }
        }
    }

    func restoreParagraphScrollIfNeeded(proxy: ScrollViewProxy) {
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
    var currentChapterHighlightMap: [Int: HighlightTint] {
        let key = ReadingNotesStore.bookKey(for: book)
        var map: [Int: HighlightTint] = [:]
        for item in notesStore.highlights where item.bookKey == key && item.chapterIndex == currentChapterIndex {
            map[item.paragraphIndex] = item.tint
        }
        return map
    }

    var pagerVisualVersion: AnyHashable {
        struct VisualKey: Hashable {
            let theme: String
            let spokenParagraph: Int?
            let selectedParagraph: Int?
            let showDuoSpine: Bool
            let horizontalMargin: Int
            let paragraphSpacing: Int
            let justifiedAlignment: Bool
            let firstLineIndent: Bool
            let highlights: [String]
        }
        let spoken = (speech.isSpeaking && ownsSpeech) ? speech.currentParagraphIndex : nil
        let hlPairs = currentChapterHighlightMap.map { "\($0.key):\($0.value.rawValue)" }.sorted()
        return AnyHashable(VisualKey(
            theme: storage.readerConfig.theme.rawValue,
            spokenParagraph: spoken,
            selectedParagraph: quickActionParagraph?.index,
            showDuoSpine: storage.readerConfig.effectiveShowDuoSpine,
            horizontalMargin: Int(storage.readerConfig.effectiveHorizontalMargin.rounded()),
            paragraphSpacing: Int(storage.readerConfig.effectiveParagraphSpacing(forLineSpacing: typography.lineSpacing).rounded()),
            justifiedAlignment: storage.readerConfig.effectiveJustifiedAlignment,
            firstLineIndent: storage.readerConfig.effectiveFirstLineIndent,
            highlights: hlPairs
        ))
    }

    func pageContent(_ page: ReaderPage, number: Int, highlights: [Int: HighlightTint]? = nil) -> some View {
        let resolvedHighlights = highlights ?? currentChapterHighlightMap
        return VStack(spacing: 0) {
            MeasuredReaderPage(
                page: page,
                style: pageStyle,
                size: pageViewportSize,
                textColor: storage.readerConfig.theme.textColor,
                highlightedParagraph: speech.isSpeaking && ownsSpeech ? speech.currentParagraphIndex : nil,
                isDarkTheme: storage.readerConfig.theme.isDark,
                savedHighlights: resolvedHighlights,
                selectedParagraphIndex: quickActionParagraph?.index,
                onLongPressParagraph: { paraIdx in
                    guard formattedParagraphs.indices.contains(paraIdx) else { return }
                    stopAutoRead()
                    showHUD = false
                    suppressPageTapUntil = ProcessInfo.processInfo.systemUptime + 0.55
                    pagerTapCancelToken &+= 1
                    withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.85)) {
                        quickActionParagraph = AnnotatedParagraphTarget(index: paraIdx, text: formattedParagraphs[paraIdx])
                    }
                }
            )
            // Centered per-page number fits inside the existing 22pt reserved height -> zero pagination shift
            Text("第 \(number) 页")
                .font(.system(size: 10, design: .rounded))
                .foregroundColor(storage.readerConfig.theme.textColor.opacity(0.74))
                .frame(height: 22)
        }
        .background(storage.readerConfig.theme.backgroundColor)
    }

    @ViewBuilder
    func floatingParagraphActionBar(for target: AnnotatedParagraphTarget) -> some View {
        let isBookmarked = notesStore.isBookmarked(book: book, chapterIndex: currentChapterIndex, paragraphIndex: target.index)
        let cleanText = target.text.replacingOccurrences(of: "　", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        HStack(spacing: 0) {
            floatingActionSegment(title: "复制", icon: "doc.on.doc") {
                UIPasteboard.general.string = cleanText
                Haptics.light()
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { quickActionParagraph = nil }
                showTOCNotice("已复制段落")
            }
            floatingActionDivider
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
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { quickActionParagraph = nil }
                showTOCNotice(added ? "已添加书签" : "已移除书签")
            }
            floatingActionDivider
            floatingActionSegment(title: "词典", icon: "character.book.closed") {
                quickActionParagraph = nil
                lookupDictionaryAsync(for: target, cleanText: cleanText)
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
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { quickActionParagraph = nil }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(Color(red: 0.85, green: 0.80, blue: 0.72).opacity(0.8))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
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

    var floatingActionDivider: some View {
        Rectangle()
            .fill(Color(red: 0.86, green: 0.74, blue: 0.50).opacity(0.24))
            .frame(width: 0.8, height: 18)
    }

    func floatingActionSegment(title: String, icon: String, action: @escaping () -> Void) -> some View {
        let stacked = activeViewportSize.width < 410
        return Button(action: action) {
            Group {
                if stacked {
                    VStack(spacing: 2) {
                        Image(systemName: icon)
                            .font(.system(size: 12.5, weight: .semibold))
                        Text(title)
                            .font(.system(size: 10, weight: .semibold, design: .serif))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .padding(.horizontal, 4)
                    .frame(minWidth: 46, minHeight: 44)
                } else {
                    HStack(spacing: 4) {
                        Image(systemName: icon)
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(title)
                            .font(.system(size: 13, weight: .semibold, design: .serif))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .padding(.horizontal, 9)
                    .frame(minWidth: 44, minHeight: 44)
                }
            }
            .foregroundColor(Color(red: 0.96, green: 0.92, blue: 0.85))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Extracts candidate lookup tokens off the main thread (`NaturalLanguage`) and checks at most
    /// 4 terms cooperatively on `@MainActor` so long-press dictionary lookup never stalls UI frames.
    func lookupDictionaryAsync(for target: AnnotatedParagraphTarget, cleanText: String) {
        dictionaryLookupTask?.cancel()
        let sample = String(cleanText.prefix(80))
        dictionaryLookupTask = Task {
            let candidates = await Task.detached(priority: .userInitiated) {
                Self.dictionaryCandidates(in: sample, limit: 4)
            }.value
            guard !Task.isCancelled, !self.isDismissing else { return }
            for word in candidates {
                await Task.yield()
                guard !Task.isCancelled, !self.isDismissing else { return }
                if UIReferenceLibraryViewController.dictionaryHasDefinition(forTerm: word) {
                    self.quickDictionaryTarget = QuickDictionaryTarget(term: word)
                    return
                }
            }
            guard !Task.isCancelled, !self.isDismissing else { return }
            self.annotatingParagraph = target
        }
    }

    nonisolated static func dictionaryCandidates(in text: String, limit: Int = 4) -> [String] {
        guard !text.isEmpty, limit > 0 else { return [] }
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        var results: [String] = []
        var seen = Set<String>()
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let token = String(text[range])
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters).union(.symbols))
            if token.count >= 2, seen.insert(token).inserted {
                results.append(token)
                if results.count >= limit { return false }
            }
            return true
        }
        return results
    }

    func selectPage(_ pageIndex: Int, spread: Bool = false) {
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

    func turnPage(backward: Bool, spread: Bool) {
        guard !isLoading, !isRestoringPosition else { return }
        if showHUD { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { showHUD = false }; return }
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

    var chapterPageTransition: AnyTransition {
        guard let backward = chapterTurnBackward, !reduceMotion else { return .identity }
        return .asymmetric(insertion: .move(edge: backward ? .leading : .trailing).combined(with: .opacity),
                           removal: .move(edge: backward ? .trailing : .leading).combined(with: .opacity))
    }

    func handlePageTap(_ region: ReaderPageTapRegion, spread: Bool) {
        guard ProcessInfo.processInfo.systemUptime >= suppressPageTapUntil else { return }
        if quickActionParagraph != nil {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { quickActionParagraph = nil }
            return
        }
        if isAutoReading {
            stopAutoRead()
            showTOCNotice("已暂停自动阅读")
            return
        }
        switch region {
        case .backward: turnPage(backward: true, spread: spread)
        case .center: withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { showHUD.toggle() }
        case .forward: turnPage(backward: false, spread: spread)
        }
    }

    func pagerSelection(spread: Bool) -> Binding<Int> {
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

    var horizontalPageReaderView: some View {
        let chapterHighlights = currentChapterHighlightMap
        return AnimatedReaderPager(selection: pagerSelection(spread: false), count: readerPages.count,
                            identity: AnyHashable(layoutRestoration.token), animateChanges: !isRestoringPosition,
                            tapMode: storage.readerConfig.effectiveTapMode,
                            transitionStyle: storage.readerConfig.effectivePageTransitionStyle,
                            tapCancelToken: pagerTapCancelToken,
                            contentVersion: pagerVisualVersion,
                            onTap: { handlePageTap($0, spread: false) },
                            onBoundarySwipe: { turnPage(backward: $0, spread: false) }) { index in
            if readerPages.indices.contains(index) {
                pageContent(readerPages[index], number: index + 1, highlights: chapterHighlights)
            }
        }
        .onAppear { restorePageFromParagraphIfNeeded(); finishPaginatedRestoration() }
    }

    var duoBookSpreadReaderView: some View {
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
                let chapterHighlights = currentChapterHighlightMap
                AnimatedReaderPager(selection: pagerSelection(spread: true), count: (readerPages.count + 1) / 2,
                                    identity: AnyHashable(layoutRestoration.token), animateChanges: !isRestoringPosition,
                                    tapMode: storage.readerConfig.effectiveTapMode,
                                    transitionStyle: storage.readerConfig.effectivePageTransitionStyle,
                                    tapCancelToken: pagerTapCancelToken,
                                    contentVersion: pagerVisualVersion,
                                    onTap: { handlePageTap($0, spread: true) },
                                    onBoundarySwipe: { turnPage(backward: $0, spread: true) }) { spread in
                    if readerPages.indices.contains(spread * 2) {
                        HStack(spacing: 0) {
                            pageContent(readerPages[spread * 2], number: spread * 2 + 1, highlights: chapterHighlights)
                            if storage.readerConfig.effectiveShowDuoSpine { duoCenterHingeCrease }
                            else { storage.readerConfig.theme.textColor.opacity(0.1).frame(width: 1) }
                            if spread * 2 + 1 < readerPages.count {
                                pageContent(readerPages[spread * 2 + 1], number: spread * 2 + 2, highlights: chapterHighlights)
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

    func setDuoSidebar(_ visible: Bool) {
        // Lock progress before the outgoing subtree can send visibility callbacks.
        isRestoringPosition = true
        showDuoSidebarTOC = visible
        updateReaderViewport(activeViewportSize, force: true)
    }

    var duoCenterHingeCrease: some View {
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

}
