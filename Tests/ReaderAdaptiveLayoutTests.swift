import XCTest
import SwiftUI
@testable import LegadoReader

final class ReaderAdaptiveLayoutTests: XCTestCase {
    func testManualSpreadFallsBackOnCoverAndSplitWindowAndReturnsOnWideWindow() {
        let wide = CGSize(width: 880, height: 570)
        XCTAssertEqual(ReaderLayoutPolicy.presentation(size: wide, preferred: .duoSpread, autoSpread: false,
                                                       fontSize: 19, spineWidth: 1), .spread)
        for size in [CGSize(width: 390, height: 570), CGSize(width: 310, height: 570)] {
            XCTAssertEqual(ReaderLayoutPolicy.presentation(size: size, preferred: .duoSpread, autoSpread: false,
                                                           fontSize: 19, spineWidth: 1), .page)
        }
        XCTAssertEqual(ReaderLayoutPolicy.presentation(size: wide, preferred: .duoSpread, autoSpread: false,
                                                       fontSize: 19, spineWidth: 1), .spread)
    }

    func testFontAndShortWindowPreventUnreadablySmallColumns() {
        XCTAssertEqual(ReaderLayoutPolicy.presentation(size: CGSize(width: 700, height: 560), preferred: .verticalScroll,
                                                       autoSpread: true, fontSize: 30, spineWidth: 18), .scroll)
        XCTAssertEqual(ReaderLayoutPolicy.presentation(size: CGSize(width: 850, height: 210), preferred: .verticalScroll,
                                                       autoSpread: true, fontSize: 19, spineWidth: 1), .scroll)
    }

    func testExplicitSinglePagePreferenceWithoutAutoSpreadStaysSingle() {
        XCTAssertEqual(ReaderLayoutPolicy.presentation(size: CGSize(width: 900, height: 600), preferred: .horizontalSlide,
                                                       autoSpread: false, fontSize: 19, spineWidth: 1), .page)
    }

    func testOuterCoverScreenPortraitAndTiltedLandscapeNeverTriggerSpread() {
        let outerViewportSizes = [
            CGSize(width: 375, height: 640), // Outer cover screen portrait
            CGSize(width: 390, height: 570), // Outer cover screen portrait (compact)
            CGSize(width: 570, height: 330), // Outer cover screen tilted to landscape
            CGSize(width: 640, height: 350), // Outer cover screen landscape
            CGSize(width: 780, height: 380), // Wide phone cover screen landscape
            CGSize(width: 852, height: 360)  // Max-sized phone landscape reading area
        ]
        for size in outerViewportSizes {
            XCTAssertEqual(ReaderLayoutPolicy.presentation(size: size, preferred: .verticalScroll,
                                                           autoSpread: true, fontSize: 19, spineWidth: 1), .scroll,
                           "Outer screen size \(size) must stay in vertical scroll instead of spread")
            XCTAssertEqual(ReaderLayoutPolicy.presentation(size: size, preferred: .duoSpread,
                                                           autoSpread: true, fontSize: 19, spineWidth: 1), .page,
                           "Outer screen size \(size) must fall back to single page instead of spread")
        }
    }

    func testInnerScreenUprightPortraitStaysSinglePageUntilRotatedToBookLandscape() {
        let uprightOrSquareSizes = [
            CGSize(width: 570, height: 880), // Unfolded inner screen held upright (portrait)
            CGSize(width: 630, height: 820), // Unfolded inner screen upright with safe-area bars
            CGSize(width: 680, height: 840), // Wider unfolded upright window
            CGSize(width: 720, height: 720)  // Square split/floating window
        ]
        for size in uprightOrSquareSizes {
            XCTAssertEqual(ReaderLayoutPolicy.presentation(size: size, preferred: .verticalScroll,
                                                           autoSpread: true, fontSize: 19, spineWidth: 1), .scroll,
                           "Upright inner screen \(size) must not trigger dual-page spread")
            XCTAssertEqual(ReaderLayoutPolicy.presentation(size: size, preferred: .duoSpread,
                                                           autoSpread: true, fontSize: 19, spineWidth: 1), .page,
                           "Upright inner screen \(size) must stay single-page")
        }

        for landscapeBookSize in [CGSize(width: 880, height: 570), CGSize(width: 840, height: 680)] {
            XCTAssertEqual(ReaderLayoutPolicy.presentation(size: landscapeBookSize, preferred: .verticalScroll,
                                                           autoSpread: true, fontSize: 19, spineWidth: 1), .spread)
            XCTAssertEqual(ReaderLayoutPolicy.presentation(size: landscapeBookSize, preferred: .duoSpread,
                                                           autoSpread: false, fontSize: 19, spineWidth: 1), .spread)
        }
    }

    func testRepeatedFoldKeepsAnchorAndRejectsPriorLayoutCompletion() {
        var restoration = ReaderLayoutRestoration()
        let anchor = ReaderTextAnchor(chapterURL: "https://fixture.invalid/chapter/5", paragraphIndex: 72, characterOffset: 180)
        let opening = restoration.begin(anchor)
        let closing = restoration.begin(anchor)
        XCTAssertNil(restoration.finish(opening, chapterURL: anchor.chapterURL))
        XCTAssertEqual(restoration.anchor, anchor)
        XCTAssertEqual(restoration.finish(closing, chapterURL: anchor.chapterURL), anchor)
        XCTAssertNil(restoration.anchor)
    }

    func testChangingChapterOrDismissingCannotRestoreStaleParagraph() {
        var restoration = ReaderLayoutRestoration()
        let id = restoration.begin(ReaderTextAnchor(chapterURL: "old", paragraphIndex: 95))
        XCTAssertNil(restoration.finish(id, chapterURL: "new"))
        restoration.cancel()
        XCTAssertNil(restoration.finish(id, chapterURL: "old"))
    }

