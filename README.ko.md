# istatus

<!-- 语言 / Language / 言語 / Langue / 언어 / Idioma / Linguagem / اللغة / Язык -->

[English](README.en.md) · [繁體中文](README.zh-Hant.md) · [日本語](README.ja.md) · [Français](README.fr.md) · 한국어(이 페이지) · [Español](README.es.md) · [Português](README.pt.md) · [العربية](README.ar.md) · [Русский](README.ru.md) · [简体中文](README.md)

macOS 메뉴 막대용 네이티브 시스템 모니터링 도구입니다. CPU, 메모리, 네트워크, 디스크, GPU, 부하, 핑 감시 지연 시간과 현재 시각을 메뉴 막대 항목으로 묶어 주고, 같은 메뉴 막대 항목의 드롭다운 메뉴를 열면 실시간 상세 정보와 최근 변화를 확인할 수 있습니다.

## 기능

- **여러 메뉴 막대 항목**: 블록을 자유롭게 만들고 조합하고 정렬할 수 있습니다. 같은 지표를 여러 블록에 표시할 수 있고, 블록마다 형태(텍스트, 곡선, 막대, 아이콘, 링, 진행 표시줄), 색상, 문구, 글자 크기, 너비를 따로 설정할 수 있습니다.
- **드롭다운 메뉴 패널**: 항목은 블록과 독립적으로 추가·정렬·설정합니다. 네트워크 속도 곡선, 코어별 CPU, 디스크 용량, 핑 감시 대상, 시계(시간대 / 국가)는 클릭해서 더 자세히 볼 수 있습니다.
- **적응형 샘플링**: 드롭다운 메뉴를 열면 샘플링 주기를 높이고, 닫으면 전원 연결 / 배터리 상태와 유휴 여부에 따라 오버헤드를 줄입니다.
- **10가지 인터페이스 언어**: 简体中文、繁體中文、English、日本語、Français、한국어、Español、Português、العربية、Русский. 설정 창의 「일반」 탭에서 바꿀 수 있으며, 첫 실행 시 시스템 언어를 따르고(시스템 따르기) 언어를 바꾸면 메뉴 막대, 드롭다운 메뉴, 설정 창에 즉시 반영됩니다.
- **테마**: 시스템 따르기(라이트 / 다크) + 29가지 고정 테마(One Dark, Nord, Solarized, Gruvbox, GitHub, Catppuccin, Tokyo Night, Rosé Pine, Everforest, Kanagawa, Dracula, Monokai, Ayu 등).

## 설치 및 빌드

macOS 13+ 및 Xcode가 필요합니다(의존성은 SwiftPM이 자동으로 내려받습니다).

```sh
make build    # 构建应用
make test     # 运行全部 SwiftPM 包测试
make install  # 构建并安装到 /Applications（生成 build/release/istatus.dmg）
```

## 다국어

인터페이스 문구는 하나의 조회 테이블(`IstatusCore/Sources/IstatusCore/L10n.swift`)에 모여 있고, key는 简体中文 원문이며 각 언어 번역은 `IstatusCore/Sources/IstatusCore/Resources/L10n/<언어 코드>.json`에 있습니다. 번역이 없으면 자동으로 원문으로 되돌아갑니다. 메뉴 막대 블록과 시계 항목의 기본 문구는 저장되지 않아 언어를 바꾸면 실시간으로 따라가며, 직접 입력한 사용자 지정 문구는 영향을 받지 않습니다.

## 문서

- [v1 요구 사양](docs/spec/v1-spec.md): 제품 방향, 지표 정의 및 구현 설명
- [용어집](GLOSSARY.md): 메뉴 막대 항목, 블록, 드롭다운 메뉴 항목, 샘플링 등 현행 용어
- [docs/adr/](docs/adr/): 아키텍처 결정 기록

## 라이선스

[AGPL-3.0](LICENSE)
