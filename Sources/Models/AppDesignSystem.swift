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

    public static var canvasBackground: Color {
        Color(UIColor { traits in
            let theme = Self.activeGlassTheme
            let isDark = traits.userInterfaceStyle == .dark
            switch theme {
            case .xuanPaperGold, .obsidianGold:
                return isDark
                    ? UIColor(red: 0.098, green: 0.098, blue: 0.090, alpha: 1.0) // #191917
                    : UIColor(red: 0.973, green: 0.965, blue: 0.945, alpha: 1.0) // #F8F6F1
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

    public static var solidCardBackground: Color {
        Color(UIColor { traits in
            let theme = Self.activeGlassTheme
            let isDark = traits.userInterfaceStyle == .dark
            switch theme {
            case .xuanPaperGold, .obsidianGold:
                return isDark
                    ? UIColor(red: 0.141, green: 0.141, blue: 0.129, alpha: 1.0) // #242421
                    : UIColor(red: 1.000, green: 0.996, blue: 0.980, alpha: 1.0) // #FFFEFA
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
                    ? UIColor(red: 0.914, green: 0.537, blue: 0.475, alpha: 1.0) // #E98979
                    : UIColor(red: 0.651, green: 0.239, blue: 0.196, alpha: 1.0) // #A63D32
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
                    ? UIColor(red: 0.678, green: 0.251, blue: 0.212, alpha: 1.0) // #AD4036
                    : UIColor(red: 0.651, green: 0.239, blue: 0.196, alpha: 1.0) // #A63D32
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
                    ? UIColor(red: 0.569, green: 0.208, blue: 0.169, alpha: 1.0) // #91352B
                    : UIColor(red: 0.510, green: 0.176, blue: 0.145, alpha: 1.0) // #822D25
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
                    solidAccentFill,
                    solidAccentFillPressed
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    /// High-contrast editorial accent resolved strictly against the active reader paper theme
    /// (independent of system Light/Dark mode) so spoken highlights stay >= 4.5:1 legible.
    public static func readerAccent(isDarkTheme: Bool) -> Color {
        isDarkTheme
            ? Color(red: 0.914, green: 0.537, blue: 0.475) // #E98979
            : Color(red: 0.651, green: 0.239, blue: 0.196) // #A63D32
    }

    public static func readerSolidAccentFill(isDarkTheme: Bool) -> Color {
        isDarkTheme
            ? Color(red: 0.678, green: 0.251, blue: 0.212) // #AD4036
            : Color(red: 0.651, green: 0.239, blue: 0.196) // #A63D32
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
                                    ? Color(red: 0.141, green: 0.141, blue: 0.129).opacity(0.68)
                                    : Color(red: 1.000, green: 0.996, blue: 0.980).opacity(0.72)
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
                                ? Color(red: 0.141, green: 0.141, blue: 0.129).opacity(0.84)
                                : Color(red: 1.000, green: 0.996, blue: 0.980).opacity(0.82)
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

public extension View {
    /// Applies native Apple Liquid Glass on iOS 26+ and luminous `.ultraThinMaterial` frosted glass on iOS 16–25.
    func appleFloatingGlass<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        modifier(AppleFloatingGlassModifier(shape: shape, interactive: interactive))
    }

    /// Apple Books floating Liquid Glass HUD surface for Reader top/bottom bars and TTS dock.
    func appleOpaqueReaderHUD(cornerRadius: CGFloat = 24) -> some View {
        modifier(AppleOpaqueReaderHUDModifier(cornerRadius: cornerRadius))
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

extension View {
    func paperPanel(radius: CGFloat = 18) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(AppPalette.solidCardBackground, in: shape)
            .overlay(shape.strokeBorder(AppPalette.solidCardBorder, lineWidth: 1).allowsHitTesting(false))
    }
}
