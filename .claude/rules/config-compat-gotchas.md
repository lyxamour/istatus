# Config compatibility gotchas

Facts about evolving `menubar.config` (and any UserDefaults-persisted config JSON). Each one cost a debugging or review round (2026-12-05, commit 518ecb9).

## Decode failure silently resets the whole config

`MenuBarConfig.swift::menuBarConfig` decodes with one silent fallback: any decode error returns `.makeDefault()`. One incompatible field wipes every item, block, label, color, and width the user customized — no warning, no log. Consequences:

- Add new fields as optionals decoded with `decodeIfPresent`, defaulted in `init(from:)` — never as required `decode` keys. Commented precedent: `DropdownEntry.init(from:)` ("参数字段缺省时取默认值，不让整份配置解码失败回落默认配置").
- Never change an existing field's JSON type in place. `DisplayBlock.label` went `String` → `String?` in 518ecb9: synthesized `encode(to:)` omits nil keys, and the decode in app versions before that commit required the key (`decode(String.self)`), so an older app reading a newer config throws on every block and falls back to the whole default menu bar. Type changes break both directions (old app ↔ new config, new app ↔ old config).
- `make test` does not catch decode-compat regressions: package tests use fresh UserDefaults suites, never a real upgrade path. When touching the config schema, feed a pre-change encoded JSON blob to the new model in a unit test (see the label-migration tests added in 518ecb9).

## Legacy data migrates in init(from:), not via a schema version

There is no config version field. Shape changes are handled per key with `try?` (the legacy `[DropdownSection]` `dropdown` branch in `MenuBarConfig.init(from:)`), and legacy *values* are normalized on decode (`Metric.isLegacyDefaultLabel` plus the clock `zhAutoLabel` check from 518ecb9: a stored label equal to the metric default in any language means "not customized" and migrates to nil so it follows the UI language). Follow that pattern before inventing a version field.
