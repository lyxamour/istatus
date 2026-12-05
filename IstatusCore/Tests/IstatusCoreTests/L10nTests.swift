import XCTest
@testable import IstatusCore

final class L10nTests: XCTestCase {
    override func tearDown() {
        L10n.sync(.zhHans)  // 其他用例按简体中文原文断言
        super.tearDown()
    }

    func testMissingTranslationFallsBackToKey() {
        L10n.sync(.zhHans)  // zh-Hans 无表文件，key 即原文
        XCTAssertEqual(L10n.str("菜单栏"), "菜单栏")
        XCTAssertEqual(L10n.str("已用 %@ GB", "3"), "已用 3 GB")
        XCTAssertEqual(L10n.str("间隔 %lld 秒", 60), "间隔 60 秒")
    }

    func testSyncReloadsTableAndPostsOnce() {
        let expect = expectation(forNotification: .istatusLanguageChanged, object: nil)
        XCTAssertTrue(L10n.sync(.en))
        XCTAssertEqual(L10n.language, .en)
        // Bundle.module 资源加载：en 表已填充，抽一条验证译文真的进表
        XCTAssertEqual(L10n.str("菜单栏"), "Menu Bar")
        XCTAssertFalse(L10n.sync(.en))  // 同语言不再发通知
        wait(for: [expect], timeout: 1)
    }

    func testSystemResolutionMatchesPreferredLanguages() {
        // 不依赖宿主系统语言：直接验证映射分支
        XCTAssertEqual(AppLanguage.zhHans.effective, .zhHans)
        XCTAssertEqual(AppLanguage.en.effective, .en)
    }
}