    func testSpeechAdvancingDuringResizeWinsOverCapturedParagraph() {
        var restoration = ReaderLayoutRestoration()
        let id = restoration.begin(ReaderTextAnchor(chapterURL: "same", paragraphIndex: 72, characterOffset: 180))
        let finished = restoration.finish(id, chapterURL: "same", liveParagraphIndex: 73)
        XCTAssertEqual(finished?.paragraphIndex, 73)
        XCTAssertEqual(finished?.characterOffset, 0)
    }

    func testOldConfigAndBackupDecodeWithoutSpineSetting() throws {
        let data = try JSONEncoder().encode(ReaderConfig.default)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json.removeValue(forKey: "showDuoSpine")
        let decoded = try JSONDecoder().decode(ReaderConfig.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertFalse(decoded.effectiveShowDuoSpine)
    }

    func testTitleOnlyOpeningPageAndLongParagraphPositionSurviveRepagination() {
        let pages = [ReaderPage(items: [], title: "第一章"),
                     ReaderPage(items: [PaginatedParagraph(index: 0, text: "开头", characterOffset: 0)]),
                     ReaderPage(items: [PaginatedParagraph(index: 0, text: "中段", characterOffset: 200)]),
                     ReaderPage(items: [PaginatedParagraph(index: 1, text: "结尾")])]
        XCTAssertEqual(ReaderPageLocator.pageIndex(paragraphIndex: 0, characterOffset: 0, pages: pages), 0)
        XCTAssertEqual(ReaderPageLocator.pageIndex(paragraphIndex: 0, characterOffset: 210, pages: pages), 2)
        XCTAssertEqual(ReaderPageLocator.pageIndex(paragraphIndex: 1, characterOffset: 0, pages: pages), 3)
        XCTAssertEqual(ReaderPageLocator.pageIndex(paragraphIndex: 999, characterOffset: 0, pages: pages), 3)
    }

    func testOuterCoverAsymmetricTrailingInsetDetection() {
        // iPhone Duo outer cover screen portrait: large asymmetric right safe area for side rail/status ring
        XCTAssertEqual(
            ReaderLayoutPolicy.outerCoverAsymmetricTrailingInset(
                windowSize: CGSize(width: 420, height: 630),
                leadingInset: 0,
                trailingInset: 82
            ),
            82
        )
        // Standard portrait iPhone: no trailing inset
        XCTAssertEqual(
            ReaderLayoutPolicy.outerCoverAsymmetricTrailingInset(
                windowSize: CGSize(width: 393, height: 852),
                leadingInset: 0,
                trailingInset: 0
            ),
            0
        )
        // Standard landscape iPhone with Dynamic Island / notch: must NOT reclaim trailing inset
        XCTAssertEqual(
            ReaderLayoutPolicy.outerCoverAsymmetricTrailingInset(
                windowSize: CGSize(width: 852, height: 393),
                leadingInset: 59,
                trailingInset: 59
            ),
            0
        )
        XCTAssertEqual(
            ReaderLayoutPolicy.outerCoverAsymmetricTrailingInset(
                windowSize: CGSize(width: 852, height: 393),
                leadingInset: 0,
                trailingInset: 59
            ),
            0
        )
        // Unfolded inner screen landscape: no asymmetric cover rail inset
        XCTAssertEqual(
            ReaderLayoutPolicy.outerCoverAsymmetricTrailingInset(
                windowSize: CGSize(width: 880, height: 570),
                leadingInset: 0,
                trailingInset: 0
            ),
            0
        )
        // Boundary and invalid values: threshold is > 40pt trailing & < 24pt leading
        XCTAssertEqual(
            ReaderLayoutPolicy.outerCoverAsymmetricTrailingInset(
                windowSize: CGSize(width: 420, height: 630),
                leadingInset: 0,
                trailingInset: 40
            ),
            0
        )
        XCTAssertEqual(
            ReaderLayoutPolicy.outerCoverAsymmetricTrailingInset(
                windowSize: CGSize(width: 420, height: 630),
                leadingInset: 0,
                trailingInset: 41
            ),
            41
        )
        XCTAssertEqual(
            ReaderLayoutPolicy.outerCoverAsymmetricTrailingInset(
                windowSize: CGSize(width: CGFloat.nan, height: 630),
                leadingInset: 0,
                trailingInset: 82
            ),
            0
        )
    }

    func testOuterCoverTrailingInsetResetsAcrossFoldAndRotationTransitions() {
        // Folded outer cover portrait -> unfolded inner landscape -> cover tilted landscape -> cover portrait
        let states: [(CGSize, CGFloat, CGFloat, CGFloat)] = [
            (CGSize(width: 420, height: 630), 0, 82, 82),
            (CGSize(width: 880, height: 570), 0, 0, 0),
            (CGSize(width: 630, height: 420), 0, 82, 0),
            (CGSize(width: 420, height: 630), 0, 76, 76),
            (CGSize(width: 570, height: 880), 0, 0, 0)
        ]
        for (size, leading, trailing, expected) in states {
            XCTAssertEqual(
                ReaderLayoutPolicy.outerCoverAsymmetricTrailingInset(
                    windowSize: size,
                    leadingInset: leading,
                    trailingInset: trailing
                ),
                expected
            )
        }
    }

    func testReaderAccentThemeSeparation() {
        XCTAssertNotEqual(
            AppPalette.readerAccent(isDarkTheme: false),
            AppPalette.readerAccent(isDarkTheme: true),
            "Light and dark reader paper themes must resolve distinct high-contrast accents"
        )
    }
}
