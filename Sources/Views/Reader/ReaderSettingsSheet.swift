import SwiftUI
import UniformTypeIdentifiers

@MainActor
public struct ReaderSettingsSheet: View {
    @ObservedObject var storage = StorageManager.shared
    @ObservedObject private var fontManager = CustomFontManager.shared
    @State private var newPurifyWord = ""
    @State private var typographyProfile: ReaderViewportProfile
    @State private var showFontImporter = false
    @State private var fontImportStatus: String? = nil
    
    public init(initialTypographyProfile: ReaderViewportProfile = .compact) {
        _typographyProfile = State(initialValue: initialTypographyProfile)
    }
    
    public var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 20) {
                Capsule()
                    .fill(Color.secondary.opacity(0.3))
                    .frame(width: 40, height: 5)
                    .padding(.top, 10)
                
                // Live Typography & Theme Preview Card
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        HStack(spacing: 5) {
                            Image(systemName: "paintbrush.pointed.fill")
                                .font(.system(size: 11))
                            Text("云卷雅致书房 · 实时排版预览")
                                .font(.system(size: 11, weight: .bold))
                        }
                        .foregroundColor(storage.readerConfig.theme.textColor.opacity(0.65))
                        Spacer()
                        let activeFontLabel = storage.readerConfig.customFontPostScriptName
                            .flatMap { ps in fontManager.fonts.first(where: { $0.postScriptName == ps })?.displayName }
                            ?? storage.readerConfig.fontDesign.rawValue
                        Text("\(storage.readerConfig.theme.rawValue) · \(activeFontLabel) · \(Int(selectedTypography.fontSize))pt")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(storage.readerConfig.theme.textColor.opacity(0.55))
                            .lineLimit(1)
                    }
                    
                    Text("清风徐来，水波不兴。举酒属客，诵明月之诗，歌窈窕之章。")
                        .font(storage.readerConfig.swiftUIFont(size: selectedTypography.fontSize))
                        .foregroundColor(storage.readerConfig.theme.textColor)
                        .lineSpacing(selectedTypography.lineSpacing)
                        .lineLimit(2)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(storage.readerConfig.theme.backgroundColor)
                        .overlay(OrientalFiligreeFrame(cornerRadius: 16))
                        .shadow(color: Color.black.opacity(0.07), radius: 8, x: 0, y: 3)
                )
                .padding(.horizontal, 20)
                
                // 1. Page Turn Mode & Chinese Conversion
                VStack(alignment: .leading, spacing: 12) {
                    Text("翻页模式与 iPhone Duo 双屏适配")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.secondary)
                    
                    HStack(spacing: 8) {
                        ForEach(ReaderPageTurnMode.allCases, id: \.self) { mode in
                            let isSelected = storage.readerConfig.effectivePageTurnMode == mode
                            let iconName = mode == .verticalScroll
                                ? "arrow.up.and.down.square"
                                : (mode == .horizontalSlide ? "rectangle.portrait.arrowtriangle.2.outward" : "rectangle.split.2x1.fill")
                            Button {
                                Haptics.selection()
                                storage.readerConfig.effectivePageTurnMode = mode
                                storage.saveConfig()
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: iconName)
                                        .font(.system(size: 12))
                                    Text(mode.rawValue)
                                        .font(.system(size: 12, weight: .semibold))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(isSelected ? AppPalette.inkAccent.opacity(0.15) : AppPalette.cardBackground)
                                .foregroundColor(isSelected ? AppPalette.inkAccent : .primary)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .stroke(isSelected ? AppPalette.inkAccent : AppPalette.cardBorder, lineWidth: isSelected ? 1.5 : 0.8)
                                )
                            }
                        }
                    }
                    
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
                                    .font(.system(size: 13, weight: .semibold))
                                Text("仅在内屏横展（宽大于高）时对开双页；外屏及内屏竖立时自动单页")
                                    .font(.system(size: 10))
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                    .tint(AppPalette.inkAccent)
                    .padding(10)
                    .background(AppPalette.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(AppPalette.cardBorder, lineWidth: 0.8))
                    
                    Toggle(isOn: Binding(
                        get: { storage.readerConfig.effectiveShowDuoSpine },
                        set: { val in
                            storage.readerConfig.effectiveShowDuoSpine = val
                            storage.saveConfig()
                        }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("双页书脊装饰")
                                .font(.system(size: 13, weight: .semibold))
                            Text("默认使用简洁分隔；开启后显示仿书脊阴影")
                                .font(.system(size: 10))
                                .foregroundColor(.secondary)
                        }
                    }
                    .tint(AppPalette.inkAccent)
                    .padding(10)
                    .background(AppPalette.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(AppPalette.cardBorder, lineWidth: 0.8))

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
                                    .font(.system(size: 13, weight: .semibold))
                                Text("沉浸阅读期间防止系统自动息屏；退出阅读页立即恢复")
                                    .font(.system(size: 10))
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                    .tint(AppPalette.inkAccent)
                    .padding(10)
                    .background(AppPalette.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(AppPalette.cardBorder, lineWidth: 0.8))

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
                                    .font(.system(size: 13, weight: .semibold))
                                Text("当前书源拉取异常时，自动从其他健康书源临时拉取本章正文")
                                    .font(.system(size: 10))
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                    .tint(AppPalette.celadon)
                    .padding(10)
                    .background(AppPalette.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(AppPalette.cardBorder, lineWidth: 0.8))

                    VStack(alignment: .leading, spacing: 6) {
                        Text("翻页动效（分页 / 双页模式生效）")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(.secondary)
                        HStack(spacing: 8) {
                            ForEach(ReaderPageTransitionStyle.allCases, id: \.self) { tStyle in
                                let isSelected = storage.readerConfig.effectivePageTransitionStyle == tStyle
                                Button {
                                    storage.readerConfig.effectivePageTransitionStyle = tStyle
                                    storage.saveConfig()
                                } label: {
                                    Text(tStyle.rawValue)
                                        .font(.system(size: 12, weight: .semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 7.5)
                                        .background(isSelected ? AppPalette.inkAccent.opacity(0.15) : AppPalette.cardBackground)
                                        .foregroundColor(isSelected ? AppPalette.inkAccent : .primary)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .stroke(isSelected ? AppPalette.inkAccent : AppPalette.cardBorder, lineWidth: isSelected ? 1.5 : 0.8)
                                        )
                                }
                            }
                        }
                    }

                    HStack(spacing: 10) {
                        ForEach(ChineseConversionMode.allCases, id: \.self) { conv in
                            let isSelected = storage.readerConfig.effectiveChineseConversion == conv
                            Button {
                                storage.readerConfig.effectiveChineseConversion = conv
                                storage.saveConfig()
                            } label: {
                                Text(conv.rawValue)
                                    .font(.system(size: 13, weight: .semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(isSelected ? AppPalette.inkAccent.opacity(0.15) : AppPalette.cardBackground)
                                    .foregroundColor(isSelected ? AppPalette.inkAccent : .primary)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .stroke(isSelected ? AppPalette.inkAccent : AppPalette.cardBorder, lineWidth: isSelected ? 1.5 : 0.8)
                                    )
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)

                tapModeSettings
                
                // 2. Themes
                VStack(alignment: .leading, spacing: 10) {
                    Text("背景主题")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.secondary)
                    
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 14) {
                            ForEach(ReaderBackgroundTheme.allCases, id: \.self) { theme in
                                let isSelected = storage.readerConfig.theme == theme
                                Button {
                                    storage.readerConfig.theme = theme
                                    storage.saveConfig()
                                } label: {
                                    VStack(spacing: 6) {
                                        ZStack(alignment: .bottomTrailing) {
                                            ZStack {
                                                Circle()
                                                    .fill(theme.backgroundColor)
                                                    .frame(width: 46, height: 46)
                                                    .overlay(
                                                        Circle()
                                                            .stroke(
                                                                isSelected ? AppPalette.inkAccent : AppPalette.cardBorder,
                                                                lineWidth: isSelected ? 2.5 : 1
                                                            )
                                                    )
                                                Text("文")
                                                    .font(.system(size: 15, weight: .bold, design: .serif))
                                                    .foregroundColor(theme.textColor)
                                            }
                                            if isSelected {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .font(.system(size: 14))
                                                    .foregroundColor(AppPalette.inkAccent)
                                                    .background(Circle().fill(AppPalette.cardBackground))
                                            }
                                        }
                                        Text(theme.rawValue)
                                            .font(.system(size: 11, weight: isSelected ? .bold : .regular))
                                            .foregroundColor(isSelected ? AppPalette.inkAccent : .primary)
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
                .padding(.horizontal, 20)
                
                // 3. Font Design & Custom Font Import (.ttf / .otf)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("字体排版")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.secondary)
                        Spacer()
                        Button {
                            showFontImporter = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "plus.circle.fill")
                                Text("导入字体 (.ttf/.otf)")
                            }
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(AppPalette.inkAccent)
                        }
                    }
                    
                    HStack(spacing: 12) {
                        ForEach(ReaderFontDesign.allCases, id: \.self) { design in
                            let isSelected = (storage.readerConfig.customFontPostScriptName == nil) && (storage.readerConfig.fontDesign == design)
                            Button {
                                storage.readerConfig.customFontPostScriptName = nil
                                storage.readerConfig.fontDesign = design
                                storage.saveConfig()
                            } label: {
                                Text(design.rawValue)
                                    .font(.system(size: 14, weight: .semibold, design: design.swiftUIDesign))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(
                                        isSelected
                                        ? AppPalette.inkAccent.opacity(0.15)
                                        : AppPalette.cardBackground
                                    )
                                    .foregroundColor(isSelected ? AppPalette.inkAccent : .primary)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .stroke(isSelected ? AppPalette.inkAccent : AppPalette.cardBorder, lineWidth: isSelected ? 1.5 : 0.8)
                                    )
                            }
                        }
                    }

                    if !fontManager.fonts.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(fontManager.fonts) { entry in
                                    let isSelected = storage.readerConfig.customFontPostScriptName == entry.postScriptName
                                    HStack(spacing: 6) {
                                        Button {
                                            storage.readerConfig.customFontPostScriptName = entry.postScriptName
                                            storage.saveConfig()
                                        } label: {
                                            Text(entry.displayName)
                                                .font(.custom(entry.postScriptName, size: 13))
                                                .lineLimit(1)
                                        }
                                        Button {
                                            if isSelected {
                                                storage.readerConfig.customFontPostScriptName = nil
                                                storage.saveConfig()
                                            }
                                            fontManager.deleteFont(id: entry.id)
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.system(size: 12))
                                                .foregroundColor(.secondary.opacity(0.7))
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background(isSelected ? AppPalette.inkAccent.opacity(0.16) : AppPalette.cardBackground)
                                    .foregroundColor(isSelected ? AppPalette.inkAccent : .primary)
                                    .clipShape(Capsule())
                                    .overlay(
                                        Capsule()
                                            .stroke(isSelected ? AppPalette.inkAccent : AppPalette.cardBorder, lineWidth: isSelected ? 1.3 : 0.8)
                                    )
                                }
                            }
                        }
                    }

                    if let status = fontImportStatus {
                        Text(status)
                            .font(.caption2)
                            .foregroundColor(AppPalette.celadon)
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
                        guard let url = urls.first else { return }
                        do {
                            let imported = try fontManager.importFont(from: url)
                            storage.readerConfig.customFontPostScriptName = imported.postScriptName
                            storage.saveConfig()
                            fontImportStatus = "已导入并启用字体「\(imported.displayName)」"
                        } catch {
                            fontImportStatus = error.localizedDescription
                        }
                    case .failure(let err):
                        fontImportStatus = "导入取消：\(err.localizedDescription)"
                    }
                }
                
                typographySettings
                
                // 5. Custom Text Purification Rules
                VStack(alignment: .leading, spacing: 10) {
                    Text("正文广告净化（自定义屏蔽词）")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.secondary)
                    
                    HStack(spacing: 8) {
                        TextField("输入要过滤的网站水印或广告词...", text: $newPurifyWord)
                            .textFieldStyle(.plain)
                            .font(.system(size: 13))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(AppPalette.cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(AppPalette.cardBorder, lineWidth: 0.8))
                        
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
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(AppPalette.primaryGradient)
                                .foregroundColor(.white)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    
                    if !storage.readerConfig.effectivePurifyRules.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(storage.readerConfig.effectivePurifyRules, id: \.self) { rule in
                                    HStack(spacing: 4) {
                                        Text(rule)
                                            .font(.system(size: 11))
                                        Button {
                                            storage.readerConfig.effectivePurifyRules.removeAll(where: { $0 == rule })
                                            storage.saveConfig()
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.system(size: 11))
                                                .foregroundColor(.secondary)
                                        }
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(AppPalette.cardBackground)
                                    .clipShape(Capsule())
                                    .overlay(Capsule().stroke(AppPalette.cardBorder, lineWidth: 0.8))
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
        }
        .modifier(FrostedSheetBackgroundModifier())
        .presentationDetents([.height(540), .large])
    }

    private var typographySettings: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("字号与行距")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.secondary)
            Picker("正在编辑的窗口", selection: $typographyProfile) {
                ForEach(ReaderViewportProfile.allCases, id: \.self) { profile in
                    Text(profile.title).tag(profile)
                }
            }
            .pickerStyle(.segmented)
            Text("两种窗口分别记忆；调整当前选项不会改变另一种窗口的字号和行距。")
                .font(.caption)
                .foregroundColor(.secondary)
            typographyControl(title: "字号大小", symbol: "textformat.size", value: selectedTypography.fontSize,
                              decrease: { adjustTypography(fontDelta: -1) }, increase: { adjustTypography(fontDelta: 1) })
            typographyControl(title: "段落行距", symbol: "arrow.up.and.down.text.horizontal", value: selectedTypography.lineSpacing,
                              decrease: { adjustTypography(lineDelta: -2) }, increase: { adjustTypography(lineDelta: 2) })
        }
        .padding(.horizontal, 20)
    }

    private var selectedTypography: ReaderTypography { storage.readerConfig.typography(for: typographyProfile) }

    private func adjustTypography(fontDelta: CGFloat = 0, lineDelta: CGFloat = 0) {
        Haptics.selection()
        let current = selectedTypography
        let typography = ReaderTypography(fontSize: fontDelta == 0 ? current.fontSize : min(34, max(13, current.fontSize + fontDelta)),
                                          lineSpacing: lineDelta == 0 ? current.lineSpacing : min(26, max(4, current.lineSpacing + lineDelta)))
        storage.readerConfig.setTypography(typography, for: typographyProfile)
        storage.saveConfig()
    }

    private func typographyControl(title: String, symbol: String, value: CGFloat,
                                   decrease: @escaping () -> Void, increase: @escaping () -> Void) -> some View {
        HStack {
            Label(title, systemImage: symbol)
                .font(.system(size: 14, weight: .medium))
            Spacer()
            HStack(spacing: 12) {
                Button(action: decrease) { Image(systemName: "minus").frame(width: 42, height: 36) }
                    .accessibilityLabel("减小\(title)")
                Text("\(Int(value))").font(.system(size: 16, weight: .bold)).frame(width: 30)
                Button(action: increase) { Image(systemName: "plus").frame(width: 42, height: 36) }
                    .accessibilityLabel("增大\(title)")
            }
            .background(AppPalette.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(AppPalette.cardBorder, lineWidth: 0.8))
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
        .padding(.horizontal, 20)
    }
}

private struct FrostedSheetBackgroundModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 16.4, *) {
            content
                .presentationBackground(.ultraThinMaterial)
        } else {
            content
                .background(.ultraThinMaterial)
        }
    }
}
