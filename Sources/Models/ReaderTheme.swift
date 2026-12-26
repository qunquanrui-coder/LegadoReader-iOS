import SwiftUI
import UIKit

public enum ReaderBackgroundTheme: String, CaseIterable, Codable {
    case sepia = "羊皮卷"
    case white = "宣纸白"
    case eyeGreen = "竹林绿"
    case blossom = "樱花粉"
    case darkGray = "暮光灰"
    case pureBlack = "曜石黑"
    
    public var backgroundColor: Color {
        switch self {
        case .sepia:
            return Color(red: 0.95, green: 0.91, blue: 0.84)
        case .white:
            return Color(red: 0.973, green: 0.965, blue: 0.945)
        case .eyeGreen:
            return Color(red: 0.87, green: 0.93, blue: 0.88)
        case .blossom:
            return Color(red: 0.97, green: 0.92, blue: 0.925)
        case .darkGray:
            return Color(red: 0.098, green: 0.098, blue: 0.090)
        case .pureBlack:
            return Color.black
        }
    }
    
    public var textColor: Color {
        switch self {
        case .sepia:
            return Color(red: 0.18, green: 0.14, blue: 0.11)
        case .white:
            return Color(red: 0.153, green: 0.149, blue: 0.133)
        case .eyeGreen:
            return Color(red: 0.11, green: 0.18, blue: 0.13)
        case .blossom:
            return Color(red: 0.22, green: 0.13, blue: 0.14)
        case .darkGray:
            return Color(red: 0.902, green: 0.886, blue: 0.851)
        case .pureBlack:
            return Color(red: 0.65, green: 0.65, blue: 0.68)
        }
    }
    
    public var isDark: Bool {
        self == .darkGray || self == .pureBlack
    }
}

extension ReaderConfig {
    // Keep the two last-used papers local without changing the backup format.
    mutating func selectPaper(_ next: ReaderBackgroundTheme, defaults: UserDefaults) {
        for paper in [theme, next] {
            defaults.set(paper.rawValue, forKey: paper.isDark ? "reader.lastDarkPaper" : "reader.lastLightPaper")
        }
        theme = next
    }

    mutating func togglePaper(defaults: UserDefaults) {
        let key = theme.isDark ? "reader.lastLightPaper" : "reader.lastDarkPaper"
        let saved = defaults.string(forKey: key).flatMap(ReaderBackgroundTheme.init(rawValue:))
        let fallback: ReaderBackgroundTheme = theme.isDark ? .white : .darkGray
        let next = saved.flatMap { $0.isDark == theme.isDark ? nil : $0 } ?? fallback
        selectPaper(next, defaults: defaults)
    }
}

public enum ReaderFontDesign: String, CaseIterable, Codable {
    case serif = "书宋衬线"
    case system = "系统黑体"
    case rounded = "温润圆体"
    
    public var swiftUIDesign: Font.Design {
        switch self {
        case .serif: return .serif
        case .system: return .default
        case .rounded: return .rounded
        }
    }
}

public enum ReaderPageTurnMode: String, CaseIterable, Codable {
    case verticalScroll = "上下滚动"
    case horizontalSlide = "左右翻页"
    case duoSpread = "Duo 双页书本"
}

public enum ReaderPageTransitionStyle: String, CaseIterable, Codable {
    case slide = "平滑翻页"
    case pageCurl = "仿真卷页"
    case none = "无动画"
}

public enum ChineseConversionMode: String, CaseIterable, Codable {
    case original = "原文"
    case toSimplified = "繁转简"
    case toTraditional = "简转繁"
    
    public func convert(_ text: String) -> String {
        switch self {
        case .original:
            return text
        case .toSimplified:
            return text.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? text
        case .toTraditional:
            return text.applyingTransform(StringTransform("Simplified-Traditional"), reverse: false) ?? text
        }
    }
}

public enum ReaderViewportProfile: String, Codable, CaseIterable {
    case compact, wide

    public var title: String { self == .compact ? "窄窗口" : "宽窗口" }
}

