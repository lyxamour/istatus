# 每模块一个本地 SwiftPM 包

Date: 2026-11-29 · Status: accepted

工程按模块拆本地 SwiftPM 包：IstatusCore（差分/聚合/环形缓冲等纯逻辑）+ 每个监控模块（CPU/RAM/Disk/Net/GPU）各自一包，app target 只做装配与 UI。模块间不互相依赖，统一调度器在 app target 内调用各包的 Reader。

## Considered Options

- 单 target + 仅 Core 包：落选——用户要求更清晰的模块边界（2026-11-29 票 6 表单）。
- 单 target 目录分层：落选——同上，且纯逻辑测试不便。

## Consequences

- 新增模块 = 新建一个包 + 在 app target 注册，边界清晰但包配置样板较多。
