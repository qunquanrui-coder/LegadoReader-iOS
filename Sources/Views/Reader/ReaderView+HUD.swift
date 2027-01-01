import SwiftUI
import UIKit

extension ReaderView {
    private var hudChapterIndex: Int {
        let index = scrubbingChapterIndex.map { Int($0.rounded()) } ?? currentChapterIndex
        return max(0, min(max(0, chapters.count - 1), index))
    }

    private var hudChapterTitle: String {
        guard chapters.indices.contains(hudChapterIndex) else { return "" }
        return storage.readerConfig.effectiveChineseConversion.convert(chapters[hudChapterIndex].title)
    }

    /// Shared intra-chapter reading progress percentage so footer and bottom HUD bar agree
    /// and single-chapter / last-chapter Page 1 never falsely displays 100.0%.
    nonisolated public static func readingProgressPercent(
        chapterIndex: Int,
        totalChapters: Int,
        intraChapterFraction: Double?
    ) -> Double {
        guard totalChapters > 0 else { return 0 }
        let clampedIndex = max(0, min(totalChapters - 1, chapterIndex))
        let fraction: Double
        if let intra = intraChapterFraction, intra.isFinite {
            fraction = max(0.0, min(1.0, intra))
        } else {
            fraction = 1.0
        }
        return min(100.0, max(0.0, (Double(clampedIndex) + fraction) / Double(totalChapters) * 100.0))
    }

    func currentReadingProgressPercent(displayIndex: Int, isScrubbing: Bool) -> Double {
        guard !chapters.isEmpty else { return 0 }
        if isScrubbing {
            return Self.readingProgressPercent(chapterIndex: displayIndex, totalChapters: chapters.count, intraChapterFraction: 1.0)
        }
        let intra: Double?
        if isDuoSpreadActive && !showDuoSidebarTOC && !readerPages.isEmpty {
            intra = Double(min(currentSpreadIndex * 2 + 2, readerPages.count)) / Double(readerPages.count)
        } else if readingLayout == .page && !readerPages.isEmpty {
            intra = Double(min(currentPageIndex + 1, readerPages.count)) / Double(readerPages.count)
        } else if !formattedParagraphs.isEmpty {
            intra = Double(min(currentParagraphIndex + 1, formattedParagraphs.count)) / Double(formattedParagraphs.count)
        } else {
            intra = chapters.count == 1 ? 0.0 : nil
        }
        return Self.readingProgressPercent(chapterIndex: displayIndex, totalChapters: chapters.count, intraChapterFraction: intra)
    }

