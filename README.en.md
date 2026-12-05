# istatus

<!-- 语言 / Language / 言語 / Langue / 언어 / Idioma / Linguagem / اللغة / Язык -->

[简体中文](README.md) · English (this page) · [繁體中文](README.zh-Hant.md) · [日本語](README.ja.md) · [Français](README.fr.md) · [한국어](README.ko.md) · [Español](README.es.md) · [Português](README.pt.md) · [العربية](README.ar.md) · [Русский](README.ru.md)

A native macOS menu bar system monitor. It combines CPU, memory, network, disk, GPU, load, probe latency, and the current time into menu bar items; click the dropdown of the same menu bar item to see live details and recent changes.

## Features

- **Multiple menu bar items**: freely create, combine, and reorder blocks; the same metric can appear in multiple blocks, and each block can be configured independently for form (text, graph, bar, icon, ring, progress bar), color, label, font size, and width.
- **Dropdown panel**: entries are added, ordered, and configured independently of blocks; the network speed graph, per-core CPU, disk capacity, probe targets, and clock (time zone / country) all support drill-down.
- **Adaptive sampling**: sampling frequency increases while the dropdown is open, and decreases after it closes based on power (AC / battery) and idle state to cut overhead.
- **10 UI languages**: 简体中文、繁體中文、English、日本語、Français、한국어、Español、Português、العربية、Русский; switch on the "General" page of the settings window. The first launch follows the system language; after switching, the menu bar, dropdown, and settings window update immediately.
- **Themes**: Follow System light/dark + 29 fixed themes (One Dark, Nord, Solarized, Gruvbox, GitHub, Catppuccin, Tokyo Night, Rosé Pine, Everforest, Kanagawa, Dracula, Monokai, Ayu, and more).

## Installation and Build

Requires macOS 13+ and Xcode (SwiftPM fetches dependencies automatically).

```sh
make build    # 构建应用
make test     # 运行全部 SwiftPM 包测试
make install  # 构建并安装到 /Applications（生成 build/release/istatus.dmg）
```

## Localization

UI strings live in a single lookup table (`IstatusCore/Sources/IstatusCore/L10n.swift`), keyed by the Simplified Chinese source text; translations for each language are in `IstatusCore/Sources/IstatusCore/Resources/L10n/<语言代码>.json`, and missing translations fall back to the source text automatically. Default labels for menu bar blocks and the time entry are not persisted and follow the language in real time after a switch; custom labels you have typed yourself are unaffected.

## Documentation

- [v1 spec](docs/spec/v1-spec.md): product positioning, metric definitions, and implementation notes
- [Glossary](GLOSSARY.md): current terms such as menu bar item, block, dropdown entry, and sampling
- [docs/adr/](docs/adr/): architecture decision records

## License

[AGPL-3.0](LICENSE)
