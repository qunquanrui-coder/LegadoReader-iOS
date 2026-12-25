import SwiftUI
import UIKit

/// SwiftUI environment key propagating the active frosted-glass theme so child views
/// refresh immediately without resetting navigation stacks.
private struct AppGlassThemeEnvironmentKey: EnvironmentKey {
    static let defaultValue: AppGlassTheme = .xuanPaperGold
}

public extension EnvironmentValues {
    var appGlassTheme: AppGlassTheme {
        get { self[AppGlassThemeEnvironmentKey.self] }
        set { self[AppGlassThemeEnvironmentKey.self] = newValue }
    }
}

/// Lightweight tactile feedback helper for key actions (pin, source switch, bookmark, delete, theme switch).
public enum Haptics {
    private static var isUITesting: Bool {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        return args.contains("--ui-testing") || args.contains("--ui-testing-full")
        #else
        return false
        #endif
    }

    public static func light() {
        guard !isUITesting else { return }
        Task { @MainActor in
            let gen = UIImpactFeedbackGenerator(style: .light)
            gen.impactOccurred()
        }
    }

    public static func medium() {
        guard !isUITesting else { return }
        Task { @MainActor in
            let gen = UIImpactFeedbackGenerator(style: .medium)
            gen.impactOccurred()
        }
    }

    public static func selection() {
        guard !isUITesting else { return }
        Task { @MainActor in
            let gen = UISelectionFeedbackGenerator()
            gen.selectionChanged()
        }
    }

    public static func success() {
        guard !isUITesting else { return }
        Task { @MainActor in
            let gen = UINotificationFeedbackGenerator()
            gen.notificationOccurred(.success)
        }
    }

    public static func warning() {
        guard !isUITesting else { return }
        Task { @MainActor in
            let gen = UINotificationFeedbackGenerator()
            gen.notificationOccurred(.warning)
        }
    }
}

/// Adaptive Apple Frosted-Glass & Oriental Design System (4 Themes: 宣纸琉璃 / 青瓷琉璃 / 曜石磨玻璃 / 朱砂墨玉).
public enum AppPalette {
    private static let themeLock = NSLock()
    private static var _activeGlassTheme: AppGlassTheme = .xuanPaperGold

    public static var activeGlassTheme: AppGlassTheme {
        themeLock.lock(); defer { themeLock.unlock() }
        return _activeGlassTheme
    }

    public static func setActiveGlassTheme(_ theme: AppGlassTheme) {
        themeLock.lock()
        _activeGlassTheme = theme
        themeLock.unlock()
    }

    /// Luminous Scheme C pearl ivory canvas (#FAF8F4 light / #0C0B0E dark).
    public static var canvasBackground: Color {
        Color(UIColor { traits in
            let theme = Self.activeGlassTheme
            let isDark = traits.userInterfaceStyle == .dark
            switch theme {
            case .xuanPaperGold, .obsidianGold:
                return isDark
                    ? UIColor(red: 0.047, green: 0.043, blue: 0.055, alpha: 1.0) // #0C0B0E
                    : UIColor(red: 0.980, green: 0.973, blue: 0.957, alpha: 1.0) // #FAF8F4
            case .celadonJade:
                return isDark
                    ? UIColor(red: 0.067, green: 0.086, blue: 0.082, alpha: 1.0)
                    : UIColor(red: 0.937, green: 0.963, blue: 0.949, alpha: 1.0)
            case .cinnabarInk:
                return isDark
                    ? UIColor(red: 0.082, green: 0.071, blue: 0.075, alpha: 1.0)
                    : UIColor(red: 0.973, green: 0.945, blue: 0.929, alpha: 1.0)
            }
        })
    }

