# Host and CI gotchas

Facts no config file states. Each one cost a debugging round on 2026-11-30 ~ 12-01.

## Host state belongs to the user

Tests run on the user's own Mac. When a test fails because of host state (a mounted disk image, a running `/Applications/istatus.app`, a busy process), report the state and the fix you propose; change host state (`hdiutil detach`, `kill`, quitting apps, mounts) only with authorization that names that exact action. An agent once ran `hdiutil detach /dev/disk4` unasked to make a disk test pass.

- `make install` and `Scripts/build-release.sh` (Release) produce `build/release/istatus.dmg`; opening it mounts a disk image. `DiskReaderIntegrationTests` now skips disk images via `isDiskImage` (IORegistry `Physical Interconnect Location == "File"`); other virtual disks are untested and may still skew drive counts.

## UI tests (`istatusUITests`)

`make test` runs only the Swift package tests (`IstatusCore` + `Modules/*`). UI tests run separately:

```sh
xcodebuild test -project istatus.xcodeproj -scheme istatus -configuration Debug \
  -derivedDataPath build/debug/DerivedData -destination 'platform=macOS' \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=YES -only-testing:istatusUITests/StatusBarUITests
```

- Check `automationmodetool` first. Since 2026-12-01 this machine reports `This device DOES NOT REQUIRE user authentication to enable Automation Mode.` (user ran `sudo automationmodetool enable-automationmode-without-authentication`), and a background run passed 3/3 with `** TEST SUCCEEDED **`.
- If it reports `requires user authentication`, a background run fails with EXIT=65 `Timed out while enabling automation mode.`; retrying does not help. Hand the command to the user to run with `!` in the prompt box.
- The installed `/Applications/istatus.app` shares bundle id `com.istatus.app` with the test build and skews status-item counts. Quitting it before the run and reopening after needs authorization.

## GitHub Actions

- `pr-agent.yml` is triggered by `workflow_run`, which always uses the workflow file from the default branch (`master`). Edits to `pr-agent.yml` inside a PR take effect only after merge, so a PR that fixes pr-agent cannot pass its own pr-agent check. Land pr-agent fixes on `master` first. Source: https://docs.github.com/en/actions/writing-workflows/choosing-when-your-workflow-runs/events-that-trigger-workflows#workflow_run
- PR runs read caches from their own ref and from `master` only; a cache warmed on another branch is invisible.
- `master` protection requires `build-test` and `pr-agent`. Read the live state before planning a push: `gh api repos/lyxamour/istatus/branches/master/protection --jq '{admins:.enforce_admins.enabled,checks:.required_status_checks.contexts}'`.
