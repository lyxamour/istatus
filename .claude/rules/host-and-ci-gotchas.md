# Host and CI gotchas

Facts no config file states. Each one cost a debugging round on 2026-11-30 ~ 12-03.

## Host state belongs to the user

Tests run on the user's own Mac. When a test fails because of host state (a mounted disk image, a running `/Applications/istatus.app`, a busy process), report the state and the fix you propose; change host state (`hdiutil detach`, `kill`, quitting apps, mounts) only with authorization that names that exact action. An agent once ran `hdiutil detach /dev/disk4` unasked to make a disk test pass.

- `make install` and `Scripts/build-release.sh` (Release) produce `build/release/istatus.dmg`; opening it mounts a disk image. `DiskReaderIntegrationTests` now skips disk images via `isDiskImage` (IORegistry `Physical Interconnect Location == "File"`); other virtual disks are untested and may still skew drive counts.
- Any `UserDefaults(suiteName:)` in tests or tools must start with `NSTemporaryDirectory()`, as `AppSettingsTests::makeSettings` does. A plain suite name writes into `~/Library/Preferences`, and cfprefsd writes the empty plist back after tearDown deletes it (2026-12-01: 1232 leaked `test-<UUID>.plist`). Before finishing a change to tests, `grep -rnE 'suiteName( *=|:) *"[^"]' IstatusCore/Tests Modules/*/Tests` must print nothing.

## UI tests (`istatusUITests`)

`make test` runs only the Swift package tests (`IstatusCore` + `Modules/*`); it does not build `App/Sources`. For app source changes, build the app separately and report that result separately from package tests. For visual changes, report whether the resulting UI was inspected. UI tests run separately:

```sh
xcodebuild test -project istatus.xcodeproj -scheme istatus -configuration Debug \
  -derivedDataPath build/debug/DerivedData -destination 'platform=macOS' \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=YES -only-testing:istatusUITests/StatusBarUITests
```