    /// Primary editorial ink (#1E1916 light / #F4EFEA dark).
    public static var primaryInk: Color {
        Color(UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.957, green: 0.937, blue: 0.918, alpha: 1.0) // #F4EFEA
                : UIColor(red: 0.118, green: 0.098, blue: 0.086, alpha: 1.0) // #1E1916
        })
    }

    /// Secondary caption ink (#6B5F56 light / #9E958E dark).
    public static var secondaryInk: Color {
        Color(UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.620, green: 0.584, blue: 0.557, alpha: 1.0) // #9E958E
                : UIColor(red: 0.420, green: 0.373, blue: 0.337, alpha: 1.0) // #6B5F56
        })
    }

    /// Clean luminous card surface (#FFFFFF light / #17151A dark) for content cards & lists.
    public static var solidCardBackground: Color {
        Color(UIColor { traits in
            let theme = Self.activeGlassTheme
            let isDark = traits.userInterfaceStyle == .dark
            switch theme {
            case .xuanPaperGold, .obsidianGold:
                return isDark
                    ? UIColor(red: 0.090, green: 0.082, blue: 0.102, alpha: 1.0) // #17151A
                    : UIColor(red: 1.000, green: 1.000, blue: 1.000, alpha: 1.0) // #FFFFFF
            case .celadonJade:
                return isDark
                    ? UIColor(red: 0.094, green: 0.125, blue: 0.118, alpha: 1.0)
                    : UIColor(red: 0.976, green: 0.992, blue: 0.984, alpha: 1.0)
            case .cinnabarInk:
                return isDark
                    ? UIColor(red: 0.125, green: 0.106, blue: 0.110, alpha: 1.0)
                    : UIColor(red: 0.996, green: 0.984, blue: 0.978, alpha: 1.0)
            }
        })
    }

    /// Subtle hairline border for editorial cards.
    public static var solidCardBorder: Color {
        Color(UIColor { traits in
            let theme = Self.activeGlassTheme
            let isDark = traits.userInterfaceStyle == .dark
            switch theme {
            case .xuanPaperGold, .obsidianGold:
                return isDark
                    ? UIColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.11)
                    : UIColor(red: 0.118, green: 0.098, blue: 0.086, alpha: 0.075)
            case .celadonJade:
                return isDark
                    ? UIColor(red: 0.56, green: 0.86, blue: 0.74, alpha: 0.18)
                    : UIColor(red: 0.835, green: 0.894, blue: 0.863, alpha: 1.0)
            case .cinnabarInk:
                return isDark
                    ? UIColor(red: 0.94, green: 0.56, blue: 0.46, alpha: 0.18)
                    : UIColor(red: 0.918, green: 0.851, blue: 0.831, alpha: 1.0)
            }
        })
    }

    /// Translucent frosted card tint (designed to sit cleanly over ambient glow or paired with Material).
    public static var cardBackground: Color {
        Color(UIColor { traits in
            let theme = Self.activeGlassTheme
            let isDark = traits.userInterfaceStyle == .dark
            switch theme {
            case .xuanPaperGold, .obsidianGold:
                return isDark
                    ? UIColor(red: 0.135, green: 0.138, blue: 0.158, alpha: 0.68)
                    : UIColor(red: 1.000, green: 0.994, blue: 0.984, alpha: 0.72)
            case .celadonJade:
                return isDark
                    ? UIColor(red: 0.105, green: 0.148, blue: 0.138, alpha: 0.70)
                    : UIColor(red: 0.984, green: 0.996, blue: 0.990, alpha: 0.74)
            case .cinnabarInk:
                return isDark
                    ? UIColor(red: 0.148, green: 0.125, blue: 0.128, alpha: 0.70)
                    : UIColor(red: 0.998, green: 0.988, blue: 0.984, alpha: 0.74)
            }
        })
    }

    /// Frosted HUD wash for floating docks and reader bars.
    public static var hudSurface: Color {
        Color(UIColor { traits in
            let theme = Self.activeGlassTheme
            let isDark = traits.userInterfaceStyle == .dark
            switch theme {
            case .celadonJade:
                return isDark
                    ? UIColor(red: 0.095, green: 0.135, blue: 0.125, alpha: 0.80)
                    : UIColor(red: 0.968, green: 0.988, blue: 0.978, alpha: 0.82)
            case .cinnabarInk:
                return isDark
                    ? UIColor(red: 0.138, green: 0.115, blue: 0.118, alpha: 0.80)
                    : UIColor(red: 0.990, green: 0.974, blue: 0.966, alpha: 0.82)
            case .xuanPaperGold, .obsidianGold:
                return isDark
                    ? UIColor(red: 0.118, green: 0.124, blue: 0.146, alpha: 0.80)
                    : UIColor(red: 0.988, green: 0.978, blue: 0.958, alpha: 0.82)
            }
        })
    }

    /// Subtle translucent surface for chips, inputs, and secondary pills.
    public static var subtleSurface: Color {
        Color(UIColor { traits in
            let theme = Self.activeGlassTheme
            let isDark = traits.userInterfaceStyle == .dark
            switch theme {
            case .celadonJade:
                return isDark
                    ? UIColor(red: 0.145, green: 0.195, blue: 0.180, alpha: 0.92)
                    : UIColor(red: 0.892, green: 0.935, blue: 0.914, alpha: 0.92)
            case .cinnabarInk:
                return isDark
                    ? UIColor(red: 0.190, green: 0.155, blue: 0.158, alpha: 0.92)
                    : UIColor(red: 0.952, green: 0.915, blue: 0.902, alpha: 0.92)
            case .xuanPaperGold, .obsidianGold:
                return isDark
                    ? UIColor(red: 0.168, green: 0.174, blue: 0.202, alpha: 0.92)
                    : UIColor(red: 0.946, green: 0.924, blue: 0.880, alpha: 0.92)
            }
        })
    }

    /// Specular glass border hairline harmonized with active theme.
    public static var cardBorder: Color {
        Color(UIColor { traits in
            let theme = Self.activeGlassTheme
            let isDark = traits.userInterfaceStyle == .dark
            switch theme {
            case .celadonJade:
                return isDark
                    ? UIColor(red: 0.56, green: 0.86, blue: 0.74, alpha: 0.20)
                    : UIColor(red: 0.24, green: 0.54, blue: 0.43, alpha: 0.22)
            case .cinnabarInk:
                return isDark
                    ? UIColor(red: 0.94, green: 0.56, blue: 0.46, alpha: 0.22)
                    : UIColor(red: 0.76, green: 0.34, blue: 0.24, alpha: 0.22)
            case .xuanPaperGold, .obsidianGold:
                return isDark
                    ? UIColor(red: 0.88, green: 0.76, blue: 0.52, alpha: 0.20)
                    : UIColor(red: 0.68, green: 0.56, blue: 0.36, alpha: 0.24)
            }
        })
    }

    /// Theme primary accent (>= 4.5:1 WCAG AA contrast in both Light and Dark modes).
    /// Scheme C Editorial Luxury: Burgundy Wine #9B2335 (light) / Luminous Rose #E86F7E (dark).
    public static var inkAccent: Color {
        Color(UIColor { traits in
            let theme = Self.activeGlassTheme
            let isDark = traits.userInterfaceStyle == .dark
            switch theme {
            case .celadonJade:
                return isDark
                    ? UIColor(red: 0.365, green: 0.737, blue: 0.588, alpha: 1.0)
                    : UIColor(red: 0.165, green: 0.435, blue: 0.337, alpha: 1.0)
            case .cinnabarInk:
                return isDark
                    ? UIColor(red: 0.910, green: 0.424, blue: 0.322, alpha: 1.0)
                    : UIColor(red: 0.722, green: 0.224, blue: 0.137, alpha: 1.0)
            case .xuanPaperGold, .obsidianGold:
                return isDark
                    ? UIColor(red: 0.910, green: 0.435, blue: 0.494, alpha: 1.0) // Luminous Rose #E86F7E (6.5:1 on #0C0B0E)
                    : UIColor(red: 0.608, green: 0.137, blue: 0.208, alpha: 1.0) // Burgundy Wine #9B2335 (7.1:1 on #FAF8F4)
            }
        })
    }

    /// Solid accent background fill calibrated for >= 4.5:1 WCAG AA contrast with white foreground labels in BOTH Light and Dark modes.
    public static var solidAccentFill: Color {
        Color(UIColor { traits in
            let theme = Self.activeGlassTheme
            let isDark = traits.userInterfaceStyle == .dark
            switch theme {
            case .celadonJade:
                return isDark
                    ? UIColor(red: 0.145, green: 0.451, blue: 0.345, alpha: 1.0)
                    : UIColor(red: 0.141, green: 0.400, blue: 0.306, alpha: 1.0)
            case .cinnabarInk:
                return isDark
                    ? UIColor(red: 0.761, green: 0.243, blue: 0.153, alpha: 1.0)
                    : UIColor(red: 0.722, green: 0.224, blue: 0.137, alpha: 1.0)
            case .xuanPaperGold, .obsidianGold:
                return isDark
                    ? UIColor(red: 0.710, green: 0.169, blue: 0.251, alpha: 1.0) // Rich Wine #B52B40 (5.2:1 with white)
                    : UIColor(red: 0.608, green: 0.137, blue: 0.208, alpha: 1.0) // Burgundy Wine #9B2335 (7.4:1 with white)
            }
        })
    }

    /// Deepened solid accent fill for pressed button state.
    public static var solidAccentFillPressed: Color {
        Color(UIColor { traits in
            let theme = Self.activeGlassTheme
            let isDark = traits.userInterfaceStyle == .dark
            switch theme {
            case .celadonJade:
                return isDark
                    ? UIColor(red: 0.106, green: 0.345, blue: 0.263, alpha: 1.0)
                    : UIColor(red: 0.102, green: 0.298, blue: 0.227, alpha: 1.0)
            case .cinnabarInk:
                return isDark
                    ? UIColor(red: 0.600, green: 0.180, blue: 0.110, alpha: 1.0)
                    : UIColor(red: 0.569, green: 0.169, blue: 0.098, alpha: 1.0)
            case .xuanPaperGold, .obsidianGold:
                return isDark
                    ? UIColor(red: 0.588, green: 0.133, blue: 0.204, alpha: 1.0) // #962234
                    : UIColor(red: 0.494, green: 0.106, blue: 0.165, alpha: 1.0) // #7E1B2A
            }
        })
    }

    /// Highlight color used on dark immersive headers (宣纸琉璃/曜石: #E9C987).
    public static var immersiveHighlight: Color {
        Color(UIColor { _ in
            switch Self.activeGlassTheme {
            case .celadonJade:
                return UIColor(red: 0.553, green: 0.878, blue: 0.765, alpha: 1.0) // #8DE0C3
            case .cinnabarInk:
                return UIColor(red: 0.961, green: 0.667, blue: 0.588, alpha: 1.0) // #F5AA96
            case .xuanPaperGold, .obsidianGold:
                return UIColor(red: 0.914, green: 0.788, blue: 0.529, alpha: 1.0) // #E9C987
            }
        })
    }

    /// Primary button fill on dark immersive headers (宣纸琉璃: #F6E7C4).
    public static var immersivePrimaryFill: Color {
        Color(UIColor { _ in
            switch Self.activeGlassTheme {
            case .celadonJade:
                return UIColor(red: 0.855, green: 0.957, blue: 0.914, alpha: 1.0) // #DAF4E9
            case .cinnabarInk:
                return UIColor(red: 0.988, green: 0.894, blue: 0.863, alpha: 1.0) // #FCE4DC
            case .xuanPaperGold, .obsidianGold:
                return UIColor(red: 0.965, green: 0.906, blue: 0.769, alpha: 1.0) // #F6E7C4
            }
        })
    }

    /// Pressed state of primary button fill on dark immersive headers.
    public static var immersivePrimaryFillPressed: Color {
        Color(UIColor { _ in
            switch Self.activeGlassTheme {
            case .celadonJade:
                return UIColor(red: 0.741, green: 0.886, blue: 0.824, alpha: 1.0)
            case .cinnabarInk:
                return UIColor(red: 0.929, green: 0.784, blue: 0.737, alpha: 1.0)
            case .xuanPaperGold, .obsidianGold:
                return UIColor(red: 0.875, green: 0.796, blue: 0.624, alpha: 1.0) // #DFCB9F
            }
        })
    }

    /// Primary button ink on dark immersive headers (宣纸琉璃: #3A2A0C).
    public static var immersivePrimaryText: Color {
        Color(UIColor { _ in
            switch Self.activeGlassTheme {
            case .celadonJade:
                return UIColor(red: 0.071, green: 0.212, blue: 0.161, alpha: 1.0) // #123629
            case .cinnabarInk:
                return UIColor(red: 0.290, green: 0.094, blue: 0.059, alpha: 1.0) // #4A180F
            case .xuanPaperGold, .obsidianGold:
                return UIColor(red: 0.227, green: 0.165, blue: 0.047, alpha: 1.0) // #3A2A0C
            }
        })
    }

    /// Disabled button surface & ink (muted paper gray).
    public static var disabledButtonFill: Color {
        Color(UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.200, green: 0.196, blue: 0.204, alpha: 1.0)
                : UIColor(red: 0.886, green: 0.863, blue: 0.820, alpha: 1.0) // #E2DCD1
        })
    }

    public static var disabledButtonText: Color {
        Color(UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.480, green: 0.467, blue: 0.447, alpha: 1.0)
                : UIColor(red: 0.608, green: 0.576, blue: 0.525, alpha: 1.0) // #9B9386
        })
    }

    /// Deep ink surface (~95% opaque) for Reader HUD & Mini TTS Bar.
    public static let deepInkHUD = Color(red: 0.098, green: 0.094, blue: 0.090).opacity(0.95)

    /// Companion deeper accent for gradients & secondary emphasis.
    public static var plumAccent: Color {
        Color(UIColor { traits in
            let theme = Self.activeGlassTheme
            let isDark = traits.userInterfaceStyle == .dark
            switch theme {
            case .celadonJade:
                return isDark
                    ? UIColor(red: 0.265, green: 0.605, blue: 0.475, alpha: 1.0)
                    : UIColor(red: 0.125, green: 0.350, blue: 0.268, alpha: 1.0)
            case .cinnabarInk:
                return isDark
                    ? UIColor(red: 0.780, green: 0.310, blue: 0.220, alpha: 1.0)
                    : UIColor(red: 0.590, green: 0.168, blue: 0.098, alpha: 1.0)
            case .xuanPaperGold, .obsidianGold:
                return isDark
                    ? UIColor(red: 0.722, green: 0.557, blue: 0.290, alpha: 1.0)
                    : UIColor(red: 0.490, green: 0.335, blue: 0.125, alpha: 1.0)
            }
        })
    }

    /// Deepened destructive vermilion fill for pressed state (solid darker shade, never lightens over paper).
    public static let solidVermilionPressed = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.569, green: 0.165, blue: 0.094, alpha: 1.0) // #912A18
            : UIColor(red: 0.549, green: 0.161, blue: 0.086, alpha: 1.0) // #8C2916
    })

    /// Deep celadon badge fill calibrated for >= 5.5:1 WCAG AA contrast with white text in BOTH Light & Dark modes.
    public static let solidCeladonBadge = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.145, green: 0.451, blue: 0.345, alpha: 1.0) // #257358 (~5.5:1 with white)
            : UIColor(red: 0.141, green: 0.400, blue: 0.306, alpha: 1.0) // #24664E (~6.6:1 with white)
    })

    /// Cinnabar seal vermilion (朱砂印红 #C84B31).
    public static let vermilion = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.878, green: 0.388, blue: 0.286, alpha: 1.0)
            : UIColor(red: 0.784, green: 0.294, blue: 0.192, alpha: 1.0)
    })

    /// Deep cinnabar fill calibrated for >= 5.0:1 WCAG AA contrast with white badge text in both Light & Dark modes.
    public static let solidVermilionBadge = Color(red: 0.706, green: 0.224, blue: 0.129)

    /// Gilded gold amber (描金琥珀 #9B681E in Light >= 4.5:1 AA, #DFAF5E in Dark).
    public static let gildedAmber = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.875, green: 0.686, blue: 0.369, alpha: 1.0)
            : UIColor(red: 0.608, green: 0.408, blue: 0.118, alpha: 1.0)
    })

    /// Celadon jade green (青瓷灰绿 #4A7D65).
    public static let celadon = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.424, green: 0.659, blue: 0.545, alpha: 1.0)
            : UIColor(red: 0.290, green: 0.490, blue: 0.396, alpha: 1.0)
    })

    /// Primary CTA gradient harmonized with active glass theme (contrast-safe for white labels).
    public static var primaryGradient: LinearGradient {
        switch activeGlassTheme {
        case .celadonJade:
            return LinearGradient(
                colors: [
                    Color(red: 0.196, green: 0.495, blue: 0.388),
                    Color(red: 0.135, green: 0.380, blue: 0.295)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .cinnabarInk:
            return LinearGradient(
                colors: [
                    Color(red: 0.765, green: 0.265, blue: 0.175),
                    Color(red: 0.610, green: 0.185, blue: 0.115)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .xuanPaperGold, .obsidianGold:
            return LinearGradient(
                colors: [
                    Color(red: 0.710, green: 0.169, blue: 0.251),
                    Color(red: 0.545, green: 0.118, blue: 0.184)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    /// Warm seal accent gradient (gilded gold to cinnabar vermilion).
    public static var warmGoldGradient: LinearGradient {
        LinearGradient(
            colors: [gildedAmber, vermilion],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    /// High-contrast editorial accent resolved strictly against the active reader paper theme
    /// (independent of system Light/Dark mode) so spoken highlights stay >= 4.5:1 legible.
    public static func readerAccent(isDarkTheme: Bool) -> Color {
        isDarkTheme
            ? Color(red: 0.961, green: 0.600, blue: 0.647) // #F599A5 (>= 5.1:1 on dark chips & darkGray)
            : Color(red: 0.608, green: 0.137, blue: 0.208) // #9B2335 (>= 7.1:1 on light papers)
    }

    /// Solid accent fill for white labels/icons inside Reader HUD (WCAG AA >= 6.2:1 in both Light & Dark).
    public static func readerSolidAccentFill(isDarkTheme: Bool) -> Color {
        isDarkTheme
            ? Color(red: 0.710, green: 0.169, blue: 0.251) // #B52B40 (6.2:1 with white)
            : Color(red: 0.608, green: 0.137, blue: 0.208) // #9B2335 (7.8:1 with white)
    }
}

/// Delicate vermilion Chinese seal mark used alongside section headers.
public struct OrientalSealBadge: View {
    public let text: String

    public init(_ text: String = "云卷") {
        self.text = text
    }

    public var body: some View {
        Text(text)
            .font(.system(size: 8.5, weight: .bold, design: .serif))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundColor(AppPalette.vermilion)
            .padding(.horizontal, 4.5)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                    .fill(AppPalette.vermilion.opacity(0.09))
                    .overlay(
                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            .stroke(AppPalette.vermilion.opacity(0.58), lineWidth: 0.8)
                    )
            )
    }
}

/// Classical Song-dynasty double-line gilded hairline frame with delicate corner ornaments
/// used on hero folio cards (Hero Continue Reading, Collector Identity Card, Source Dashboard).
public struct OrientalFiligreeFrame: View {
    public var cornerRadius: CGFloat = 18
    @Environment(\.colorScheme) private var colorScheme

    public init(cornerRadius: CGFloat = 18) {
        self.cornerRadius = cornerRadius
    }

    public var body: some View {
        let outerColor = colorScheme == .dark
            ? Color(red: 0.86, green: 0.72, blue: 0.44).opacity(0.30)
            : Color(red: 0.70, green: 0.56, blue: 0.33).opacity(0.34)
        let innerColor = colorScheme == .dark
            ? Color(red: 0.86, green: 0.72, blue: 0.44).opacity(0.16)
            : Color(red: 0.72, green: 0.58, blue: 0.34).opacity(0.20)
        let cornerGold = colorScheme == .dark
            ? Color(red: 0.90, green: 0.76, blue: 0.46).opacity(0.48)
            : Color(red: 0.66, green: 0.50, blue: 0.24).opacity(0.45)

        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(outerColor, lineWidth: 1.0)

            RoundedRectangle(cornerRadius: max(6, cornerRadius - 4.5), style: .continuous)
                .stroke(innerColor, lineWidth: 0.7)
                .padding(4.5)

            // Delicate Song-dynasty corner bracket flourishes
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                let inset: CGFloat = 7.5
                let arm: CGFloat = 10
                Path { path in
                    // Top-left
                    path.move(to: CGPoint(x: inset, y: inset + arm))
                    path.addLine(to: CGPoint(x: inset, y: inset))
                    path.addLine(to: CGPoint(x: inset + arm, y: inset))
                    // Top-right
                    path.move(to: CGPoint(x: w - inset - arm, y: inset))
                    path.addLine(to: CGPoint(x: w - inset, y: inset))
                    path.addLine(to: CGPoint(x: w - inset, y: inset + arm))
                    // Bottom-left
                    path.move(to: CGPoint(x: inset, y: h - inset - arm))
                    path.addLine(to: CGPoint(x: inset, y: h - inset))
                    path.addLine(to: CGPoint(x: inset + arm, y: h - inset))
                    // Bottom-right
                    path.move(to: CGPoint(x: w - inset - arm, y: h - inset))
                    path.addLine(to: CGPoint(x: w - inset, y: h - inset))
                    path.addLine(to: CGPoint(x: w - inset, y: h - inset - arm))
                }
                .stroke(cornerGold, style: StrokeStyle(lineWidth: 1.15, lineCap: .round, lineJoin: .round))
            }
        }
        .allowsHitTesting(false)
    }
}

/// Sculpted Song-Dynasty carved walnut wood bookshelf ledge placed beneath each row of 3D covers.
public struct BookshelfLedgeView: View {
    @Environment(\.colorScheme) private var colorScheme

    public init() {}

    public var body: some View {
        let isDark = colorScheme == .dark
        VStack(spacing: 0) {
            // Warm angled top bevel shelf surface catching overhead light
            LinearGradient(
                colors: isDark
                    ? [Color(red: 0.44, green: 0.31, blue: 0.20), Color(red: 0.30, green: 0.20, blue: 0.13)]
                    : [Color(red: 0.56, green: 0.40, blue: 0.26), Color(red: 0.42, green: 0.28, blue: 0.17)],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 3.5)

            // Main solid walnut plank face with studio HD woodgrain texture (size-isolated via Color.clear.overlay)
            Color.clear
                .frame(height: 11.5)
                .overlay {
                    ZStack {
                        if let woodImg = UIImage(named: "BookshelfWalnutLedge") {
                            Image(uiImage: woodImg)
                                .resizable()
                                .scaledToFill()
                                .opacity(isDark ? 0.92 : 0.88)
                        } else {
                            LinearGradient(
                                colors: [
                                    Color(red: 0.36, green: 0.23, blue: 0.14),
                                    Color(red: 0.25, green: 0.15, blue: 0.09),
                                    Color(red: 0.18, green: 0.10, blue: 0.06)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        }

                        LinearGradient(
                            colors: [
                                Color(red: 0.95, green: 0.80, blue: 0.58).opacity(isDark ? 0.14 : 0.18),
                                Color.clear,
                                Color.black.opacity(isDark ? 0.44 : 0.28)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
                }
                .clipped()
        }
        .clipShape(RoundedRectangle(cornerRadius: 4.5, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                .stroke(
                    LinearGradient(
                        colors: [
                            Color(red: 0.90, green: 0.74, blue: 0.52).opacity(isDark ? 0.32 : 0.42),
                            Color.black.opacity(0.35)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.7
                )
        )
        .shadow(
            color: Color.black.opacity(isDark ? 0.62 : 0.32),
            radius: 8,
            x: 0,
            y: 6
        )
    }
}

/// Soft mineral-tinted rounded icon medallion used in Settings & Studio lists.
public struct OrientalIconMedallion: View {
    public let systemName: String
    public let color: Color

    public init(systemName: String, color: Color = AppPalette.inkAccent) {
        self.systemName = systemName
        self.color = color
    }

    public var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                .fill(color.opacity(0.13))
                .frame(width: 28, height: 28)
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(color)
        }
    }
}

/// Native Apple Frosted-Glass card surface (real `.thinMaterial` / `.ultraThinMaterial`
/// with luminous specular rim highlight and soft diffuse elevation shadow).
public struct AppleGlassCardSurface: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appGlassTheme) private var glassTheme
    public let cornerRadius: CGFloat
    public let showShadow: Bool

    public init(cornerRadius: CGFloat = 18, showShadow: Bool = true) {
        self.cornerRadius = cornerRadius
        self.showShadow = showShadow
    }

    public var body: some View {
        let isDark = colorScheme == .dark
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let rimTop = isDark ? Color.white.opacity(0.24) : Color.white.opacity(0.86)
        let rimBottom = AppPalette.cardBorder.opacity(isDark ? 0.85 : 0.72)
        let tintWash: Color = {
            switch glassTheme {
            case .celadonJade:
                return isDark
                    ? Color(red: 0.12, green: 0.22, blue: 0.19).opacity(0.24)
                    : Color(red: 0.94, green: 0.99, blue: 0.96).opacity(0.32)
            case .cinnabarInk:
                return isDark
                    ? Color(red: 0.22, green: 0.12, blue: 0.12).opacity(0.24)
                    : Color(red: 0.99, green: 0.95, blue: 0.94).opacity(0.32)
            case .xuanPaperGold, .obsidianGold:
                return isDark
                    ? Color(red: 0.16, green: 0.15, blue: 0.14).opacity(0.22)
                    : Color(red: 1.00, green: 0.98, blue: 0.94).opacity(0.34)
            }
        }()

        ZStack {
            shape.fill(isDark ? Material.ultraThinMaterial : Material.thinMaterial)
            shape.fill(tintWash)
        }
        .overlay(
            shape.stroke(
                LinearGradient(
                    colors: [rimTop, rimBottom],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 0.9
            )
        )
        .shadow(
            color: Color.black.opacity(showShadow ? (isDark ? 0.32 : 0.07) : 0),
            radius: showShadow ? (isDark ? 14 : 10) : 0,
            x: 0,
            y: showShadow ? 4 : 0
        )
    }
}

/// Translucent frosted-glass background tailored for `List` / `Form` `.listRowBackground(...)`.
public struct AppleGlassRowBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appGlassTheme) private var glassTheme

    public init() {}

    public var body: some View {
        let isDark = colorScheme == .dark
        let tintWash: Color = {
            switch glassTheme {
            case .celadonJade:
                return isDark
                    ? Color(red: 0.10, green: 0.17, blue: 0.15).opacity(0.26)
                    : Color(red: 0.96, green: 0.99, blue: 0.98).opacity(0.38)
            case .cinnabarInk:
                return isDark
                    ? Color(red: 0.18, green: 0.11, blue: 0.11).opacity(0.26)
                    : Color(red: 0.99, green: 0.97, blue: 0.96).opacity(0.38)
            case .xuanPaperGold, .obsidianGold:
                return isDark
                    ? Color(red: 0.14, green: 0.14, blue: 0.16).opacity(0.24)
                    : Color(red: 1.00, green: 0.99, blue: 0.97).opacity(0.40)
            }
        }()
        ZStack {
            Rectangle().fill(isDark ? Material.ultraThinMaterial : Material.thinMaterial)
            tintWash
        }
    }
}

/// Floating Apple Liquid Glass (iOS 26+) / Frosted Material (iOS 16–25) modifier for floating
/// Reader HUD bars, floating controls, and mini audio docks.
public struct AppleFloatingGlassModifier<S: Shape>: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appGlassTheme) private var glassTheme
    public let shape: S
    public let interactive: Bool

    public init(shape: S, interactive: Bool = false) {
        self.shape = shape
        self.interactive = interactive
    }

    @ViewBuilder
    public func body(content: Content) -> some View {
        let _ = glassTheme
        if #available(iOS 26.0, *) {
            content
                .glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            let isDark = colorScheme == .dark
            content
                .background {
                    ZStack {
                        shape.fill(Material.ultraThinMaterial)
                        shape.fill(AppPalette.hudSurface.opacity(isDark ? 0.36 : 0.42))
                    }
                }
                .clipShape(shape)
                .overlay(
                    shape.stroke(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isDark ? 0.28 : 0.88),
                                AppPalette.cardBorder.opacity(0.75)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.85
                    )
                )
                .shadow(color: Color.black.opacity(isDark ? 0.34 : 0.08), radius: 8, x: 0, y: 3)
        }
    }
}

/// Toolbar-safe glass pill modifier: on iOS 26+ lets NavigationStack's native Liquid Glass toolbar
/// container style the item without nested double-glass; on iOS 16–25 renders a frosted glass pill.
public struct AppleToolbarGlassModifier<S: Shape>: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appGlassTheme) private var glassTheme
    public let shape: S

    public init(shape: S) {
        self.shape = shape
    }

    @ViewBuilder
    public func body(content: Content) -> some View {
        let _ = glassTheme
        if #available(iOS 26.0, *) {
            content
        } else {
            let isDark = colorScheme == .dark
            content
                .background {
                    ZStack {
                        shape.fill(Material.ultraThinMaterial)
                        shape.fill(AppPalette.hudSurface.opacity(isDark ? 0.36 : 0.42))
                    }
                }
                .clipShape(shape)
                .overlay(
                    shape.stroke(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isDark ? 0.28 : 0.88),
                                AppPalette.cardBorder.opacity(0.75)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.85
                    )
                )
        }
    }
}

/// Apple Books iOS 26/27 Floating Liquid Glass HUD surface for Reader top/bottom toolbars and TTS bar.
/// Uses native `.glassEffect(.regular, in:)` on iOS 26+, falling back to adaptive frosted Material on iOS 16–25.
public struct AppleOpaqueReaderHUDModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    public let cornerRadius: CGFloat

    public init(cornerRadius: CGFloat = 24) {
        self.cornerRadius = cornerRadius
    }

    @ViewBuilder
    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let isDark = colorScheme == .dark
        if #available(iOS 26.0, *) {
            content
                .background {
                    Color.clear
                        .glassEffect(
                            .regular.tint(
                                isDark
                                    ? Color(red: 0.10, green: 0.09, blue: 0.12).opacity(0.68)
                                    : Color(red: 0.992, green: 0.986, blue: 0.976).opacity(0.72)
                            ),
                            in: shape
                        )
                }
        } else {
            content
                .background {
                    ZStack {
                        shape.fill(isDark ? Material.ultraThinMaterial : Material.regularMaterial)
                        shape.fill(
                            isDark
                                ? Color(red: 0.10, green: 0.09, blue: 0.12).opacity(0.84)
                                : Color(red: 0.992, green: 0.986, blue: 0.976).opacity(0.82)
                        )
                    }
                }
                .clipShape(shape)
                .overlay(
                    shape.stroke(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isDark ? 0.24 : 0.92),
                                Color.black.opacity(isDark ? 0.12 : 0.07)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.9
                    )
                )
                .shadow(color: Color.black.opacity(isDark ? 0.40 : 0.11), radius: 16, x: 0, y: 6)
        }
    }
}

