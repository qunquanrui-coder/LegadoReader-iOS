import SwiftUI
import UIKit

public enum AppPalette {
    private static func adaptive(_ paper: UInt32, _ night: UInt32) -> Color {
        Color(UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? night : paper
            return UIColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }

    public static let canvasBackground = adaptive(0xFAF7EF, 0x111B1B)
    public static let cardBackground = adaptive(0xFFFDF8, 0x1C2929)
    public static let subtleSurface = adaptive(0xEFEFE6, 0x293B39)
    public static let cardBorder = adaptive(0x59523E, 0xC5DFD6).opacity(0.18)
    public static let inkAccent = adaptive(0x145F56, 0x87D8C5)
    public static let celadon = adaptive(0x26735E, 0x9AD9B6)
    public static let gildedAmber = adaptive(0x92541C, 0xF3BA7A)
    public static let vermilion = adaptive(0xB44432, 0xF6937D)
    // White button labels need a deep fill even when links switch to light jade.
    static let pine = Color(red: 0.07, green: 0.37, blue: 0.33)
    static let moss = Color(red: 0.12, green: 0.44, blue: 0.38)

    public static var primaryGradient: LinearGradient {
        LinearGradient(colors: [moss, pine], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    public static var warmGoldGradient: LinearGradient {
        LinearGradient(colors: [gildedAmber, vermilion], startPoint: .top, endPoint: .bottom)
    }
}

public struct AppAmbientBackdrop: View {
    public init() {}
    public var body: some View { AppPalette.canvasBackground.ignoresSafeArea() }
}

/// The artwork takes its size from the content so it never determines a row's width.
struct InkLandscape: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { proxy in
            Image(decorative: "InkLandscape")
                .resizable()
                .scaledToFill()
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .trailing)
                .clipped()
                .opacity(scheme == .dark ? 0.27 : 0.8)
                .mask(LinearGradient(colors: [.clear, .black.opacity(0.25), .black],
                                     startPoint: .leading, endPoint: .trailing))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct LibraryHeader<Actions: View>: View {
    let title: String
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("风读")
                    .font(.system(.caption, design: .serif, weight: .bold))
                    .foregroundStyle(AppPalette.inkAccent)
                Text(title)
                    .font(.system(.title, design: .serif, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            actions()
                .labelStyle(.iconOnly)
                .font(.system(size: 18, weight: .medium))
                .buttonStyle(HeaderButtonStyle())
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background {
            InkLandscape()
                .mask(LinearGradient(colors: [.black, .black, .clear], startPoint: .top, endPoint: .bottom))
        }
        .background(AppPalette.canvasBackground)
    }
}

private struct HeaderButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(AppPalette.inkAccent)
            .frame(width: 44, height: 44)
            .background(AppPalette.cardBackground.opacity(0.92), in: Circle())
            .overlay(Circle().stroke(AppPalette.cardBorder))
            .opacity(configuration.isPressed ? 0.55 : 1)
    }
}

extension View {
    func paperCard(illustrated: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return self
            .background {
                AppPalette.cardBackground
                    .overlay { if illustrated { InkLandscape().opacity(0.38) } }
                    .clipShape(shape)
            }
            .overlay(shape.strokeBorder(AppPalette.cardBorder, lineWidth: 0.8).allowsHitTesting(false))
    }
}

struct LibraryMetric: View {
    let label: String
    let value: String

    var body: some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(.headline, design: .rounded))
                .foregroundStyle(AppPalette.inkAccent)
                .monospacedDigit()
                .minimumScaleFactor(0.65)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}
