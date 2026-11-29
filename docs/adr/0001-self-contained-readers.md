# 自带数据采集实现，不用 SystemKit

Date: 2026-11-29 · Status: accepted

数据采集层（CPU/内存/磁盘/网络/GPU 的 Reader）全部自带实现，不引入 beltex SystemKit 等第三方采集库；各指标的 API 路径照开源竞品（Stats 为主）已验证的实现路线编写（见 `docs/research/` 分支调研报告与 issue 2/3 的 resolution）。

## Considered Options

- SystemKit 包（eul/iGlance 路线）：落选——维护不活跃，且本项目定位学习/复刻，抄路线本身就是产出。
- 混合（SystemKit 起步逐步替换）：落选——两套抽象共存期长，替换顺序难排。

## Consequences

- 采集代码量增大，但每一行可解释、可单测（纯逻辑在本地包中）。
- macOS 新版本可能改变 API 行为，需跟随调研报告的「坑」清单自行跟进。
