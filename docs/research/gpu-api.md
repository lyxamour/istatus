# macOS GPU 利用率与显存 API 调研

供 GPU 模块架构决策使用。结论基于 2026-11-29 的 Apple Silicon 本机实测和以下固定版本源码；驱动私有字段没有跨系统兼容性承诺。

## 推荐

- **利用率：IORegistry 的 `IOAccelerator` → `PerformanceStatistics` → `Device Utilization %`，缺失时尝试 `GPU Activity(%)`。**【代码事实】Stats 和 eul 均使用这两个键；本机每秒读取 10 次，得到 64%–79% 的整数。显示为整数百分比，字段不存在应显示不可用，不应当作 0。无法由本次实验判断真实误差或驱动内部采样窗口。[Stats `InfoReader.read`](https://github.com/exelban/stats/blob/0e6bdcc4e38ad31bc57564177e95d3cb32b03cb1/Modules/GPU/reader.swift#L102-L142)；[eul `GPU.getInfo`](https://github.com/gao-sun/eul/blob/b5c3bd0a5be2679ca7e22da676be5ac73e300f4a/eul/Utilities/GPU.swift#L46-L76)。
- **Apple Silicon 显存近似值：同字典的 `In use system memory`，标注为 GPU 使用的系统内存；不要称为独立显存占用。**【代码事实】Stats 读取此字段。本机读数约 1.64–2.16 GiB，同时 `Alloc system memory` 约 3.68–3.76 GiB；两者不同，不能混作已用值或容量。字段语义及内存统计覆盖范围未获 Apple 契约确认。[Stats `InfoReader.read`](https://github.com/exelban/stats/blob/0e6bdcc4e38ad31bc57564177e95d3cb32b03cb1/Modules/GPU/reader.swift#L138-L142)；[Apple：统一内存架构](https://developer.apple.com/documentation/metal/choosing-a-resource-storage-mode-for-apple-gpus)。
- **Intel/独显显存：暂不推荐把上述键直接推广为 VRAM。**【未证实】本次没有 Intel 机器，Stats 对厂商的分类及可选字段读取不证明每种驱动均提供可比较的显存数；缺字段时显示不可用。[Stats `InfoReader.read`](https://github.com/exelban/stats/blob/0e6bdcc4e38ad31bc57564177e95d3cb32b03cb1/Modules/GPU/reader.swift#L138-L167)。

## 两条实现路径

**IORegistry。**【代码事实】eul 用 `IOServiceMatching(kIOAcceleratorClassName)`、`IOServiceGetMatchingServices` 遍历服务，读取属性字典的 `PerformanceStatistics`；其 `GPU.getInfo` 还要求 `IOPCIMatch` 或 `IOPCIPrimaryMatch`，以及利用率字段，缺一即丢弃该 GPU。直接借用 eul 整个过滤逻辑可能漏掉无 PCI 匹配字段的 Apple Silicon 设备，应按实际设备标识单独处理。Stats 同样遍历加速器，并按 IOClass 中 `intel`、`amd`、`nvidia`、`agx` 分类。[eul `IOHelper.getPropertyList`](https://github.com/gao-sun/eul/blob/b5c3bd0a5be2679ca7e22da676be5ac73e300f4a/eul/Utilities/IOHelper.swift#L26-L54)；[eul `GPU.getInfo`](https://github.com/gao-sun/eul/blob/b5c3bd0a5be2679ca7e22da676be5ac73e300f4a/eul/Utilities/GPU.swift#L46-L76)；[Stats `InfoReader.read`](https://github.com/exelban/stats/blob/0e6bdcc4e38ad31bc57564177e95d3cb32b03cb1/Modules/GPU/reader.swift#L102-L167)。

**IOReport Energy Model。**【代码事实】本机可调用 `IOReportCopyChannelsInGroup("Energy Model", ...)`、`IOReportCreateSubscription`、`IOReportCreateSamples`，读取 `GPU Energy` 等通道的整数；它是能量计数，而非直接的利用率百分比或显存值。两次能量差除以真实时间间隔得到平均功率，需先按 `IOReportChannelGetUnitLabel` 换算单位。Stats 当前 GPU 文件中的 Energy Model 代码选择名称以 `ANE` 开头的通道并计算 ANE 功率；其 GPU 利用率来自 IORegistry，不能把该代码描述为 GPU 利用率的 IOReport 路线。[Stats `setupANE` / `readANEPower`](https://github.com/exelban/stats/blob/0e6bdcc4e38ad31bc57564177e95d3cb32b03cb1/Modules/GPU/reader.swift#L287-L355)；[Stats 私有函数声明](https://github.com/exelban/stats/blob/0e6bdcc4e38ad31bc57564177e95d3cb32b03cb1/Modules/GPU/bridge.h)；[Stats 链接 `libIOReport.tbd`](https://github.com/exelban/stats/blob/0e6bdcc4e38ad31bc57564177e95d3cb32b03cb1/Stats.xcodeproj/project.pbxproj)。

【未证实】能量不能在不同 GPU、频率和负载下直接换算准确利用率；本次没有标定模型。IOReport 符号与上述驱动字段缺少本次已核验的 Apple 稳定公开契约，系统升级可能变化，需运行时检查并容错。

## 本机实测

【代码事实】机器为 arm64，Darwin 27.2.0，macOS 27.2.1 build 26B131；单次运行并非不同系统、不同负载或 Intel 的代表。一次性 Swift 程序以 `xcrun swiftc -O ... -framework IOKit -lIOReport` 编译，在 `/tmp` 运行；每秒一次、共十次，`/usr/bin/time -p` 测量进程 CPU 时间，包含初始化和输出。

| 路径 | 观察 | 墙钟 / user / sys | 退出码 |
|---|---|---|---|
| IORegistry | 利用率 64%–79%，`In use system memory` 1,757,724,672–2,320,351,232 字节；`Alloc system memory` 约 3.95–4.03 GB | 10.05 / 0.00 / 0.00 秒 | 0 |
| IOReport | `GPU Energy` 递增，首尾约 7,461,261,398,338 → 7,470,884,711,401；另有 `GPU`、`GPU SRAM` 通道；本次未读取单位标签 | 10.42 / 0.02 / 0.03 秒 | 0 |

【代码事实】以 CPU 时间除以墙钟，IOReport 探针约 0.5% 单核；IORegistry 结果被 `time -p` 的 0.01 秒显示精度舍入，无法精确区分 0 与微小非零开销。两次非同时进行，IOReport 枚举整个 Energy Model，不能视为严格对照或产品总体开销。采样输出为整数不等同真实精度；没有独立基准或可控负载校验，误差和延迟均未验证。

【未证实】后台、沙盒、不同权限、睡眠唤醒、多 GPU、不同 macOS 与 Intel/AMD/NVIDIA 设备的可用性、字段语义和开销均未实测；发布前需在目标系统覆盖。建议 v1 以一秒为初始刷新周期，在支持的机器做空闲和受控负载测试，不可用时展示缺失状态。
