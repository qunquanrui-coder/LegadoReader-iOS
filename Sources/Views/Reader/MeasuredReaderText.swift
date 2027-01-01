import SwiftUI
import UIKit

/// The same zero-inset TextKit renderer used by the paginator's measurements.
struct MeasuredReaderText: UIViewRepresentable {
    let text: NSAttributedString
    let color: UIColor

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = false
        view.isScrollEnabled = false
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.layoutManager.usesFontLeading = true
        view.adjustsFontForContentSizeCategory = false
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.required, for: .vertical)
        return view
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let height = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        return CGSize(width: width, height: ceil(height))
    }

    func updateUIView(_ view: UITextView, context: Context) {
        let displayText = NSMutableAttributedString(attributedString: text)
        displayText.addAttribute(.foregroundColor, value: color, range: NSRange(location: 0, length: displayText.length))
        if view.attributedText != displayText { view.attributedText = displayText }
    }
}

struct MeasuredReaderPage: View {
    let page: ReaderPage
    let style: ReaderPageStyle
    let size: CGSize
    let textColor: Color
    let highlightedParagraph: Int?
    var isDarkTheme: Bool = false
    var savedHighlights: [Int: HighlightTint] = [:]
    var selectedParagraphIndex: Int? = nil
    var onLongPressParagraph: ((Int) -> Void)? = nil

    private var textWidth: CGFloat { max(1, size.width - style.horizontalInset * 2) }

    private func paragraphHighlightFill(index: Int, accent: Color) -> Color {
        if highlightedParagraph == index {
            return accent.opacity(0.14)
        }
        if selectedParagraphIndex == index {
            return Color(red: 0.94, green: 0.79, blue: 0.36).opacity(isDarkTheme ? 0.28 : 0.32)
        }
        guard let tint = savedHighlights[index] else { return Color.clear }
        switch tint {
        case .amber:
            return Color(red: 0.94, green: 0.79, blue: 0.36).opacity(isDarkTheme ? 0.22 : 0.28)
        case .vermilion:
            return AppPalette.vermilion.opacity(isDarkTheme ? 0.22 : 0.18)
        case .celadon:
            return AppPalette.celadon.opacity(isDarkTheme ? 0.24 : 0.20)
        }
    }

    var body: some View {
        let accent = AppPalette.readerAccent(isDarkTheme: isDarkTheme)
        VStack(alignment: .leading, spacing: style.paragraphSpacing) {
            if let title = page.title {
                let text = style.attributedTitle(title)
                let resolvedTitleHeight = page.titleHeight ?? style.measuredHeight(of: text, width: textWidth)
                MeasuredReaderText(text: text, color: UIColor(textColor))
                    .frame(width: textWidth, height: resolvedTitleHeight)
            }
            ForEach(page.items) { item in
                let text = style.attributedBody(item.text)
                let resolvedItemHeight = item.measuredHeight ?? style.measuredHeight(of: text, width: textWidth)
                let isSpoken = highlightedParagraph == item.index
                let fill = paragraphHighlightFill(index: item.index, accent: accent)
                MeasuredReaderText(text: text, color: isSpoken ? UIColor(accent) : UIColor(textColor))
                    .frame(width: textWidth, height: resolvedItemHeight)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(fill)
                            .padding(.horizontal, -3)
                            .padding(.vertical, -2)
                    )
                    .contentShape(Rectangle())
                    .onLongPressGesture(minimumDuration: 0.42) {
                        onLongPressParagraph?(item.index)
                    }
                    .accessibilityLabel(item.text)
            }
        }
        .padding(.horizontal, style.horizontalInset)
        .padding(.vertical, style.verticalInset)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipped()
    }
}
