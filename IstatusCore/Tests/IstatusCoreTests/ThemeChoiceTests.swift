import XCTest
@testable import IstatusCore

final class ThemeChoiceTests: XCTestCase {
    // 30 个选择（跟随系统 + 29 套固定色板）的名称、色板与深浅取值一一对应
    func testEveryChoiceHasNameAndPalette() {
        XCTAssertEqual(AppSettings.ThemeChoice.allCases.count, 30)
        for choice in AppSettings.ThemeChoice.allCases {
            XCTAssertFalse(choice.displayName.isEmpty, "\(choice.rawValue) 缺少显示名")
            if choice == .system {
                XCTAssertNil(choice.fixedPalette)
                // 跟随系统：深色 One Dark；面板浅色系统浅色、托盘浅色高对比亮色
                XCTAssertEqual(choice.panelPalette(darkAppearance: true), .oneDark)
                XCTAssertEqual(choice.panelPalette(darkAppearance: false), .systemLight)
                XCTAssertEqual(choice.trayPalette(darkAppearance: true), .oneDark)
                XCTAssertEqual(choice.trayPalette(darkAppearance: false), .light)
            } else {
                let palette = choice.fixedPalette
                XCTAssertNotNil(palette, "\(choice.rawValue) 缺少固定色板")
                // 显式主题托盘与面板同色，不随系统
                XCTAssertEqual(choice.panelPalette(darkAppearance: true), palette)
                XCTAssertEqual(choice.panelPalette(darkAppearance: false), palette)
                XCTAssertEqual(choice.trayPalette(darkAppearance: false), palette)
            }
        }
    }

    // 全部固定色板字段齐全：背景、区块、文字、次要文字、强调色非 0
    func testAllPalettesHaveCompleteFields() {
        XCTAssertEqual(ThemePalette.allPalettes.count, 29)
        for palette in ThemePalette.allPalettes {
            XCTAssertNotEqual(palette.background, 0)
            XCTAssertNotEqual(palette.block, 0)
            XCTAssertNotEqual(palette.text, 0)
            XCTAssertNotEqual(palette.secondary, 0)
            XCTAssertNotEqual(palette.accent, 0)
            XCTAssertNotEqual(palette.track, 0)
        }
    }
}
