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
    var fullScreenListeningSheet: some View {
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
    var ttsPlaybackControls: some View {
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

}
