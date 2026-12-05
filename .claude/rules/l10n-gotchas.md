# L10n gotchas

Facts about the centralized localization table (`IstatusCore/Sources/IstatusCore/L10n.swift`). Each one cost a debugging round during the 10-language delivery (2026-12-05).

## SwiftPM flattens `.process` resource directories

`Package.swift` declares `resources: [.process("Resources")]`, so `Resources/L10n/*.json` lands **flattened at the bundle root**. Load tables with `Bundle.module.url(forResource: code.rawValue, withExtension: "json")` — no `subdirectory:` argument (`L10n.swift::load(tableFor)`). Passing `subdirectory: "L10n"` returns nil and the table silently fails to load.

## Table-load failure is silent and falls back to Chinese

`load(tableFor:)` returns `[:]` on any failure (missing file, bad JSON), and `L10n.str` returns the key itself — the key is the Chinese source text. So a broken bundle shows Chinese UI with no error, log line, or crash. A test that only checks non-empty output or key presence passes either way; only a test asserting the **translated string itself** catches a failed table load.

## Tests asserting Chinese text must pin the language

`L10n` resolves the system locale on first use. CI may run under an English locale, so any test asserting a Chinese original string flakes unless setup calls `L10n.sync(.zhHans)`. Existing precedent: `IstatusCore/Tests/IstatusCoreTests/L10nTests.swift`, `MenuBarConfigTests.swift`, `ClockTests.swift`, `SchedulerTests.swift`, `AppSettingsTests.swift`.

## `%@` with an Int argument segfaults

`L10n.str(key, args:)` goes through `String(format:arguments:)`. A `%@` placeholder fed an `Int` crashes with signal 11 — `%@` takes an object; use `%lld` for integers. Crash surfaces at the formatting call site, far from the table, so check the placeholder type against the argument first.
