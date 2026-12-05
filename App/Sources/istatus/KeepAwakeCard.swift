import SwiftUI
import IstatusCore
import KeepAwake

struct KeepAwakeCard: View {
    let preview: Bool
    var compact = false
    @ObservedObject private var store = Shared.keepAwakeStore
    @State private var expanded = false
    @State private var editingDuration = false
    @State private var customAmount = ""
    @State private var customUnit = Unit.minutes
    @Environment(\.locale) private var locale

    private enum Unit: String, CaseIterable, Identifiable {
        case minutes = "分钟", hours = "小时", days = "天"

        var id: Self { self }
        var seconds: Double {
            switch self {
            case .minutes: return 60
            case .hours: return 3_600
            case .days: return 86_400
            }
        }
    }

    private static let presets: [(String, TimeInterval)] = [
        ("30 分钟", 1_800), ("1 小时", 3_600), ("2 小时", 7_200),
        ("8 小时", 28_800), ("12 小时", 43_200), ("24 小时", 86_400),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if compact {
                Button { expanded.toggle() } label: {
                    HStack(spacing: 4) {
                        title
                        Spacer(minLength: 2)
                        status
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .imageScale(.small)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("keepAwake.brightnessButton")
            } else {
                HStack(spacing: 4) {
                    title
                    Spacer(minLength: 2)
                    status
                }
            }
            if !compact || expanded {
                controls
            }
        }
        .font(.system(size: PanelMetrics.rowFontSize))
        .disabled(preview)
    }

    private var title: some View {
        Label(L10n.str("一直常亮"), systemImage: "sun.max.fill")
            .font(.system(size: PanelMetrics.headerFontSize, weight: .medium))
            .foregroundStyle(store.mode == .off ? Color.secondary : Color.accentColor)
    }

    @ViewBuilder
    private var status: some View {
        if let deadline = store.deadline, !preview {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let seconds = max(0, Int(ceil(deadline.timeIntervalSince(context.date))))
                Text(Duration.seconds(seconds).formatted(.time(pattern: .hourMinuteSecond)))
                    .monospacedDigit()
                    .accessibilityLabel(L10n.str("剩余时间 %1$@", Duration.seconds(seconds).formatted()))
            }
        } else {
            Text(store.mode == .off ? L10n.str("关") : store.deadline == nil ? L10n.str("不限时") : L10n.str("限时"))
                .foregroundStyle(.secondary)
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker(L10n.str("常亮模式"), selection: Binding(get: { store.mode }, set: { store.setMode($0) })) {
                Text(L10n.str("关")).tag(KeepAwakeStore.Mode.off)
                Text(L10n.str("仅屏幕")).tag(KeepAwakeStore.Mode.display)
                Text(L10n.str("屏幕+系统")).tag(KeepAwakeStore.Mode.displayAndSystem)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityIdentifier("keepAwake.mode")

            HStack {
                Text(L10n.str("时长"))
                Spacer(minLength: 2)
                Menu(durationTitle) {
                    ForEach(Self.presets, id: \.1) { preset in
                        Button(L10n.str(preset.0)) { selectDuration(preset.1) }
                    }
                    Button(L10n.str("不限时")) { selectDuration(nil) }
                    Button(L10n.str("自定义…")) { editingDuration = true }
                }
                .fixedSize()
                .accessibilityIdentifier("keepAwake.duration")
            }

            if editingDuration {
                HStack(spacing: 4) {
                    TextField(L10n.str("时长"), text: $customAmount)
                        .onSubmit { applyCustomDuration() }
                    Picker(L10n.str("单位"), selection: $customUnit) {
                        ForEach(Unit.allCases) { Text(L10n.str($0.rawValue)).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    Button(L10n.str("应用")) { applyCustomDuration() }
                        .disabled(customSeconds == nil)
                    Button { editingDuration = false } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel(L10n.str("取消自定义时长"))
                }
            }

            if store.didFail {
                Text(L10n.str("无法更改常亮设置"))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var durationTitle: String {
        guard let duration = store.duration else { return L10n.str("不限时") }
        if let preset = Self.presets.first(where: { $0.1 == duration }) { return L10n.str(preset.0) }
        return Duration.seconds(duration).formatted(.units(allowed: [.days, .hours, .minutes, .seconds], maximumUnitCount: 2))
    }

    private var customSeconds: TimeInterval? {
        guard let amount = try? Double(customAmount, format: .number.locale(locale)) else { return nil }
        let seconds = (amount * customUnit.seconds).rounded()
        return KeepAwakeStore.isValidDuration(seconds) ? seconds : nil
    }

    private func applyCustomDuration() {
        if let customSeconds { selectDuration(customSeconds) }
    }

    private func selectDuration(_ duration: TimeInterval?) {
        store.setDuration(duration)
        if !store.didFail { editingDuration = false }
    }
}
