import SwiftUI
import UIKit
import CoreImage

// MARK: - Custom iOS 16-Safe Shapes

/// Top-only rounded rectangle (iOS 16.0 safe, zero availability caveats).
public struct TopRoundedShape: Shape {
    public let radius: CGFloat

    public init(radius: CGFloat = 28) {
        self.radius = radius
    }

    public func path(in rect: CGRect) -> Path {
        let bezier = UIBezierPath(
            roundedRect: rect,
            byRoundingCorners: [.topLeft, .topRight],
            cornerRadii: CGSize(width: radius, height: radius)
        )
        return Path(bezier.cgPath)
    }
}

/// Asymmetric book cover silhouette: tighter spine corners on the leading edge (5pt),
/// softer fore-edge corners on the trailing edge (9pt).
public struct AsymmetricBookCornerShape: Shape {
    public let leadingRadius: CGFloat
    public let trailingRadius: CGFloat

    public init(leadingRadius: CGFloat = 5, trailingRadius: CGFloat = 9) {
        self.leadingRadius = leadingRadius
        self.trailingRadius = trailingRadius
    }

    public func path(in rect: CGRect) -> Path {
        let lr = min(leadingRadius, min(rect.width, rect.height) / 2)
        let tr = min(trailingRadius, min(rect.width, rect.height) / 2)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + lr, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - tr, y: rect.minY))
        path.addArc(
            center: CGPoint(x: rect.maxX - tr, y: rect.minY + tr),
            radius: tr,
            startAngle: .degrees(-90),
            endAngle: .degrees(0),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - tr))
        path.addArc(
            center: CGPoint(x: rect.maxX - tr, y: rect.maxY - tr),
            radius: tr,
            startAngle: .degrees(0),
            endAngle: .degrees(90),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: rect.minX + lr, y: rect.maxY))
        path.addArc(
            center: CGPoint(x: rect.minX + lr, y: rect.maxY - lr),
            radius: lr,
            startAngle: .degrees(90),
            endAngle: .degrees(180),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + lr))
        path.addArc(
            center: CGPoint(x: rect.minX + lr, y: rect.minY + lr),
            radius: lr,
            startAngle: .degrees(180),
            endAngle: .degrees(270),
            clockwise: false
        )
        path.closeSubpath()
        return path
    }
}

// MARK: - Downsampled & Pre-Blurred Cover Cache (Zero Per-Frame Scroll Recomputation)

public final class ImmersiveCoverImageCache: @unchecked Sendable {
    public static let shared = ImmersiveCoverImageCache()

