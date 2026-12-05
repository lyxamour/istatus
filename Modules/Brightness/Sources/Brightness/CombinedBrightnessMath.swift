import Foundation

/// 综合亮度总控算法：绝对尼特映射（用户拍板，ask-me 86160e034e13，源 Crisp `CombinedBrightnessMath.swift`）。
/// 总控滑条 0–100 表示「目标亮度（nits）÷ 参考屏最大尼特」，各屏按自身 maxNits 换算到自身百分比。
/// 拿不到 maxNits 的屏幕退化为跟随参考屏的相对比例缩放（保持该屏与参考屏的相对亮度比）。
public enum CombinedBrightnessMath {
    /// 把总控滑条百分比（0–100）换算成目标物理亮度（尼特）。
    public static func targetNits(combined: Double, referenceMaxNits: Double) -> Double {
        let clamped = min(max(combined, 0), 100)
        return (clamped / 100) * max(referenceMaxNits, 0)
    }

    /// 单屏目标百分比（0–1）：targetNits ÷ 该屏 maxNits，截断在 [0, 1]。
    /// `displayMaxNits <= 0`（缺失）时返回 nil，调用方用 `fallbackFraction` 走相对缩放。
    public static func targetFraction(targetNits: Double, displayMaxNits: Double) -> Double? {
        guard displayMaxNits > 0 else { return nil }
        return min(max(targetNits / displayMaxNits, 0), 1)
    }

    /// maxNits 缺失屏的退化：按参考屏变化比例同步（`oldRefFraction` → `newRefFraction`）。
    /// 旧参考屏值为 0 时无法算比例，回落到直接把本屏设为参考屏新值（1:1）。
    public static func fallbackFraction(
        displayCurrentFraction: Double,
        oldRefFraction: Double,
        newRefFraction: Double
    ) -> Double {
        guard oldRefFraction > 0 else { return min(max(newRefFraction, 0), 1) }
        let ratio = newRefFraction / oldRefFraction
        return min(max(displayCurrentFraction * ratio, 0), 1)
    }

    /// DDC 最低档以下的软件调光系数：fraction < floor 时按 (fraction/floor)² 压暗整屏 gamma，
    /// 0 → 全黑画面（DDC 0x10 只是背光最低档，仍有几十尼特，压不出近黑）。
    public static func softwareDimFactor(fraction: Double, floor: Double) -> Double {
        guard fraction.isFinite, floor > 0, fraction < floor else { return 1 }
        let t = min(max(fraction / floor, 0), 1)
        return t * t
    }

    /// 反推：从某屏当前百分比与 maxNits 得回它在总控滑条上的等效位置（0–100）。
    /// 用在把「参考屏」当前状态显示为总控初值时（当前值 = refFraction × refMaxNits）。
    public static func combinedPercentage(fraction: Double, displayMaxNits: Double, referenceMaxNits: Double) -> Double {
        guard referenceMaxNits > 0 else { return 0 }
        let nits = fraction * max(displayMaxNits, 0)
        return min(max((nits / referenceMaxNits) * 100, 0), 100)
    }
}
