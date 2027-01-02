import Foundation
import UIKit

/// A paragraph may span pages. The offset keeps its fragments distinct without changing
/// the paragraph index used by reading progress and speech playback.
public struct PaginatedParagraph: Identifiable, Equatable {
    public var id: String { "\(index):\(characterOffset)" }
    public let index: Int
    public let text: String
    public let characterOffset: Int
    /// Cached TextKit height at the paginator's column width so HUD/state redraws avoid re-layout.
    public let measuredHeight: CGFloat?

    public init(index: Int, text: String, characterOffset: Int = 0, measuredHeight: CGFloat? = nil) {
        self.index = index
        self.text = text
        self.characterOffset = characterOffset
        self.measuredHeight = measuredHeight
    }

    public static func == (lhs: PaginatedParagraph, rhs: PaginatedParagraph) -> Bool {
        lhs.index == rhs.index && lhs.text == rhs.text && lhs.characterOffset == rhs.characterOffset
    }
}

public struct ReaderPage: Equatable {
    public let items: [PaginatedParagraph]
    public let title: String?
    /// Cached TextKit title height at the paginator's column width.
    public let titleHeight: CGFloat?

    public init(items: [PaginatedParagraph], title: String? = nil, titleHeight: CGFloat? = nil) {
        self.items = items
        self.title = title
        self.titleHeight = titleHeight
    }

    public static func == (lhs: ReaderPage, rhs: ReaderPage) -> Bool {
        lhs.items == rhs.items && lhs.title == rhs.title
    }
}

/// The renderer and paginator share fonts, paragraph styles and insets. Measurements
/// use TextKit with the same zero text-container padding as the reader's text views.
public struct ReaderPageStyle {
    public let bodyFont: UIFont
    public let titleFont: UIFont
    public let lineSpacing: CGFloat
    public let paragraphSpacing: CGFloat
    public let horizontalInset: CGFloat
    public let verticalInset: CGFloat = 8
    public let textAlignment: NSTextAlignment

    public init(config: ReaderConfig) {
        let fontSize = config.fontSize.isFinite ? min(80, max(8, config.fontSize)) : 19
        lineSpacing = config.lineSpacing.isFinite ? min(80, max(0, config.lineSpacing)) : 10
        paragraphSpacing = config.effectiveParagraphSpacing(forLineSpacing: lineSpacing)
        horizontalInset = config.effectiveHorizontalMargin
        textAlignment = config.effectiveJustifiedAlignment ? .justified : .natural
        let design: UIFontDescriptor.SystemDesign
        switch config.fontDesign {
        case .serif: design = .serif
        case .system: design = .default
        case .rounded: design = .rounded
        }
        let body = UIFont.systemFont(ofSize: fontSize, weight: .regular)
        let title = UIFont.systemFont(ofSize: fontSize + 3, weight: .bold)
        if let customPS = config.customFontPostScriptName, !customPS.isEmpty,
           let customBody = UIFont(name: customPS, size: fontSize) {
            bodyFont = customBody
            titleFont = UIFont(name: customPS, size: fontSize + 3) ?? UIFont(descriptor: title.fontDescriptor.withDesign(design) ?? title.fontDescriptor, size: fontSize + 3)
        } else if config.fontDesign == .rounded {
            bodyFont = BundledFontRegistry.uiFont(size: fontSize, bold: false)
            titleFont = BundledFontRegistry.uiFont(size: fontSize + 3, bold: true)
        } else {
            bodyFont = UIFont(descriptor: body.fontDescriptor.withDesign(design) ?? body.fontDescriptor, size: fontSize)
            titleFont = UIFont(descriptor: title.fontDescriptor.withDesign(design) ?? title.fontDescriptor, size: fontSize + 3)
        }
    }

    public init(_ config: ReaderConfig) { self.init(config: config) }

    public func attributedBody(_ text: String) -> NSAttributedString {
        attributed(text, font: bodyFont, alignment: textAlignment)
    }

    public func attributedTitle(_ text: String) -> NSAttributedString {
        attributed(text, font: titleFont, alignment: .natural)
    }

