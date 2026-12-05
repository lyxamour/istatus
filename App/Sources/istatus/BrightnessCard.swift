import SwiftUI
import Brightness
import IstatusCore

struct BrightnessCard: View {
    let preview: Bool
    let showKeepAwake: Bool
    @ObservedObject private var store = Shared.brightnessStore
    @ObservedObject private var keys = Shared.brightnessKeys
    @State private var baseline: [BrightnessDisplay]?
    @State private var combinedDraft: Double?

    private var combinedTargets: [UUID: Double] {
        guard let baseline, let combinedDraft else { return [:] }
        return BrightnessStore.combinedTargets(combinedPercentage: combinedDraft * 100, baseline: baseline)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            brightnessControls
                .disabled(preview || store.isProbing)
                .task {
                    if !preview { keys.start() }
                    await store.probe()
                }
            if !preview, let title = keys.status.authorizationTitle {
                Button(title) { keys.requestAuthorization() }
                    .buttonStyle(.plain)
                    .font(.system(size: PanelMetrics.rowFontSize))
                    .help(L10n.str("开启这项权限后，亮度键可跟随鼠标所在的屏幕"))
            }
            if showKeepAwake {
                Divider()
                KeepAwakeCard(preview: preview, compact: true)
            }
        }
    }

    private var brightnessControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(L10n.str("屏幕亮度"), systemImage: "sun.max")
                .font(.system(size: PanelMetrics.headerFontSize, weight: .medium))
                .foregroundStyle(.secondary)
            if let combined = store.combinedPercentage() {
                let targets = combinedTargets
                ForEach(store.displays) { display in
                    BrightnessSlider(title: display.name, value: targets[display.uuid] ?? display.fraction) { value, finished in
                        if !preview, finished || display.route == .displayServices {
                            store.setBrightness(display, value)
                        }
                    }
                }
                Divider()
                BrightnessSlider(title: L10n.str("综合亮度"), value: combined / 100) { value, finished in
                    guard !preview else { return }
                    let captured = baseline ?? store.displays
                    store.setCombined(combinedPercentage: value * 100, baseline: captured, includeDDC: finished)
                    baseline = finished ? nil : captured
                    combinedDraft = finished ? nil : value
                }
                if store.displays.contains(where: { store.autoBrightnessDisabledByUs.contains($0.uuid) }) {
                    Button(L10n.str("恢复自动亮度")) { if !preview { store.reenableAutoBrightness() } }
                        .buttonStyle(.plain)
                        .font(.system(size: PanelMetrics.headerFontSize))
                        .help(L10n.str("自动亮度已关闭，点按恢复"))
                }
            } else {
                Text(store.isProbing ? L10n.str("正在识别显示器…") : L10n.str("未发现可调亮度的显示器"))
                    .font(.system(size: PanelMetrics.rowFontSize))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct BrightnessSlider: View {
    let title: String
    let value: Double
    let change: (Double, Bool) -> Void
    @State private var editing = false
    @State private var draft: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).lineLimit(1).help(title)
                Spacer(minLength: 4)
                Text("\(Int(((draft ?? value) * 100).rounded()))%")
                    .monospacedDigit()
            }
            .font(.system(size: PanelMetrics.rowFontSize))
            .foregroundStyle(.primary)
            Slider(value: Binding(
                get: { draft ?? value },
                set: { fraction in
                    if editing { draft = fraction }
                    change(fraction, !editing)
                }
            ), in: 0...1, onEditingChanged: { active in
                editing = active
                if !active, let draft {
                    change(draft, true)
                    self.draft = nil
                }
            }) { Text(title) }
            .labelsHidden()
        }
    }
}