    private let originalCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 120
        cache.totalCostLimit = 40 * 1024 * 1024
        return cache
    }()

    private let blurredCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 40
        cache.totalCostLimit = 12 * 1024 * 1024
        return cache
    }()

    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let inflightLock = NSLock()
    private var inflightOriginal: [String: Task<UIImage?, Never>] = [:]
    private var inflightBlurred: [String: Task<UIImage?, Never>] = [:]

    private init() {}

    public func cachedOriginal(for urlString: String) -> UIImage? {
        originalCache.object(forKey: urlString as NSString)
    }

    public func cachedBlurred(for urlString: String) -> UIImage? {
        blurredCache.object(forKey: urlString as NSString)
    }

    public func loadOriginal(from urlString: String) async -> UIImage? {
        if let hit = cachedOriginal(for: urlString) {
            return hit
        }
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }

        let task: Task<UIImage?, Never> = {
            inflightLock.lock()
            defer { inflightLock.unlock() }
            if let existing = inflightOriginal[urlString] {
                return existing
            }
            let created = Task.detached(priority: .utility) { [weak self] () -> UIImage? in
                defer {
                    self?.inflightLock.lock()
                    self?.inflightOriginal.removeValue(forKey: urlString)
                    self?.inflightLock.unlock()
                }
                var request = URLRequest(url: url)
                request.timeoutInterval = 12
                guard let (data, response) = try? await NetworkManager.shared.performDataRequest(
                    request,
                    maxBytes: 5 * 1024 * 1024
                ) else {
                    return nil
                }
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    return nil
                }
                guard let image = UIImage(data: data) else { return nil }
                let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
                self?.originalCache.setObject(image, forKey: urlString as NSString, cost: max(1, cost))
                return image
            }
            inflightOriginal[urlString] = created
            return created
        }()

        return await task.value
    }

    /// Loads cover image, downsamples off-main-thread, applies saturation 1.5 + Gaussian blur (~46pt visual radius),
    /// and caches the result so scrolling never recomputes blur per frame.
    public func loadBlurredHeader(from urlString: String) async -> UIImage? {
        if let hit = cachedBlurred(for: urlString) {
            return hit
        }

        let task: Task<UIImage?, Never> = {
            inflightLock.lock()
            defer { inflightLock.unlock() }
            if let existing = inflightBlurred[urlString] {
                return existing
            }
            let created = Task.detached(priority: .utility) { [weak self] () -> UIImage? in
                defer {
                    self?.inflightLock.lock()
                    self?.inflightBlurred.removeValue(forKey: urlString)
                    self?.inflightLock.unlock()
                }
                guard let self, let source = await self.loadOriginal(from: urlString) else {
                    return nil
                }
                guard let processed = self.makeBlurredHeaderImage(from: source) else {
                    return nil
                }
                let cost = Int(processed.size.width * processed.size.height * 4)
                self.blurredCache.setObject(processed, forKey: urlString as NSString, cost: max(1, cost))
                return processed
            }
            inflightBlurred[urlString] = created
            return created
        }()

        return await task.value
    }

    private func makeBlurredHeaderImage(from image: UIImage) -> UIImage? {
        // Downsample first to ~180px on the longest side so CoreImage blur is instant and memory-light
        let maxDim: CGFloat = 180
        let srcSize = image.size
        guard srcSize.width > 1, srcSize.height > 1 else { return nil }
        let ratio = min(1.0, maxDim / max(srcSize.width, srcSize.height))
        let targetSize = CGSize(
            width: max(24, floor(srcSize.width * ratio)),
            height: max(24, floor(srcSize.height * ratio))
        )

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let downsampled = UIGraphicsImageRenderer(size: targetSize, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }

        guard let ciInput = CIImage(image: downsampled) else { return downsampled }
        let extent = ciInput.extent

        var current = ciInput
        if let satFilter = CIFilter(name: "CIColorControls") {
            satFilter.setValue(current, forKey: kCIInputImageKey)
            satFilter.setValue(1.8, forKey: kCIInputSaturationKey)
            if let out = satFilter.outputImage {
                current = out
            }
        }

        if let blurFilter = CIFilter(name: "CIGaussianBlur") {
            blurFilter.setValue(current.clampedToExtent(), forKey: kCIInputImageKey)
            // Radius 9 on a 180px downsampled image yields ~45pt softness without washing out on Duo wide
            blurFilter.setValue(9.0, forKey: kCIInputRadiusKey)
            if let out = blurFilter.outputImage {
                current = out.cropped(to: extent)
            }
        }

        guard let cgImage = ciContext.createCGImage(current, from: extent) else {
            return downsampled
        }
        return UIImage(cgImage: cgImage, scale: 1.0, orientation: .up)
    }
}

// MARK: - Section 3.1: ImmersiveHeader

