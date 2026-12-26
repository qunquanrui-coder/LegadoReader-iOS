import SwiftUI
import UIKit

extension ReaderView {
    // MARK: - Floating TTS Control Bar (with Neural Voice Actor Selector)
    var ttsModeSubtitle: String {
        switch speech.expressiveStyle {
        case .multiRoleDrama:
            return "多角色剧场 · 旁白:\(speech.selectedVoice.shortName) / 男女对白自动分角"
        case .emotionalSingleVoice:
            return "情感演绎 · 对白与情绪语调自适应"
        case .flat:
            return "标准播讲 · \(speech.selectedVoice.shortName)"
        }
    }

    var readerHUDPrimaryInk: Color {
        storage.readerConfig.theme.isDark ? Color.white : Color(red: 0.118, green: 0.098, blue: 0.086)
    }

    var readerHUDSecondaryInk: Color {
        storage.readerConfig.theme.isDark ? Color.white.opacity(0.68) : Color(red: 0.420, green: 0.373, blue: 0.337)
    }

    var readerHUDChipFill: Color {
        storage.readerConfig.theme.isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.06)
    }

    var readerHUDChipStroke: Color {
        storage.readerConfig.theme.isDark ? Color.white.opacity(0.20) : Color.black.opacity(0.08)
    }

    var readerHUDAccent: Color {
        AppPalette.readerAccent(isDarkTheme: storage.readerConfig.theme.isDark)
    }

    var readerHUDSolidAccent: Color {
        AppPalette.readerSolidAccentFill(isDarkTheme: storage.readerConfig.theme.isDark)
    }

    @ViewBuilder
    var listeningControls: some View {
        if showHUD && activeViewportSize.height < 410 {
            HStack(spacing: 4) {
                ttsPlaybackControls
                Spacer(minLength: 0)
                listeningWindowButtons
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .appleOpaqueReaderHUD(cornerRadius: 20)
            .padding(.horizontal, 16)
        } else {
            ttsControlOverlay
        }
    }

    @ViewBuilder
    private var listeningWindowButtons: some View {
        Button {
            showFullScreenTTS = true
        } label: {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(readerHUDPrimaryInk)
                .frame(width: 28, height: 28)
                .background(Circle().fill(readerHUDChipFill))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("全屏听书")

        Button {
            if let ctx = speech.context {
                if isSameSpeechBook(ctx.book, as: book) {
                    speech.stop()
                }
            } else if speech.isSpeaking || speech.isSuspendedForTransition {
                speech.stop()
            }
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
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("关闭听书")
    }

    var ttsControlOverlay: some View {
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
                listeningWindowButtons
            }

            if activeViewportSize.width < 560 {
                HStack(spacing: 16) { ttsPlaybackControls; Spacer() }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) { ttsSettingsControls }
                }
            } else {
                HStack(spacing: 12) {
                    ttsPlaybackControls
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) { ttsSettingsControls }
                    }
                }
            }
        }
        .padding(14)
        .appleOpaqueReaderHUD(cornerRadius: 20)
        .padding(.horizontal, 16)
    }

    /// Optional full-screen immersive listening player (`09-听书.png` style) expanded from the floating TTS bar.
    var fullScreenListeningSheet: some View {
        let totalParas = max(1, formattedParagraphs.count)
        let curPara = max(0, min(speech.currentParagraphIndex, totalParas - 1))
        let progress = formattedParagraphs.isEmpty ? 0 : Double(curPara + 1) / Double(totalParas)
        let currentLine = formattedParagraphs.indices.contains(curPara) ? formattedParagraphs[curPara] : ""
        let nextLine = formattedParagraphs.indices.contains(curPara + 1) ? formattedParagraphs[curPara + 1] : ""

        return GeometryReader { geo in
            let wide = geo.size.width >= 560
            let safeTop = max(16, geo.safeAreaInsets.top + 10)
            let safeBottom = max(20, geo.safeAreaInsets.bottom + 12)
            let safeTrailing = max(geo.safeAreaInsets.trailing, measuredCoverTrailingInset)
            let horizontalPad: CGFloat = wide ? 36 : 20

            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.20, green: 0.18, blue: 0.15),
                             Color(red: 0.098, green: 0.098, blue: 0.090)],
                    startPoint: .top, endPoint: .bottom
                )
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
                                    width: min(150, geo.size.height * 0.18),
                                    height: min(210, geo.size.height * 0.252),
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

    func fullScreenTTSDetailsColumn(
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
                        .font(.body.weight(.medium))
                        .lineSpacing(4)
                        .foregroundColor(Color(red: 0.98, green: 0.96, blue: 0.91))
                        .lineLimit(4)
                }
                if !nextLine.isEmpty {
                    Text(nextLine)
                        .font(.subheadline)
                        .foregroundColor(Color.white.opacity(0.70))
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))

            if !formattedParagraphs.isEmpty {
                let number = min(max(1, speech.currentParagraphIndex + 1), formattedParagraphs.count)
                HStack {
                    Button { speech.skipPrevious() } label: {
                        Image(systemName: "backward.end.fill").frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("上一段")
                    VStack(spacing: 6) {
                        Text("第 \(number) / \(formattedParagraphs.count) 段")
                            .font(.caption.monospacedDigit())
                        ProgressView(value: progress)
                            .tint(Color(red: 0.53, green: 0.73, blue: 0.65))
                            .accessibilityHidden(true)
                    }
                    Button { speech.skipNext() } label: {
                        Image(systemName: "forward.end.fill").frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("下一段")
                }
                .foregroundColor(.white)
                .disabled(!ownsSpeech || !speech.isSpeaking)
            }

            HStack(spacing: 14) {
                Spacer(minLength: 0)
                GlassPillButton(systemImage: "chevron.left.2", height: 44, accessibilityLabel: "上一章") {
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
                    Text((speech.isSpeaking && ownsSpeech && !speech.isPaused) ? "暂停" : "播放")
                        .frame(minWidth: 72)
                }
                .buttonStyle(.yunJuanImmersivePrimary)

                GlassPillButton(systemImage: "chevron.right.2", height: 44, accessibilityLabel: "下一章") {
                    if currentChapterIndex < chapters.count - 1 {
                        switchChapter(to: currentChapterIndex + 1, proxy: nil, autoContinueTTS: true)
                    }
                }
                .disabled(currentChapterIndex >= chapters.count - 1)
                Spacer(minLength: 0)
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
                        Text("定时关闭")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 16)
                            .frame(height: 44)
                            .background(Capsule().fill(Color.white.opacity(0.16)))
                            .overlay(Capsule().stroke(Color.white.opacity(0.28), lineWidth: 1))
                    }

                    Menu {
                        ForEach([Float(0.8), Float(1.0), Float(1.25), Float(1.5)], id: \.self) { rate in
                            Button(String(format: "%gx 语速", rate)) { speech.setRate(rate) }
                        }
                    } label: {
                        Text(String(format: "语速 %gx", speech.speechRateMultiplier))
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 16)
                            .frame(height: 44)
                            .background(Capsule().fill(Color.white.opacity(0.16)))
                            .overlay(Capsule().stroke(Color.white.opacity(0.28), lineWidth: 1))
                    }

                    GlassPillButton(title: "声线工坊", height: 44, accessibilityLabel: "打开声线工坊") {
                        pendingSheetAfterFullScreenTTS = .ttsIntelligence
                        showFullScreenTTS = false
                    }

                    GlassPillButton(title: "目录", height: 44, accessibilityLabel: "打开章节目录") {
                        pendingSheetAfterFullScreenTTS = .chapterList
                        showFullScreenTTS = false
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    var ttsPlaybackControls: some View {
        Button {
            speech.skipPrevious()
        } label: {
            Image(systemName: "backward.end.fill")
                .font(.system(size: 15))
                .foregroundColor(readerHUDPrimaryInk)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("上一段")
        .disabled(!ownsSpeech || !speech.isSpeaking)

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
                    .frame(width: 44, height: 44)
                if speech.isLoadingAudio {
                    ProgressView()
                        .tint(.white)
                        .scaleEffect(0.75)
                } else {
                    Image(systemName: (speech.isSpeaking && ownsSpeech && !speech.isPaused) ? "pause.fill" : "play.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.white)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel((speech.isSpeaking && ownsSpeech && !speech.isPaused) ? "暂停听书" : "播放听书")

        Button {
            speech.skipNext()
        } label: {
            Image(systemName: "forward.end.fill")
                .font(.system(size: 15))
                .foregroundColor(readerHUDPrimaryInk)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("下一段")
        .disabled(!ownsSpeech || !speech.isSpeaking)
    }

    @ViewBuilder
    var ttsSettingsControls: some View {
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
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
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
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }

        Menu {
            ForEach([Float(0.8), Float(1.0), Float(1.25), Float(1.5)], id: \.self) { rate in
                Button(String(format: "%gx 语速", rate)) {
                    speech.setRate(rate)
                }
            }
        } label: {
            Text(String(format: "%gx", speech.speechRateMultiplier))
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(readerHUDChipFill)
                .foregroundColor(readerHUDPrimaryInk)
                .clipShape(Capsule())
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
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
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("定时关闭")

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
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("打开声线工坊")
        .buttonStyle(.plain)
    }

}
