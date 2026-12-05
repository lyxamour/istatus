# istatus

<!-- 语言 / Language / 言語 / Langue / 언어 / Idioma / Linguagem / اللغة / Язык -->

[简体中文](README.md) · [English](README.en.md) · [繁體中文](README.zh-Hant.md) · [日本語](README.ja.md) · [Français](README.fr.md) · [한국어](README.ko.md) · [Español](README.es.md) · Português(esta página) · [العربية](README.ar.md) · [Русский](README.ru.md)

Ferramenta nativa de monitoramento do sistema na barra de menus do macOS. Reúne CPU, memória, rede, discos, GPU, carga, latência de teste de conexão e a hora atual em itens da barra de menus; clique para abrir o menu suspenso do mesmo item e ver detalhes em tempo real e as variações recentes.

## Recursos

- **Vários itens na barra de menus**: crie, combine e ordene blocos livremente; a mesma métrica pode aparecer em vários blocos, e cada bloco tem configuração própria de forma (texto, curva, barra, ícone, anel, barra de progresso), cor, texto, tamanho da fonte e largura.
- **Painel suspenso**: as entradas são adicionadas, ordenadas e configuradas de forma independente dos blocos; curva de velocidade de rede, CPU por núcleo, capacidade de disco, destinos de teste de conexão e relógio (fuso horário / país) permitem detalhamento.
- **Amostragem adaptativa**: ao abrir o painel suspenso, a frequência de amostragem aumenta; ao fechá-lo, o consumo cai conforme o estado de alimentação (energia / bateria) e de ociosidade.
- **10 idiomas de interface**: 简体中文、繁體中文、English、日本語、Français、한국어、Español、Português、العربية、Русский; alterne na página "Geral" da janela de ajustes. Na primeira abertura segue o idioma do sistema (Seguir o sistema); após a troca, a barra de menus, o painel suspenso e a janela de ajustes atualizam imediatamente.
- **Temas**: Seguir o sistema (claro / escuro) + 29 temas fixos (One Dark, Nord, Solarized, Gruvbox, GitHub, Catppuccin, Tokyo Night, Rosé Pine, Everforest, Kanagawa, Dracula, Monokai, Ayu etc.).

## Instalação e compilação

Requer macOS 13+ e Xcode (o SwiftPM baixa as dependências automaticamente).

```sh
make build    # 构建应用
make test     # 运行全部 SwiftPM 包测试
make install  # 构建并安装到 /Applications（生成 build/release/istatus.dmg）
```

## Multilíngue

Os textos da interface ficam concentrados em uma única tabela de consulta (`IstatusCore/Sources/IstatusCore/L10n.swift`), em que a chave é o texto original em chinês simplificado; as traduções de cada idioma estão em `IstatusCore/Sources/IstatusCore/Resources/L10n/<语言代码>.json`, e quando falta uma tradução o texto original é usado como fallback. Os textos padrão dos blocos da barra de menus e da entrada de relógio não são gravados em disco e acompanham o idioma em tempo real após a troca; os textos personalizados que você digitou não são afetados.

## Documentação

- [Especificação de requisitos da v1](docs/spec/v1-spec.md): posicionamento do produto, definição das métricas e notas de implementação
- [Glossário](GLOSSARY.md): terminologia atual de itens da barra de menus, blocos, entradas do painel suspenso, amostragem etc.
- [docs/adr/](docs/adr/): registro de decisões de arquitetura

## Licença

[AGPL-3.0](LICENSE)