public struct ImmersiveHeader<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public let coverUrl: String?
    public let fallbackSeed: String
    public let solidDarkOnly: Bool
    public let minHeight: CGFloat
    private let content: Content

    @State private var blurredBackdrop: UIImage?
    @State private var displayedBackdropID: String = ""

    public init(
        coverUrl: String? = nil,
        fallbackSeed: String = "云卷",
        solidDarkOnly: Bool = false,
        minHeight: CGFloat = 356,
        @ViewBuilder content: () -> Content
    ) {
        self.coverUrl = coverUrl
        self.fallbackSeed = fallbackSeed
        self.solidDarkOnly = solidDarkOnly
        self.minHeight = minHeight
        self.content = content()
        if !solidDarkOnly, let url = coverUrl, !url.isEmpty,
           let cached = ImmersiveCoverImageCache.shared.cachedBlurred(for: url) {
            _blurredBackdrop = State(initialValue: cached)
            _displayedBackdropID = State(initialValue: url)
        } else {
            _blurredBackdrop = State(initialValue: nil)
            _displayedBackdropID = State(initialValue: "fallback|\(fallbackSeed)")
        }
    }

    private var backdropKey: String {
        if solidDarkOnly { return "__solid_dark__" }
        return "\(coverUrl ?? "")|\(fallbackSeed)"
    }

    private static func stableHash(_ text: String) -> UInt64 {
        var hash: UInt64 = 14695981039346656037
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        return hash
    }

    private var fallbackGradientColors: [Color] {
        if solidDarkOnly {
            return [
                Color(red: 0.114, green: 0.122, blue: 0.145),
                Color(red: 0.082, green: 0.086, blue: 0.102),
                Color(red: 0.067, green: 0.071, blue: 0.082)
            ]
        }
        let palettes: [[Color]] = [
            // Deep Ink Slate Blue
            [Color(red: 0.13, green: 0.22, blue: 0.30), Color(red: 0.08, green: 0.13, blue: 0.19), Color(red: 0.10, green: 0.17, blue: 0.24)],
            // Warm Bronze Ink
            [Color(red: 0.26, green: 0.19, blue: 0.13), Color(red: 0.14, green: 0.10, blue: 0.08), Color(red: 0.20, green: 0.15, blue: 0.10)],
            // Pine Celadon Night
            [Color(red: 0.11, green: 0.24, blue: 0.21), Color(red: 0.07, green: 0.14, blue: 0.13), Color(red: 0.09, green: 0.19, blue: 0.17)],
            // Cinnabar Dusk
            [Color(red: 0.29, green: 0.14, blue: 0.14), Color(red: 0.15, green: 0.08, blue: 0.09), Color(red: 0.22, green: 0.11, blue: 0.12)],
            // Twilight Indigo
            [Color(red: 0.18, green: 0.16, blue: 0.29), Color(red: 0.10, green: 0.09, blue: 0.17), Color(red: 0.14, green: 0.13, blue: 0.22)],
            // Deep Jade Mist
            [Color(red: 0.12, green: 0.21, blue: 0.25), Color(red: 0.07, green: 0.12, blue: 0.15), Color(red: 0.10, green: 0.17, blue: 0.20)]
        ]
        let idx = Int(Self.stableHash(fallbackSeed) % UInt64(palettes.count))
        return palettes[idx]
    }

    public var body: some View {
        content
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
            .background {
                // Background receives resolved (width, max(contentHeight, minHeight)) — never collapses in ScrollView
                GeometryReader { geo in
                    ZStack {
                        LinearGradient(
                            colors: fallbackGradientColors,
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        .id("grad|\(fallbackSeed)|\(solidDarkOnly)")
                        .transition(.opacity)

                        if !solidDarkOnly, let image = blurredBackdrop {
                            Image(uiImage: image)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: geo.size.width * 1.18, height: geo.size.height * 1.18)
                                .position(x: geo.size.width / 2, y: geo.size.height / 2)
                                .id(displayedBackdropID)
                                .transition(.opacity)
                        }

                        // Directional dark readability scrim: 0.65 on leading text side -> 0.35 on trailing side
                        LinearGradient(
                            colors: [
                                Color.black.opacity(0.65),
                                Color.black.opacity(0.50),
                                Color.black.opacity(0.35)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        // Subtle top-to-bottom anchor so centered/bottom white labels stay legible on bright covers
                        LinearGradient(
                            colors: [
                                Color.black.opacity(0.22),
                                Color.black.opacity(0.08),
                                Color.black.opacity(0.28)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: displayedBackdropID)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: backdropKey)
                }
            }
            .task(id: backdropKey) {
            let fallbackID = "fallback|\(fallbackSeed)"
            guard !solidDarkOnly, let url = coverUrl, !url.isEmpty else {
                let apply = {
                    blurredBackdrop = nil
                    displayedBackdropID = fallbackID
                }
                if reduceMotion { apply() } else { withAnimation(.easeInOut(duration: 0.3), apply) }
                return
            }
            if let cached = ImmersiveCoverImageCache.shared.cachedBlurred(for: url) {
                let apply = {
                    blurredBackdrop = cached
                    displayedBackdropID = url
                }
                if reduceMotion { apply() } else { withAnimation(.easeInOut(duration: 0.3), apply) }
                return
            }
            let image = await ImmersiveCoverImageCache.shared.loadBlurredHeader(from: url)
            guard !Task.isCancelled else { return }
            let apply = {
                blurredBackdrop = image
                displayedBackdropID = image != nil ? url : fallbackID
            }
            if reduceMotion { apply() } else { withAnimation(.easeInOut(duration: 0.3), apply) }
        }
    }
}

// MARK: - Section 3.2: PaperSheet

public struct PaperSheet<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appGlassTheme) private var glassTheme

    public let cornerRadius: CGFloat
    public let overlap: CGFloat
    private let content: Content

    public init(
        cornerRadius: CGFloat = 28,
        overlap: CGFloat = 20,
        @ViewBuilder content: () -> Content
    ) {
        self.cornerRadius = cornerRadius
        self.overlap = overlap
        self.content = content()
    }

    public var body: some View {
        let _ = glassTheme
        let shape = TopRoundedShape(radius: cornerRadius)
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack(alignment: .top) {
                    // Upward soft shadow cap only (prevents shadow line bleeding under short content)
                    shape
                        .fill(AppPalette.canvasBackground)
                        .frame(height: cornerRadius * 2 + 24)
                        .shadow(
                            color: Color.black.opacity(colorScheme == .dark ? 0.38 : 0.14),
                            radius: 14,
                            x: 0,
                            y: -4
                        )
                    shape
                        .fill(AppPalette.canvasBackground)
                }
            }
            .padding(.top, -overlap)
    }
}