/// Scheme C Editorial Luxury Liquid Glass card surface (native `.glassEffect()` on iOS 26+,
/// luminous pearl-ivory / dark-velvet frosted glass on iOS 16–25).
public struct EditorialGlassCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appGlassTheme) private var glassTheme
    public let cornerRadius: CGFloat
    public let showShadow: Bool

    public init(cornerRadius: CGFloat = 22, showShadow: Bool = true) {
        self.cornerRadius = cornerRadius
        self.showShadow = showShadow
    }

    @ViewBuilder
    public func body(content: Content) -> some View {
        let _ = glassTheme
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let isDark = colorScheme == .dark
        if #available(iOS 26.0, *) {
            content
                .glassEffect(
                    .regular.tint(
                        isDark
                            ? Color(red: 0.11, green: 0.10, blue: 0.14).opacity(0.38)
                            : Color(red: 1.00, green: 0.992, blue: 0.980).opacity(0.46)
                    ),
                    in: shape
                )
        } else {
            content
                .background {
                    ZStack {
                        shape.fill(isDark ? Material.ultraThinMaterial : Material.thinMaterial)
                        shape.fill(
                            isDark
                                ? Color(red: 0.11, green: 0.10, blue: 0.13).opacity(0.76)
                                : Color(red: 1.00, green: 0.994, blue: 0.984).opacity(0.84)
                        )
                    }
                }
                .clipShape(shape)
                .overlay(
                    shape.stroke(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isDark ? 0.20 : 0.95),
                                isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.06)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.95
                    )
                )
                .shadow(
                    color: Color.black.opacity(showShadow ? (isDark ? 0.34 : 0.07) : 0),
                    radius: showShadow ? 14 : 0,
                    x: 0,
                    y: showShadow ? 6 : 0
                )
        }
    }
}

