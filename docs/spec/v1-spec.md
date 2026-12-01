# istatus v1 需求规格

状态：定稿 · 2026-11-29 · 来源：寻路地图 issue 1 各已关闭票的决议 · 应用名：istatus（进程 istatus.app）

## 1. 目标

istatus 是一个 macOS 菜单栏系统监控 app，功能对标 iStat Menus（不逐像素仿外观）。v1 跑通「采集 → 展示 → 交互」全链路，为后续模块（温度/能耗/通知/桌面组件）打地基。

- 平台：macOS 14 Sonoma+
- 分发：官网/GitHub 直发，前期自签名；v1 内置 Sparkle 自动更新
- 许可：AGPL-3.0-or-later
- 定位：学习/自用项目，开源在 github.com/lyxamour/istatus

## 2. 非目标（v1 不做）

- 温度/传感器/风扇模块（SMC）、磁盘 SMART、IOReport 能耗读数
- 电池、蓝牙模块
- WidgetKit 桌面组件、通知阈值引擎（留 v2）
- App Store 分发
- 历史数据持久化（内存环形缓冲，重启清零；持久化留 v2）
- 应用图标设计（v1 用占位图标）

## 3. 模块与指标口径

| 模块 | 指标 | 口径与 API |
|---|---|---|
| CPU | 总量 | 同一次 `host_processor_info(PROCESSOR_CPU_LOAD_INFO)` 各核 tick 之和的差分；不用 `host_statistics(HOST_CPU_LOAD_INFO)`，因其对非平台进程按 flavor 全局限流，超限调用返回缓存旧值 |
| CPU | 每核 | `host_processor_info(PROCESSOR_CPU_LOAD_INFO)`，结果须 `vm_deallocate` 释放；E/P 核按 `hw.perflevel*` 分色，无法枚举时退化不分色 |
| 内存 | 已使用 | 应用+联动+已压缩（对齐活动监视器）；`host_statistics64(HOST_VM_INFO64)`，页数 × `vm_page_size` |
| 网络 | 速率 | 全物理接口 + utun 合计，排除 loopback；上行/下行分开；`getifaddrs` 轮询 |
| 磁盘 | 容量 | `URLResourceValues.volumeAvailableCapacity`；显示已用/总容量（十进制） |
| 磁盘 | IO 速率 | IOKit 驱动累计字节，按驱动 ID 去重后两次采样差分；读/写分开 |
| GPU | 利用率 | IORegistry（kIOAcceleratorClassName 属性路线，见 research/gpu-api） |
| GPU | 显存 | Apple Silicon 用 GPU 占用系统内存近似值，UI 标注「估算」 |

单位制：全 app 统一十进制（GB = 10⁹ 字节、MB/s）。

## 4. 采样

- 基础间隔：吞吐类（CPU/网络/磁盘 IO/GPU）1 秒；容量类（内存/磁盘容量）10 秒
- 自适应倍率：popover 关闭时接电源 ×5、电池 ×10；popover 打开临时回快档（1s/10s）
- 统一调度器按间隔分桶，倍率与快档只改桶参数（ADR-0002）
- 资源占用验收上限：popover 关闭且接电源时，全 app 平均 CPU 占用 < 0.1%，常驻内存 < 10 MB

## 5. UI

### 5.1 菜单栏

- 每模块一个 `NSStatusItem`，可独立开关与配置
- 显示格式：文字读数（默认）或迷你图，每模块可配（CPU 默认进度条迷你图形，网络默认 ↑↓ 速率文字）

### 5.2 popover（变体 A，Stats 式）

- 聚焦单模块：模块名 + 大数字当前值 + 历史曲线 + 模块专属明细
- 明细：CPU 每核条形图（E/P 分色）与核数标注；内存应用/联动/已压缩三项；网络上下行速率；磁盘容量进度；GPU 显存估算值
- 曲线窗口：60 秒 / 5 分钟两档可切；5 分钟视图经降采样聚合
- popover 顶部显示当前采样档位提示
- 原型归档：分支 `prototype/ui-variant-a`（一次性）；决议见 issue 7 评论

## 6. 架构

- Reader → Store → StatusItem/Popover 三层（ADR-0001/0002/0003）
- 工程结构：每模块一个本地 SwiftPM 包（IstatusCore 纯逻辑：tick 差分、口径计算、环形缓冲；CPU/RAM/Disk/Net/GPU 各一包），app target 负责装配、调度器与 UI
- 采集层全自带实现，不用 SystemKit；各 API 路线以 research/gpu-api、research/disk-io 分支报告的一手验证为准
- UI：菜单栏 AppKit NSStatusItem；popover SwiftUI；历史曲线 Swift Charts；设置 UserDefaults + @AppStorage

## 7. 设置项（v1 全集）

1. 每模块菜单栏项开关
2. 每模块显示格式（文字 / 迷你图）
3. 采样倍率覆盖（默认自适应：电源 ×5 / 电池 ×10）
4. popover 默认曲线窗口（60s / 5m）
5. （单位制固定十进制，不设设置项）

## 8. 发布与更新

- v1 签名：ad-hoc / 自签证书（前期）；后续迁移 Developer ID + notarization（迁移路径见 research/signing-update 报告）
- 自动更新：Sparkle，ed25519 签名（Developer ID 非必需）；appcast 托管 GitHub Releases
- 更新频率：随 tag 发布；GitHub Actions 构建产物挂 Release（构建流水线不在本 spec 范围，由实现票决定）

## 9. 验收标准

1. 五模块读数非零且与系统工具交叉核对合理（内存「已使用」与活动监视器差值 ≤ 5%；网络速率与活动监视器「网络」面板同量级）
2. CPU 每核条形图条数 = `hw.ncpu`，E/P 分色在 Apple Silicon 上生效
3. 断电/接电源切换后采样间隔按倍率变化（可用日志或调试面板观察）
4. popover 打开时曲线粒度回到 1s；关闭后降回慢档
5. 5 分钟视图渲染时间 ≈ 60 秒视图（降采样生效）
6. 菜单栏每模块可独立关闭，关闭后其 Reader 停止采样
7. 自签名包在另一台 Mac 上按 Gatekeeper 放行步骤可运行；Sparkle 更新检查能收到 appcast
8. 能耗验收预算达标（第 4 节数值）

## 10. 能耗预算的风险注记

第 4 节预算为用户定值（2026-11-29 表单）：popover 关闭、电源供电下全 app 平均 CPU < 0.1%、常驻内存 < 10 MB。无公开竞品实测基准可对照（推测: 按竞品无传感器模块估计）。SwiftUI + Sparkle 的空载基线内存可能高于 10 MB；首次实测若不达标，回到寻路地图重议预算，不擅自放宽。
