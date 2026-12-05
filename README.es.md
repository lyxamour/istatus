# istatus

<!-- 语言 / Language / 言語 / Langue / 언어 / Idioma / Linguagem / اللغة / Язык -->

[English](README.en.md) · [繁體中文](README.zh-Hant.md) · [日本語](README.ja.md) · [Français](README.fr.md) · [한국어](README.ko.md) · Español(esta página) · [Português](README.pt.md) · [العربية](README.ar.md) · [Русский](README.ru.md) · [简体中文](README.md)

Herramienta nativa de monitorización del sistema para la barra de menús de macOS. Combina CPU, memoria, red, disco, GPU, carga, latencia de las pruebas de conexión y la hora actual en elementos de la barra de menús; al hacer clic se abre el menú desplegable del mismo elemento con el detalle en tiempo real y la evolución reciente.

## Características

- **Varios elementos en la barra de menús**: crea, combina y ordena bloques libremente; una misma métrica puede aparecer en varios bloques, y cada bloque se configura por separado (texto, curva, barras, icono, anillo, barra de progreso), color, etiqueta, tamaño de fuente y anchura.
- **Panel desplegable**: las entradas se añaden, ordenan y configuran de forma independiente de los bloques; la curva de velocidad de red, la CPU por núcleo, la capacidad del disco, los objetivos de pruebas de conexión y el reloj (zona horaria / país) permiten profundizar con un clic.
- **Muestreo adaptativo**: la frecuencia de muestreo sube al abrir el menú desplegable y, al cerrarlo, se reduce el gasto según la alimentación (corriente / batería) y el estado de inactividad.
- **10 idiomas de interfaz**: 简体中文、繁體中文、English、日本語、Français、한국어、Español、Português、العربية、Русский; se cambia en la pestaña «General» de la ventana de ajustes. En el primer arranque sigue el idioma del sistema (Seguir el sistema) y, al cambiarlo, la barra de menús, el menú desplegable y los ajustes se actualizan de inmediato.
- **Temas**: Seguir el sistema (claro / oscuro) + 29 temas fijos (One Dark, Nord, Solarized, Gruvbox, GitHub, Catppuccin, Tokyo Night, Rosé Pine, Everforest, Kanagawa, Dracula, Monokai, Ayu, etc.).

## Instalación y compilación

Requiere macOS 13+ y Xcode (SwiftPM descarga las dependencias automáticamente).

```sh
make build    # 构建应用
make test     # 运行全部 SwiftPM 包测试
make install  # 构建并安装到 /Applications（生成 build/release/istatus.dmg）
```

## Multilingüe

Los textos de la interfaz están centralizados en una tabla (`IstatusCore/Sources/IstatusCore/L10n.swift`), con las claves en 简体中文 original y las traducciones de cada idioma en `IstatusCore/Sources/IstatusCore/Resources/L10n/<código de idioma>.json`; si falta una traducción, se vuelve automáticamente al texto original. Las etiquetas por defecto de los bloques de la barra de menús y de la entrada del reloj no se guardan en disco: siguen el idioma en tiempo real; los textos personalizados que hayas escrito no se ven afectados.

## Documentación

- [Especificación de requisitos v1](docs/spec/v1-spec.md): posicionamiento del producto, definición de las métricas y notas de implementación
- [Glosario](GLOSSARY.md): elementos de la barra de menús, bloques, entradas del menú desplegable, muestreo y demás términos vigentes
- [docs/adr/](docs/adr/): registro de decisiones de arquitectura

## Licencia

[AGPL-3.0](LICENSE)