public struct ReaderTypography: Codable, Equatable {
    public var fontSize: CGFloat
    public var lineSpacing: CGFloat

    public init(fontSize: CGFloat, lineSpacing: CGFloat) {
        self.fontSize = fontSize.isFinite ? min(80, max(8, fontSize)) : 19
        self.lineSpacing = lineSpacing.isFinite ? min(80, max(0, lineSpacing)) : 10
    }
}

public enum ReaderPageTapRegion: Equatable {
    case backward, center, forward
}

public enum ReaderTapMode: String, Codable, CaseIterable {
    case balanced, rightHanded, leftHanded

    public var title: String {
        switch self {
        case .balanced: return "均衡"
        case .rightHanded: return "右手"
        case .leftHanded: return "左手"
        }
    }

    public var explanation: String {
        switch self {
        case .balanced: return "左侧上一页，中间菜单，右侧下一页"
        case .rightHanded: return "左侧 15% 上一页、其后 20% 菜单，右侧 65% 下一页"
        case .leftHanded: return "左侧 65% 下一页、其后 20% 菜单，右侧 15% 上一页"
        }
    }

    /// Fractions refer to the whole reading area, including both pages in a spread.
    public func region(at fraction: CGFloat) -> ReaderPageTapRegion {
        guard fraction.isFinite else { return .center }
        let x = min(1, max(0, fraction))
        switch self {
        case .balanced:
            return x < 1.0 / 3 ? .backward : (x > 2.0 / 3 ? .forward : .center)
        case .rightHanded:
            return x < 0.15 ? .backward : (x < 0.35 ? .center : .forward)
        case .leftHanded:
            return x < 0.65 ? .forward : (x < 0.85 ? .center : .backward)
        }
    }
}

public enum AppAppearanceMode: String, Codable, CaseIterable {
    case system = "跟随系统"
    case light = "宋韵宣纸"
    case dark = "曜石金竹"

    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// 4 curated Apple frosted-glass themes (zero pure-blue; balanced Chinese & Apple glass aesthetics).
public enum AppGlassTheme: String, Codable, CaseIterable, Identifiable, Sendable {
    case xuanPaperGold = "宣纸琉璃"
    case celadonJade = "青瓷琉璃"
    case obsidianGold = "曜石磨玻璃"
    case cinnabarInk = "朱砂墨玉"

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .xuanPaperGold: return "宣纸朱砂"
        case .obsidianGold: return "暖墨夜色"
        case .celadonJade: return rawValue
        case .cinnabarInk: return rawValue
        }
    }

    public var subtitle: String {
        switch self {
        case .xuanPaperGold: return "浅色 · 宣纸白与朱砂"
        case .celadonJade: return "浅色 · 青瓷翠绿"
        case .obsidianGold: return "深色 · 暖墨与珊瑚红"
        case .cinnabarInk: return "深色 · 朱砂印红"
        }
    }

    public var isDark: Bool {
        switch self {
        case .xuanPaperGold, .celadonJade: return false
        case .obsidianGold, .cinnabarInk: return true
        }
    }

    public var preferredAppearanceMode: AppAppearanceMode {
        isDark ? .dark : .light
    }

    /// Matching light/dark peer used when toggling day/night from the Bookshelf quick switch.
    public var oppositeTonePeer: AppGlassTheme {
        switch self {
        case .xuanPaperGold: return .obsidianGold
        case .obsidianGold: return .xuanPaperGold
        case .celadonJade: return .cinnabarInk
        case .cinnabarInk: return .celadonJade
        }
    }

    public var previewBackdropColors: [Color] {
        switch self {
        case .xuanPaperGold:
            return [Color(red: 0.973, green: 0.965, blue: 0.945), Color(red: 0.945, green: 0.918, blue: 0.875)]
        case .celadonJade:
            return [Color(red: 0.93, green: 0.97, blue: 0.95), Color(red: 0.84, green: 0.92, blue: 0.88)]
        case .obsidianGold:
            return [Color(red: 0.098, green: 0.098, blue: 0.090), Color(red: 0.165, green: 0.153, blue: 0.141)]
        case .cinnabarInk:
            return [Color(red: 0.10, green: 0.11, blue: 0.12), Color(red: 0.22, green: 0.11, blue: 0.10)]
        }
    }

    public var previewAccentColor: Color {
        switch self {
        case .xuanPaperGold: return AppPalette.readerAccent(isDarkTheme: isDark)
        case .celadonJade: return Color(red: 0.196, green: 0.455, blue: 0.361)
        case .obsidianGold: return AppPalette.readerAccent(isDarkTheme: isDark)
        case .cinnabarInk: return Color(red: 0.875, green: 0.365, blue: 0.267)
        }
    }

    /// Themes presented in the Settings picker (宣纸琉璃 light & 曜石磨玻璃 dark).
    public static let selectableThemes: [AppGlassTheme] = [.xuanPaperGold, .obsidianGold]
}