// MARK: - Section 3.3: GlassPill (For ImmersiveHeader Actions Only)

public struct GlassPillButton: View {
    public let title: String?
    public let glyph: AppIconGlyph?
    public let systemImage: String?
    public let height: CGFloat
    public let fillsWidth: Bool
    public let accessibilityLabelText: String
    public let action: () -> Void

    public init(
        title: String? = nil,
        glyph: AppIconGlyph? = nil,
        systemImage: String? = nil,
        height: CGFloat = 38,
        fillsWidth: Bool = false,
        accessibilityLabel: String? = nil,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.glyph = glyph
        self.systemImage = systemImage
        self.height = height
        self.fillsWidth = fillsWidth
        self.accessibilityLabelText = accessibilityLabel ?? title ?? ""
        self.action = action
    }

    public var body: some View {
        let isIconOnly = (title == nil || title?.isEmpty == true)
        Button(action: action) {
            HStack(spacing: 6) {
                if let glyph {
                    AppIconView(glyph, size: isIconOnly ? AppIconSize.toolbar : AppIconSize.button)
                } else if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: isIconOnly ? 16 : 14, weight: .semibold))
                }
                if let title, !title.isEmpty {
                    Text(title)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
        }
        .buttonStyle(
            .yunJuanGlassPill(
                height: height,
                horizontalPadding: isIconOnly ? 0 : 16,
                fillsWidth: fillsWidth
            )
        )
        .accessibilityLabel(accessibilityLabelText)
    }
}

// MARK: - Section 3.4: Cover3D (Leading 5pt / Trailing 9pt Corners + Cached Image + Soft 3D Shadow)

