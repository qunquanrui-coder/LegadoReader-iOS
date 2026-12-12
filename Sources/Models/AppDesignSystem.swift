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

    public static let canvasBackground = adaptive(0xF8F8FC, 0x101321)
    public static let cardBackground = adaptive(0xFFFFFF, 0x1B2033)
    public static let subtleSurface = adaptive(0xEEEDF7, 0x262D45)
    public static let cardBorder = adaptive(0x343857, 0xD2D4F9).opacity(0.14)
    public static let inkAccent = adaptive(0x5149B7, 0xBEBDFF)
    public static let celadon = adaptive(0x147265, 0x75D8C1)
    public static let gildedAmber = adaptive(0xAA501B, 0xFFC278)
    public static let vermilion = adaptive(0xBF4135, 0xFF9688)
    static let twilight = Color(red: 0.10, green: 0.13, blue: 0.25)
    static let apricot = Color(red: 1, green: 0.76, blue: 0.51)
    static let coral = Color(red: 1, green: 0.55, blue: 0.40)
    static let indigo = Color(red: 0.28, green: 0.27, blue: 0.69)
    static let violet = Color(red: 0.43, green: 0.34, blue: 0.80)

    public static var primaryGradient: LinearGradient {
        LinearGradient(colors: [violet, indigo], startPoint: .topLeading, endPoint: .bottomTrailing)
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

/// One illustration behind the whole shelf header. The text side stays dark
/// even when the landscape is cropped for a compact portrait window.
struct DuskPanorama: View {
    let compact: Bool

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                AppPalette.twilight
                Image(decorative: "DuskPanorama")
                    .resizable()
                    .scaledToFill()
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .trailing)
                    .clipped()
                LinearGradient(stops: [
                    .init(color: AppPalette.twilight.opacity(0.86), location: 0),
                    .init(color: AppPalette.twilight.opacity(compact ? 0.70 : 0.46), location: 0.44),
                    .init(color: AppPalette.twilight.opacity(compact ? 0.32 : 0), location: 0.74)
                ], startPoint: .leading, endPoint: .trailing)
                if compact {
                    LinearGradient(colors: [.clear, AppPalette.twilight.opacity(0.83)],
                                   startPoint: .top, endPoint: .bottom)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct LibraryHeader<Actions: View>: View {
    let title: String
    var onArtwork = false
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "book.pages.fill")
                .font(.title2)
                .foregroundStyle(onArtwork ? AppPalette.apricot : AppPalette.inkAccent)
                .accessibilityHidden(true)
            Text(title)
                .font(.title2.bold())
                .foregroundColor(onArtwork ? .white : .primary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            actions()
                .labelStyle(.iconOnly)
                .font(.system(size: 17, weight: .semibold))
                .buttonStyle(HeaderButtonStyle(onArtwork: onArtwork))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(onArtwork ? Color.clear : AppPalette.canvasBackground)
    }
}

private struct HeaderButtonStyle: ButtonStyle {
    let onArtwork: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundColor(onArtwork ? .white : AppPalette.inkAccent)
            .frame(width: 36, height: 36)
            .background(onArtwork ? AppPalette.twilight.opacity(0.56) : AppPalette.subtleSurface, in: Circle())
            .overlay(Circle().stroke(onArtwork ? Color.white.opacity(0.32) : AppPalette.cardBorder))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.55 : 1)
    }
}

extension View {
    func paperCard(illustrated: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return self
            .background {
                AppPalette.cardBackground
                    .overlay { if illustrated { DuskPanorama(compact: false).opacity(0.12) } }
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
