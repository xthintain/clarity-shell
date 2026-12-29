# T004: Remediate Quickshell Fallback Guards, Recovery, `ShellState` & `shell.qml` Theme Sync

- **Mode**: `EDIT`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `self`
- **Workspace**: `inherit`
- **Depends On**: `-`

## Goal
Harden `quickshell/DockState.qml`, `quickshell/ShellState.qml`, `quickshell/Ipc.qml`, and `quickshell/shell.qml` so Dock WM actions fail safely when `clarity-wm` is unavailable, recover automatically via `claritywm>>ready` and bounded backoff probing, preserve `updates-status.json` across transient failures, and re-sync native titlebar themes on plugin availability rising edge (`T004-F1`..`T004-F8` + `shell.qml`).

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/wm-updater-takeover-fixes/plan/PLAN.md` (Contract 3)
- Audit findings: `/home/xthintain/gitRepo/clarity-shell/docx/wm-updater-takeover-audit/runs/2026-12-29T00-14-35/T004-report.md`
- Relevant files:
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/DockState.qml` (lines 160-185: `hyprQueueProc`; lines 610-850: `_applyClarityWindows`, `_applyFallbackClients`, `onRawEvent`, timers, `refreshMinimized`; lines 1745-1890 & 2050-2175: `restore*`, `focusAddress`, `minimizeAll`, `close*`, `quitApp`)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/ShellState.qml` (lines 95-145: `_parseUpdatesStatus`, `updatesFile`; lines 215-234: `toggleOnly`)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/Ipc.qml` (lines 180-195, 1455-1565: `dock.dynamicState`, `settings`)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/shell.qml` (lines 468-496: `syncBarTheme`, `Theme` `Connections`)

## Owned Paths (Strict Scope)
- Allowed to modify:
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/DockState.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/ShellState.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/Ipc.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/shell.qml`
- Forbidden / Non-goals:
  - Do NOT modify `plugins/clarity-wm/**`, `hypr/**`, `scripts/**`, or `docx/**`.
  - Do NOT restart `quickshell` or modify live user session state.
  - Do NOT run `git commit`, `git push`, or alter remotes.

## Implementation Steps
1. **`DockState.qml` availability guards & `hyprQueueProc` error handling (`T004-F1`, `T004-F6`, `T004-F7`)**:
   - Gate `minimizeAll`, `restoreMinimized`, `restoreLastOnActiveWs`, and `restoreAllMinimized` at entry with `if (!root._clarityWmAvailable) return false;` (no `hyprctl clarity` dispatch, no `bounce`, no `_pendingMinimizeUntil`, no optimistic state mutation). Also guard `restoreLastOnActiveWs` so it returns `false` without dispatching when `best === null` (`T004-F7`).
   - Attach `stderr: StdioCollector { id: hyprQueueErr }` to `hyprQueueProc` and check `onExited: function(code)`: if `code !== 0`, log `code` + `hyprQueueErr.text`, clear `_pendingMinimizeUntil`, and trigger `minRefreshTimer.restart()` immediately (`T004-F1`, `T004-F6`).
   - Remove dead `_minimizedAddrs` property and all assignments to it; normalize lowercase in `_normalizedAddress` (`s.toLowerCase()`) (`T004-F7`).
2. **`DockState.qml` `claritywm>>ready` handling, bounded backoff probe, sequence ordering & fallback `active` (`T004-F2`, `T004-F3`, `T004-F5`)**:
   - Keep `name === "claritywm"` in `onRawEvent` triggering `minRefreshTimer.restart()`.
   - Add a bounded backoff probe `Timer` (intervals `1000` -> `2000` -> `5000` ms) active whenever `!root._clarityWmAvailable` (NOT gated on `!LockState.locked`), resetting back to `1000ms` and stopping once `root._clarityWmAvailable` becomes `true` (`T004-F2`).
   - In `_applyClarityWindows(code, text)`: check `_pollStartSeq !== _mutationSeq || hyprQueueProc.running || root._hyprQueue.length > 0` before treating a transient failure or stale poll as unavailable, and ensure `root._minRefreshQueued` is drained/cleared on early returns in both `_applyClarityWindows` and `_applyFallbackClients` (`T004-F3`).
   - In `_applyFallbackClients`, populate `active` accurately (e.g., `c.focusHistoryID === 0` or matching `Hyprland.activeToplevel`) instead of hardcoding `false` (`T004-F5`).
3. **`ShellState.qml` & `Ipc.qml` hardening (`T004-F4`, `T004-F7`, `T004-F8`)**:
   - In `ShellState.qml`:
     - Preserve prior `pendingUpdatesCount` / `updatesCheckedAt` on transient `updatesFile` `onLoadFailed(error)` (only reset if clearly absent/permanently missing, and log unexpected errors via `console.warn`).
     - Add a 60s recovery reload `Timer` (`running: state._updatesStatusPath !== ""`, `repeat: true`) calling `updatesFile.reload()` so atomic `rename` swaps or boot-delayed files are always picked up.
     - Tighten integer parsing in `_parseUpdatesStatus` (validate `/^\d+$/` or non-negative integer before `Number`/`parseInt`).
     - Reconcile `toggleOnly("settings")` semantics (`T004-F8`).
   - In `Ipc.qml`:
     - Expose `clarityWmAvailable: DockState._clarityWmAvailable` in `dock.dynamicState()` (`T004-F7`).
4. **`shell.qml` rising-edge `syncBarTheme()`**:
   - In `quickshell/shell.qml`, add a `Connections` on `DockState` (`property bool _lastClarityWmAvailable: false` or tracking rising edge in `on_ClarityWmAvailableChanged`): when `DockState._clarityWmAvailable` transitions `false -> true`, call `root.syncBarTheme()`.

## Verification Gate
- Run QML static checks: `qmllint quickshell/DockState.qml quickshell/ShellState.qml quickshell/Ipc.qml quickshell/shell.qml` (if `qmllint` or `qt6-qmllint` is installed; otherwise JS/QML brace/syntax validation via python/node) -> expected: exit `0` (no syntax errors introduced).
- Run `rg` checks:
  - `rg -n "_minimizedAddrs" quickshell/` -> expected: zero matches.
  - `rg -n "_clarityWmAvailable|claritywm|syncBarTheme" quickshell/DockState.qml quickshell/Ipc.qml quickshell/shell.qml` -> expected: confirms all 4 methods gated, `clarityWmAvailable` exposed in `dynamicState`, and rising-edge `syncBarTheme()` wired.

## Blocker Policy
If blocked by missing dependencies, permissions, ambiguity, or failures outside owned paths, stop and return `STATUS: BLOCKED` with exact error output.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: list of absolute paths (or `none`)
- `SUMMARY`: 1–3 bullets with `file:line` references
- `VERIFICATION`: command(s), exit code, pass/fail summary
- `RISKS_OR_NOTES`: out-of-scope observations (untouched)
