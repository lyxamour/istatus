# istatus

<!-- 语言 / Language / 言語 / Langue / 언어 / Idioma / Linguagem / اللغة / Язык -->

[简体中文](README.md) · [English](README.en.md) · [繁體中文](README.zh-Hant.md) · 日本語（本ページ） · [Français](README.fr.md) · [한국어](README.ko.md) · [Español](README.es.md) · [Português](README.pt.md) · [العربية](README.ar.md) · [Русский](README.ru.md)

ネイティブな macOS メニューバー用システムモニター。CPU、メモリ、ネットワーク、ディスク、GPU、負荷、監視ping のレイテンシ、現在時刻をメニューバー項目にまとめ、同じメニューバー項目のドロップダウンを開くとリアルタイムの詳細と最近の変化を確認できます。

## 特徴

- **複数のメニューバー項目**：ブロックを自由に作成・組み合わせ・並べ替えできます。同じ指標を複数のブロックに表示でき、ブロックごとに形式（テキスト、グラフ、バー、アイコン、リング、プログレスバー）、色、ラベル、フォントサイズ、幅を個別に設定できます。
- **ドロップダウンパネル**：項目はブロックとは独立に追加・並べ替え・設定できます。通信速度グラフ、CPU コア別、ディスク容量、監視ping ターゲット、時計（タイムゾーン / 国）はすべてドリルダウンできます。
- **適応型サンプリング**：ドロップダウンを開いている間はサンプリング頻度を上げ、閉じたら電源接続 / バッテリーとアイドル状態に応じて負荷を抑えます。
- **10 の UI 言語**：简体中文、繁體中文、English、日本語、Français、한국어、Español、Português、العربية、Русский。設定ウィンドウの「一般」ページで切り替えられます。初回起動時はシステム言語に従い、切り替え後はメニューバー・ドロップダウン・設定ウィンドウに即時反映されます。
- **テーマ**：システムに従う（ライト / ダーク）+ 29 の固定テーマ（One Dark、Nord、Solarized、Gruvbox、GitHub、Catppuccin、Tokyo Night、Rosé Pine、Everforest、Kanagawa、Dracula、Monokai、Ayu など）。

## インストールとビルド

macOS 13 以上と Xcode が必要です（SwiftPM が依存関係を自動取得します）。

```sh
make build    # 构建应用
make test     # 运行全部 SwiftPM 包测试
make install  # 构建并安装到 /Applications（生成 build/release/istatus.dmg）
```

## 多言語対応

UI 文字列は 1 つのルックアップテーブル（`IstatusCore/Sources/IstatusCore/L10n.swift`）に集約されています。key は简体中文の原文で、各言語の訳文は `IstatusCore/Sources/IstatusCore/Resources/L10n/<语言代码>.json` にあり、訳が欠けている場合は自動的に原文へフォールバックします。メニューバーのブロックと時刻項目の既定ラベルは永続化されず、言語を切り替えるとリアルタイムで追従します。自分で入力したカスタムラベルには影響しません。

## ドキュメント

- [v1 仕様](docs/spec/v1-spec.md)：プロダクトの位置づけ、指標の定義、実装に関する説明
- [用語集](GLOSSARY.md)：メニューバー項目、ブロック、ドロップダウン項目、サンプリングなどの現行用語
- [docs/adr/](docs/adr/)：アーキテクチャ決定記録

## ライセンス

[AGPL-3.0](LICENSE)