public extension View {
    /// Applies native Apple Liquid Glass on iOS 26+ and luminous `.ultraThinMaterial` frosted glass on iOS 16–25.
    func appleFloatingGlass<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        modifier(AppleFloatingGlassModifier(shape: shape, interactive: interactive))
    }

    /// Apple Books floating Liquid Glass HUD surface for Reader top/bottom bars and TTS dock.
    func appleOpaqueReaderHUD(cornerRadius: CGFloat = 24) -> some View {
        modifier(AppleOpaqueReaderHUDModifier(cornerRadius: cornerRadius))
    }

    /// Scheme C Editorial Luxury Liquid Glass card container.
    func editorialGlassCard(cornerRadius: CGFloat = 22, showShadow: Bool = true) -> some View {
        modifier(EditorialGlassCardModifier(cornerRadius: cornerRadius, showShadow: showShadow))
    }

    /// Toolbar-safe frosted glass modifier that avoids double-glass nesting on iOS 26+ toolbars.
    func appleToolbarGlass<S: Shape>(in shape: S) -> some View {
        modifier(AppleToolbarGlassModifier(shape: shape))
    }

    /// Applies an Apple frosted-glass card container background.
    func appleGlassCard(cornerRadius: CGFloat = 18, showShadow: Bool = true) -> some View {
        background(AppleGlassCardSurface(cornerRadius: cornerRadius, showShadow: showShadow))
    }
}

