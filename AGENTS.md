# istatus

## Agent skills

### Issue tracker

Issues live in this repo's GitHub Issues (`lyxamour/istatus`), accessed with the `gh` CLI. See `docs/agents/issue-tracker.md`.

### Triage labels

The five canonical triage roles; label strings in `docs/agents/triage-labels.md`.

### Host, UI tests, CI

Before changing host state to make a test pass, writing tests that use `UserDefaults` suites, running UI tests, measuring unit-test coverage, verifying status-item popover behavior, trusting gitnexus results, judging a failed CI run, or editing `.github/workflows/`, read `.claude/rules/host-and-ci-gotchas.md`.

### Domain docs

Single-context: root `GLOSSARY.md` + `docs/adr/`. See `docs/agents/domain.md`.

When finalizing a spec or ADR, compare the entire document against the latest ticket resolution comments and user answers. Check every occurrence of changed values, units, UI defaults, and acceptance criteria; resolve contradictions before declaring it final.
