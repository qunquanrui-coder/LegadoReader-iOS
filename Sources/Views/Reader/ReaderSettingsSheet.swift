import SwiftUI
import UniformTypeIdentifiers

@MainActor
public struct ReaderSettingsSheet: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var storage = StorageManager.shared
    @ObservedObject private var fontManager = CustomFontManager.shared
    @State private var newPurifyWord = ""
    @State private var typographyProfile: ReaderViewportProfile
    @State private var showFontImporter = false
    @State private var isImportingFont = false
    @State private var fontImportTask: Task<Void, Never>? = nil
    @State private var fontToRemove: CustomFontEntry?
    @State private var fontImportStatus: String? = nil
    @State private var fontImportIsError = false
    @State private var showMoreSettings = false
    @State private var hasUnsavedSliderConfig = false

    public init(initialTypographyProfile: ReaderViewportProfile = .compact) {
        _typographyProfile = State(initialValue: initialTypographyProfile)
    }

    @Environment(\.dismiss) private var dismiss

    public var body: some View {
        VStack(spacing: 0) {
            Text("排版")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 48)
                .overlay(alignment: .trailing) {
                    Button {
                        dismiss()
                    } label: {
                        Text("完成")
                            .font(.body.weight(.semibold))
                            .foregroundColor(AppPalette.inkAccent)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("reader.settings.done")
                }
                .padding(.horizontal, 20)
                .padding(.top, 10)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    typographySettings
                    Divider().padding(.horizontal, 20)
                    brightnessSettings
                    Divider().padding(.horizontal, 20)
                    paperSettings
                    fontSettings
                    Divider().padding(.horizontal, 20)
                    turnSettings
                    advancedSettings
                }
                .padding(.top, 16)
                .padding(.bottom, 24)
            }
        }
        .modifier(FrostedSheetBackgroundModifier())
        .alert(item: $fontToRemove) { entry in
            Alert(
                title: Text("删除字体「\(entry.displayName)」？"),
                message: Text("将移除已导入的字体文件。如果正在使用该字体，正文将切回内置字体。"),
                primaryButton: .destructive(Text("删除")) { removeFont(entry) },
                secondaryButton: .cancel(Text("取消"))
            )
        }
        .presentationDragIndicator(.visible)
        .presentationDetents([.fraction(0.59), .large])
        .onDisappear {
            if hasUnsavedSliderConfig {
                hasUnsavedSliderConfig = false
                storage.saveConfig()
            }
            fontImportTask?.cancel()
            fontImportTask = nil
            isImportingFont = false
        }
    }

    private var brightnessSettings: some View {
        let followSystem = storage.readerConfig.effectiveFollowSystemBrightness
        let dimPct = Int((storage.readerConfig.effectiveNightDimLevel * 100).rounded())
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("亮度与夜间护眼")
                    .font(AppTypography.bookTitle(size: 14, relativeTo: .subheadline))
                    .foregroundColor(AppPalette.primaryInk)
                Spacer()
                Toggle("跟随系统", isOn: Binding(
                    get: { storage.readerConfig.effectiveFollowSystemBrightness },
                    set: { follow in
                        Haptics.selection()
                        if !follow && storage.readerConfig.customBrightness == nil {
                            storage.readerConfig.effectiveCustomBrightness = Double(ReaderScreenBrightness.current)
                        }
                        storage.readerConfig.effectiveFollowSystemBrightness = follow
                        storage.saveConfig()
                    }
                ))
                .labelsHidden()
                .tint(AppPalette.inkAccent)
                .accessibilityLabel("亮度跟随系统")
                Text(followSystem ? "跟随系统" : "独立亮度")
                    .font(.caption.weight(.medium))
                    .foregroundColor(.secondary)
            }

            if !followSystem {
                HStack(spacing: 10) {
                    Image(systemName: "sun.min")
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                    Slider(
                        value: Binding(
                            get: { storage.readerConfig.effectiveCustomBrightness },
                            set: { val in
                                hasUnsavedSliderConfig = true
                                storage.readerConfig.effectiveCustomBrightness = val
                                ReaderScreenBrightness.current = CGFloat(val)
                            }
                        ),
                        in: 0.05...1.0,
                        onEditingChanged: { editing in
                            if !editing {
                                hasUnsavedSliderConfig = false
                                storage.saveConfig()
                            }
                        }
                    )
                    .tint(AppPalette.inkAccent)
                    .accessibilityLabel("阅读屏幕亮度")
                    Image(systemName: "sun.max.fill")
                        .font(.system(size: 14))
                        .foregroundColor(AppPalette.inkAccent)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Label("夜间暗化遮罩", systemImage: "moon.haze.fill")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(AppPalette.primaryInk)
                    Spacer()
                    Text(dimPct == 0 ? "关闭" : "降亮 \(dimPct)%")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundColor(dimPct == 0 ? .secondary : AppPalette.inkAccent)
                }
                Slider(
                    value: Binding(
                        get: { storage.readerConfig.effectiveNightDimLevel },
                        set: { val in
                            hasUnsavedSliderConfig = true
                            storage.readerConfig.effectiveNightDimLevel = val
                        }
                    ),
                    in: 0.0...0.65,
                    onEditingChanged: { editing in
                        if !editing {
                            hasUnsavedSliderConfig = false
                            storage.saveConfig()
                        }
                    }
                )
                .tint(AppPalette.inkAccent)
                .accessibilityLabel("夜间暗化遮罩强度")
            }
        }
        .padding(.horizontal, 20)
    }

    private var paperSettings: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("背景主题")
                .font(AppTypography.bookTitle(size: 14, relativeTo: .subheadline))
                .foregroundColor(AppPalette.primaryInk)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(ReaderBackgroundTheme.allCases, id: \.self) { theme in
                        let isSelected = storage.readerConfig.theme == theme
                        Button {
                            Haptics.selection()
                            storage.selectReaderPaper(theme)
                        } label: {
                            VStack(spacing: 6) {
                                Circle()
                                    .fill(theme.backgroundColor)
                                    .frame(width: 36, height: 36)
                                    .overlay(
                                        Circle()
                                            .stroke(
                                                isSelected ? AppPalette.inkAccent : AppPalette.solidCardBorder,
                                                lineWidth: isSelected ? 2.5 : 1
                                            )
                                    )
                                    .overlay {
                                        if isSelected {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 15, weight: .bold))
                                                .foregroundColor(theme.textColor)
                                                .accessibilityHidden(true)
                                        }
                                    }
                                Text(theme.rawValue)
                                    .font(.caption2.weight(isSelected ? .semibold : .regular))
                                    .foregroundColor(isSelected ? AppPalette.inkAccent : .primary)
                            }
                            .frame(minWidth: 44, minHeight: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .padding(.horizontal, 20)
    }

    private var fontSettings: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("字体")
                    .font(AppTypography.bookTitle(size: 14, relativeTo: .subheadline))
                    .foregroundColor(AppPalette.primaryInk)
                Spacer()
                Button {
                    showFontImporter = true
                } label: {
                    HStack(spacing: 4) {
                        if isImportingFont {
                            ProgressView().scaleEffect(0.75)
                        } else {
                            Image(systemName: "plus.circle.fill")
                        }
                        Text(isImportingFont ? "导入中…" : "导入字体 (.ttf/.otf)")
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(AppPalette.inkAccent)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .disabled(isImportingFont)
            }

            HStack(spacing: 10) {
                ForEach(ReaderFontDesign.allCases, id: \.self) { design in
                    let isSelected = (storage.readerConfig.customFontPostScriptName == nil) && (storage.readerConfig.fontDesign == design)
                    Button {
                        Haptics.selection()
                        storage.readerConfig.customFontPostScriptName = nil
                        storage.readerConfig.fontDesign = design
                        storage.saveConfig()
                    } label: {
                        Text(design.rawValue)
                            .font(design == .rounded
                                  ? BundledFontRegistry.swiftUIFont(size: 13.5, bold: true)
                                  : .system(size: 13.5, weight: .semibold, design: design.swiftUIDesign))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 44)
                            .background(Capsule().fill(isSelected ? AppPalette.solidAccentFill : AppPalette.solidCardBackground))
                            .foregroundColor(isSelected ? .white : .primary)
                            .overlay(
                                Capsule()
                                    .stroke(isSelected ? Color.clear : AppPalette.solidCardBorder, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }

            if !fontManager.fonts.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(fontManager.fonts) { entry in
                            importedFontButton(entry)
                        }
                    }
                }
            }

            if let status = fontImportStatus {
                Text(status)
                    .font(.caption)
                    .foregroundColor(fontImportIsError ? AppPalette.vermilion : AppPalette.celadon)
            }
        }
        .padding(.horizontal, 20)
        .fileImporter(
            isPresented: $showFontImporter,
            allowedContentTypes: [UTType(filenameExtension: "ttf") ?? .font, UTType(filenameExtension: "otf") ?? .font],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first, !isImportingFont else { return }
                isImportingFont = true
                fontImportIsError = false
                fontImportStatus = "正在校验并导入字体…"
                fontImportTask?.cancel()
                fontImportTask = Task {
                    do {
                        let imported = try await fontManager.importFontAsync(from: url)
                        guard !Task.isCancelled else { return }
                        storage.readerConfig.customFontPostScriptName = imported.postScriptName
                        storage.saveConfig()
                        isImportingFont = false
                        fontImportIsError = false
                        fontImportStatus = "已导入并启用字体「\(imported.displayName)」"
                    } catch is CancellationError {
                        isImportingFont = false
                    } catch {
                        isImportingFont = false
                        fontImportIsError = true
                        fontImportStatus = error.localizedDescription
                    }
                }
            case .failure(let err):
                let nsErr = err as NSError
                if nsErr.domain == NSCocoaErrorDomain && nsErr.code == NSUserCancelledError { return }
                fontImportIsError = true
                fontImportStatus = "导入失败：\(err.localizedDescription)"
            }
        }
    }

    private func importedFontButton(_ entry: CustomFontEntry) -> some View {
        let selected = storage.readerConfig.customFontPostScriptName == entry.postScriptName
        return HStack(spacing: 8) {
            Button {
                Haptics.selection()
                storage.readerConfig.customFontPostScriptName = entry.postScriptName
                storage.saveConfig()
            } label: {
                Text(entry.displayName)
                    .font(.custom(entry.postScriptName, size: 14, relativeTo: .subheadline))
                    .lineLimit(1)
                    .padding(.leading, 14)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityAddTraits(selected ? .isSelected : [])
            Button {
                fontToRemove = entry
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.body)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("删除字体\(entry.displayName)")
        }
        .buttonStyle(.plain)
        .foregroundColor(selected ? Color.white : AppPalette.primaryInk)
        .background(Capsule().fill(selected ? AppPalette.solidAccentFill : AppPalette.solidCardBackground))
        .overlay(Capsule().strokeBorder(AppPalette.solidCardBorder, lineWidth: 1).allowsHitTesting(false))
    }

    private func removeFont(_ entry: CustomFontEntry) {
        if storage.readerConfig.customFontPostScriptName == entry.postScriptName {
            storage.readerConfig.customFontPostScriptName = nil
            storage.saveConfig()
        }
        fontManager.deleteFont(id: entry.id)
        fontImportStatus = nil
    }

    private var turnSettings: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("翻页模式与动效")
                .font(AppTypography.bookTitle(size: 14, relativeTo: .subheadline))
                .foregroundColor(AppPalette.primaryInk)

            HStack(spacing: 8) {
                ForEach(ReaderPageTurnMode.allCases, id: \.self) { mode in
                    let isSelected = storage.readerConfig.effectivePageTurnMode == mode
                    Button {
                        Haptics.selection()
                        storage.readerConfig.effectivePageTurnMode = mode
                        storage.saveConfig()
                    } label: {
                        Text(mode.rawValue)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.78)
                            .padding(.horizontal, 6)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 44)
                            .background(Capsule().fill(isSelected ? AppPalette.solidAccentFill : AppPalette.solidCardBackground))
                            .foregroundColor(isSelected ? .white : .primary)
                            .overlay(
                                Capsule()
                                    .stroke(isSelected ? Color.clear : AppPalette.solidCardBorder, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }

            let isVerticalScroll = storage.readerConfig.effectivePageTurnMode == .verticalScroll
            HStack(spacing: 8) {
                ForEach(ReaderPageTransitionStyle.allCases, id: \.self) { tStyle in
                    let isSelected = storage.readerConfig.effectivePageTransitionStyle == tStyle
                    Button {
                        Haptics.selection()
                        storage.readerConfig.effectivePageTransitionStyle = tStyle
                        storage.saveConfig()
                    } label: {
                        Text(tStyle.rawValue)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                            .padding(.horizontal, 6)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 44)
                            .background(Capsule().fill(isSelected ? AppPalette.solidAccentFill : AppPalette.solidCardBackground))
                            .foregroundColor(isSelected ? .white : .primary)
                            .overlay(
                                Capsule()
                                    .stroke(isSelected ? Color.clear : AppPalette.solidCardBorder, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .disabled(isVerticalScroll)
            .opacity(isVerticalScroll ? 0.42 : 1.0)
            if isVerticalScroll {
                Text("翻页动效仅在左右翻页或双页模式下生效")
                    .font(.caption2)
                    .foregroundColor(AppPalette.secondaryInk)
            }
        }
        .padding(.horizontal, 20)
    }

    private var advancedSettings: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                Haptics.light()
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                    showMoreSettings.toggle()
                }
            } label: {
                HStack {
                    Text("更多排版设置")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.primary)
                    Spacer()
                    Image(systemName: showMoreSettings ? "chevron.down" : "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(AppPalette.solidCardBackground)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(AppPalette.solidCardBorder, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)

            if showMoreSettings {
                moreSettingsContent
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 20)
    }

    // MARK: - More Settings (Collapsed by Default)
    private var moreSettingsContent: some View {
        let currentParaGap = storage.readerConfig.effectiveParagraphSpacing(forLineSpacing: selectedTypography.lineSpacing)
        return VStack(alignment: .leading, spacing: 14) {
            // 精细纸书排版（页边距、段间距、首行缩进、两端对齐）
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("纸书版面微调")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.secondary)
                    Spacer()
                    if storage.readerConfig.paragraphSpacing != nil {
                        Button("段距跟随行距") {
                            Haptics.selection()
                            storage.readerConfig.paragraphSpacing = nil
                            storage.saveConfig()
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundColor(AppPalette.inkAccent)
                    }
                }

                typographyControl(
                    title: "左右页边距",
                    symbol: "arrow.left.and.right.square",
                    value: storage.readerConfig.effectiveHorizontalMargin,
                    limits: 10...36,
                    decrease: {
                        Haptics.selection()
                        storage.readerConfig.effectiveHorizontalMargin -= 2
                        storage.saveConfig()
                    },
                    increase: {
                        Haptics.selection()
                        storage.readerConfig.effectiveHorizontalMargin += 2
                        storage.saveConfig()
                    }
                )

                typographyControl(
                    title: "段落间距",
                    symbol: "text.alignleft",
                    value: currentParaGap,
                    limits: 4...40,
                    decrease: {
                        Haptics.selection()
                        storage.readerConfig.paragraphSpacing = max(4, currentParaGap - 2)
                        storage.saveConfig()
                    },
                    increase: {
                        Haptics.selection()
                        storage.readerConfig.paragraphSpacing = min(40, currentParaGap + 2)
                        storage.saveConfig()
                    }
                )

                Toggle(isOn: Binding(
                    get: { storage.readerConfig.effectiveFirstLineIndent },
                    set: { val in
                        Haptics.selection()
                        storage.readerConfig.effectiveFirstLineIndent = val
                        storage.saveConfig()
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("首行两格缩进")
                            .font(.system(size: 13.5, weight: .semibold))
                        Text("传统中文小说段首空两格；关闭后左齐现代排版")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                }
                .tint(AppPalette.inkAccent)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(AppPalette.solidCardBackground))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(AppPalette.solidCardBorder, lineWidth: 1))

                Toggle(isOn: Binding(
                    get: { storage.readerConfig.effectiveJustifiedAlignment },
                    set: { val in
                        Haptics.selection()
                        storage.readerConfig.effectiveJustifiedAlignment = val
                        storage.saveConfig()
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("两端对齐（分页 / 双页）")
                            .font(.system(size: 13.5, weight: .semibold))
                        Text("在左右翻页与双页书本模式下让左右边缘齐整如纸书")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                }
                .tint(AppPalette.inkAccent)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(AppPalette.solidCardBackground))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(AppPalette.solidCardBorder, lineWidth: 1))
            }

            // 双页与书脊
            VStack(spacing: 10) {
                Toggle(isOn: Binding(
                    get: { storage.readerConfig.effectiveAutoDuoSpread },
                    set: { val in
                        storage.readerConfig.effectiveAutoDuoSpread = val
                        storage.saveConfig()
                    }
                )) {
                    HStack(spacing: 6) {
                        Image(systemName: "rectangle.split.2x1.fill")
                            .foregroundColor(AppPalette.inkAccent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("空间充足时自动双页阅读")
                                .font(.system(size: 13.5, weight: .semibold))
                            Text("仅在内屏横展（宽大于高）时对开双页；外屏及内屏竖立时自动单页")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                    }
                }
                .tint(AppPalette.inkAccent)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(AppPalette.solidCardBackground))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(AppPalette.solidCardBorder, lineWidth: 1))

                Toggle(isOn: Binding(
                    get: { storage.readerConfig.effectiveShowDuoSpine },
                    set: { val in
                        storage.readerConfig.effectiveShowDuoSpine = val
                        storage.saveConfig()
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("双页书脊装饰")
                            .font(.system(size: 13.5, weight: .semibold))
                        Text("默认使用简洁分隔；开启后显示仿书脊阴影")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                }
                .tint(AppPalette.inkAccent)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(AppPalette.solidCardBackground))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(AppPalette.solidCardBorder, lineWidth: 1))

                // 屏幕常亮
                Toggle(isOn: Binding(
                    get: { storage.readerConfig.effectiveKeepScreenAwake },
                    set: { val in
                        storage.readerConfig.effectiveKeepScreenAwake = val
                        storage.saveConfig()
                    }
                )) {
                    HStack(spacing: 6) {
                        Image(systemName: "sun.max.fill")
                            .foregroundColor(AppPalette.gildedAmber)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("阅读时屏幕常亮")
                                .font(.system(size: 13.5, weight: .semibold))
                            Text("沉浸阅读期间防止系统自动息屏；退出阅读页立即恢复")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                    }
                }
                .tint(AppPalette.inkAccent)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(AppPalette.solidCardBackground))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(AppPalette.solidCardBorder, lineWidth: 1))

                // 借源补全
                Toggle(isOn: Binding(
                    get: { storage.readerConfig.effectiveAutoFailoverSource },
                    set: { val in
                        storage.readerConfig.effectiveAutoFailoverSource = val
                        storage.saveConfig()
                    }
                )) {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                            .foregroundColor(AppPalette.celadon)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("正文加载失败自动借源补全")
                                .font(.system(size: 13.5, weight: .semibold))
                            Text("当前书源拉取异常时，自动从其他健康书源临时拉取本章正文")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                    }
                }
                .tint(AppPalette.celadon)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(AppPalette.solidCardBackground))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(AppPalette.solidCardBorder, lineWidth: 1))
            }

            // 点击区域
            tapModeSettings

            // 繁简转换（单独小标题）
            VStack(alignment: .leading, spacing: 8) {
                Text("繁简转换")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.secondary)

                HStack(spacing: 8) {
                    ForEach(ChineseConversionMode.allCases, id: \.self) { conv in
                        let isSelected = storage.readerConfig.effectiveChineseConversion == conv
                        Button {
                            Haptics.selection()
                            storage.readerConfig.effectiveChineseConversion = conv
                            storage.saveConfig()
                        } label: {
                            Text(conv.rawValue)
                                .font(.system(size: 13, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: 44)
                                .background(Capsule().fill(isSelected ? AppPalette.solidAccentFill : AppPalette.solidCardBackground))
                                .foregroundColor(isSelected ? .white : .primary)
                                .overlay(
                                    Capsule()
                                        .stroke(isSelected ? Color.clear : AppPalette.solidCardBorder, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
            }

            // 广告净化
            VStack(alignment: .leading, spacing: 10) {
                Text("正文广告净化（自定义屏蔽词）")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.secondary)

                HStack(spacing: 8) {
                    TextField("输入要过滤的网站水印或广告词…", text: $newPurifyWord)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(AppPalette.solidCardBackground))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(AppPalette.solidCardBorder, lineWidth: 1))

                    Button {
                        let clean = newPurifyWord.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !clean.isEmpty && !storage.readerConfig.effectivePurifyRules.contains(clean) {
                            storage.readerConfig.effectivePurifyRules.append(clean)
                            storage.saveConfig()
                            newPurifyWord = ""
                        }
                    } label: {
                        Text("添加")
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(AppPalette.solidAccentFill))
                            .foregroundColor(.white)
                    }
                }

                if !storage.readerConfig.effectivePurifyRules.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(storage.readerConfig.effectivePurifyRules, id: \.self) { rule in
                                HStack(spacing: 4) {
                                    Text(rule)
                                        .font(.system(size: 11.5))
                                    Button {
                                        storage.readerConfig.effectivePurifyRules.removeAll(where: { $0 == rule })
                                        storage.saveConfig()
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.system(size: 12))
                                            .foregroundColor(.secondary)
                                    }
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(AppPalette.solidCardBackground))
                                .overlay(Capsule().stroke(AppPalette.solidCardBorder, lineWidth: 1))
                            }
                        }
                    }
                }
            }
        }
    }

    private var typographySettings: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("字号与行距")
                .font(AppTypography.bookTitle(size: 14, relativeTo: .subheadline))
                .foregroundColor(AppPalette.primaryInk)

            HStack(spacing: 8) {
                ForEach(ReaderViewportProfile.allCases, id: \.self) { profile in
                    let active = (typographyProfile == profile)
                    Button {
                        Haptics.light()
                        typographyProfile = profile
                    } label: {
                        Text(profile.title)
                            .font(.system(size: 13, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 44)
                            .background(Capsule().fill(active ? AppPalette.solidAccentFill : AppPalette.solidCardBackground))
                            .foregroundColor(active ? .white : .primary)
                            .overlay(
                                Capsule()
                                    .stroke(active ? Color.clear : AppPalette.solidCardBorder, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }

            typographyControl(
                title: "字号",
                symbol: "textformat.size",
                value: selectedTypography.fontSize,
                limits: 13...34,
                decrease: { adjustTypography(fontDelta: -1) },
                increase: { adjustTypography(fontDelta: 1) }
            )
            typographyControl(
                title: "行距",
                symbol: "arrow.up.and.down.text.horizontal",
                value: selectedTypography.lineSpacing,
                limits: 4...26,
                decrease: { adjustTypography(lineDelta: -2) },
                increase: { adjustTypography(lineDelta: 2) }
            )
        }
        .padding(.horizontal, 20)
    }

    private var selectedTypography: ReaderTypography { storage.readerConfig.typography(for: typographyProfile) }

    private func adjustTypography(fontDelta: CGFloat = 0, lineDelta: CGFloat = 0) {
        Haptics.selection()
        let current = selectedTypography
        let typography = ReaderTypography(
            fontSize: fontDelta == 0 ? current.fontSize : min(34, max(13, current.fontSize + fontDelta)),
            lineSpacing: lineDelta == 0 ? current.lineSpacing : min(26, max(4, current.lineSpacing + lineDelta))
        )
        storage.readerConfig.setTypography(typography, for: typographyProfile)
        storage.saveConfig()
    }

    private func typographyControl(
        title: String,
        symbol: String,
        value: CGFloat,
        limits: ClosedRange<CGFloat>,
        decrease: @escaping () -> Void,
        increase: @escaping () -> Void
    ) -> some View {
        HStack {
            Label(title, systemImage: symbol)
                .font(.system(size: 14, weight: .medium))
            Spacer()
            HStack(spacing: 12) {
                Button(action: decrease) {
                    Image(systemName: "minus")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("减小\(title)")
                .disabled(value <= limits.lowerBound)
                Text("\(Int(value))")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .frame(minWidth: 30)
                    .accessibilityLabel("\(title) \(Int(value))")
                Button(action: increase) {
                    Image(systemName: "plus")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("增大\(title)")
                .disabled(value >= limits.upperBound)
            }
            .foregroundColor(.primary)
            .background(Capsule().fill(AppPalette.solidCardBackground))
            .overlay(Capsule().stroke(AppPalette.solidCardBorder, lineWidth: 1))
        }
    }

    private var tapModeSettings: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("点击翻页区域")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.secondary)
            Picker("点击翻页区域", selection: Binding(
                get: { storage.readerConfig.effectiveTapMode },
                set: { storage.readerConfig.effectiveTapMode = $0; storage.saveConfig() }
            )) {
                ForEach(ReaderTapMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            Text(storage.readerConfig.effectiveTapMode.explanation)
                .font(.caption)
                .foregroundColor(.secondary)
            Text("用于单页和双页点击翻页；滑动翻页仍按原方向操作。")
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }
}

private struct FrostedSheetBackgroundModifier: ViewModifier {
    @Environment(\.appGlassTheme) private var glassTheme

    func body(content: Content) -> some View {
        let _ = glassTheme
        if #available(iOS 16.4, *) {
            content
                .presentationBackground(AppPalette.canvasBackground)
        } else {
            content
                .background(AppPalette.canvasBackground)
        }
    }
}
