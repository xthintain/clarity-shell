# T004: Re-Audit Quickshell Fallback, Resync & Theme Sync (`402faf2`)

- **Mode**: `READ-ONLY`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `self` (allows read-only CLI checks such as `diff -u`, `hyprctl clarity`, `stat`, and Quickshell log inspection; zero edits permitted)
- **Workspace**: `inherit`
- **Depends On**: `-`

## Goal
Verify prior findings `T004-F1` through `T004-F8` plus the `quickshell/shell.qml` rising-edge `syncBarTheme()` fix in commit `402faf2`, and hunt for new regressions, Contract 3 drift, or repo-vs-deployed runtime drift across `quickshell/{DockState,ShellState,Ipc,shell}.qml`.

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/wm-updater-takeover-reaudit/plan/PLAN.md`
- Baseline audit: `/home/xthintain/gitRepo/clarity-shell/docx/wm-updater-takeover-audit/runs/2026-12-29T00-14-35/T004-report.md`
- Fix spec: `/home/xthintain/gitRepo/clarity-shell/docx/wm-updater-takeover-fixes/plan/PLAN.md`
- Disjoint Read Scope:
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/DockState.qml` (lines 1–2292, focus on `L155–220`, `L615–960`, `L1750–2210`)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/ShellState.qml` (lines 1–258)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/Ipc.qml` (lines 1–1579, focus on `L180–210`, `L1455–1579`)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/shell.qml` (lines 1–657, focus on `L280–520`)
  - Diff reference (read-only): `git show 402faf2 -- quickshell/`

## Owned Paths (Strict Scope)
- Allowed to modify:
  - `(none — strictly READ-ONLY re-audit)`
- Forbidden / Non-goals:
  - Do NOT create, edit, or delete any file in the workspace (including `docx/`).
  - Do NOT run `hyprctl clarity ...` mutating actions, `qs ipc call ...` mutating actions, restart `quickshell`, `git commit`, or `git push`.
  - Do NOT audit `scripts/clarity-wm-ensure.sh` (`T001`), `scripts/clarity-updater` (`T002`), or `plugins/clarity-wm/` / `hypr/hyprland.lua` (`T003`).

## Research Steps
1. Inspect `git show 402faf2 -- quickshell/` and read the modified regions of `quickshell/DockState.qml`, `ShellState.qml`, `Ipc.qml`, and `shell.qml`.
2. Verify each prior finding (`T004-F1`..`T004-F8` + `shell.qml` `syncBarTheme()`) and classify as `FIXED` | `PARTIAL` | `REGRESSED` | `OPEN`:
   - `T004-F1`: `_clarityWmAvailable` guard in `minimizeAll`, `restoreMinimized`, `restoreLastOnActiveWs`, `restoreAllMinimized`, plus `hyprQueueProc` stderr/exit handling (`DockState.qml:164–215`, `L1770–2210`).
   - `T004-F2`: `claritywm` event in `onRawEvent` + `clarityProbeTimer` bounded backoff probe (`1s -> 2s -> 5s`) independent of `LockState.locked` (`DockState.qml:850–900`).
   - `T004-F3`: `_applyClarityWindows` queue-drain/sequence ordering vs `_enterFallbackMode`, and `_minRefreshQueued` cleanup on all paths (`DockState.qml:642–750`).
   - `T004-F4`: `ShellState.qml` `updatesFile` `onLoadFailed` handling (`FileViewError.FileNotFound` vs transient error) + `updatesReloadTimer` (`ShellState.qml:135–175`).
   - `T004-F5`: `_applyFallbackClients` `active` field matching and `special:*` / preview / dock fallback behavior (`DockState.qml:730–780`).
   - `T004-F6`: TOCTOU / non-zero `hyprQueueProc` exit handling for `focusAddress`, `closeWindow`, `closeAppOnWorkspace`, `quitApp` (check if fallback `hyprctl dispatch` retry or clean resync was implemented).
   - `T004-F7`: `Ipc.qml` `clarityWmAvailable` in `dock.dynamicState()`, dead `_minimizedAddrs` removal, lowercase `_normalizedAddress`, `best === null` guard in `restoreLastOnActiveWs`.
   - `T004-F8`: `ShellState.qml` strict integer parsing and `toggleOnly("settings")` reconciliation (`L236+`).
   - `shell.qml` cross-boundary: `on_ClarityWmAvailableChanged` calling `syncBarTheme()` (`shell.qml:471–510`).
3. Hunt specifically for **new regressions & edge cases** in `402faf2`:
   - `hyprQueueProc` (`DockState.qml:164–215`): when `hyprQueueProc` exits non-zero, does it clear `_pendingMinimizeUntil` and drain/continue `_hyprQueue`, or can a stuck queue item or wrong `_pendingMinimizeUntil` state occur? Also check if `minRefreshTimer.restart()` is blocked by `minPoll.running`.
   - `clarityProbeTimer` (`DockState.qml:862+`): trace the backoff step variable (`1000 -> 2000 -> 5000`) — does it reset back to step `0` (`1000ms`) when `_clarityWmAvailable` returns `true` and later drops `false` again? Does `LockState.locked` suppress `refreshMinimized()` inside `refreshMinimized()` itself or only in the 30s safety timer?
   - `_applyClarityWindows` (`DockState.qml:651+`): trace what happens when `minPoll` returns `code !== 0` (plugin unloaded) while `_pollStartSeq !== _mutationSeq` or `hyprQueueProc.running`: can deferral postpone `_enterFallbackMode()` indefinitely or let stale state linger?
   - `_applyFallbackClients` (`DockState.qml:730+`): trace how `active` is matched (e.g. `Hyprland.activeToplevel` vs `c.focusHistoryID === 0` — what if `Hyprland.activeToplevel` is null or `c.address` casing differs?).
   - `ShellState.qml` (`L147–170`): verify whether `FileViewError.FileNotFound` and `FileViewError.toString(error)` are valid QML/Quickshell `0.3.2` symbols at runtime (check live Quickshell log and QML type warnings) and check `toggleOnly("settings")` behavior.
   - `shell.qml` (`L471–510`): verify whether `on_ClarityWmAvailableChanged` fires on initial startup (`false -> true` when `DockState` finishes first `minPoll`), or if `Connections` misses an already-`true` state if `shell.qml` `Component.onCompleted` runs after `DockState`.
4. Check live repo-vs-deployed runtime drift (read-only): `diff -u` `quickshell/{DockState,ShellState,Ipc,shell}.qml` against the deployed `~/.config/quickshell/clarity-shell/` (or `install.sh` target path), and inspect the active Quickshell instance's `log.log` under `/run/user/$(id -u)/quickshell/by-id/`.

## Verification Gate
- `rg -n "_clarityWmAvailable|clarityProbeTimer|_enterFallbackMode|FileViewError|updatesReloadTimer|on_ClarityWmAvailableChanged" quickshell/` -> expected: trace every call site and signal connection.
- `for f in DockState.qml ShellState.qml Ipc.qml shell.qml; do diff -u "quickshell/$f" "$HOME/.config/quickshell/clarity-shell/$f" 2>&1 || true; done` -> expected: verify zero repo-vs-deployed drift (adjust target path if `install.sh` installs elsewhere, checking read-only).
- `ls -lt "/run/user/$(id -u)/quickshell/by-id/" 2>&1 | head -n 10` and `tail -n 60 "/run/user/$(id -u)/quickshell/by-id/"*/log.log 2>&1 || true` -> expected: confirm zero QML/JS runtime warnings or `FileViewError` errors.
- `hyprctl clarity windows 2>&1 | head -n 20 || true` -> expected: read-only check of IPC JSON parity.
- `git status --short` -> expected: `?? docx/wm-updater-takeover-reaudit/` only.

## Blocker Policy
If live Quickshell logs or deployed QML paths are absent, report the exact output and complete static re-audit; report `STATUS: BLOCKED` only if owned source files are unreadable.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: `none`
- `PRIOR_FINDING_STATUS`: table for `T004-F1`..`T004-F8` and `shell.qml` `syncBarTheme()` with columns: `ID`, `Status` (`FIXED` | `PARTIAL` | `REGRESSED` | `OPEN`), `Location` (`file:line`), `Verification Evidence`
- `NEW_FINDINGS`: list of `NEW-T004-N` (or `none`) with `Severity` (`P0`–`P3`), `Location` (`file:line`), `Trigger Scenario`, `Empirical Proof`, `Minimal Fix Direction`
- `CONTRACT_AND_DRIFT_CHECK`: Contract 3 (`claritywm>>ready` + `syncBarTheme()`), repo-vs-deployed QML diff, and live Quickshell `log.log` summary
- `VERIFICATION`: exact commands, exit codes, and observed summaries