public enum Cover3DElevation {
    case hero    // y: 14, blur: 20 (for Hero / Podium / Detail covers)
    case card    // y: 7,  blur: 12 (for Bookshelf Grid covers)
    case compact // y: 3,  blur: 6  (for List thumbnails & Mini TTS bar)

    var radius: CGFloat {
        switch self {
        case .hero: return 20
        case .card: return 10
        case .compact: return 5
        }
    }

    var yOffset: CGFloat {
        switch self {
        case .hero: return 14
        case .card: return 6
        case .compact: return 3
        }
    }

    var opacity: Double {
        switch self {
        case .hero: return 0.36
        case .card: return 0.20
        case .compact: return 0.16
        }
    }
}

public struct Cover3D: View {
    @Environment(\.colorScheme) private var colorScheme
    public let title: String
    public let author: String
    public let coverUrl: String?
    public let width: CGFloat?
    public let height: CGFloat?
    public let elevation: Cover3DElevation

    @State private var loadedImage: UIImage?
    @State private var loadedKey: String?

    public init(
        title: String,
        author: String,
        coverUrl: String?,
        width: CGFloat? = nil,
        height: CGFloat? = nil,
        elevation: Cover3DElevation = .card
    ) {
        self.title = title
        self.author = author
        self.coverUrl = coverUrl
        self.width = width
        self.height = height
        self.elevation = elevation
    }

    private static func stableHash(_ text: String) -> UInt64 {
        var hash: UInt64 = 14695981039346656037
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        return hash
    }

    private var fallbackPalette: [Color] {
        let palettes: [[Color]] = [
            [Color(red: 0.16, green: 0.24, blue: 0.37), Color(red: 0.09, green: 0.13, blue: 0.22)],
            [Color(red: 0.49, green: 0.18, blue: 0.20), Color(red: 0.27, green: 0.09, blue: 0.11)],
            [Color(red: 0.16, green: 0.33, blue: 0.28), Color(red: 0.09, green: 0.19, blue: 0.16)],
            [Color(red: 0.39, green: 0.27, blue: 0.19), Color(red: 0.21, green: 0.14, blue: 0.10)],
            [Color(red: 0.28, green: 0.21, blue: 0.41), Color(red: 0.15, green: 0.11, blue: 0.25)],
            [Color(red: 0.20, green: 0.30, blue: 0.35), Color(red: 0.11, green: 0.17, blue: 0.21)]
        ]
        let idx = Int(Self.stableHash(title) % UInt64(palettes.count))
        return palettes[idx]
    }

    private var displayedImage: UIImage? {
        guard let url = coverUrl, !url.isEmpty else { return nil }
        if loadedKey == url, let img = loadedImage {
            return img
        }
        return ImmersiveCoverImageCache.shared.cachedOriginal(for: url)
    }

