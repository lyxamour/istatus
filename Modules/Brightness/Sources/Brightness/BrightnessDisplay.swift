import CoreGraphics
import Foundation

/// 一台可被亮度控件识别的显示器。
/// `uuid` 用显示 UUID（跨重启/重连稳定；displayID 会变，见 Crisp issue #32）。
public struct BrightnessDisplay: Identifiable, Equatable {
    public let uuid: UUID
    public let displayID: CGDirectDisplayID
    public let name: String
    public let route: Route
    /// 最大尼特值（0 = 缺失，总控时走相对比例退化）。
    public let maxNits: Double
    /// 当前亮度 0–1。内建实时读；外接整合缓存。
    public var fraction: Double
    /// nil = 不支持系统「自动调节亮度」（无环境光传感器，如普通外接）。
    public var autoBrightnessEnabled: Bool?

    public var id: UUID { uuid }

    public enum Route: Equatable {
        case displayServices // 内建 + Apple 外接（Studio Display 等）
        case ddc             // 普通外接显示器
    }

    public init(
        uuid: UUID,
        displayID: CGDirectDisplayID,
        name: String,
        route: Route,
        maxNits: Double,
        fraction: Double,
        autoBrightnessEnabled: Bool?
    ) {
        self.uuid = uuid
        self.displayID = displayID
        self.name = name
        self.route = route
        self.maxNits = maxNits
        self.fraction = fraction
        self.autoBrightnessEnabled = autoBrightnessEnabled
    }
}
