# istatus

## Agent skills

### Issue tracker

Issues live in this repo's GitHub Issues (`lyxamour/istatus`), accessed with the `gh` CLI. See `docs/agents/issue-tracker.md`.

### Triage labels

The five canonical triage roles; label strings in `docs/agents/triage-labels.md`.

### Host, UI tests, CI

Before changing host state to make a test pass, writing tests that use `UserDefaults` suites, running UI tests, measuring unit-test coverage, verifying status-item popover behavior, trusting gitnexus results, judging a failed CI run, verifying that a push landed, or editing `.github/workflows/`, read `.claude/rules/host-and-ci-gotchas.md`.

### Localization

Before adding or moving localized strings, editing `L10n.swift` or `IstatusCore` resources, writing tests that assert translated or Chinese text, or formatting localized strings with `%@`/`%lld` placeholders, read `.claude/rules/l10n-gotchas.md`.

### Config schema evolution

Before adding a field to or changing a field's type in `menubar.config` (or any persisted config JSON), migrating legacy config values, or debugging a "settings reset to defaults" report, read `.claude/rules/config-compat-gotchas.md`.

### App build and parallel lanes

Before adding, renaming, or deleting App source files, running `xcodebuild` against `istatus.xcodeproj`, fixing a `type-check in reasonable time` error, diagnosing a package test failure while parallel agents share the working tree, or dispatching/auditing work against a list of App source files, read `.claude/rules/build-gotchas.md`.

### Domain docs

Single-context: root `GLOSSARY.md` + `docs/adr/`. See `docs/agents/domain.md`.

When finalizing a spec or ADR, compare the entire document against the latest ticket resolution comments and user answers. Check every occurrence of changed values, units, UI defaults, and acceptance criteria; resolve contradictions before declaring it final.
