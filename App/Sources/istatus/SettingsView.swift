import AppKit
import SwiftUI
import IstatusCore
import Probe

// 设置窗口内容：分模块区（开关 + 显示格式）与全局区（采样倍率、默认曲线窗口）。
// @AppStorage 与 AppSettings 写同一批 UserDefaults key，改即生效（AppDelegate 观察默认库变化）。

struct SettingsView: View {
    @AppStorage("module.enabled.cpu") private var cpuEnabled = true
    @AppStorage("module.enabled.ram") private var ramEnabled = true
    @AppStorage("module.enabled.net") private var netEnabled = true
    @AppStorage("module.enabled.load") private var loadEnabled = true
    @AppStorage("module.enabled.disk") private var diskEnabled = true
    @AppStorage("module.enabled.gpu") private var gpuEnabled = true
    @AppStorage("module.enabled.probe") private var probeEnabled = true

    @AppStorage("module.format.cpu") private var cpuFormat = AppSettings.DisplayFormat.graphic.rawValue
    @AppStorage("module.format.ram") private var ramFormat = AppSettings.DisplayFormat.text.rawValue
    @AppStorage("module.format.net") private var netFormat = AppSettings.DisplayFormat.text.rawValue
    @AppStorage("module.format.load") private var loadFormat = AppSettings.DisplayFormat.text.rawValue
    @AppStorage("module.format.disk") private var diskFormat = AppSettings.DisplayFormat.text.rawValue
    @AppStorage("module.format.gpu") private var gpuFormat = AppSettings.DisplayFormat.text.rawValue

    @AppStorage("sampling.rateOverride") private var rateOverride = ""
    @AppStorage("popover.curveWindow") private var curveWindow = 60

    var body: some View {
        Form {
            Section("模块") {
                moduleRow("CPU", $cpuEnabled, $cpuFormat)
                moduleRow("内存", $ramEnabled, $ramFormat)
                moduleRow("网络", $netEnabled, $netFormat)
                moduleRow("负载", $loadEnabled, $loadFormat)
                moduleRow("磁盘", $diskEnabled, $diskFormat)
                moduleRow("GPU", $gpuEnabled, $gpuFormat)
                Toggle("拨测", isOn: $probeEnabled)
            }
            ProbeSettingsSection()
            Section("全局") {
                Picker("采样倍率", selection: $rateOverride) {
                    Text("自适应（常规 ×5 / 省电·电池 ×5 / 空闲 ×15/×30）").tag("")
                    Text("固定 ×1").tag("1")
                    Text("固定 ×5").tag("5")
                    Text("固定 ×10").tag("10")
                }
                Picker("默认曲线窗口", selection: $curveWindow) {
                    Text("60 秒").tag(60)
                    Text("5 分钟").tag(300)
                }
                Text("5 分钟窗口的曲线渲染在后续版本提供，当前仍按 60 秒绘制。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    private func moduleRow(_ name: String, _ enabled: Binding<Bool>, _ format: Binding<String>) -> some View {
        HStack {
            Toggle(name, isOn: enabled)
            Spacer()
            Picker("显示", selection: format) {
                Text("文字").tag(AppSettings.DisplayFormat.text.rawValue)
                Text("图形").tag(AppSettings.DisplayFormat.graphic.rawValue)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 140)
            .disabled(!enabled.wrappedValue)
        }
    }
}

// 拨测目标增删改（地址、间隔、超时）：绑定 ProbeTargetBook.targets，编辑结束（失焦/回车）才落盘，
// 避免逐键写 UserDefaults 触发探测重排。
struct ProbeSettingsSection: View {
    @ObservedObject private var book = ProbeTargetBook.shared

    var body: some View {
        Section("拨测目标") {
            ForEach($book.targets) { $target in
                HStack {
                    if target.proto != .http {
                        TextField("地址", text: $target.host, onEditingChanged: commitOnEnd)
                            .textFieldStyle(.roundedBorder)
                    }
                    Picker("", selection: $target.proto) {
                        ForEach(ProbeProtocol.allCases, id: \.self) { proto in
                            Text(proto.displayName).tag(proto)
                        }
                    }
                    .frame(width: 84)
                    .labelsHidden()
                    .onChange(of: target.proto) { _ in
                        target.port = nil
                        book.touch()
                    }
                    if target.proto != .icmp && target.proto != .http {
                        Text("端口").font(.caption)
                        TextField("", value: Binding(
                            get: { target.port ?? target.proto.defaultPort ?? 0 },
                            set: { target.port = $0 > 0 && $0 <= 65535 ? $0 : nil }
                        ), format: .number.grouping(.never))
                            .frame(width: 54)
                            .textFieldStyle(.roundedBorder)
                            .onChange(of: target.port) { _ in book.touch() }
                    }
                    if target.proto == .http {
                        TextField("URL", text: Binding(
                            get: { target.url ?? "" },
                            set: { target.url = $0.isEmpty ? nil : $0 }
                        ), onEditingChanged: commitOnEnd)
                            .textFieldStyle(.roundedBorder)
                        Picker("", selection: $target.useGet) {
                            Text("HEAD").tag(false)
                            Text("GET").tag(true)
                        }
                        .frame(width: 70)
                        .labelsHidden()
                        .onChange(of: target.useGet) { _ in book.touch() }
                    }
                    Text("间隔(s)").font(.caption)
                    TextField("", value: $target.intervalSeconds, format: .number.grouping(.never))
                        .frame(width: 44)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: target.intervalSeconds) { _ in book.touch() }
                    Text("超时(s)").font(.caption)
                    TextField("", value: $target.timeoutSeconds, format: .number.grouping(.never))
                        .frame(width: 44)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: target.timeoutSeconds) { _ in book.touch() }
                    Button {
                        book.remove(target.id)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.plain)
                    .help("删除该目标")
                }
            }
            Button("添加目标") { book.add() }
        }
    }

    private func commitOnEnd(editing: Bool) {
        if !editing { book.save() }
    }
}

// 单例设置窗口（LSUIElement app 无菜单栏 Settings 场景，用 NSWindow 承载 SwiftUI 视图）。
enum SettingsWindowOpener {
    private static var window: NSWindow?

    static func open() {
        if window == nil {
            let w = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 460, height: 400),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            w.title = "istatus 设置"
            w.contentView = NSHostingView(rootView: SettingsView())
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
