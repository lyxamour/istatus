# istatus

<!-- 语言 / Language / 言語 / Langue / 언어 / Idioma / Linguagem / اللغة / Язык -->

[简体中文](README.md) · [English](README.en.md) · 繁體中文（本頁） · [日本語](README.ja.md) · [Français](README.fr.md) · [한국어](README.ko.md) · [Español](README.es.md) · [Português](README.pt.md) · [العربية](README.ar.md) · [Русский](README.ru.md)

原生 macOS 選單列系統監控工具。把 CPU、記憶體、網路、磁碟、GPU、負載、撥測延遲和目前時間組合成選單列項目，點開同一個選單列項目的下拉選單查看即時明細與近期變化。

## 特性

- **多個選單列項目**：自由建立、組合和排序區塊；同一指標可出現在多個區塊中，每塊可單獨設定形式（文字、曲線、柱、圖示、環形、進度條）、顏色、文案、字號和寬度。
- **下拉面板**：條目獨立於區塊新增、排序和設定；網速曲線、每核心 CPU、磁碟容量、撥測目標和時鐘（時區 / 國家）都可下鑽。
- **自適應取樣**：打開下拉時提高取樣頻率，關閉後按接電源 / 電池與閒置狀態降低開銷。
- **10 種介面語言**：简体中文、繁體中文、English、日本語、Français、한국어、Español、Português、العربية、Русский；在設定視窗「一般」頁切換，首次啟動跟隨系統語言，切換後選單列、下拉與設定視窗立即生效。
- **主題**：跟隨系統深淺 + 29 項固定主題（One Dark、Nord、Solarized、Gruvbox、GitHub、Catppuccin、Tokyo Night、Rosé Pine、Everforest、Kanagawa、Dracula、Monokai、Ayu 等）。

## 安裝與建置

需要 macOS 13+ 與 Xcode（SwiftPM 會自動拉取相依套件）。

```sh
make build    # 构建应用
make test     # 运行全部 SwiftPM 包测试
make install  # 构建并安装到 /Applications（生成 build/release/istatus.dmg）
```

## 多語言

介面文字集中在一個查表（`IstatusCore/Sources/IstatusCore/L10n.swift`），key 為简体中文原文，各語言譯文在 `IstatusCore/Sources/IstatusCore/Resources/L10n/<语言代码>.json`，缺譯文時自動回退原文。選單列區塊與時間條目的預設文案不落盤，切換語言後即時跟隨；你自己輸入過的自訂文案不受影響。

## 文件

- [v1 需求規格](docs/spec/v1-spec.md)：產品定位、指標口徑與實作說明
- [術語表](GLOSSARY.md)：選單列項目、區塊、下拉條目、取樣等現行術語
- [docs/adr/](docs/adr/)：架構決策記錄

## 授權

[AGPL-3.0](LICENSE)