- Never use `typeText`/`typeKey` in UI tests. Before synthesizing keys, testmanagerd switches the system input source at the TIS level (its binary imports `TISEnableInputSource`/`TISSelectInputSource`; app-side `allowedInputSourceLocales` cannot block it), which triggers the "允许 testmanagerd 启用 微信输入法" authorization prompt. While the prompt is up, its host — a residual System Settings process — activates and takes key focus, so istatus loses key and transient popovers close per standard AppKit behavior (~1 s). This faked a product bug (#206 "popover closes by itself after typing", 5 instrumented rounds on 2026-12-02~03): real keystrokes via `osascript keystroke` go through the user's actual IME, leave the popover open, and disproved it. To feed text into a UI test, pass it through the `launchApp` config seam instead; for manual verification use `osascript keystroke`/CGEvent, which do not switch input sources. The workaround is documented at `App/Tests/istatusUITests/StatusBarUITests.swift::testAddClockBlockWithCountryAndDropdownEntry` and the r206 diagnostic record in `.scratch/research/r206-诊断/`.
- Check `automationmodetool` first. Since 2026-12-01 this machine reports `This device DOES NOT REQUIRE user authentication to enable Automation Mode.` (user ran `sudo automationmodetool enable-automationmode-without-authentication`), and a background run passed 3/3 with `** TEST SUCCEEDED **`.
- If it reports `requires user authentication`, a background run fails with EXIT=65 `Timed out while enabling automation mode.`; retrying does not help. Hand the command to the user to run with `!` in the prompt box.
- The installed `/Applications/istatus.app` shares bundle id `com.istatus.app` with the test build; a running copy skews status-item counts and steals clicks. It relaunches on its own between runs (2026-12-01: quit pid 11386, 40 min later pid 90286 was running and 3 UI tests failed). Check `pgrep -fl /Applications/istatus.app` before **every** UI run, so ask for authorization to quit it before each run and reopen once at the end; a quit-once grant was not enough.
- Settings-editing UI tests launch through `StatusBarUITests::launchApp`, which passes the DEBUG-only `-istatus.defaultsSuite` / `-istatus.uitest.menubarConfig` seam; why `-menubar.config` and absolute-path suites fail is commented at `IstatusCore/Sources/IstatusCore/AppSettings.swift::shared`. Runs leave `~/Library/Preferences/com.istatus.app.uitest.plist`.
- SwiftUI views with `opacity(0)` (coverflow far-cards) drop out of the accessibility tree: `XCUIElement` queries for their text fail even though the view is on screen (found 2026-12-05 with the theme-picker far-card sample assertions). Assert only visible cards, or drive the assertion through the model seam instead of querying a hidden view.

## Status-item popover behavior

Popover close bugs (outside click, app switch, close-then-reopen) appear only while istatus is **not frontmost**; the mechanism is commented at `App/Sources/istatus/main.swift::popoverDidShow`.

- `XCUIElement.click` activates istatus first and masks these bugs. Click by screen coordinate from a frontmost Finder, as `StatusBarUITests::testStatusItemClickClosesPopoverWhenNotFrontmost` does. An `NSApp.activate` in a toggle path masks them the same way.
- Manual check on the installed app: post real `CGEvent` clicks with Finder frontmost, then count istatus windows in `CGWindowListCopyWindowInfo` (popover = layer 25). The status item's own window is absent from that list.
- `testStatusItemClickClosesPopoverWhenNotFrontmost` flaked once (2026-12-01, spurious global mouseDown during XCUITest event synthesis). Rerun once; a second failure is a real regression.
- Hover-to-open changes need a behavioral check across ordinary menu-bar refreshes: keep the pointer on one item for 3 seconds, move away before the deadline, move between items, and click while a timer is pending. Check the real menu bar as well as the build; the implementation in `App/Sources/istatus/main.swift::refreshMenuBar` keeps each tracking area for the button's lifetime, and `AppDelegate::mouseExited` cancels only the matching item's timer. The 4968700 session found both lifecycle hazards in review, but did not test actual pointer behavior.

## Gamma tables reset when the setting process exits

`CGSetDisplayTransferByTable` dims system-wide (a child process reads the dimmed table), but WindowServer restores the default table as soon as the process that set it exits (verified 2026-12-05, macOS 27.2). A one-shot CLI cannot leave a display dimmed; only a long-lived process (istatus itself) can hold a gamma dim. Also: the "query table length first" form `CGGetDisplayTransferByTable(display, 0, nil, nil, nil, &count)` fails on this OS — pass a fixed capacity (tables are 1024 entries) instead. Implementation: `Modules/Brightness/Sources/Brightness/GammaBridge.swift`.

## Unit-test coverage

`make test` has no coverage wiring; measure per package with SwiftPM (recipe verified 2026-12-05 on Modules/Brightness; same shape for IstatusCore):

```sh
swift test --package-path Modules/Brightness --enable-code-coverage
xcrun llvm-cov report Modules/Brightness/.build/debug/BrightnessTests.xctest/Contents/MacOS/BrightnessTests \
  -instr-profile=Modules/Brightness/.build/debug/codecov/default.profdata Modules/Brightness/Sources
```

Expectation (user-set 2026-12-05): when whole-machine/UI testing is waived, unit-testable code targets ≥95% line coverage in the isolated test run. Hardware-bound paths (DDC/DisplayServices calls, GammaBridge CG calls) are exempt; cover the pure math around them instead.

## A piped `git push` hides its result

Piping `git push` through `tail`/`head` loses the exit code in the pipe, so a failed push can read as success (2026-12-05). Judge a push by the outer exit code only:

```sh
git push origin master > push.log 2>&1; echo EXIT=$?
```

Output text alone is not success evidence; `EXIT=0` is (confirm the remote head with `git ls-remote origin master` when it matters).

## gitnexus index

`.gitnexus/meta.json` `lastCommit` lags `HEAD` (2026-12-01: index at `de2a538`, HEAD `24e00a5`). Swift types added since are missing: `impact` returned `Target 'CombinedCard' not found`. Compare `lastCommit` with `git rev-parse HEAD`; when they differ, run `gitnexus analyze` or confirm callers with `grep -rn <Symbol> App IstatusCore Modules`.

## GitHub Actions

- `pr-agent.yml` is triggered by `workflow_run`, which always uses the workflow file from the default branch (`master`). Edits to `pr-agent.yml` inside a PR take effect only after merge, so a PR that fixes pr-agent cannot pass its own pr-agent check. Land pr-agent fixes on `master` first. Source: https://docs.github.com/en/actions/writing-workflows/choosing-when-your-workflow-runs/events-that-trigger-workflows#workflow_run
- PR runs read caches from their own ref and from `master` only; a cache warmed on another branch is invisible.
- `pr.yml` sets `concurrency` with `cancel-in-progress: true` (group `pr-<PR number || ref>`): a new push to the same PR or `master` cancels the previous run, so an older run showing `cancelled` with real steps completed just means it was superseded, not failed. Judge CI by the run for the latest commit; list runs with `gh run list --limit` and match the head SHA — the `?head_sha=` API filter has been observed to return an empty list for runs that do exist (suspected list lag; 推测, one occurrence 2026-12-03, not reproduced).
- `build-test` cancelled after ~15 min with 0 steps is a hosted macOS capacity shortage, not a code failure; the run annotation reads `The job was not acquired by Runner of type hosted even after multiple attempts`. Check with `gh run view <id> --json jobs --jq '.jobs[]|{name,conclusion,steps:(.steps|length)}'` (output `{"conclusion":"cancelled","name":"build-test","steps":0}`). Rerun once (596bbc4 passed on attempt 2); if it fails again, report it to the user as unverified rather than looping (2da5df7 failed 3 attempts; user chose to stop).
- `master` protection requires `build-test` and `pr-agent`. Read the live state before planning a push: `gh api repos/lyxamour/istatus/branches/master/protection --jq '{admins:.enforce_admins.enabled,checks:.required_status_checks.contexts}'`.