/// Studio-rendered HD theme-accent primary button surface (gilded silk for gold themes,
/// celadon glaze for 青瓷琉璃, cinnabar lacquer for 朱砂墨玉) with specular top bevel.
public struct OrientalGildedButtonSurface: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appGlassTheme) private var glassTheme
    public let cornerRadius: CGFloat
    public let isCapsule: Bool

    public init(cornerRadius: CGFloat = 12, isCapsule: Bool = false) {
        self.cornerRadius = cornerRadius
        self.isCapsule = isCapsule
    }

    public var body: some View {
        let isDark = colorScheme == .dark
        let useGoldTexture = (glassTheme == .xuanPaperGold || glassTheme == .obsidianGold)
        let baseLayer = Color.clear
            .overlay {
                if useGoldTexture, let uiImage = UIImage(named: "ButtonGildedSurface") {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                } else {
                    AppPalette.primaryGradient
                }
            }
            .overlay {
                if useGoldTexture {
                    LinearGradient(
                        colors: isDark
                            ? [Color(red: 0.44, green: 0.29, blue: 0.11).opacity(0.32), Color(red: 0.28, green: 0.17, blue: 0.06).opacity(0.42)]
                            : [Color(red: 0.45, green: 0.30, blue: 0.11).opacity(0.22), Color(red: 0.32, green: 0.20, blue: 0.07).opacity(0.30)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
            }
            .overlay(alignment: .top) {
                LinearGradient(
                    colors: [Color.white.opacity(isDark ? 0.26 : 0.34), Color.clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 14)
            }
            .clipped()

        let rimGradient = LinearGradient(
            colors: [Color.white.opacity(0.55), AppPalette.inkAccent.opacity(0.45)],
            startPoint: .top,
            endPoint: .bottom
        )

        if isCapsule {
            baseLayer
                .clipShape(Capsule())
                .overlay(Capsule().stroke(rimGradient, lineWidth: 0.85))
                .shadow(color: AppPalette.inkAccent.opacity(isDark ? 0.36 : 0.24), radius: 6, x: 0, y: 2.5)
        } else {
            baseLayer
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .stroke(rimGradient, lineWidth: 0.85)
                )
                .shadow(color: AppPalette.inkAccent.opacity(isDark ? 0.36 : 0.24), radius: 6, x: 0, y: 2.5)
        }
    }
}

/// Apple frosted-glass secondary pill/button surface with specular rim highlight.
public struct OrientalPaperButtonSurface: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appGlassTheme) private var glassTheme
    public let cornerRadius: CGFloat
    public let isCapsule: Bool

    public init(cornerRadius: CGFloat = 12, isCapsule: Bool = false) {
        self.cornerRadius = cornerRadius
        self.isCapsule = isCapsule
    }

    public var body: some View {
        let isDark = colorScheme == .dark
        let rimGradient = LinearGradient(
            colors: [
                Color.white.opacity(isDark ? 0.24 : 0.86),
                AppPalette.cardBorder.opacity(0.75)
            ],
            startPoint: .top,
            endPoint: .bottom
        )

        if isCapsule {
            ZStack {
                Capsule().fill(isDark ? Material.ultraThinMaterial : Material.thinMaterial)
                Capsule().fill(AppPalette.cardBackground.opacity(isDark ? 0.35 : 0.48))
            }
            .overlay(Capsule().stroke(rimGradient, lineWidth: 0.85))
            .shadow(color: Color.black.opacity(isDark ? 0.26 : 0.06), radius: 3.5, x: 0, y: 1.5)
        } else {
            let rect = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            ZStack {
                rect.fill(isDark ? Material.ultraThinMaterial : Material.thinMaterial)
                rect.fill(AppPalette.cardBackground.opacity(isDark ? 0.35 : 0.48))
            }
            .overlay(rect.stroke(rimGradient, lineWidth: 0.85))
            .shadow(color: Color.black.opacity(isDark ? 0.26 : 0.06), radius: 3.5, x: 0, y: 1.5)
        }
    }
}

/// Subtle spring press physics for tactile HD oriental buttons.
public struct OrientalTactilePressStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .brightness(configuration.isPressed ? -0.04 : 0)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

/// Carved cinnabar-vermilion lacquer brocade silk accent surface (backed by `ButtonVermilionSurface`).
public struct OrientalVermilionButtonSurface: View {
    public let cornerRadius: CGFloat
    public let isCapsule: Bool

    public init(cornerRadius: CGFloat = 12, isCapsule: Bool = true) {
        self.cornerRadius = cornerRadius
        self.isCapsule = isCapsule
    }

    public var body: some View {
        let baseLayer = Color.clear
            .overlay {
                if let uiImage = UIImage(named: "ButtonVermilionSurface") {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                } else {
                    AppPalette.solidVermilionBadge
                }
            }
            .overlay {
                LinearGradient(
                    colors: [Color(red: 0.48, green: 0.11, blue: 0.07).opacity(0.18), Color(red: 0.34, green: 0.08, blue: 0.05).opacity(0.26)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .clipped()

        if isCapsule {
            baseLayer
                .clipShape(Capsule())
                .overlay(Capsule().stroke(Color(red: 0.96, green: 0.80, blue: 0.62).opacity(0.45), lineWidth: 0.8))
        } else {
            baseLayer
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .stroke(Color(red: 0.96, green: 0.80, blue: 0.62).opacity(0.45), lineWidth: 0.8)
                )
        }
    }
}

/// Studio HD obsidian-bronze lacquered silk surface for Theatre Audio Docks & Reader Quick-Action Popovers.
public struct AudioDockObsidianSurface: View {
    public var cornerRadius: CGFloat = 22
    public var isCapsule: Bool = false

    public init(cornerRadius: CGFloat = 22, isCapsule: Bool = false) {
        self.cornerRadius = cornerRadius
        self.isCapsule = isCapsule
    }

    public var body: some View {
        let content = Color.clear
            .overlay {
                ZStack {
                    if let img = UIImage(named: "AudioDockObsidianSurface") {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                    } else {
                        LinearGradient(
                            colors: [
                                Color(red: 0.11, green: 0.12, blue: 0.13),
                                Color(red: 0.16, green: 0.14, blue: 0.12),
                                Color(red: 0.09, green: 0.10, blue: 0.11)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    }
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.10),
                            Color.clear,
                            Color.black.opacity(0.26)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
            }
            .clipped()
        if isCapsule {
            content
                .clipShape(Capsule())
                .overlay(
                    Capsule()
                        .stroke(Color(red: 0.86, green: 0.74, blue: 0.50).opacity(0.32), lineWidth: 0.9)
                )
                .shadow(color: Color.black.opacity(0.38), radius: 14, x: 0, y: 6)
        } else {
            content
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .stroke(Color(red: 0.86, green: 0.74, blue: 0.50).opacity(0.32), lineWidth: 0.9)
                )
                .shadow(color: Color.black.opacity(0.38), radius: 14, x: 0, y: 6)
        }
    }
}

/// Full-width symmetric 21-bar golden-cinnabar audio spectrum visualizer matching the v5.0 Theatre Dock design.
public struct WideSpeechEqualizerView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    public let isActive: Bool
    public var barCount: Int = 21
    @State private var phase: Bool = false

    public init(isActive: Bool, barCount: Int = 21) {
        self.isActive = isActive
        self.barCount = max(9, min(29, barCount))
    }

    public var body: some View {
        let mid = Double(barCount - 1) / 2.0
        let animateBars = isActive && !reduceMotion
        HStack(alignment: .center, spacing: 2.5) {
            ForEach(0..<barCount, id: \.self) { idx in
                let dist = abs(Double(idx) - mid) / max(1.0, mid)
                let envelope = max(0.18, cos(dist * .pi * 0.46))
                let rawA: CGFloat = (idx % 3 == 0 ? 22 : (idx % 2 == 0 ? 15 : 10))
                let rawB: CGFloat = (idx % 3 == 1 ? 21 : (idx % 2 == 1 ? 13 : 7))
                let hA = max(3.5, rawA * CGFloat(envelope))
                let hB = max(3.5, rawB * CGFloat(envelope))
                let restH = max(3.0, 5.5 * CGFloat(envelope))
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.95, green: 0.83, blue: 0.58),
                                Color(red: 0.84, green: 0.53, blue: 0.32),
                                Color(red: 0.95, green: 0.83, blue: 0.58)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 2.0, height: isActive ? (animateBars && phase ? hA : hB) : restH)
                    .opacity(0.55 + 0.45 * envelope)
                    .animation(
                        animateBars
                            ? .easeInOut(duration: 0.36 + Double(idx % 5) * 0.08).repeatForever(autoreverses: true)
                            : nil,
                        value: phase
                    )
            }
        }
        .frame(height: 24)
        .clipped()
        .onAppear {
            if animateBars {
                phase = false
                DispatchQueue.main.async { phase = true }
            }
        }
        .onChange(of: isActive) { active in
            phase = active && !reduceMotion
        }
        .onChange(of: barCount) { _ in
            if animateBars {
                phase = false
                DispatchQueue.main.async { phase = true }
            }
        }
    }
}

/// Animated multi-bar audio waveform displayed on active Theatre TTS docks.
public struct SpeechWaveformView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    public let isActive: Bool
    public var barColor: Color? = nil
    public var barCount: Int = 5
    @State private var phase: Bool = false

    public init(isActive: Bool, barColor: Color? = nil, barCount: Int = 5) {
        self.isActive = isActive
        self.barColor = barColor
        self.barCount = max(3, min(9, barCount))
    }

    public var body: some View {
        let animateBars = isActive && !reduceMotion
        HStack(alignment: .center, spacing: 2.2) {
            ForEach(0..<barCount, id: \.self) { index in
                let high: CGFloat = index % 2 == 0 ? 13 : 9.5
                let low: CGFloat = index % 2 == 0 ? 4.5 : 12.5
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: barColor.map { [$0, $0] } ?? [AppPalette.gildedAmber, AppPalette.vermilion],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 2.5, height: isActive ? (animateBars && phase ? high : low) : 4.0)
                    .animation(
                        animateBars
                            ? .easeInOut(duration: 0.42 + Double(index % 3) * 0.11).repeatForever(autoreverses: true)
                            : nil,
                        value: phase
                    )
            }
        }
        .frame(height: 15)
        .onAppear {
            if animateBars { phase = true }
        }
        .onChange(of: isActive) { active in
            phase = active && !reduceMotion
        }
    }
}

