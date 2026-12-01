import XCTest
@testable import IstatusCore

final class SettingsPagesTests: XCTestCase {
    private var suiteName: String = ""

    private func makeSettings() -> AppSettings {
        suiteName = "test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return AppSettings(defaults: defaults)
    }

    override func tearDown() {
        if !suiteName.isEmpty {
            UserDefaults.standard.removePersistentDomain(forName: suiteName)
        }
    }

    // 稿 renderSide + R39b：菜单栏页（#50）+ 通用、调度 + 7 个模块页（按菜单栏顺序）+ 合并页（与模块页平级，排在最后）
    func testSidebarHasElevenPagesWithMenuBarFirstAndCombinedLast() {
        let pages = SettingsPage.sidebar(order: AppSettings.defaultModuleOrder)
        XCTAssertEqual(pages.map(\.title), ["菜单栏", "通用", "调度", "CPU", "内存", "GPU", "负载", "磁盘", "网络", "拨测", "合并"])
        XCTAssertEqual(Set(pages).count, 11)
        XCTAssertEqual(pages.first, .menuBar)
        XCTAssertEqual(pages.last, .combined)
    }

    func testSidebarFollowsModuleOrder() {
        let settings = makeSettings()
        settings.moduleOrder = [.ram, .gpu, .load, .cpu, .disk, .net, .probe]
        XCTAssertEqual(SettingsPage.sidebar(order: settings.moduleOrder).dropFirst(3).map(\.title),
                       ["内存", "GPU", "负载", "CPU", "磁盘", "网络", "拨测", "合并"])
    }

    // 稿 dragtest「位置菜单」：内存移到第 7 项
    func testMoveToPosition() {
        let settings = makeSettings()
        settings.move(.ram, to: 6)
        XCTAssertEqual(settings.moduleOrder, [.cpu, .gpu, .load, .disk, .net, .probe, .ram])
        settings.move(.ram, to: 1)
        XCTAssertEqual(settings.moduleOrder, AppSettings.defaultModuleOrder)
        settings.move(.probe, to: 99) // 越界夹到最右
        XCTAssertEqual(settings.moduleOrder.last, .probe)
        settings.move(.net, to: -3)   // 越界夹到最左
        XCTAssertEqual(settings.moduleOrder.first, .net)
        XCTAssertEqual(Set(settings.moduleOrder).count, 7)
    }

    // 稿 dragtest「总开关 / ⌥-点」：关后 ⌥-点重新启用
    func testToggleEnabled() {
        let settings = makeSettings()
        settings.setEnabled(.cpu, false)
        settings.toggleEnabled(.cpu)
        XCTAssertTrue(settings.isEnabled(.cpu))
        settings.toggleEnabled(.cpu)
        XCTAssertFalse(settings.isEnabled(.cpu))
    }

    func testFormatChoiceOnlyForGraphicModules() {
        XCTAssertEqual(AppSettings.Module.allCases.filter { !$0.hasFormatChoice }, [.disk, .probe])
    }

    // 拖动预览：向后拖占到目标位置（目标前移一位），向前拖同理；自身 / 未知模块不变
    func testReorderMovesOntoTargetPosition() {
        let order: [AppSettings.Module] = [.cpu, .ram, .net, .load]
        XCTAssertEqual(AppSettings.Module.reorder(order, moving: .cpu, onto: .net), [.ram, .net, .cpu, .load])
        XCTAssertEqual(AppSettings.Module.reorder(order, moving: .load, onto: .ram), [.cpu, .load, .ram, .net])
        XCTAssertEqual(AppSettings.Module.reorder(order, moving: .ram, onto: .ram), order)
        XCTAssertEqual(AppSettings.Module.reorder(order, moving: .gpu, onto: .ram), order)
    }
}