    private func attributed(_ text: String, font: UIFont, alignment: NSTextAlignment) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = lineSpacing
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.alignment = alignment
        return NSAttributedString(string: text, attributes: [.font: font, .paragraphStyle: paragraph])
    }

    public func contentWidth(in viewport: CGSize) -> CGFloat {
        max(0, viewport.width - 2 * horizontalInset)
    }

    /// Height of TextKit's complete layout, including a final blank line after a newline.
    /// The renderer must use textContainerInset = .zero and lineFragmentPadding = 0.
    public func measuredHeight(of text: NSAttributedString, width: CGFloat) -> CGFloat {
        measuredSize(of: text, width: width).height
    }

    public func measuredSize(of text: NSAttributedString, width: CGFloat) -> CGSize {
        guard text.length > 0, width.isFinite, width > 0 else { return .zero }
        let storage = NSTextStorage(attributedString: text)
        let manager = NSLayoutManager()
        manager.usesFontLeading = true
        let container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.lineBreakMode = .byWordWrapping
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
        let used = manager.usedRect(for: container)
        let extra = manager.extraLineFragmentUsedRect
        // Column widths can be fractional after splitting the Duo window. Rounding
        // a fitting line up would incorrectly reject it against the original width.
        return CGSize(width: max(used.maxX, extra.maxX),
                      height: ceil(max(used.maxY, extra.maxY)))
    }

    /// Used for both layout assertions and the renderer's content-height calculation.
    public func contentHeight(of page: ReaderPage, width: CGFloat) -> CGFloat {
        var heights: [CGFloat] = []
        if let title = page.title, !title.isEmpty {
            heights.append(measuredHeight(of: attributedTitle(title), width: width))
        }
        heights.append(contentsOf: page.items.map { measuredHeight(of: attributedBody($0.text), width: width) })
        return heights.reduce(0, +) + CGFloat(max(0, heights.count - 1)) * paragraphSpacing
    }
}

public enum ReaderPaginator {
    /// Returns no pages when the viewport cannot fit even a single complete glyph/line
    /// or the title. The caller can then show the ordinary scrolling reader rather than
    /// fabricate a minimum page width or silently clip text in a tiny split-view window.
    public static func paginate(paragraphs: [String], chapterTitle: String,
                                style: ReaderPageStyle, viewport: CGSize) -> [ReaderPage] {
        guard viewport.width.isFinite, viewport.height.isFinite else { return [] }
        let width = style.contentWidth(in: viewport)
        let height = viewport.height - 2 * style.verticalInset
        guard width > 0, height >= ceil(style.bodyFont.lineHeight) else { return [] }

        var title: String? = chapterTitle.isEmpty ? nil : chapterTitle
        var titleHeight: CGFloat = 0
        if let title = title {
            let size = style.measuredSize(of: style.attributedTitle(title), width: width)
            guard size.width <= width, size.height <= height else { return [] }
            titleHeight = size.height
        }

        var pages: [ReaderPage] = []
        var items: [PaginatedParagraph] = []
        var usedHeight = titleHeight

        func flushPage() {
            if title != nil || !items.isEmpty {
                pages.append(ReaderPage(items: items, title: title, titleHeight: title != nil ? titleHeight : nil))
            }
            items = []
            title = nil
            usedHeight = 0
        }

        for (index, paragraph) in paragraphs.enumerated() where !paragraph.isEmpty {
            if Task.isCancelled { return [] }
            var remaining = paragraph[...]
            var offset = 0
            while !remaining.isEmpty {
                if Task.isCancelled { return [] }
                let hasContent = title != nil || !items.isEmpty
                let gap = hasContent ? style.paragraphSpacing : 0
                let availableHeight = height - usedHeight - gap
                let prefix = fittingPrefix(of: remaining, style: style, width: width, height: availableHeight)
                guard !prefix.isEmpty else {
                    if hasContent { flushPage(); continue }
                    // No character can be displayed at this size. Let the caller fall back
                    // to a scrolling layout, preserving the entire original text.
                    return []
                }
                let text = String(prefix)
                let measured = style.measuredHeight(of: style.attributedBody(text), width: width)
                items.append(PaginatedParagraph(index: index, text: text, characterOffset: offset, measuredHeight: measured))
                usedHeight += gap + measured
                offset += text.utf16.count
                remaining = remaining[prefix.endIndex...]
                if !remaining.isEmpty { flushPage() }
            }
        }
        flushPage()
        return pages
    }

