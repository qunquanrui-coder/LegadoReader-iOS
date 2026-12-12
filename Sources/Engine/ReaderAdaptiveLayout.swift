import Foundation
import CoreGraphics

public enum ReaderPresentation: String, Equatable {
    case scroll, page, spread
}

/// Layout depends on this window's safe reading area, never a device name or pixel resolution.
public enum ReaderLayoutPolicy {
    /// Only a compact, upright reader with a single lateral safe area can reclaim
    /// that strip. Preserve the other edge, the home indicator and split windows.
    static func canExtendToSide(size: CGSize, leading: CGFloat, trailing: CGFloat) -> Bool {
        let width = size.width + leading + trailing
        return size.width > 0 && width < 600 && size.height > width
            && min(leading, trailing) == 0 && max(leading, trailing) > 0
    }

    /// A side status bar extends below the camera. Fall back to the original
    /// safe width until the window has confirmed immersive presentation.
    static func readingClearance(camera: CGFloat?, statusHidden: Bool, active: Bool) -> CGFloat? {
        active && statusHidden ? camera : nil
    }

    /// Frames are local to the expanded reader. Keep the running header beside
    /// the camera, then use the full width below it. Unknown regions stay inset.
    static func headerClearance(size: CGSize, occlusions: [CGRect]) -> CGFloat? {
        let bounds = CGRect(origin: .zero, size: size)
        let frames = occlusions.map { bounds.intersection($0) }.filter { !$0.isEmpty }
        guard !frames.isEmpty, frames.allSatisfy({
            $0.maxY <= size.height / 3 && ($0.minX >= size.width * 0.66 || $0.maxX <= size.width * 0.34)
        }) else { return nil }
        return frames.map(\.maxY).max()
    }

    /// Typography follows available width independently of the current font and page mode,
    /// so a larger saved font cannot repeatedly switch the active preference profile.
    public static func typographyProfile(availableWidth: CGFloat) -> ReaderViewportProfile {
        availableWidth.isFinite && availableWidth >= 600 ? .wide : .compact
    }

    public static func presentation(size: CGSize, preferred: ReaderPageTurnMode,
                                    autoSpread: Bool, fontSize: CGFloat, spineWidth: CGFloat) -> ReaderPresentation {
        let minimumColumn = max(250, fontSize * 11 + 36)
        let requiredSpreadWidth = max(660, minimumColumn * 2 + spineWidth)
        // Only open a dual-page spread when the window is in landscape book-open proportions
        // and tall enough to exclude outer cover screens (both portrait and tilted landscape)
        // as well as the unfolded inner screen held upright/portrait.
        let isLandscapeBookSpread = size.width > size.height * 1.05
        let canSpread = isLandscapeBookSpread && size.width >= requiredSpreadWidth && size.height >= 450
        if canSpread && (preferred == .duoSpread || autoSpread) { return .spread }
        if preferred == .horizontalSlide || preferred == .duoSpread {
            return size.width >= 180 && size.height >= max(150, fontSize * 5) ? .page : .scroll
        }
        return .scroll
    }

    public static func sidebarWidth(availableWidth: CGFloat) -> CGFloat {
        min(280, max(180, availableWidth * 0.3))
    }
}

public struct ReaderTextAnchor: Equatable {
    public var chapterURL: String
    public var paragraphIndex: Int
    public var characterOffset: Int

    public init(chapterURL: String, paragraphIndex: Int, characterOffset: Int = 0) {
        self.chapterURL = chapterURL
        self.paragraphIndex = max(0, paragraphIndex)
        self.characterOffset = max(0, characterOffset)
    }
}

public enum ReaderPageLocator {
    public static func pageIndex(paragraphIndex: Int, characterOffset: Int, pages: [ReaderPage]) -> Int {
        guard !pages.isEmpty else { return 0 }
        // A title-only opening page must remain visible when opening a chapter at its start.
        if paragraphIndex == 0 && characterOffset == 0 && pages[0].title != nil { return 0 }
        var selected: Int?
        for (index, page) in pages.enumerated() {
            for item in page.items where item.index == paragraphIndex && item.characterOffset <= characterOffset {
                selected = index
            }
        }
        return selected ?? pages.firstIndex { $0.items.contains { $0.index >= paragraphIndex } } ?? (pages.count - 1)
    }
}

/// Ignore callbacks from the old layout until the same chapter has been positioned in the new one.
public struct ReaderLayoutRestoration {
    public private(set) var token = UUID()
    public private(set) var anchor: ReaderTextAnchor?

    public init() {}

    @discardableResult
    public mutating func begin(_ anchor: ReaderTextAnchor) -> UUID {
        token = UUID()
        self.anchor = anchor
        return token
    }

    public func accepts(_ token: UUID, chapterURL: String?) -> Bool {
        self.token == token && anchor?.chapterURL == chapterURL
    }

    public mutating func finish(_ token: UUID, chapterURL: String?, liveParagraphIndex: Int? = nil) -> ReaderTextAnchor? {
        guard accepts(token, chapterURL: chapterURL) else { return nil }
        var restored = anchor
        if let liveParagraphIndex = liveParagraphIndex {
            restored?.paragraphIndex = max(0, liveParagraphIndex)
            restored?.characterOffset = 0
        }
        anchor = nil
        return restored
    }

    public mutating func cancel() { token = UUID(); anchor = nil }
}