    // MARK: - Top HUD Bar (Apple Books Floating Liquid Glass)
    var topBar: some View {
        let isFloatingCoverPill = measuredCoverTrailingInset > 0
        let showBookmarkText = !isFloatingCoverPill && activeViewportSize.width >= 420
        let isCurrentBookmarked = notesStore.isBookmarked(
            book: book,
            chapterIndex: currentChapterIndex,
            paragraphIndex: currentParagraphIndex
        )
        return HStack(spacing: 10) {
            Button {
                isDismissing = true
                isRestoringPosition = true
                reflowQueue.cancel()
                activeCacheTask?.cancel()
                prefetchTask?.cancel()
                tocRefreshTask?.cancel()
                dictionaryLookupTask?.cancel()
                saveProgress(force: true)
                didSaveOnDismiss = true
                dismiss()
            } label: {
                AppIconView(.back, size: AppIconSize.button)
                    .foregroundColor(readerHUDPrimaryInk)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("返回")
            .accessibilityIdentifier("reader.top.back")

            VStack(alignment: .leading, spacing: 2) {
                Text(storage.readerConfig.effectiveChineseConversion.convert(book.title))
                    .font(AppTypography.bookTitle(size: 15.5, relativeTo: .headline))
                    .foregroundColor(readerHUDPrimaryInk)
                    .lineLimit(1)
                if currentChapter != nil {
                    Text(scrubbingChapterIndex == nil ? hudChapterTitle : "预览 · \(hudChapterTitle)")
                        .font(AppTypography.label(size: 11.5, bold: false, relativeTo: .caption))
                        .foregroundColor(readerHUDSecondaryInk)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            // Bookmark quick toggle
            Button {
                Haptics.light()
                closeMorePopoverMenu()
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
            .accessibilityIdentifier("reader.top.bookmark")

            // More Button: toggles in-app Liquid Glass popover (avoids system Menu colliding with Duo clock/battery status area)
            Button {
                Haptics.light()
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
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
            .accessibilityIdentifier("reader.top.more")
        }
        .padding(.horizontal, isFloatingCoverPill ? 12 : 16)
        .padding(.vertical, isFloatingCoverPill ? 6 : 8)
        .appleOpaqueReaderHUD(cornerRadius: isFloatingCoverPill ? 24 : 26)
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    func closeMorePopoverMenu() {
        showMorePopoverMenu = false
        moreMenuExpandedCache = false
        moreMenuExpandedAutoRead = false
    }

    func morePopoverActionRow(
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

    func morePopoverSubRow(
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

    var readerMorePopoverCard: some View {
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
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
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
                            let pausedRunID = UUID()
                            cacheRunID = pausedRunID
                            activeCacheTask?.cancel()
                            isCachingChapters = false
                            cacheProgressText = "已暂停缓存"
                            Task {
                                try? await Task.sleep(nanoseconds: 2_500_000_000)
                                guard !Task.isCancelled, cacheRunID == pausedRunID, !isCachingChapters else { return }
                                if cacheProgressText == "已暂停缓存" {
                                    cacheProgressText = nil
                                }
                            }
                        }
                    } else {
                        morePopoverActionRow(
                            title: "离线缓存",
                            systemImage: "arrow.down.circle",
                            trailingChevronExpanded: moreMenuExpandedCache
                        ) {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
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
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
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
        }
        .frame(width: cardWidth)
        .frame(maxHeight: maxCardHeight)
        .appleOpaqueReaderHUD(cornerRadius: 22)
        .shadow(color: Color.black.opacity(storage.readerConfig.theme.isDark ? 0.42 : 0.16), radius: 20, x: 0, y: 10)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("reader.morePopover")
        .accessibilityAction(.escape) {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                closeMorePopoverMenu()
            }
        }
    }

    // MARK: - Bottom HUD Bar (Apple Books Floating Liquid Glass)
    @ViewBuilder
    private func hudIcon(_ glyph: AppIconGlyph, size: CGFloat) -> some View {
        if glyph == .night && storage.readerConfig.theme.isDark {
            Image(systemName: "sun.max")
                .font(.system(size: size))
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            AppIconView(glyph, size: size)
        }
    }

    @ViewBuilder
    func bottomHUDItem(
        glyph: AppIconGlyph,
        title: String,
        isActive: Bool = false,
        activeColor: Color? = nil,
        horizontal: Bool
    ) -> some View {
        let fg: Color = isActive ? (activeColor ?? readerHUDAccent) : readerHUDPrimaryInk
        if horizontal {
            HStack(spacing: 6) {
                hudIcon(glyph, size: 17)
                Text(title)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .font(AppTypography.label(size: 13.5, bold: isActive, relativeTo: .footnote))
            }
            .foregroundColor(fg)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        } else {
            VStack(spacing: 4) {
                hudIcon(glyph, size: AppIconSize.button)
                Text(title)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .font(AppTypography.label(size: 11, bold: isActive, relativeTo: .caption2))
            }
            .foregroundColor(fg)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
    }

    var bottomBar: some View {
        let isWideHUD = activeViewportSize.width >= 560
        let displayIndex = hudChapterIndex
        let displayPct = Int(currentReadingProgressPercent(displayIndex: displayIndex, isScrubbing: scrubbingChapterIndex != nil).rounded())
        let displayChapterTitle = hudChapterTitle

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
                    closeMorePopoverMenu()
                    if currentChapterIndex > 0 {
                        switchChapter(to: currentChapterIndex - 1, proxy: nil)
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.medium))
                        .foregroundColor(readerHUDPrimaryInk)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("上一章")
                .buttonStyle(.plain)
                .disabled(currentChapterIndex <= 0)
                .opacity(currentChapterIndex <= 0 ? 0.38 : 1)

                if chapters.count > 1 {
                    // Omit `step: 1`: on iOS 26/27 SDK, stepped Sliders materialize one native Liquid Glass
                    // tick per step (1,000+ ticks on long novels), freezing the main thread on HUD reveal/exit.
                    Slider(
                        value: Binding(
                            get: { scrubbingChapterIndex ?? Double(currentChapterIndex) },
                            set: { newVal in
                                let rounded = newVal.rounded()
                                if scrubbingChapterIndex != rounded {
                                    scrubbingChapterIndex = rounded
                                }
                            }
                        ),
                        in: 0...Double(max(1, chapters.count - 1)),
                        onEditingChanged: { editing in
                            if editing {
                                closeMorePopoverMenu()
                            } else if let pending = scrubbingChapterIndex {
                                let target = max(0, min(chapters.count - 1, Int(pending.rounded())))
                                scrubbingChapterIndex = nil
                                if target != currentChapterIndex {
                                    switchChapter(to: target, proxy: nil)
                                }
                            }
                        }
                    )
                    .tint(AppPalette.celadon)
                    .accessibilityLabel("章节进度")
                    .accessibilityValue(displayChapterTitle)
                } else {
                    Spacer()
                }

                Button {
                    closeMorePopoverMenu()
                    if currentChapterIndex < chapters.count - 1 {
                        switchChapter(to: currentChapterIndex + 1, proxy: nil)
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.body.weight(.medium))
                        .foregroundColor(readerHUDPrimaryInk)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("下一章")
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

            HStack(spacing: 0) {
                Button {
                    closeMorePopoverMenu()
                    showChapterList = true
                } label: {
                    bottomHUDItem(glyph: .toc, title: "目录", horizontal: isWideHUD)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("reader.bottom.toc")
                Button {
                    closeMorePopoverMenu()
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
                if isLocalBook {
                    Button {
                        closeMorePopoverMenu()
                        showBookmarksAndNotes = true
                    } label: {
                        bottomHUDItem(glyph: .bookmark, title: "批注", horizontal: isWideHUD)
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        closeMorePopoverMenu()
                        showChangeSource = true
                    } label: {
                        bottomHUDItem(glyph: .swap, title: "换源", horizontal: isWideHUD)
                    }
                    .buttonStyle(.plain)
                }
                if isAutoReading {
                    Button {
                        closeMorePopoverMenu()
                        stopAutoRead()
                    } label: {
                        bottomHUDItem(glyph: .auto, title: "暂停", isActive: true, horizontal: isWideHUD)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("暂停自动阅读")
                }
                Button {
                    closeMorePopoverMenu()
                    Haptics.selection()
                    storage.toggleReaderPaper()
                } label: {
                    bottomHUDItem(
                        glyph: .night,
                        title: storage.readerConfig.theme.isDark ? "日间" : "夜间",
                        isActive: storage.readerConfig.theme.isDark,
                        horizontal: isWideHUD
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(storage.readerConfig.theme.isDark ? "切换到日间" : "切换到夜间")
                .accessibilityIdentifier("reader.bottom.paper")
                Button {
                    closeMorePopoverMenu()
                    Haptics.light()
                    showSettings = true
                } label: {
                    bottomHUDItem(glyph: .type, title: "排版", horizontal: isWideHUD)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("reader.bottom.settings")
            }
            .padding(.bottom, 2)
        }
        .padding(.top, 14)
        .padding(.bottom, 8)
        .appleOpaqueReaderHUD(cornerRadius: 26)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

}
