# T001: Audit Quickshell Core State & IPC Logic

- **Mode**: `READ-ONLY`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `research`
- **Workspace**: `inherit`
- **Depends On**: `-`

## Goal
Perform a deep read-only logic audit of all Quickshell root singletons, `shell.qml`, `Ipc.qml`, and `qmldir` at HEAD `d005731` to identify state-machine defects, async `Process`/timer races, IPC contract mismatches, and regressions in recent compatibility patches.

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/logic-audit/plan/PLAN.md`
- Relevant files (31 files, 12,175 lines total):
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/qmldir` (lines 1-49: singleton registration)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/shell.qml` (lines 1-645: root entry, lock/idle/notification wiring, PAM diagnostics)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/Ipc.qml` (lines 1-1574: IPC targets, `wpctl`/`pactl` OSD parsing lines 876-920, session/launcher/clipboard/dock/switcher handlers)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/ShellState.qml` (lines 1-177: `focusedScreen`/`liveScreen`, active panel mutual exclusion)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/LockState.qml` (lines 1-507: PAM auth flow, lock/unlock state machine, PAM probe)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/IdleState.qml` (lines 1-291: idle timers, inhibit, DPMS/suspend/lock transitions)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/SessionState.qml` (lines 1-57: `loginctl`/session actions)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/DockState.qml` (lines 1-2278: pinned/running app matching, multi-pass `IconFallback` resolution, window tracking)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/LauncherState.qml` (lines 1-270: search, filtering, launch dispatch)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/AppRegistry.qml` (lines 1-295: desktop entry indexing, `_exeMap`, `IconFallback` integration)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/AppLauncher.qml` (lines 1-104)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/DesktopAppConfig.qml` (lines 1-571)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/ClipboardState.qml` (lines 1-314: `cliphist`, sensitive-content heuristic lines 63-160, masking/clear)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/NetState.qml` (lines 1-174: NM availability/diagnostics) & `/home/xthintain/gitRepo/clarity-shell/quickshell/NetBus.qml` (lines 1-226) & `/home/xthintain/gitRepo/clarity-shell/quickshell/NetConfig.qml` (lines 1-1344)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/PowerState.qml` (lines 1-316: PPD diagnostics/profiles) & `/home/xthintain/gitRepo/clarity-shell/quickshell/PowerBus.qml` (lines 1-171) & `/home/xthintain/gitRepo/clarity-shell/quickshell/PowerProfileBridge.qml` (lines 1-24)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/AudioState.qml` (lines 1-292) & `/home/xthintain/gitRepo/clarity-shell/quickshell/AudioBus.qml` (lines 1-158: `wpctl` vs `pactl` fallback lines 85-130)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/NotificationStore.qml` (lines 1-670: notification server lifecycle, history, timeouts)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/IconFallback.qml` (lines 1-249: XDG filesystem icon resolution, caching, async scan)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/TrayState.qml` (lines 1-216) & `/home/xthintain/gitRepo/clarity-shell/quickshell/TrayMenuState.qml` (lines 1-141)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/SwitcherState.qml` (lines 1-230)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/ScreenshotState.qml` (lines 1-335)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/OsdState.qml` (lines 1-78)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/Theme.qml` (lines 1-414), `/home/xthintain/gitRepo/clarity-shell/quickshell/KittyTheme.qml` (lines 1-77), `/home/xthintain/gitRepo/clarity-shell/quickshell/Motion.qml` (lines 1-15)

## Owned Paths (Strict Scope)
- Allowed to modify (READ-ONLY task — empty):
  - `none`
