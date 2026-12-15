import SwiftUI
import UIKit

/// Oriental Xuan-Paper & Gilded-Bronze Design System (东方宣纸鎏金视觉系统)
/// Adapts seamlessly between warm ivory Xuan-paper Light Mode and obsidian-ink gilded Dark Mode.
public enum AppPalette {
    /// Warm Xuan-paper canvas in Light Mode (#F8F4EC), deep obsidian-ink in Dark Mode (#141519).
    public static let canvasBackground = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.078, green: 0.082, blue: 0.098, alpha: 1.0)
            : UIColor(red: 0.973, green: 0.957, blue: 0.925, alpha: 1.0)
    })

    /// Elevated warm alabaster card surface in Light Mode (#FDFBF7), breathable obsidian-ink glass in Dark Mode.
    public static let cardBackground = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.112, green: 0.106, blue: 0.102, alpha: 0.84)
            : UIColor(red: 0.992, green: 0.984, blue: 0.969, alpha: 0.92)
    })

    /// Frosted warm-paper HUD surface for floating docks and headers.
    public static let hudSurface = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.115, green: 0.120, blue: 0.142, alpha: 0.92)
            : UIColor(red: 0.986, green: 0.974, blue: 0.949, alpha: 0.93)
    })

    /// Subtle warm parchment surface for chips, inputs, and secondary pills.
    public static let subtleSurface = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.168, green: 0.174, blue: 0.202, alpha: 1.0)
            : UIColor(red: 0.946, green: 0.924, blue: 0.880, alpha: 1.0)
    })

    /// Hairline gilded bronze border for editorial cards and pills.
    public static let cardBorder = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.84, green: 0.72, blue: 0.48, alpha: 0.18)
            : UIColor(red: 0.68, green: 0.56, blue: 0.36, alpha: 0.24)
    })

    /// Primary gilded bronze accent (鎏金古铜 #94692A in Light >= 4.5:1 AA, #D4AD6A in Dark).
    public static let inkAccent = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.831, green: 0.678, blue: 0.416, alpha: 1.0)
            : UIColor(red: 0.580, green: 0.412, blue: 0.165, alpha: 1.0)
    })

    /// Deeper antique bronze companion for gradients & high-contrast labels.
    public static let plumAccent = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.722, green: 0.557, blue: 0.290, alpha: 1.0)
            : UIColor(red: 0.490, green: 0.335, blue: 0.125, alpha: 1.0)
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

    /// Primary CTA gradient (warm gilded bronze tuned for >= 4.5:1 white text contrast).
    public static var primaryGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color(red: 0.620, green: 0.445, blue: 0.185),
                Color(red: 0.490, green: 0.335, blue: 0.125)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    /// Warm seal accent gradient (gilded gold to cinnabar vermilion).
    public static var warmGoldGradient: LinearGradient {
        LinearGradient(
            colors: [gildedAmber, vermilion],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    /// High-contrast gilded accent resolved strictly against the active reader paper theme
    /// (independent of system Light/Dark mode) so spoken highlights stay >= 5.0:1 legible.
    public static func readerAccent(isDarkTheme: Bool) -> Color {
        isDarkTheme
            ? Color(red: 0.875, green: 0.737, blue: 0.486)
            : Color(red: 0.510, green: 0.345, blue: 0.115)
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

/// Studio-rendered HD gilded-bronze silk button surface (backed by Nano Banana `ButtonGildedSurface` asset)
/// with top specular bevel, engraved gold rim hairline, and contrast-safe warm lacquer glaze.
public struct OrientalGildedButtonSurface: View {
    @Environment(\.colorScheme) private var colorScheme
    public let cornerRadius: CGFloat
    public let isCapsule: Bool

    public init(cornerRadius: CGFloat = 12, isCapsule: Bool = false) {
        self.cornerRadius = cornerRadius
        self.isCapsule = isCapsule
    }

    public var body: some View {
        let isDark = colorScheme == .dark
        let baseLayer = Color.clear
            .overlay {
                if let uiImage = UIImage(named: "ButtonGildedSurface") {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                } else {
                    AppPalette.primaryGradient
                }
            }
            .overlay {
                // Contrast glaze ensures pure white label text remains crisp WCAG AA across all widths
                LinearGradient(
                    colors: isDark
                        ? [Color(red: 0.44, green: 0.29, blue: 0.11).opacity(0.32), Color(red: 0.28, green: 0.17, blue: 0.06).opacity(0.42)]
                        : [Color(red: 0.45, green: 0.30, blue: 0.11).opacity(0.22), Color(red: 0.32, green: 0.20, blue: 0.07).opacity(0.30)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
            .overlay(alignment: .top) {
                LinearGradient(
                    colors: [Color.white.opacity(isDark ? 0.24 : 0.32), Color.clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 14)
            }
            .clipped()

        if isCapsule {
            baseLayer
                .clipShape(Capsule())
                .overlay(
                    Capsule()
                        .stroke(
                            LinearGradient(
                                colors: [Color(red: 0.96, green: 0.86, blue: 0.62).opacity(0.68), Color(red: 0.62, green: 0.44, blue: 0.18).opacity(0.55)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.9
                        )
                )
                .shadow(color: Color(red: 0.36, green: 0.23, blue: 0.08).opacity(isDark ? 0.45 : 0.24), radius: 5, x: 0, y: 2.5)
        } else {
            baseLayer
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .stroke(
                            LinearGradient(
                                colors: [Color(red: 0.96, green: 0.86, blue: 0.62).opacity(0.68), Color(red: 0.62, green: 0.44, blue: 0.18).opacity(0.55)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.9
                        )
                )
                .shadow(color: Color(red: 0.36, green: 0.23, blue: 0.08).opacity(isDark ? 0.45 : 0.24), radius: 5, x: 0, y: 2.5)
        }
    }
}

/// Tactile HD Xuan-paper / obsidian-silk secondary button surface (backed by Nano Banana `ButtonPaperSurface` in Light Mode).
public struct OrientalPaperButtonSurface: View {
    @Environment(\.colorScheme) private var colorScheme
    public let cornerRadius: CGFloat
    public let isCapsule: Bool

    public init(cornerRadius: CGFloat = 12, isCapsule: Bool = false) {
        self.cornerRadius = cornerRadius
        self.isCapsule = isCapsule
    }

    public var body: some View {
        let isDark = colorScheme == .dark
        let baseLayer = Color.clear
            .overlay {
                if !isDark, let uiImage = UIImage(named: "ButtonPaperSurface") {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                } else {
                    LinearGradient(
                        colors: isDark
                            ? [Color(red: 0.165, green: 0.145, blue: 0.122), Color(red: 0.122, green: 0.106, blue: 0.088)]
                            : [Color(red: 0.985, green: 0.968, blue: 0.930), Color(red: 0.945, green: 0.916, blue: 0.855)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
            }
            .overlay(alignment: .top) {
                LinearGradient(
                    colors: [Color.white.opacity(isDark ? 0.09 : 0.55), Color.clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 10)
            }
            .clipped()

        if isCapsule {
            baseLayer
                .clipShape(Capsule())
                .overlay(
                    Capsule()
                        .stroke(
                            isDark
                                ? Color(red: 0.84, green: 0.70, blue: 0.44).opacity(0.32)
                                : Color(red: 0.68, green: 0.54, blue: 0.30).opacity(0.38),
                            lineWidth: 0.85
                        )
                )
                .shadow(color: Color.black.opacity(isDark ? 0.28 : 0.07), radius: 3, x: 0, y: 1.5)
        } else {
            baseLayer
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .stroke(
                            isDark
                                ? Color(red: 0.84, green: 0.70, blue: 0.44).opacity(0.32)
                                : Color(red: 0.68, green: 0.54, blue: 0.30).opacity(0.38),
                            lineWidth: 0.85
                        )
                )
                .shadow(color: Color.black.opacity(isDark ? 0.28 : 0.07), radius: 3, x: 0, y: 1.5)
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
    public let isActive: Bool
    public var barCount: Int = 21
    @State private var phase: Bool = false

    public init(isActive: Bool, barCount: Int = 21) {
        self.isActive = isActive
        self.barCount = max(9, min(29, barCount))
    }

    public var body: some View {
        let mid = Double(barCount - 1) / 2.0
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
                    .frame(width: 2.0, height: isActive ? (phase ? hA : hB) : restH)
                    .opacity(0.55 + 0.45 * envelope)
                    .animation(
                        isActive
                            ? .easeInOut(duration: 0.36 + Double(idx % 5) * 0.08).repeatForever(autoreverses: true)
                            : .easeOut(duration: 0.25),
                        value: phase
                    )
            }
        }
        .frame(height: 24)
        .clipped()
        .onAppear {
            if isActive {
                phase = false
                DispatchQueue.main.async { phase = true }
            }
        }
        .onChange(of: isActive) { active in
            phase = active
        }
        .onChange(of: barCount) { _ in
            if isActive {
                phase = false
                DispatchQueue.main.async { phase = true }
            }
        }
    }
}

/// Animated multi-bar audio waveform displayed on active Theatre TTS docks.
public struct SpeechWaveformView: View {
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
                    .frame(width: 2.5, height: isActive ? (phase ? high : low) : 4.0)
                    .animation(
                        isActive
                            ? .easeInOut(duration: 0.42 + Double(index % 3) * 0.11).repeatForever(autoreverses: true)
                            : .easeOut(duration: 0.2),
                        value: phase
                    )
            }
        }
        .frame(height: 15)
        .onAppear {
            if isActive { phase = true }
        }
        .onChange(of: isActive) { active in
            phase = active
        }
    }
}

/// Adaptive Xuan-paper, misty ink-wash mountain, celadon bamboo, and gilded silk-line backdrop.
/// Supports both compact (iPhone / Duo outer cover screen) and wide (unfolded Duo inner screen) layouts,
/// and automatically renders custom image assets if added to Assets.xcassets (`ShelfPaperBackdropCompact` /
/// `ShelfPaperBackdropWide`) while providing a crisp procedural vector fallback out of the box.
public struct AppAmbientBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme

    public init() {}

    public var body: some View {
        GeometryReader { geo in
            let isWide = geo.size.width > geo.size.height
            let assetName = backdropAssetName(isWide: isWide, isDark: colorScheme == .dark)
            let loadedImage = UIImage(named: assetName)

            ZStack {
                AppPalette.canvasBackground

                if let image = loadedImage {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height, alignment: .topTrailing)
                        .clipped()
                        .opacity(colorScheme == .dark ? 0.90 : 0.94)

                    if colorScheme == .dark {
                        // Gentle obsidian ink veil keeps dark-mode typography high-contrast while letting gold silk & jade bamboo shine.
                        AppPalette.canvasBackground.opacity(0.14)
                    }
                } else {
                    ProceduralXuanPaperBackdrop(
                        size: geo.size,
                        isWide: isWide,
                        isDark: colorScheme == .dark
                    )
                }

                // Subtle soft radial daylight veil over center so book covers & cards remain high-contrast.
                RadialGradient(
                    colors: [
                        AppPalette.canvasBackground.opacity(
                            loadedImage != nil
                                ? (colorScheme == .dark ? 0.24 : 0.18)
                                : (colorScheme == .dark ? 0.25 : 0.34)
                        ),
                        Color.clear
                    ],
                    center: UnitPoint(x: 0.42, y: 0.52),
                    startRadius: 20,
                    endRadius: max(geo.size.width, geo.size.height) * 0.62
                )
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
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