    public var body: some View {
        let shape = AsymmetricBookCornerShape(leadingRadius: 5, trailingRadius: 9)
        Color.clear
            .frame(width: width, height: height)
            .aspectRatio(width == nil ? 0.715 : nil, contentMode: .fit)
            .overlay {
                ZStack {
                    // Isolate scaledToFill image inside Color.clear so non-0.715 covers never expand ZStack bounds
                    Color.clear
                        .overlay {
                            if let uiImage = displayedImage {
                                Image(uiImage: uiImage)
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                            } else {
                                fallbackBookCover
                            }
                        }
                        .clipped()

                    // Subtle physical book spine groove along leading edge
                    HStack(spacing: 0) {
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.24),
                                Color.black.opacity(0.22),
                                Color.white.opacity(0.10),
                                Color.clear
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: 9)
                        Spacer()
                    }
                    .allowsHitTesting(false)
                }
                .clipShape(shape)
                .overlay(
                    shape.stroke(
                        colorScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.08),
                        lineWidth: 0.6
                    )
                )
            }
            .shadow(
                color: Color.black.opacity(elevation.opacity),
                radius: elevation.radius,
                x: 0,
                y: elevation.yOffset
            )
            .task(id: coverUrl ?? "") {
                guard let url = coverUrl, !url.isEmpty else {
                    loadedImage = nil
                    loadedKey = nil
                    return
                }
                if let cached = ImmersiveCoverImageCache.shared.cachedOriginal(for: url) {
                    loadedImage = cached
                    loadedKey = url
                    return
                }
                let fetched = await ImmersiveCoverImageCache.shared.loadOriginal(from: url)
                guard !Task.isCancelled else { return }
                loadedImage = fetched
                loadedKey = fetched != nil ? url : nil
            }
    }

    private var fallbackBookCover: some View {
        GeometryReader { geo in
            let compact = geo.size.width < 70
            ZStack {
                LinearGradient(
                    colors: fallbackPalette,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                // Vector artwork scales with the shelf cell and never replaces a real cover.
                PaperLandscape(seed: Self.stableHash(title))
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)

                VStack(alignment: .leading, spacing: compact ? 3 : 6) {
                    Text(title)
                        .font(AppTypography.displayTitle(size: compact ? 11 : (geo.size.width >= 130 ? 20 : 14), relativeTo: .headline))
                        .foregroundColor(Color(red: 0.97, green: 0.93, blue: 0.84))
                        .lineLimit(compact ? 2 : 3)
                        .minimumScaleFactor(0.75)

                    if !compact && !author.isEmpty {
                        Spacer(minLength: 0)
                        Text(author)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(Color(red: 0.94, green: 0.88, blue: 0.76).opacity(0.76))
                            .lineLimit(1)
                    }
                }
                .padding(compact ? 8 : 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }
}

private struct PaperLandscape: View {
    let seed: UInt64

    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            let phase = Double(seed % 97) * 0.065
            let diameter = w * 0.16
            let sunX = w * (0.21 + CGFloat(seed % 5) * 0.12)
            let sun = CGRect(x: sunX, y: h * 0.48, width: diameter, height: diameter)
            context.fill(Path(ellipseIn: sun), with: .color(Color(red: 0.99, green: 0.81, blue: 0.57).opacity(0.88)))
            for layer in 0..<3 {
                var ridge = Path()
                ridge.move(to: CGPoint(x: 0, y: h))
                for step in 0...32 {
                    let t = Double(step) / 32.0
                    let angle = phase + Double(layer) * 1.9
                    let wave = 0.067 * sin(7 * t + angle) + 0.023 * cos(19 * t - angle)
                    let y = 0.62 + Double(layer) * 0.095 + wave
                    ridge.addLine(to: CGPoint(x: w * CGFloat(t), y: h * CGFloat(y)))
                }
                ridge.addLine(to: CGPoint(x: w, y: h))
                ridge.closeSubpath()
                let ink = layer == 0 ? Color.white.opacity(0.16) : Color.black.opacity(0.24)
                context.fill(ridge, with: .color(ink))
            }
        }
    }
}

/// Scheme C Editorial Luxury Canvas Backdrop:
/// Luminous pearl ivory (#FAF8F4) in Light Mode / deep velvet obsidian (#0C0B0E) in Dark Mode
/// bathed in soft, seamless top burgundy-rose & champagne-gold radial glows.
/// Because the top surface stays naturally light in Light Mode and dark in Dark Mode,
/// iPhone Duo's right-edge native clock & battery ring blend organically with ZERO patches.
public struct EditorialAmbientBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appGlassTheme) private var glassTheme

    public init() {}

    public var body: some View {
        let _ = glassTheme
        let isDark = colorScheme == .dark
        ZStack {
            AppPalette.canvasBackground
            GeometryReader { geo in
                let w = max(geo.size.width, 320)
                let h = max(geo.size.height, 480)
                ZStack {
                    RadialGradient(
                        colors: [
                            Color(red: 0.608, green: 0.137, blue: 0.208).opacity(isDark ? 0.24 : 0.11),
                            Color.clear
                        ],
                        center: UnitPoint(x: 0.18, y: 0.08),
                        startRadius: 10,
                        endRadius: max(w * 0.62, 340)
                    )
                    RadialGradient(
                        colors: [
                            Color(red: 0.792, green: 0.541, blue: 0.016).opacity(isDark ? 0.11 : 0.085),
                            Color.clear
                        ],
                        center: UnitPoint(x: 0.78, y: 0.10),
                        startRadius: 10,
                        endRadius: max(w * 0.52, 280)
                    )
                }
                .frame(width: w, height: h)
            }
            .allowsHitTesting(false)
        }
        .ignoresSafeArea()
    }
}

