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

    /// Returns this theme if it already matches `isDark`, or its `oppositeTonePeer` otherwise,
    /// preserving legacy `.celadonJade`/`.cinnabarInk` families across day/night toggles.
    public func matchingTone(isDark wantDark: Bool) -> AppGlassTheme {
        isDark == wantDark ? self : oppositeTonePeer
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
    public var horizontalMargin: CGFloat? = nil
    public var paragraphSpacing: CGFloat? = nil
    public var firstLineIndent: Bool? = nil
    public var justifiedAlignment: Bool? = nil
    public var followSystemBrightness: Bool? = nil
    public var customBrightness: Double? = nil
    public var nightDimLevel: Double? = nil

    public var effectiveHorizontalMargin: CGFloat {
        get {
            guard let margin = horizontalMargin, margin.isFinite else { return 18 }
            return min(36, max(10, margin))
        }
        set {
            horizontalMargin = newValue.isFinite ? min(36, max(10, newValue)) : 18
        }
    }

    public func effectiveParagraphSpacing(forLineSpacing spacing: CGFloat) -> CGFloat {
        if let custom = paragraphSpacing, custom.isFinite {
            return min(40, max(4, custom))
        }
        let safeSpacing = spacing.isFinite ? min(80, max(0, spacing)) : 10
        return safeSpacing + 11
    }

    public var effectiveFirstLineIndent: Bool {
        get { firstLineIndent ?? true }
        set { firstLineIndent = newValue }
    }

    public var effectiveJustifiedAlignment: Bool {
        get { justifiedAlignment ?? false }
        set { justifiedAlignment = newValue }
    }

    public var effectiveFollowSystemBrightness: Bool {
        get { followSystemBrightness ?? true }
        set { followSystemBrightness = newValue }
    }

    public var effectiveCustomBrightness: Double {
        get {
            guard let val = customBrightness, val.isFinite else { return 0.55 }
            return min(1.0, max(0.05, val))
        }
        set {
            customBrightness = newValue.isFinite ? min(1.0, max(0.05, newValue)) : 0.55
        }
    }

    public var effectiveNightDimLevel: Double {
        get {
            guard let val = nightDimLevel, val.isFinite else { return 0.0 }
            return min(0.65, max(0.0, val))
        }
        set {
            nightDimLevel = newValue.isFinite ? min(0.65, max(0.0, newValue)) : 0.0
        }
    }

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