/// Shared display cleaner for book source metadata (removes duplicate "最新章节：" prefixes and lone "…" intros).
public enum BookDisplaySanitizer {
    public static func cleanLatestChapter(_ raw: String?) -> String? {
        guard var text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }
        let prefixes = ["最新章节：", "最新章节:", "最新章节", "最新：", "最新:"]
        var changed = true
        while changed {
            changed = false
            for prefix in prefixes {
                if text.hasPrefix(prefix) {
                    text = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                    changed = true
                }
            }
        }
        return text.isEmpty ? nil : text
    }

    public static func cleanIntro(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let collapsed = raw
            .replacingOccurrences(of: "\u{3000}", with: " ")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !collapsed.isEmpty else { return nil }
        let strippedDots = collapsed.trimmingCharacters(in: CharacterSet(charactersIn: ".…·•-_—~ \t\r\n"))
        return strippedDots.isEmpty ? nil : collapsed
    }
}

public struct ReaderConfig: Codable, Equatable {
    public var fontSize: CGFloat
    public var lineSpacing: CGFloat
    public var theme: ReaderBackgroundTheme
    public var fontDesign: ReaderFontDesign
    public var pageTurnMode: ReaderPageTurnMode?
    public var chineseConversion: ChineseConversionMode?
    public var customPurifyRules: [String]?
    public var autoDuoBookSpread: Bool?
    public var showDuoSpine: Bool? = nil
    public var compactTypography: ReaderTypography? = nil
    public var wideTypography: ReaderTypography? = nil
    public var tapMode: ReaderTapMode? = nil
    public var keepScreenAwake: Bool? = nil
    public var customFontPostScriptName: String? = nil
    public var pageTransitionStyle: ReaderPageTransitionStyle? = nil
    public var appAppearanceMode: AppAppearanceMode? = nil
    public var appGlassTheme: AppGlassTheme? = nil
    public var autoFailoverSource: Bool? = nil
    public var enableOnlineSearchSuggestions: Bool? = nil

    public var effectiveAutoFailoverSource: Bool {
        get { autoFailoverSource ?? true }
        set { autoFailoverSource = newValue }
    }

    public var effectiveEnableOnlineSearchSuggestions: Bool {
        get { enableOnlineSearchSuggestions ?? true }
        set { enableOnlineSearchSuggestions = newValue }
    }

    public var effectiveAppAppearanceMode: AppAppearanceMode {
        get { appAppearanceMode ?? .system }
        set { appAppearanceMode = newValue }
    }

    public var effectiveAppGlassTheme: AppGlassTheme {
        get {
            if let explicit = appGlassTheme { return explicit }
            return effectiveAppAppearanceMode == .dark ? .obsidianGold : .xuanPaperGold
        }
        set {
            appGlassTheme = newValue
        }
    }

    public mutating func selectGlassTheme(_ theme: AppGlassTheme, followSystem: Bool = false) {
        appGlassTheme = theme
        appAppearanceMode = followSystem ? .system : theme.preferredAppearanceMode
    }

    public var effectivePageTransitionStyle: ReaderPageTransitionStyle {
        get { pageTransitionStyle ?? .slide }
        set { pageTransitionStyle = newValue }
    }

