import XCTest
@testable import LegadoReader

final class ShelfLayoutTests: XCTestCase {
    func testOrdinaryAndCoverWidths() {
        for width: CGFloat in [350, 375, 390, 430] {
            let shelf = ShelfLayout(width: width, fold: nil, largeText: false)
            XCTAssertEqual(shelf.columns.count, 3)
            XCTAssertFalse(shelf.isWide)
        }
        XCTAssertEqual(ShelfLayout(width: 320, fold: nil, largeText: false).columns.count, 2)
        XCTAssertTrue(ShelfLayout(width: 290, fold: nil, largeText: false).stackActions)
        XCTAssertTrue(ShelfLayout(width: 380, fold: nil, largeText: true).stackActions)
    }

    func testInnerDisplayKeepsClearOfOffCenterFold() {
        let fold = CGRect(x: 448, y: 0, width: 14, height: 640)
        let shelf = ShelfLayout(width: 830, fold: fold, largeText: false)
        XCTAssertTrue(shelf.isWide)
        XCTAssertEqual(shelf.columns.count, 6)
        guard shelf.columns.count == 6, case let .fixed(cover) = shelf.columns[0].size else {
            return XCTFail("Expected six covers")
        }
        let spacing = shelf.columns.prefix(2).reduce(CGFloat.zero) { $0 + ($1.spacing ?? 0) }
        let lastLeft = 16 + 3 * cover + spacing
        XCTAssertLessThan(lastLeft, fold.minX)
        XCTAssertGreaterThan(lastLeft + (shelf.columns[2].spacing ?? 0), fold.maxX)
    }
}
