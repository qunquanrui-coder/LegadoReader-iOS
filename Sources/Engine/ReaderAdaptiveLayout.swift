import Foundation
import CoreGraphics

public enum ReaderPresentation: String, Equatable {
    case scroll, page, spread
}

/// Layout depends on this window's safe reading area, never a device name or pixel resolution.
public enum ReaderLayoutPolicy {
    /// Typography follows available width independently of the current font and page mode,
    /// so a larger saved font cannot repeatedly switch the active preference profile.
    public static func typographyProfile(availableWidth: CGFloat) -> ReaderViewportProfile {
        availableWidth.isFinite && availableWidth >= 600 ? .wide : .compact
    }

    public static func presentation(size: CGSize, preferred: ReaderPageTurnMode,
                                    autoSpread: Bool, fontSize: CGFloat, spineWidth: CGFloat) -> ReaderPresentation {
        guard size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0,
              fontSize.isFinite, fontSize > 0,
              spineWidth.isFinite, spineWidth >= 0 else {
            return .scroll
        }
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

    /// Detects iPhone Duo outer cover screen asymmetric trailing safe-area insets (reserved by the OS
    /// for the cover screen's side status ring and vertical tab rail). In full-screen reader mode
    /// there is no bottom-right tab rail, so reading text and bottom HUD can safely reclaim this
    /// trailing strip while keeping top HUD controls clear of the top-right status ring.
    public static func outerCoverAsymmetricTrailingInset(
        windowSize: CGSize,
        leadingInset: CGFloat,
        trailingInset: CGFloat
    ) -> CGFloat {
        guard windowSize.width.isFinite, windowSize.height.isFinite,
              leadingInset.isFinite, trailingInset.isFinite,
              windowSize.width > 0, windowSize.height > 0 else { return 0 }
        let isPortraitOrCover = windowSize.height >= windowSize.width * 0.9
        if isPortraitOrCover && trailingInset > 40 && leadingInset < 24 {
            return trailingInset
        }
        return 0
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