    /// Cooperative `@MainActor` chunked pagination used by `ReaderPageWorker` during resize reflows:
    /// keeps all UIKit TextKit 1 (`NSLayoutManager`) calls strictly on the main thread (pixel-identical
    /// to `UITextView`) while yielding between chunks so gestures and dismissal remain responsive.
    @MainActor
    public static func paginateAsync(paragraphs: [String], chapterTitle: String,
                                     style: ReaderPageStyle, viewport: CGSize,
                                     chunkSize: Int = 6) async throws -> [ReaderPage] {
        try Task.checkCancellation()
        guard viewport.width.isFinite, viewport.height.isFinite else { return [] }
        let width = style.contentWidth(in: viewport)
        let height = viewport.height - 2 * style.verticalInset
        guard width > 0, height >= ceil(style.bodyFont.lineHeight) else { return [] }

        var title: String? = chapterTitle.isEmpty ? nil : chapterTitle
        var titleHeight: CGFloat = 0
        if let title = title {
            let size = style.measuredSize(of: style.attributedTitle(title), width: width)
            guard size.width <= width, size.height <= height else { return [] }
            titleHeight = size.height
        }

        var pages: [ReaderPage] = []
        var items: [PaginatedParagraph] = []
        var usedHeight = titleHeight

        func flushPage() {
            if title != nil || !items.isEmpty {
                pages.append(ReaderPage(items: items, title: title, titleHeight: title != nil ? titleHeight : nil))
            }
            items = []
            title = nil
            usedHeight = 0
        }

        let safeChunk = max(1, chunkSize)
        var processedInChunk = 0

        for (index, paragraph) in paragraphs.enumerated() where !paragraph.isEmpty {
            try Task.checkCancellation()
            var remaining = paragraph[...]
            var offset = 0
            while !remaining.isEmpty {
                try Task.checkCancellation()
                let hasContent = title != nil || !items.isEmpty
                let gap = hasContent ? style.paragraphSpacing : 0
                let availableHeight = height - usedHeight - gap
                let prefix = fittingPrefix(of: remaining, style: style, width: width, height: availableHeight)
                try Task.checkCancellation()
                guard !prefix.isEmpty else {
                    if hasContent { flushPage(); continue }
                    return []
                }
                let text = String(prefix)
                let measured = style.measuredHeight(of: style.attributedBody(text), width: width)
                items.append(PaginatedParagraph(index: index, text: text, characterOffset: offset, measuredHeight: measured))
                usedHeight += gap + measured
                offset += text.utf16.count
                remaining = remaining[prefix.endIndex...]
                if !remaining.isEmpty {
                    flushPage()
                    await Task.yield()
                }
            }
            processedInChunk += 1
            if processedInChunk >= safeChunk {
                processedInChunk = 0
                await Task.yield()
            }
        }
        try Task.checkCancellation()
        flushPage()
        return pages
    }

    /// Exponential probe followed by binary search over extended grapheme boundaries:
    /// avoids laying out an entire multi-kilobyte remaining paragraph on every page split,
    /// while keeping emoji, combining marks and surrogate pairs intact.
    private static func fittingPrefix(of text: Substring, style: ReaderPageStyle,
                                      width: CGFloat, height: CGFloat) -> Substring {
        guard !text.isEmpty, height >= ceil(style.bodyFont.lineHeight) else { return text.prefix(0) }
        let maxAllowedWidth = style.textAlignment == .justified ? width + 0.5 : width
        func fits(_ end: String.Index) -> Bool {
            let value = String(text[..<end])
            let size = style.measuredSize(of: style.attributedBody(value), width: width)
            return size.height <= height && size.width <= maxAllowedWidth
        }

        // Fast path for ordinary short paragraphs + exponential search for giant unsplit paragraphs.
        var lastFit = text.startIndex
        var overflow = text.endIndex
        let initialProbe = text.index(text.startIndex, offsetBy: 256, limitedBy: text.endIndex) ?? text.endIndex
        if fits(initialProbe) {
            if initialProbe == text.endIndex { return text }
            lastFit = initialProbe
            var step = 512
            var cursor = initialProbe
            while cursor < text.endIndex {
                if Task.isCancelled { return text.prefix(0) }
                let probe = text.index(cursor, offsetBy: step, limitedBy: text.endIndex) ?? text.endIndex
                if fits(probe) {
                    lastFit = probe
                    cursor = probe
                    if probe == text.endIndex {
                        return text
                    }
                    step = min(step * 2, 16_384)
                } else {
                    overflow = probe
                    break
                }
            }
        } else {
            overflow = initialProbe
        }

        // Binary search extended grapheme boundaries strictly inside (lastFit, overflow).
        var boundaries: [String.Index] = []
        var idx = text.index(after: lastFit)
        while idx < overflow {
            boundaries.append(idx)
            idx = text.index(after: idx)
        }
        var lower = 0
        var upper = boundaries.count
        while lower < upper {
            if Task.isCancelled { return text.prefix(0) }
            let middle = lower + (upper - lower) / 2
            if fits(boundaries[middle]) { lower = middle + 1 }
            else { upper = middle }
        }
        let bestEnd = lower > 0 ? boundaries[lower - 1] : lastFit
        return text[..<bestEnd]
    }
}