    public func swiftUIFont(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        if let customPS = customFontPostScriptName, !customPS.isEmpty,
           UIFont(name: customPS, size: size) != nil {
            return .custom(customPS, fixedSize: size)
        }
        if fontDesign == .rounded {
            let isBold = (weight == .bold || weight == .semibold || weight == .heavy || weight == .black)
            return BundledFontRegistry.swiftUIFixedFont(size: size, bold: isBold)
        }
        return .system(size: size, weight: weight, design: fontDesign.swiftUIDesign)
    }

    public func typography(for profile: ReaderViewportProfile) -> ReaderTypography {
        let saved = profile == .compact ? compactTypography : wideTypography
        return ReaderTypography(fontSize: saved?.fontSize ?? fontSize,
                                lineSpacing: saved?.lineSpacing ?? lineSpacing)
    }

    public mutating func setTypography(_ typography: ReaderTypography, for profile: ReaderViewportProfile) {
        let normalized = ReaderTypography(fontSize: typography.fontSize, lineSpacing: typography.lineSpacing)
        if profile == .compact { compactTypography = normalized }
        else { wideTypography = normalized }
    }

    public func applyingTypography(for profile: ReaderViewportProfile) -> ReaderConfig {
        var copy = self
        let selected = typography(for: profile)
        copy.fontSize = selected.fontSize
        copy.lineSpacing = selected.lineSpacing
        return copy
    }

    public var effectiveTapMode: ReaderTapMode {
        get { tapMode ?? .balanced }
        set { tapMode = newValue }
    }
    
    public static var isDuoEditionBuild: Bool {
        (Bundle.main.object(forInfoDictionaryKey: "IS_IPHONE_DUO_EDITION") as? Bool) ?? false
    }
    
    public var effectivePageTurnMode: ReaderPageTurnMode {
        get { pageTurnMode ?? .verticalScroll }
        set { pageTurnMode = newValue }
    }
    
    public var effectiveAutoDuoSpread: Bool {
        get { autoDuoBookSpread ?? true }
        set { autoDuoBookSpread = newValue }
    }
    
    public var effectiveShowDuoSpine: Bool {
        get { showDuoSpine ?? false }
        set { showDuoSpine = newValue }
    }

    public var effectiveKeepScreenAwake: Bool {
        get { keepScreenAwake ?? true }
        set { keepScreenAwake = newValue }
    }

    public var effectiveChineseConversion: ChineseConversionMode {
        get { chineseConversion ?? .original }
        set { chineseConversion = newValue }
    }
    
    public var effectivePurifyRules: [String] {
        get { customPurifyRules ?? [] }
        set { customPurifyRules = newValue }
    }
    
    public static let `default` = ReaderConfig(
        fontSize: 19,
        lineSpacing: 10,
        theme: .white,
        fontDesign: .serif,
        pageTurnMode: .verticalScroll,
        chineseConversion: .original,
        customPurifyRules: [],
        autoDuoBookSpread: nil
    )
}

// MARK: - Artistic 3D Book Cover Component
public struct BookCoverView: View {
    public let title: String
    public let author: String
    public let coverUrl: String?
    public var width: CGFloat? = nil
    public var height: CGFloat? = nil
    public var cornerRadius: CGFloat = 8
    public var badgeText: String? = nil
    
    public init(
        title: String,
        author: String,
        coverUrl: String?,
        width: CGFloat? = nil,
        height: CGFloat? = nil,
        cornerRadius: CGFloat = 8,
        badgeText: String? = nil
    ) {
        self.title = title
        self.author = author
        self.coverUrl = coverUrl
        self.width = width
        self.height = height
        self.cornerRadius = cornerRadius
        self.badgeText = badgeText
    }
    
    private static func stableHash(_ text: String) -> UInt64 {
        var hash: UInt64 = 14695981039346656037
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        return hash
    }