/// Adaptive iOS 26/27 Liquid Glass pill button designed for the luminous Scheme C canvas
/// (uses native `.glassEffect(.regular.interactive(), in: Capsule())` on iOS 26+,
/// falling back to translucent pearl/velvet frosted Material on iOS 16–25).
public struct EditorialGlassPillButton: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appGlassTheme) private var glassTheme
    @Environment(\.isEnabled) private var isEnabled
    public let title: String?
    public let glyph: AppIconGlyph?
    public let systemImage: String?
    public let height: CGFloat
    public let isSelected: Bool
    public let accessibilityLabelText: String
    public let action: () -> Void

    public init(
        title: String? = nil,
        glyph: AppIconGlyph? = nil,
        systemImage: String? = nil,
        height: CGFloat = 38,
        isSelected: Bool = false,
        accessibilityLabel: String? = nil,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.glyph = glyph
        self.systemImage = systemImage
        self.height = height
        self.isSelected = isSelected
        self.accessibilityLabelText = accessibilityLabel ?? title ?? ""
        self.action = action
    }

    public var body: some View {
        let _ = glassTheme
        let isIconOnly = (title == nil || title?.isEmpty == true)
        let isDark = colorScheme == .dark
        Button(action: action) {
            HStack(spacing: 5) {
                if let glyph {
                    AppIconView(glyph, size: isIconOnly ? 18 : 16)
                } else if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: isIconOnly ? 15 : 13.5, weight: .semibold))
                }
                if let title, !title.isEmpty {
                    Text(title)
                        .font(AppTypography.label(size: 13, bold: true, relativeTo: .footnote))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .foregroundColor(isSelected ? .white : AppPalette.primaryInk)
            .padding(.horizontal, isIconOnly ? 0 : 14)
            .frame(minWidth: height, minHeight: height)
            .modifier(EditorialGlassCapsuleModifier(isSelected: isSelected, isDark: isDark))
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1.0 : 0.45)
        .accessibilityLabel(accessibilityLabelText)
    }
}

private struct EditorialGlassCapsuleModifier: ViewModifier {
    let isSelected: Bool
    let isDark: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if isSelected {
            content
                .background(Capsule().fill(AppPalette.solidAccentFill))
                .shadow(color: AppPalette.solidAccentFill.opacity(0.28), radius: 8, x: 0, y: 3)
        } else if #available(iOS 26.0, *) {
            content
                .glassEffect(.regular.interactive(), in: Capsule())
        } else {
            content
                .background {
                    ZStack {
                        Capsule().fill(isDark ? Material.ultraThinMaterial : Material.thinMaterial)
                        Capsule().fill(
                            isDark
                                ? Color.white.opacity(0.08)
                                : Color(red: 1.0, green: 0.992, blue: 0.980).opacity(0.82)
                        )
                    }
                }
                .overlay(
                    Capsule().stroke(
                        isDark ? Color.white.opacity(0.18) : Color.white.opacity(0.95),
                        lineWidth: 0.9
                    )
                )
                .shadow(color: Color.black.opacity(isDark ? 0.28 : 0.06), radius: 7, x: 0, y: 2)
        }
    }
}

