# Build and parallel-lane gotchas

Facts about the App build (`istatus.xcodeproj`) and multi-lane sessions. Each one cost a debugging round (2026-12-05, commit d3a1dc2).

## New App source files need `xcodegen generate`

`istatus.xcodeproj/project.pbxproj` registers each App source file individually (no file-system-synchronized groups) and is generated from the root `project.yml`. A file added under `App/Sources` compiles fine in `swift test` / SwiftPM but is invisible to `xcodebuild -project istatus.xcodeproj` until the project is regenerated. After adding, renaming, or deleting an App source file, run `xcodegen generate` at the repo root before building; a temp generated project elsewhere (`.scratch/laneB-check/`, 2026-12-05) is only a workaround.

## Big SwiftUI bodies time out type-checking

Deeply nested closures inside a large `body` can push the type checker past its limit: `unable to type-check in reasonable time` (MenuBarPage.swift:205, 2026-12-05). The fix is mechanical: extract the nested logic into a private method (`updateBlock(_:in:_:)`). Do not restructure the view logic; extraction alone restores the build.

## Stale DerivedData hides new module files

After new IstatusCore source files are added, `build/debug/DerivedData` can keep serving the old module product, so the new file never compiles and the old symbols are still reported. Clear the DerivedData once when a build behaves as if the new file is absent (wave3, 2026-12-05).

## Candidate file names in plans may not exist

App-layer plans, specs, and dispatch prompts sometimes name source files that were never created (issue-close round, 2026-12-05: 4 candidate filenames absent; the logic actually lives in `App/Sources/istatus/main.swift` / `MenuBarPage.swift`). Before dispatching work or auditing against a file list, `ls App/Sources/istatus/` and anchor each item to a real file — App logic concentrates in a handful of large files, not one file per feature.

## In a parallel-lane session, a test failure may belong to another lane

Lanes share the working tree (worktrees are not used in this repo), so `swift test` on one lane's package also compiles other lanes' in-flight edits. A `type 'X' has no member 'Y'` failure can be another lane's half-finished symbol migration, not your change: laneA's Load/CPU and laneB's MenuBarPage.swift:936 both hit the in-flight removal of `ProbeTarget.defaultTargets` (2026-12-05). Before diagnosing your own diff, check `git status` / `git diff` on the failing file and the symbol's source; if another lane owns the edit, wait for that lane to land and rerun. A symbol migration that crosses packages should complete within one lane or one wave, not straddle them.