    private var palette: [Color] {
        let palettes: [[Color]] = [
            [Color(red: 0.16, green: 0.24, blue: 0.37), Color(red: 0.09, green: 0.13, blue: 0.22)], // 黛蓝织锦
            [Color(red: 0.49, green: 0.18, blue: 0.20), Color(red: 0.27, green: 0.09, blue: 0.11)], // 朱砂胭脂
            [Color(red: 0.16, green: 0.33, blue: 0.28), Color(red: 0.09, green: 0.19, blue: 0.16)], // 苍松翠竹
            [Color(red: 0.39, green: 0.27, blue: 0.19), Color(red: 0.21, green: 0.14, blue: 0.10)], // 沉香紫檀
            [Color(red: 0.28, green: 0.21, blue: 0.41), Color(red: 0.15, green: 0.11, blue: 0.25)], // 暮山烟紫
            [Color(red: 0.20, green: 0.30, blue: 0.35), Color(red: 0.11, green: 0.17, blue: 0.21)]  // 天青汝釉
        ]
        let idx = Int(Self.stableHash(title) % UInt64(palettes.count))
        return palettes[idx]
    }
    
    public var body: some View {
        Color.clear
            .frame(width: width, height: height)
            .aspectRatio(width == nil ? 0.72 : nil, contentMode: .fit)
            .overlay {
                ZStack(alignment: .bottomTrailing) {
                    ZStack {
                        Color.clear
                            .overlay {
                                if let coverUrl = coverUrl,
                                   !coverUrl.isEmpty,
                                   let url = URL(string: coverUrl) {
                                    AsyncImage(url: url) { phase in
                                        switch phase {
                                        case .success(let image):
                                            image
                                                .resizable()
                                                .aspectRatio(contentMode: .fill)
                                                .transition(.opacity.animation(.easeOut(duration: 0.2)))
                                        default:
                                            artisticFallbackCover
                                        }
                                    }
                                } else {
                                    artisticFallbackCover
                                }
                            }
                            .clipped()
                        
                        // Realistic Book Spine Crease & Silk Sheen Overlay
                        HStack(spacing: 0) {
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.28),
                                    Color.black.opacity(0.26),
                                    Color.white.opacity(0.14),
                                    Color.clear
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            .frame(width: 11)
                            Spacer()
                        }
                        
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.08),
                                Color.clear,
                                Color.black.opacity(0.16)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        .allowsHitTesting(false)
                    }
                    
                    if let badgeText, !badgeText.isEmpty {
                        Text(badgeText)
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundColor(Color(red: 0.98, green: 0.94, blue: 0.85))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(
                                Capsule()
                                    .fill(Color.black.opacity(0.68))
                                    .overlay(
                                        Capsule()
                                            .stroke(Color(red: 0.90, green: 0.78, blue: 0.56).opacity(0.45), lineWidth: 0.6)
                                    )
                            )
                            .padding(5)
                    }
                }
            }
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.28),
                                Color(red: 0.88, green: 0.78, blue: 0.60).opacity(0.22),
                                Color.black.opacity(0.20)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.9
                    )
            )
            .shadow(color: Color.black.opacity(0.22), radius: 7, x: 0, y: 4)
    }
    
    private var isCompactCover: Bool {
        (width ?? 100) < 75
    }
    
    private var artisticFallbackCover: some View {
        GeometryReader { geo in
            let h = max(60, geo.size.height)
            let isTiny = h <= 95
            let isMedium = h <= 148
            let maxChars = isTiny ? 3 : (isMedium ? 4 : 6)
            let titleFontSize: CGFloat = isTiny ? 8.5 : (isMedium ? 10.5 : 12.0)
            let charSpacing: CGFloat = isTiny ? 0.5 : 1.0
            let spineWidth: CGFloat = isTiny ? 8 : 11
            let verticalChars = Array(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxChars))
            let showAuthor = !isTiny && (badgeText == nil || badgeText?.isEmpty == true)

            ZStack {
                LinearGradient(
                    colors: palette,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                // Woven antique Song-Dynasty silk brocade grain overlay (size-isolated)
                if let grain = UIImage(named: "ClassicBookSilkGrain") {
                    Color.clear
                        .overlay {
                            Image(uiImage: grain)
                                .resizable()
                                .scaledToFill()
                                .opacity(0.22)
                                .blendMode(.overlay)
                        }
                        .clipped()
                        .allowsHitTesting(false)
                }

                // Traditional 4-Hole Thread-Bound Chinese Stitching along Left Spine (古籍线装装帧)
                HStack(spacing: 0) {
                    ZStack(alignment: .leading) {
                        Rectangle()
                            .fill(Color.black.opacity(0.22))
                            .frame(width: spineWidth)
                        HStack(spacing: 0) {
                            Spacer()
                            Rectangle()
                                .fill(Color(red: 0.93, green: 0.86, blue: 0.72).opacity(0.45))
                                .frame(width: 0.8)
                        }
                        .frame(width: spineWidth)
                        VStack(spacing: 0) {
                            ForEach(0..<4, id: \.self) { _ in
                                Spacer()
                                Rectangle()
                                    .fill(Color(red: 0.94, green: 0.88, blue: 0.75).opacity(0.55))
                                    .frame(width: spineWidth, height: 1.0)
                            }
                            Spacer()
                        }
                    }
                    Spacer()
                }

                // Subtle Gold-Leaf Inner Border
                RoundedRectangle(cornerRadius: max(3, cornerRadius - 3))
                    .stroke(Color(red: 0.90, green: 0.80, blue: 0.62).opacity(0.32), lineWidth: 0.75)
                    .padding(4)

                // Right-Aligned Classic Vertical Xuan-Paper Title Cartouche (宋版竖排书签题签)
                VStack(alignment: .trailing, spacing: 0) {
                    HStack {
                        Spacer()
                        VStack(spacing: charSpacing) {
                            ForEach(Array(verticalChars.enumerated()), id: \.offset) { _, ch in
                                Text(String(ch))
                                    .font(.system(size: titleFontSize, weight: .bold, design: .serif))
                                    .foregroundColor(Color(red: 0.14, green: 0.12, blue: 0.10))
                                    .lineLimit(1)
                            }
                            if !isTiny {
                                Text("卷")
                                    .font(.system(size: 7.0, weight: .bold, design: .serif))
                                    .foregroundColor(Color(red: 0.76, green: 0.22, blue: 0.18))
                                    .padding(.horizontal, 2)
                                    .padding(.vertical, 0.5)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 1.5)
                                            .stroke(Color(red: 0.76, green: 0.22, blue: 0.18).opacity(0.8), lineWidth: 0.6)
                                    )
                                    .padding(.top, 1.5)
                            }
                        }
                        .padding(.vertical, isTiny ? 3.5 : 5.5)
                        .padding(.horizontal, isTiny ? 3.5 : 5.5)
                        .background(
                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            Color(red: 0.98, green: 0.96, blue: 0.91),
                                            Color(red: 0.93, green: 0.88, blue: 0.79)
                                        ],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                        .stroke(Color(red: 0.68, green: 0.56, blue: 0.38).opacity(0.65), lineWidth: 0.7)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                        .stroke(Color(red: 0.68, green: 0.56, blue: 0.38).opacity(0.35), lineWidth: 0.5)
                                        .padding(1.5)
                                )
                                .shadow(color: .black.opacity(0.28), radius: 2.5, x: 0, y: 1.5)
                        )
                    }
                    .padding(.top, isTiny ? 5 : 8)
                    .padding(.trailing, isTiny ? 5 : 8)

                    Spacer(minLength: 2)

                    if showAuthor {
                        HStack {
                            Text(author.isEmpty ? "云卷典藏" : author)
                                .font(.system(size: isMedium ? 8.0 : 9.0, weight: .medium, design: .serif))
                                .foregroundColor(Color(red: 0.94, green: 0.88, blue: 0.75).opacity(0.90))
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.leading, spineWidth + 4)
                        .padding(.trailing, 7)
                        .padding(.bottom, 6)
                    }
                }
            }
        }
    }
}
