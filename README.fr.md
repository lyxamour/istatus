# istatus

<!-- 语言 / Language / 言語 / Langue / 언어 / Idioma / Linguagem / اللغة / Язык -->

[English](README.en.md) · [繁體中文](README.zh-Hant.md) · [日本語](README.ja.md) · Français(cette page) · [한국어](README.ko.md) · [Español](README.es.md) · [Português](README.pt.md) · [العربية](README.ar.md) · [Русский](README.ru.md) · [简体中文](README.md)

Outil natif macOS de surveillance système dans la barre des menus. Il combine CPU, mémoire, réseau, disque, GPU, charge, latence des sondes et heure actuelle en éléments de la barre des menus ; un clic ouvre le menu déroulant du même élément pour voir le détail en temps réel et l'évolution récente.

## Fonctions

- **Plusieurs éléments de barre des menus** : créez, combinez et ordonnez librement les blocks ; une même métrique peut apparaître dans plusieurs blocks, chacun configurable séparément (texte, courbe, barres, icône, anneau, barre de progression), couleur, libellé, taille de police et largeur.
- **Panneau déroulant** : les entrées s'ajoutent, s'ordonnent et se configurent indépendamment des blocks ; courbe de débit réseau, CPU par cœur, capacité disque, cibles de sondes et horloge (fuseau horaire / pays) sont cliquables pour le détail.
- **Échantillonnage adaptatif** : la fréquence monte quand le menu déroulant est ouvert, puis redescend selon l'alimentation secteur / batterie et l'état d'inactivité.
- **10 langues d'interface** : 简体中文、繁體中文、English、日本語、Français、한국어、Español、Português、العربية、Русский ; à changer dans l'onglet « Général » de la fenêtre de réglages. Au premier lancement, la langue suit celle du système ; après changement, la barre des menus, le menu déroulant et les réglages se mettent à jour immédiatement.
- **Thèmes** : Suivre le système (clair / sombre) + 29 thèmes fixes (One Dark, Nord, Solarized, Gruvbox, GitHub, Catppuccin, Tokyo Night, Rosé Pine, Everforest, Kanagawa, Dracula, Monokai, Ayu, etc.).

## Installation et compilation

macOS 13+ et Xcode requis (SwiftPM récupère les dépendances automatiquement).

```sh
make build    # 构建应用
make test     # 运行全部 SwiftPM 包测试
make install  # 构建并安装到 /Applications（生成 build/release/istatus.dmg）
```

## Multilingue

Les textes d'interface sont centralisés dans une table (`IstatusCore/Sources/IstatusCore/L10n.swift`), avec les clés en 简体中文 source et les traductions dans `IstatusCore/Sources/IstatusCore/Resources/L10n/<code de langue>.json` ; faute de traduction, retour automatique au texte source. Les libellés par défaut des blocks de la barre des menus et de l'entrée horloge ne sont pas persistés : ils suivent la langue en temps réel ; vos textes personnalisés ne sont pas touchés.

## Documentation

- [Spécification v1](docs/spec/v1-spec.md) : positionnement produit, définitions des métriques et notes d'implémentation
- [Glossaire](GLOSSARY.md) : éléments de la barre des menus, blocks, entrées du menu déroulant, échantillonnage, etc.
- [docs/adr/](docs/adr/) : décisions d'architecture

## Licence

[AGPL-3.0](LICENSE)