/// Retired white status patch — Scheme C's luminous ivory/obsidian backdrop makes Duo's native
/// top-right clock & battery ring 100% legible without any artificial pill behind it.
public struct DuoRightStatusGlassPill: View {
    public let trailingInset: CGFloat
    public let topInset: CGFloat

    public init(trailingInset: CGFloat, topInset: CGFloat = 0) {
        self.trailingInset = trailingInset
        self.topInset = topInset
    }

    public var body: some View {
        EmptyView()
    }
}

// MARK: - Section 11: Unified Empty / Error State & Static Skeleton Block

public struct ImmersiveEmptyStateView: View {
    @Environment(\.appGlassTheme) private var glassTheme

    public let glyph: AppIconGlyph
    public let title: String
    public let subtitle: String?
    public let primaryActionTitle: String?
    public let primaryAction: (() -> Void)?
    public let secondaryActionTitle: String?
    public let secondaryAction: (() -> Void)?

    public init(
        glyph: AppIconGlyph,
        title: String,
        subtitle: String? = nil,
        primaryActionTitle: String? = nil,
        primaryAction: (() -> Void)? = nil,
        secondaryActionTitle: String? = nil,
        secondaryAction: (() -> Void)? = nil
    ) {
        self.glyph = glyph
        self.title = title
        self.subtitle = subtitle
        self.primaryActionTitle = primaryActionTitle
        self.primaryAction = primaryAction
        self.secondaryActionTitle = secondaryActionTitle
        self.secondaryAction = secondaryAction
    }

    public var body: some View {
        let _ = glassTheme
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(AppPalette.solidCardBackground)
                    .frame(width: 64, height: 64)
                    .overlay(Circle().stroke(AppPalette.solidCardBorder, lineWidth: 1))
                AppIconView(glyph, size: 28)
                    .foregroundColor(AppPalette.inkAccent)
            }

            Text(title)
                .font(AppTypography.displayTitle(size: 20, relativeTo: .title3))
                .foregroundColor(AppPalette.primaryInk)
                .multilineTextAlignment(.center)

            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 13.5))
                    .foregroundColor(AppPalette.secondaryInk)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .padding(.horizontal, 28)
            }

            if primaryActionTitle != nil || secondaryActionTitle != nil {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        if let primaryTitle = primaryActionTitle, let action = primaryAction {
                            Button(action: action) {
                                Text(primaryTitle).lineLimit(1)
                            }
                            .buttonStyle(.yunJuanPrimary)
                        }
                        if let secondaryTitle = secondaryActionTitle, let action = secondaryAction {
                            Button(action: action) {
                                Text(secondaryTitle).lineLimit(1)
                            }
                            .buttonStyle(.yunJuanSecondary)
                        }
                    }

                    VStack(spacing: 10) {
                        if let primaryTitle = primaryActionTitle, let action = primaryAction {
                            Button(action: action) {
                                Text(primaryTitle).lineLimit(1)
                            }
                            .buttonStyle(.yunJuanPrimary(fillsWidth: true))
                        }
                        if let secondaryTitle = secondaryActionTitle, let action = secondaryAction {
                            Button(action: action) {
                                Text(secondaryTitle).lineLimit(1)
                            }
                            .buttonStyle(.yunJuanSecondary)
                        }
                    }
                    .padding(.horizontal, 24)
                }
                .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }
}

/// Static placeholder skeleton block per Section 11 (zero distracting shimmer animations).
public struct ImmersiveSkeletonBlock: View {
    @Environment(\.appGlassTheme) private var glassTheme
    public let width: CGFloat?
    public let height: CGFloat
    public let cornerRadius: CGFloat

    public init(width: CGFloat? = nil, height: CGFloat = 14, cornerRadius: CGFloat = 6) {
        self.width = width
        self.height = height
        self.cornerRadius = cornerRadius
    }

    public var body: some View {
        let _ = glassTheme
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(AppPalette.subtleSurface)
            .frame(width: width, height: height)
    }
}