- Audited Paths (primary finding ownership):
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/*.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/qmldir`
- Forbidden / Non-goals:
  - Do NOT audit `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/*.qml` or `/home/xthintain/gitRepo/clarity-shell/quickshell/components/*.qml` as primary targets (owned by `T002`; note cross-file caller assumptions in `RISKS_OR_NOTES` only if needed).
  - Do NOT create, edit, or delete any file in the repository.
  - Do NOT run `git commit`, `git push`, or restart live Quickshell/Hyprland processes.

## Implementation / Research Steps
1. Verify `qmldir` against all root singletons (`pragma Singleton`) and `shell.qml` imports/instantiations to catch missing registrations, broken relative paths, or circular singleton initialization dependencies.
2. Audit `LockState.qml`, `IdleState.qml`, `SessionState.qml`, and `ShellState.qml`:
   - Trace lock/unlock transitions, PAM probe failure/retry states, failed-attempt lockout/backoff, and `focusedScreen`/`liveScreen` fallback when monitors hotplug or `Quickshell.screens` becomes empty/stale.
   - Trace `IdleState` timer reset/inhibit races (e.g., locking while DPMS/suspend timers are mid-flight) and `SessionState` `loginctl` vs fallback command handling.
3. Audit `Ipc.qml` and `shell.qml`:
   - Check all IPC method signatures, argument validation, shell command construction (quoting/injection risks in `sh -c` strings), and race conditions when IPC toggles arrive rapidly.
   - Specifically inspect `wpctl` vs `pactl` fallback and `_pactlRead` output parsing (`Ipc.qml` lines 876-920) + `AudioBus.qml` / `AudioState.qml`.
4. Audit async `Process` / `Timer` / JSON parsing re-entrancy across `DockState.qml`, `LauncherState.qml`, `AppRegistry.qml`, `ClipboardState.qml`, `NetState.qml`, `NetBus.qml`, `PowerState.qml`, `PowerBus.qml`, `NotificationStore.qml`, `IconFallback.qml`, `TrayState.qml`, `TrayMenuState.qml`, `SwitcherState.qml`, and `ScreenshotState.qml`:
   - Check overlapping `Process` invocations (missing `running = false` / queue / generation token checks), stdout buffering partial-chunk bugs (`SplitParser` vs `StdioCollector`), stale callback mutations after state reset, and `JSON.parse` without `try/catch`.
   - Specifically inspect `ClipboardState.qml` sensitive-content heuristic (false negatives/positives, binary vs text handling, clear/delete race), `IconFallback.qml` async scan + `AppRegistry`/`DockState` re-resolution signal races, `DockState.qml` window-matching passes and stale toplevel references, and `NotificationStore.qml` ID collisions or leak/eviction logic.
5. Check `Theme.qml`, `KittyTheme.qml`, `NetConfig.qml`, `DesktopAppConfig.qml`, `AppLauncher.qml`, `OsdState.qml`, `PowerProfileBridge.qml`, and `Motion.qml` for edge cases (missing theme/config files, division by zero, unguarded property reads).
6. For every candidate defect, re-read the exact lines to confirm no upstream guard blocks the trigger, then verify all reported file paths and line numbers in the Verification Gate.

## Verification Gate
- `git status --short` -> expected: exit `0`, zero modified/untracked files outside `docx/logic-audit/`.
- Re-verify every reported finding's `abs_path:line` and quoted symbol via `sed -n '<start>,<end>p' <abs_path>` (or `rg -n` on `quickshell/*.qml`) -> expected: exit `0`, 100% of cited paths, symbols, and line numbers match HEAD `d005731`.
- Optional read-only syntax check (only if `qmllint` or `qs` exists without modifying files): `command -v qmllint >/dev/null && qmllint /home/xthintain/gitRepo/clarity-shell/quickshell/*.qml || true` -> note any tool output without treating lint noise as logic bugs.

## Blocker Policy
If blocked by unreadable files, permissions, or missing tools needed for read-only inspection, stop and return `STATUS: BLOCKED` with exact error output.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: `none`
- `FINDINGS`: Structured list/table with `ID` (`T001-01`, ...), `Severity` (`P0`/`P1`/`P2`/`P3`), `Location` (`<abs_path>:<line>`), `Mechanism / Trigger`, `Impact`, and `Recommended Fix`
- `SUMMARY`: 1–3 bullets with severity breakdown and top `file:line` references
- `VERIFICATION`: command(s), exit code, pass/fail summary
- `RISKS_OR_NOTES`: out-of-scope observations (e.g., panel/component caller issues for `T002`)
