#if canImport(Sparkle)
import Foundation
import Sparkle

// 仅正式发布包（build-release.sh 注入 SUPublicEDKey）启动 updater；
// 本地未配密钥构建返回 nil，无自动更新也无检查入口。
enum AppUpdater {
    private static let controller: SPUStandardUpdaterController? = {
        guard let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
              !key.isEmpty else { return nil }
        return SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
    }()

    static var isAvailable: Bool { controller != nil }

    static func checkForUpdates() {
        controller?.checkForUpdates(nil)
    }
}
#endif
