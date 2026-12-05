# istatus

<!-- 语言 / Language / 言語 / Langue / 언어 / Idioma / Linguagem / اللغة / Язык -->

简体中文（本页） · [English](README.en.md) · [繁體中文](README.zh-Hant.md) · [日本語](README.ja.md) · [Français](README.fr.md) · [한국어](README.ko.md) · [Español](README.es.md) · [Português](README.pt.md) · [العربية](README.ar.md) · [Русский](README.ru.md)

原生 macOS 菜单栏系统监控工具。把 CPU、内存、网络、磁盘、GPU、负载、拨测延迟和当前时间组合成菜单栏项，点开同一个菜单栏项的下拉查看实时明细与近期变化。

## 特性

- **多个菜单栏项**：自由创建、组合和排序展示块；同一指标可出现在多个块中，每块可单独配置形式（文字、曲线、柱、图标、环形、进度条）、颜色、文案、字号和宽度。
- **下拉面板**：条目独立于展示块添加、排序和配置；网速曲线、每核 CPU、磁盘容量、拨测目标和时钟（时区 / 国家）都可下钻。
- **自适应采样**：打开下拉时提高采样频率，关闭后按接电源 / 电池与空闲状态降低开销。
- **10 种界面语言**：简体中文、繁體中文、English、日本語、Français、한국어、Español、Português、العربية、Русский；在设置窗口「通用」页切换，首次启动跟随系统语言，切换后菜单栏、下拉与设置窗口立即生效。
- **主题**：跟随系统深浅 + 29 项固定主题（One Dark、Nord、Solarized、Gruvbox、GitHub、Catppuccin、Tokyo Night、Rosé Pine、Everforest、Kanagawa、Dracula、Monokai、Ayu 等）。

## 安装与构建

要求 macOS 13+ 与 Xcode（SwiftPM 会自动拉取依赖）。

```sh
make build    # 构建应用
make test     # 运行全部 SwiftPM 包测试
make install  # 构建并安装到 /Applications（生成 build/release/istatus.dmg）
```

## 多语言

界面文案集中在一个查表（`IstatusCore/Sources/IstatusCore/L10n.swift`），key 为简体中文原文，各语言译文在 `IstatusCore/Sources/IstatusCore/Resources/L10n/<语言代码>.json`，缺译文时自动回退原文。菜单栏块与时间条目的默认文案不落盘，切换语言后实时跟随；你自己输入过的自定义文案不受影响。

## 文档

- [v1 需求规格](docs/spec/v1-spec.md)：产品定位、指标口径与实现说明
- [术语表](GLOSSARY.md)：菜单栏项、展示块、下拉条目、采样等现行术语
- [docs/adr/](docs/adr/)：架构决策记录

## 许可

[AGPL-3.0](LICENSE)
