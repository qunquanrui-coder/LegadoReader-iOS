import XCTest
import SwiftUI
import UIKit
@testable import LegadoReader

final class V600BundledFontAndThemeTests: XCTestCase {
    func testPaperRoundTripRemembersBothSelections() throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var config = ReaderConfig.default
        config.theme = .eyeGreen
        config.togglePaper(defaults: defaults)
        XCTAssertEqual(config.theme, .darkGray)
        config.selectPaper(.pureBlack, defaults: defaults)
        config.togglePaper(defaults: defaults)
        XCTAssertEqual(config.theme, .eyeGreen)
        config.togglePaper(defaults: defaults)
        XCTAssertEqual(config.theme, .pureBlack)
    }

    func testBundledRoundedChineseFontsRegisterAndLoad() {
        BundledFontRegistry.registerIfNeeded()
        XCTAssertTrue(
            BundledFontRegistry.isMediumAvailable,
            "Resource-Han-Rounded-CN-Medium must be bundled in Resources/Fonts and registered"
        )
        XCTAssertTrue(
            BundledFontRegistry.isBoldAvailable,
            "Resource-Han-Rounded-CN-Bold must be bundled in Resources/Fonts and registered"
        )
        let med = BundledFontRegistry.uiFont(size: 18, bold: false)
        let bold = BundledFontRegistry.uiFont(size: 22, bold: true)
        XCTAssertEqual(med.fontName, BundledFontRegistry.roundedMediumPostScriptName)
        XCTAssertEqual(bold.fontName, BundledFontRegistry.roundedBoldPostScriptName)
    }

    func testReaderPageStyleUsesBundledRoundedFontForRoundedDesign() {
        var config = ReaderConfig.default
        config.fontDesign = .rounded
        config.customFontPostScriptName = nil
        let style = ReaderPageStyle(config: config)
        XCTAssertEqual(style.bodyFont.fontName, BundledFontRegistry.roundedMediumPostScriptName)
        XCTAssertEqual(style.titleFont.fontName, BundledFontRegistry.roundedBoldPostScriptName)
    }

    func testBookDisplaySanitizerCleansDuplicatePrefixesAndDotIntros() {
        XCTAssertEqual(BookDisplaySanitizer.cleanLatestChapter("最新：最新章节：第三百零八章 都心虚"), "第三百零八章 都心虚")
        XCTAssertNil(BookDisplaySanitizer.cleanLatestChapter("   "))
        XCTAssertNil(BookDisplaySanitizer.cleanIntro("..."))
        XCTAssertNil(BookDisplaySanitizer.cleanIntro("……"))
        XCTAssertEqual(BookDisplaySanitizer.cleanIntro("  大黎山　风云起  "), "大黎山 风云起")
    }

    func testSchemeCTwoSelectableThemesAndDistinctReaderAccents() {
        XCTAssertEqual(AppGlassTheme.selectableThemes, [.xuanPaperGold, .obsidianGold])
        XCTAssertEqual(AppGlassTheme.xuanPaperGold.displayTitle, "宣纸朱砂")
        XCTAssertEqual(AppGlassTheme.obsidianGold.displayTitle, "暖墨夜色")
        XCTAssertNotEqual(
            UIColor(AppPalette.readerAccent(isDarkTheme: false)),
            UIColor(AppPalette.readerAccent(isDarkTheme: true))
        )
        XCTAssertNotEqual(
            UIColor(AppPalette.readerSolidAccentFill(isDarkTheme: false)),
            UIColor(AppPalette.readerSolidAccentFill(isDarkTheme: true))
        )
    }
}
