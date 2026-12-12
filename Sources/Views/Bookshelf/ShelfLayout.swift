import SwiftUI

/// Width is the safe content proposal, already excluding the system tab rail.
/// Place the gap at the actual fold, which can be off-center in this proposal.
struct ShelfLayout {
    let columns: [GridItem]
    let isWide: Bool
    let iconOnly: Bool
    let stackActions: Bool
    let coverWidth: CGFloat
    let infoWidth: CGFloat

    init(width: CGFloat, fold: CGRect?, largeText: Bool) {
        isWide = width >= 640 && !largeText
        iconOnly = width < 354
        stackActions = width < 308 || largeText
        coverWidth = width < 354 ? 68 : 84

        let boundary = fold.map { $0.minX } ?? width / 2
        infoWidth = min(310, max(120, boundary - 146))

        let spacing: CGFloat = 14
        let available = max(0, width - 32)
        let minimum: CGFloat = largeText ? 142 : (width >= 600 ? 102 : 92)
        if let fold, width >= 600 {
            let gap = max(24, fold.width + 12)
            let left = fold.midX - 16 - gap / 2
            let right = available - left - gap
            let count = Int((min(left, right) + spacing) / (minimum + spacing))
            if count > 0 {
                let cover = (min(left, right) - CGFloat(count - 1) * spacing) / CGFloat(count)
                let gutter = gap + abs(left - right)
                columns = (0..<(count * 2)).map { index in
                    GridItem(.fixed(cover), spacing: index == count - 1 ? gutter : spacing)
                }
                return
            }
        }
        let count = max(1, Int((available + spacing) / (minimum + spacing)))
        columns = Array(repeating: GridItem(.flexible(), spacing: spacing), count: count)
    }
}