/// Adaptive luminous Apple Frosted-Glass ambient backdrop across all 4 curated themes
/// (宣纸琉璃 / 青瓷琉璃 / 曜石磨玻璃 / 朱砂墨玉), softly blending paper artwork with radial light halos
/// so frosted glass surfaces refract authentic color and depth without distracting from content.
public struct AppAmbientBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appGlassTheme) private var glassTheme

    public init() {}

    public var body: some View {
        GeometryReader { geo in
            let isWide = geo.size.width > geo.size.height
            let isDark = colorScheme == .dark
            let assetName = backdropAssetName(isWide: isWide, isDark: isDark)
            let loadedImage = UIImage(named: assetName)
            let halos = ambientHaloColors(for: glassTheme, isDark: isDark)
            let maxDim = max(geo.size.width, geo.size.height)

            ZStack {
                AppPalette.canvasBackground

                if let image = loadedImage {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height, alignment: .topTrailing)
                        .clipped()
                        // Attenuated opacity so frosted glass surfaces stay clean and readable
                        .opacity(isDark ? 0.46 : 0.48)
                } else {
                    ProceduralXuanPaperBackdrop(
                        size: geo.size,
                        isWide: isWide,
                        isDark: isDark
                    )
                    .opacity(0.65)
                }

                // Soft Apple-style luminous ambient mesh halos that shine cleanly through frosted glass
                RadialGradient(
                    colors: [halos.topLeft, Color.clear],
                    center: UnitPoint(x: 0.14, y: 0.10),
                    startRadius: 12,
                    endRadius: maxDim * 0.56
                )
                RadialGradient(
                    colors: [halos.topRight, Color.clear],
                    center: UnitPoint(x: 0.88, y: 0.22),
                    startRadius: 10,
                    endRadius: maxDim * 0.50
                )
                RadialGradient(
                    colors: [halos.bottomRight, Color.clear],
                    center: UnitPoint(x: 0.80, y: 0.84),
                    startRadius: 16,
                    endRadius: maxDim * 0.54
                )
                RadialGradient(
                    colors: [halos.bottomLeft, Color.clear],
                    center: UnitPoint(x: 0.16, y: 0.78),
                    startRadius: 12,
                    endRadius: maxDim * 0.48
                )
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private func ambientHaloColors(
        for theme: AppGlassTheme,
        isDark: Bool
    ) -> (topLeft: Color, topRight: Color, bottomRight: Color, bottomLeft: Color) {
        switch theme {
        case .xuanPaperGold:
            return isDark
                ? (
                    Color(red: 0.78, green: 0.58, blue: 0.28).opacity(0.20),
                    Color(red: 0.30, green: 0.48, blue: 0.62).opacity(0.16),
                    Color(red: 0.66, green: 0.40, blue: 0.24).opacity(0.16),
                    Color(red: 0.26, green: 0.46, blue: 0.38).opacity(0.14)
                )
                : (
                    Color(red: 0.92, green: 0.77, blue: 0.52).opacity(0.32),
                    Color(red: 0.68, green: 0.80, blue: 0.88).opacity(0.24),
                    Color(red: 0.89, green: 0.71, blue: 0.52).opacity(0.24),
                    Color(red: 0.72, green: 0.83, blue: 0.77).opacity(0.22)
                )
        case .celadonJade:
            return isDark
                ? (
                    Color(red: 0.26, green: 0.64, blue: 0.50).opacity(0.24),
                    Color(red: 0.34, green: 0.56, blue: 0.64).opacity(0.18),
                    Color(red: 0.44, green: 0.66, blue: 0.52).opacity(0.16),
                    Color(red: 0.56, green: 0.52, blue: 0.36).opacity(0.12)
                )
                : (
                    Color(red: 0.58, green: 0.84, blue: 0.74).opacity(0.34),
                    Color(red: 0.76, green: 0.88, blue: 0.90).opacity(0.28),
                    Color(red: 0.68, green: 0.85, blue: 0.75).opacity(0.26),
                    Color(red: 0.92, green: 0.88, blue: 0.76).opacity(0.24)
                )
        case .obsidianGold:
            return isDark
                ? (
                    Color(red: 0.80, green: 0.58, blue: 0.26).opacity(0.24),
                    Color(red: 0.28, green: 0.46, blue: 0.62).opacity(0.18),
                    Color(red: 0.66, green: 0.42, blue: 0.22).opacity(0.20),
                    Color(red: 0.24, green: 0.46, blue: 0.38).opacity(0.16)
                )
                : (
                    Color(red: 0.90, green: 0.76, blue: 0.54).opacity(0.28),
                    Color(red: 0.72, green: 0.78, blue: 0.86).opacity(0.22),
                    Color(red: 0.88, green: 0.72, blue: 0.54).opacity(0.22),
                    Color(red: 0.76, green: 0.82, blue: 0.78).opacity(0.20)
                )
        case .cinnabarInk:
            return isDark
                ? (
                    Color(red: 0.84, green: 0.32, blue: 0.22).opacity(0.24),
                    Color(red: 0.28, green: 0.48, blue: 0.44).opacity(0.18),
                    Color(red: 0.74, green: 0.46, blue: 0.24).opacity(0.18),
                    Color(red: 0.56, green: 0.22, blue: 0.24).opacity(0.18)
                )
                : (
                    Color(red: 0.92, green: 0.64, blue: 0.56).opacity(0.28),
                    Color(red: 0.72, green: 0.84, blue: 0.80).opacity(0.24),
                    Color(red: 0.92, green: 0.74, blue: 0.60).opacity(0.24),
                    Color(red: 0.86, green: 0.68, blue: 0.66).opacity(0.20)
                )
        }
    }

    private func backdropAssetName(isWide: Bool, isDark: Bool) -> String {
        if isDark {
            return isWide ? "ShelfPaperBackdropWideDark" : "ShelfPaperBackdropCompactDark"
        }
        return isWide ? "ShelfPaperBackdropWide" : "ShelfPaperBackdropCompact"
    }
}

/// Pure SwiftUI Canvas rendering of the Oriental Xuan-paper ink-wash landscape:
/// - Warm parchment light gradient + subtle natural Xuan-paper fibers
/// - Upper-right misty ink-wash peaks & pale celadon bamboo silhouette (balanced with distant upper-left mist on wide screens)
/// - Hair-thin champagne-gold flowing cloud ribbons & delicate bottom-left water ripples
/// - Leaves ~75-80% of the central reading/shelf area calm and uncluttered.
private struct ProceduralXuanPaperBackdrop: View {
    let size: CGSize
    let isWide: Bool
    let isDark: Bool

    var body: some View {
        Canvas(opaque: false, rendersAsynchronously: true) { context, canvasSize in
            let w = max(1, canvasSize.width)
            let h = max(1, canvasSize.height)

            // 1. Subtle warm daylight / obsidian ambient gradient
            let topGlow = isDark
                ? Color(red: 0.20, green: 0.17, blue: 0.13).opacity(0.26)
                : Color(red: 0.94, green: 0.89, blue: 0.80).opacity(0.45)
            let bottomMist = isDark
                ? Color(red: 0.16, green: 0.14, blue: 0.11).opacity(0.22)
                : Color(red: 0.90, green: 0.85, blue: 0.76).opacity(0.38)
            context.fill(
                Path(CGRect(origin: .zero, size: canvasSize)),
                with: .linearGradient(
                    Gradient(stops: [
                        .init(color: topGlow, location: 0.0),
                        .init(color: .clear, location: 0.34),
                        .init(color: .clear, location: 0.78),
                        .init(color: bottomMist, location: 1.0)
                    ]),
                    startPoint: CGPoint(x: w * 0.85, y: 0),
                    endPoint: CGPoint(x: w * 0.15, y: h)
                )
            )

            // 2. Fine deterministic Xuan-paper fibers across the sheet
            let fiberColor = isDark
                ? Color(red: 0.86, green: 0.78, blue: 0.62).opacity(0.035)
                : Color(red: 0.56, green: 0.46, blue: 0.32).opacity(0.055)
            let fiberCount = isWide ? 84 : 56
            for idx in 0..<fiberCount {
                let fx = pseudoRandom(idx, salt: 11) * w
                let fy = pseudoRandom(idx, salt: 29) * h
                let length = 7 + pseudoRandom(idx, salt: 47) * 16
                let angle = (pseudoRandom(idx, salt: 71) - 0.5) * .pi
                let curve = (pseudoRandom(idx, salt: 97) - 0.5) * 4.5
                var fiber = Path()
                let endX = fx + cos(angle) * length
                let endY = fy + sin(angle) * length
                fiber.move(to: CGPoint(x: fx, y: fy))
                fiber.addQuadCurve(
                    to: CGPoint(x: endX, y: endY),
                    control: CGPoint(x: (fx + endX) * 0.5 + curve, y: (fy + endY) * 0.5 - curve)
                )
                context.stroke(fiber, with: .color(fiberColor), lineWidth: 0.65)
            }

            // 3. Misty ink-wash mountain layers (upper-right primary; upper-left counterweight on wide inner screen)
            let inkFar = isDark
                ? Color(red: 0.52, green: 0.48, blue: 0.42).opacity(0.11)
                : Color(red: 0.52, green: 0.47, blue: 0.40).opacity(0.10)
            let inkMid = isDark
                ? Color(red: 0.58, green: 0.53, blue: 0.45).opacity(0.14)
                : Color(red: 0.46, green: 0.41, blue: 0.34).opacity(0.14)
            let inkNear = isDark
                ? Color(red: 0.64, green: 0.57, blue: 0.46).opacity(0.16)
                : Color(red: 0.38, green: 0.34, blue: 0.28).opacity(0.16)

            // Upper-right far ridge
            drawMountainLayer(
                in: &context,
                points: [
                    CGPoint(x: w * (isWide ? 0.46 : 0.22), y: h * 0.17),
                    CGPoint(x: w * (isWide ? 0.58 : 0.42), y: h * 0.10),
                    CGPoint(x: w * (isWide ? 0.72 : 0.64), y: h * 0.145),
                    CGPoint(x: w * (isWide ? 0.85 : 0.82), y: h * 0.085),
                    CGPoint(x: w * 1.03, y: h * 0.135)
                ],
                baseY: h * 0.25,
                topColor: inkFar,
                bottomColor: .clear
            )

            // Upper-right closer ridge
            drawMountainLayer(
                in: &context,
                points: [
                    CGPoint(x: w * (isWide ? 0.58 : 0.42), y: h * 0.255),
                    CGPoint(x: w * (isWide ? 0.71 : 0.65), y: h * 0.165),
                    CGPoint(x: w * (isWide ? 0.82 : 0.80), y: h * 0.205),
                    CGPoint(x: w * (isWide ? 0.93 : 0.94), y: h * 0.150),
                    CGPoint(x: w * 1.04, y: h * 0.205)
                ],
                baseY: h * 0.305,
                topColor: inkMid,
                bottomColor: .clear
            )

            // Soft low-key mist peak tucked under right edge
            drawMountainLayer(
                in: &context,
                points: [
                    CGPoint(x: w * (isWide ? 0.72 : 0.60), y: h * 0.285),
                    CGPoint(x: w * (isWide ? 0.85 : 0.80), y: h * 0.215),
                    CGPoint(x: w * 1.04, y: h * 0.245)
                ],
                baseY: h * 0.33,
                topColor: inkNear,
                bottomColor: .clear
            )

            // Wide inner screen gets a gentle upper-left distant mountain counterweight
            if isWide {
                drawMountainLayer(
                    in: &context,
                    points: [
                        CGPoint(x: -w * 0.03, y: h * 0.13),
                        CGPoint(x: w * 0.07, y: h * 0.088),
                        CGPoint(x: w * 0.16, y: h * 0.132),
                        CGPoint(x: w * 0.25, y: h * 0.108),
                        CGPoint(x: w * 0.34, y: h * 0.165)
                    ],
                    baseY: h * 0.22,
                    topColor: inkMid,
                    bottomColor: .clear
                )
            }

            // 4. Translucent celadon bamboo sprig in upper-right corner
            drawBambooSprig(in: &context, width: w, height: h, isWide: isWide, isDark: isDark)

            // 5. Champagne-gold flowing cloud ribbons (upper) & water ripples (lower-left)
            let goldLine = isDark
                ? Color(red: 0.86, green: 0.71, blue: 0.42).opacity(0.32)
                : Color(red: 0.76, green: 0.60, blue: 0.31).opacity(0.36)
            let goldFaint = goldLine.opacity(0.55)

            // Upper-right gold cloud ribbon
            drawSilkRibbon(
                in: &context,
                start: CGPoint(x: w * (isWide ? 0.56 : 0.28), y: h * 0.115),
                c1: CGPoint(x: w * (isWide ? 0.67 : 0.48), y: h * 0.082),
                c2: CGPoint(x: w * (isWide ? 0.76 : 0.68), y: h * 0.155),
                end: CGPoint(x: w * (isWide ? 0.90 : 0.88), y: h * 0.125),
                color: goldLine,
                lineWidth: 0.95
            )
            drawSilkRibbon(
                in: &context,
                start: CGPoint(x: w * (isWide ? 0.66 : 0.46), y: h * 0.245),
                c1: CGPoint(x: w * (isWide ? 0.78 : 0.68), y: h * 0.215),
                c2: CGPoint(x: w * (isWide ? 0.88 : 0.84), y: h * 0.285),
                end: CGPoint(x: w * 1.02, y: h * 0.245),
                color: goldLine,
                lineWidth: 0.9
            )
            drawSilkRibbon(
                in: &context,
                start: CGPoint(x: w * (isWide ? 0.70 : 0.52), y: h * 0.262),
                c1: CGPoint(x: w * (isWide ? 0.81 : 0.72), y: h * 0.235),
                c2: CGPoint(x: w * (isWide ? 0.90 : 0.88), y: h * 0.298),
                end: CGPoint(x: w * 1.02, y: h * 0.262),
                color: goldFaint,
                lineWidth: 0.7
            )

            if isWide {
                drawSilkRibbon(
                    in: &context,
                    start: CGPoint(x: w * 0.08, y: h * 0.085),
                    c1: CGPoint(x: w * 0.18, y: h * 0.058),
                    c2: CGPoint(x: w * 0.26, y: h * 0.115),
                    end: CGPoint(x: w * 0.36, y: h * 0.072),
                    color: goldFaint,
                    lineWidth: 0.85
                )
            }

            // Bottom-left gentle gilded water ripples
            drawSilkRibbon(
                in: &context,
                start: CGPoint(x: -w * 0.02, y: h * 0.915),
                c1: CGPoint(x: w * 0.14, y: h * 0.885),
                c2: CGPoint(x: w * 0.28, y: h * 0.955),
                end: CGPoint(x: w * (isWide ? 0.44 : 0.62), y: h * 0.950),
                color: goldLine,
                lineWidth: 0.95
            )
            drawSilkRibbon(
                in: &context,
                start: CGPoint(x: -w * 0.02, y: h * 0.942),
                c1: CGPoint(x: w * 0.16, y: h * 0.920),
                c2: CGPoint(x: w * 0.32, y: h * 0.978),
                end: CGPoint(x: w * (isWide ? 0.48 : 0.72), y: h * 0.972),
                color: goldFaint,
                lineWidth: 0.75
            )

            // 6. Sparse fine gold-leaf flecks near upper-right mist
            let fleckColor = isDark
                ? Color(red: 0.90, green: 0.76, blue: 0.46).opacity(0.42)
                : Color(red: 0.80, green: 0.63, blue: 0.30).opacity(0.45)
            for idx in 0..<18 {
                let xMin = isWide ? 0.70 : 0.56
                let fx = (xMin + pseudoRandom(idx, salt: 131) * (0.97 - xMin)) * w
                let fy = (0.12 + pseudoRandom(idx, salt: 157) * 0.24) * h
                let r = 0.8 + pseudoRandom(idx, salt: 181) * 1.6
                context.fill(
                    Path(ellipseIn: CGRect(x: fx - r, y: fy - r, width: r * 2, height: r * 1.6)),
                    with: .color(fleckColor)
                )
            }
        }
    }

    private func drawMountainLayer(
        in context: inout GraphicsContext,
        points: [CGPoint],
        baseY: CGFloat,
        topColor: Color,
        bottomColor: Color
    ) {
        guard let first = points.first, let last = points.last else { return }
        var path = Path()
        path.move(to: CGPoint(x: first.x, y: baseY))
        path.addLine(to: first)
        for i in 1..<points.count {
            let prev = points[i - 1]
            let curr = points[i]
            let midX = (prev.x + curr.x) * 0.5
            path.addCurve(
                to: curr,
                control1: CGPoint(x: midX, y: prev.y),
                control2: CGPoint(x: midX, y: curr.y)
            )
        }
        path.addLine(to: CGPoint(x: last.x, y: baseY))
        path.closeSubpath()

        let minY = points.map(\.y).min() ?? 0
        context.fill(
            path,
            with: .linearGradient(
                Gradient(colors: [topColor, bottomColor]),
                startPoint: CGPoint(x: 0, y: minY),
                endPoint: CGPoint(x: 0, y: baseY)
            )
        )
    }

    private func drawSilkRibbon(
        in context: inout GraphicsContext,
        start: CGPoint,
        c1: CGPoint,
        c2: CGPoint,
        end: CGPoint,
        color: Color,
        lineWidth: CGFloat
    ) {
        var path = Path()
        path.move(to: start)
        path.addCurve(to: end, control1: c1, control2: c2)
        context.stroke(
            path,
            with: .linearGradient(
                Gradient(colors: [color.opacity(0.15), color, color.opacity(0.25)]),
                startPoint: start,
                endPoint: end
            ),
            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
        )
    }

    private func drawBambooSprig(
        in context: inout GraphicsContext,
        width w: CGFloat,
        height h: CGFloat,
        isWide: Bool,
        isDark: Bool
    ) {
        let stemColor = isDark
            ? Color(red: 0.45, green: 0.58, blue: 0.50).opacity(0.22)
            : Color(red: 0.36, green: 0.48, blue: 0.39).opacity(0.20)
        let leafColor = isDark
            ? Color(red: 0.47, green: 0.62, blue: 0.52).opacity(0.22)
            : Color(red: 0.39, green: 0.52, blue: 0.42).opacity(0.20)

        let scale = isWide ? min(w, h) * 0.28 : w * 0.34
        let origin = CGPoint(x: w * 0.985, y: h * 0.24)

        // Slender curved bamboo stalk along the upper-right margin
        var stalk = Path()
        stalk.move(to: origin)
        stalk.addQuadCurve(
            to: CGPoint(x: w * 0.905, y: -h * 0.01),
            control: CGPoint(x: w * 0.955, y: h * 0.11)
        )
        context.stroke(stalk, with: .color(stemColor), style: StrokeStyle(lineWidth: 2.0, lineCap: .round))

        // Delicate bamboo leaves fanning softly inward from top-right
        let leafSpecs: [(dx: CGFloat, dy: CGFloat, angleDeg: CGFloat, len: CGFloat)] = [
            (-0.18, -0.58, 154, 0.52),
            (-0.14, -0.52, 134, 0.58),
            (-0.10, -0.45, 168, 0.44),
            (-0.26, -0.40, 146, 0.54),
            (-0.22, -0.35, 122, 0.50),
            (-0.14, -0.28, 140, 0.46),
            (-0.08, -0.22, 114, 0.42),
            (-0.34, -0.50, 162, 0.46),
            (-0.06, -0.62, 118, 0.44)
        ]

        for spec in leafSpecs {
            let anchor = CGPoint(x: origin.x + spec.dx * scale, y: origin.y + spec.dy * scale)
            let length = spec.len * scale
            let width = length * 0.14
            let radians = spec.angleDeg * .pi / 180
            let tip = CGPoint(x: anchor.x + cos(radians) * length, y: anchor.y + sin(radians) * length)
            let nx = -sin(radians) * width
            let ny = cos(radians) * width
            let mid = CGPoint(x: anchor.x + cos(radians) * length * 0.42, y: anchor.y + sin(radians) * length * 0.42)

            var leaf = Path()
            leaf.move(to: anchor)
            leaf.addQuadCurve(to: tip, control: CGPoint(x: mid.x + nx, y: mid.y + ny))
            leaf.addQuadCurve(to: anchor, control: CGPoint(x: mid.x - nx, y: mid.y - ny))
            leaf.closeSubpath()
            context.fill(leaf, with: .color(leafColor))
        }
    }

    private func pseudoRandom(_ index: Int, salt: Int) -> CGFloat {
        let value = sin(Double(index * 127 + salt * 311)) * 43758.5453
        return CGFloat(value - floor(value))
    }
}

// MARK: - Section 3 & 9: Display Typography, Vector Template Icons & Unified ButtonStyles

public enum AppTypography {
    /// Bundled plump rounded Chinese display title (`Resource Han Rounded CN Bold`) scaling with Dynamic Type.
    public static func displayTitle(size: CGFloat, relativeTo textStyle: Font.TextStyle = .largeTitle) -> Font {
        BundledFontRegistry.swiftUIFont(size: size, bold: true, relativeTo: textStyle)
    }

    /// Bundled plump rounded Chinese book/section title (`Resource Han Rounded CN Bold`).
    public static func bookTitle(size: CGFloat, relativeTo textStyle: Font.TextStyle = .headline) -> Font {
        BundledFontRegistry.swiftUIFont(size: size, bold: true, relativeTo: textStyle)
    }

    /// Bundled plump rounded Chinese body/UI text (`Resource Han Rounded CN Medium`).
    public static func body(size: CGFloat, relativeTo textStyle: Font.TextStyle = .body) -> Font {
        BundledFontRegistry.swiftUIFont(size: size, bold: false, relativeTo: textStyle)
    }

    /// Bundled plump rounded Chinese label with selectable bold/medium weight.
    public static func label(size: CGFloat, bold: Bool = false, relativeTo textStyle: Font.TextStyle = .subheadline) -> Font {
        BundledFontRegistry.swiftUIFont(size: size, bold: bold, relativeTo: textStyle)
    }
}

/// Custom 24×24 vector template icons imported from `icons/*.svg` (`Resources/Assets.xcassets/Icons/`).
public enum AppIconGlyph: String, CaseIterable {
    case shelf = "IconShelf"
    case shelfFill = "IconShelfFill"
    case explore = "IconExplore"
    case exploreFill = "IconExploreFill"
    case source = "IconSource"
    case sourceFill = "IconSourceFill"
    case mine = "IconMine"
    case mineFill = "IconMineFill"

    case auto = "IconAuto"
    case back = "IconBack"
    case bookmark = "IconBookmark"
    case `import` = "IconImport"
    case listen = "IconListen"
    case more = "IconMore"
    case night = "IconNight"
    case refresh = "IconRefresh"
    case search = "IconSearch"
    case swap = "IconSwap"
    case toc = "IconToc"
    case type = "IconType"
}

public enum AppIconSize {
    public static let tab: CGFloat = 24
    public static let toolbar: CGFloat = 22
    public static let button: CGFloat = 20
}

/// Renders a vector template icon from `Assets.xcassets/Icons` tinted by the active foreground color.
public struct AppIconView: View {
    public let glyph: AppIconGlyph
    public let size: CGFloat

    public init(_ glyph: AppIconGlyph, size: CGFloat = AppIconSize.button) {
        self.glyph = glyph
        self.size = size
    }

    public var body: some View {
        Image(glyph.rawValue)
            .renderingMode(.template)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(width: size, height: size)
    }
}

/// Unified pill button styles per Section 9:
/// - Height 44pt (or 38pt for immersive toolbar GlassPill with >= 44pt hit target)
/// - Full capsule corners
/// - Pressed: scale 0.96 + darker surface over 0.12s (color-only when Reduce Motion is enabled)
/// - Disabled: muted surface + muted text
public enum YunJuanButtonVariant {
    case primary
    case secondary
    case immersivePrimary
    case glassPill(height: CGFloat = 38)
    case destructive
}

public struct YunJuanPillButtonStyle: ButtonStyle {
    public let variant: YunJuanButtonVariant
    public let horizontalPadding: CGFloat
    public let fillsWidth: Bool

    public init(
        _ variant: YunJuanButtonVariant,
        horizontalPadding: CGFloat = 20,
        fillsWidth: Bool = false
    ) {
        self.variant = variant
        self.horizontalPadding = horizontalPadding
        self.fillsWidth = fillsWidth
    }

    public func makeBody(configuration: Configuration) -> some View {
        YunJuanPillButtonBody(
            configuration: configuration,
            variant: variant,
            horizontalPadding: horizontalPadding,
            fillsWidth: fillsWidth
        )
    }
}

private struct YunJuanPillButtonBody: View {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appGlassTheme) private var glassTheme

    let configuration: ButtonStyle.Configuration
    let variant: YunJuanButtonVariant
    let horizontalPadding: CGFloat
    let fillsWidth: Bool

    private var targetHeight: CGFloat {
        switch variant {
        case .glassPill(let h): return h
        default: return 44
        }
    }

    private var backgroundFill: Color {
        if !isEnabled {
            switch variant {
            case .glassPill:
                return Color.white.opacity(0.08)
            default:
                return AppPalette.disabledButtonFill
            }
        }
        let pressed = configuration.isPressed
        switch variant {
        case .primary:
            return pressed ? AppPalette.solidAccentFillPressed : AppPalette.solidAccentFill
        case .secondary:
            return pressed ? AppPalette.subtleSurface : AppPalette.solidCardBackground
        case .immersivePrimary:
            return pressed ? AppPalette.immersivePrimaryFillPressed : AppPalette.immersivePrimaryFill
        case .glassPill:
            return pressed ? Color.white.opacity(0.28) : Color.white.opacity(0.16)
        case .destructive:
            return pressed ? AppPalette.solidVermilionPressed : AppPalette.solidVermilionBadge
        }
    }

    private var foregroundInk: Color {
        if !isEnabled {
            switch variant {
            case .glassPill:
                return Color.white.opacity(0.45)
            default:
                return AppPalette.disabledButtonText
            }
        }
        switch variant {
        case .primary, .destructive:
            return .white
        case .secondary:
            return AppPalette.inkAccent
        case .immersivePrimary:
            return AppPalette.immersivePrimaryText
        case .glassPill:
            return .white
        }
    }

    private var borderColor: Color {
        switch variant {
        case .secondary:
            return isEnabled ? AppPalette.solidCardBorder : Color.clear
        case .glassPill:
            return Color.white.opacity(isEnabled ? 0.30 : 0.14)
        default:
            return Color.clear
        }
    }

    var body: some View {
        let _ = glassTheme
        configuration.label
            .font(AppTypography.label(size: targetHeight <= 38 ? 13.5 : 15, bold: true, relativeTo: .callout))
            .foregroundColor(foregroundInk)
            .padding(.horizontal, horizontalPadding)
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .frame(minWidth: 44, minHeight: targetHeight)
            .background(Capsule().fill(backgroundFill))
            .overlay(Capsule().stroke(borderColor, lineWidth: 1))
            .frame(minHeight: 44) // Guaranteed >= 44pt touch target even for 38pt GlassPill
            .contentShape(Rectangle())
            .scaleEffect((configuration.isPressed && !reduceMotion && isEnabled) ? 0.96 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

public extension ButtonStyle where Self == YunJuanPillButtonStyle {
    static var yunJuanPrimary: YunJuanPillButtonStyle { YunJuanPillButtonStyle(.primary) }
    static var yunJuanSecondary: YunJuanPillButtonStyle { YunJuanPillButtonStyle(.secondary) }
    static var yunJuanImmersivePrimary: YunJuanPillButtonStyle { YunJuanPillButtonStyle(.immersivePrimary) }
    static var yunJuanDestructive: YunJuanPillButtonStyle { YunJuanPillButtonStyle(.destructive) }

    static func yunJuanGlassPill(height: CGFloat = 38, horizontalPadding: CGFloat = 16, fillsWidth: Bool = false) -> YunJuanPillButtonStyle {
        YunJuanPillButtonStyle(.glassPill(height: height), horizontalPadding: horizontalPadding, fillsWidth: fillsWidth)
    }

    static func yunJuanPrimary(fillsWidth: Bool) -> YunJuanPillButtonStyle {
        YunJuanPillButtonStyle(.primary, fillsWidth: fillsWidth)
    }

    static func yunJuanImmersivePrimary(fillsWidth: Bool) -> YunJuanPillButtonStyle {
        YunJuanPillButtonStyle(.immersivePrimary, fillsWidth: fillsWidth)
    }
}
