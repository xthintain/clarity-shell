# T004: Audit Quickshell Fallback, Plugin Hot-Reload Resync & Live Status Integration

- **Mode**: `READ-ONLY`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `self` (selected so read-only CLI checks like `hyprctl` and `stat` can run; zero edits permitted)
- **Workspace**: `inherit`
- **Depends On**: `-`

## Goal
Produce a complete, evidence-backed `READ-ONLY` audit of `quickshell/DockState.qml`, `quickshell/ShellState.qml`, and `quickshell/Ipc.qml` regarding `clarity-wm` absence/hot-reload fallback, `minimized` state loss/resync, silent command failures, and live update status watching.

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/wm-updater-takeover-audit/plan/PLAN.md`
- Disjoint Read Scope:
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/DockState.qml` (focus on `L580–950`, `L1735–2258`, and optimistic state helpers `_optimisticMarkMinimized`/`_optimisticMarkRestored`/`_optimisticMarkClosed`/`_enqueueHypr`/`refreshMinimized`)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/ShellState.qml` (lines 1–234, especially `L96–150` `updates-status.json` `FileView` and `L193–215` `launchNativeApp`)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/Ipc.qml` (WM/dock/shell/settings/reload IPC handlers)
  - Read-only reference check of `quickshell/panels/Dock.qml` / `quickshell/shell.qml` ONLY where directly consuming `_clarityWmAvailable`, `minimizedClients`, `pendingUpdatesCount`, or `clarity-wm` signals.

## Owned Paths (Strict Scope)
- Allowed to modify:
  - `(none — strictly READ-ONLY audit)`
- Forbidden / Non-goals:
  - Do NOT edit, create, or delete any file in the workspace (including `docx/`).
  - Do NOT dispatch `hyprctl clarity ...`, `qs ipc call ...`, restart `quickshell`, `git commit`, or `git push`.
  - Do NOT audit `scripts/clarity-wm-ensure.sh` (`T001`), `scripts/clarity-updater` (`T002`), or `plugins/clarity-wm/` C++ internals (`T003`).

## Research Steps
1. Read `quickshell/DockState.qml` around `clarity-wm` polling, fallback, command queue, and optimistic updates (`L580–950`, `L1735–2258`, plus `_enqueueHypr`, `_optimisticMark*`, `refreshMinimized`, and `_pollStartSeq`/`_mutationSeq` definitions):
   - **Cold-start / hot-reload transition & `_clarityWmAvailable` flapping**: Trace what happens during `clarity-wm-ensure.sh --reload-if-rebuilt` (window between `hyprctl plugin unload` and `hyprctl plugin load`, or startup before `clarity-wm-ensure.sh` background step finishes):
     - `minPoll` (`hyprctl clarity windows`) fails -> `_applyClarityWindows` sets `root._clarityWmAvailable = false` and starts `fallbackPoll` (`hyprctl clients -j`).
     - `_applyFallbackClients` wipes `root.minimizedClients = []`, `root._minimizedAddrs = ({})`, and sets `minimized: false, maximized: false` on all `allList` entries (`L737–759`).
     - When `clarity-wm.so` loads (`PLUGIN_INIT`), does `DockState` receive any `Hyprland.rawEvent`? Check `Connections { target: Hyprland; onRawEvent ... }` (`L788–810`): if `PLUGIN_INIT` emits no `claritywm` event, `DockState` stays on stale fallback state until the 30s safety-net timer (`L833`) or an unrelated window event!
   - **Unconditional `hyprctl clarity` calls & silent failure**:
     - Check `minimizeAll()` (`L2069`), `restoreMinimized()` (`L1756`), `restoreLastOnActiveWs()` (`L1782`), and `restoreAllMinimized()` (`L1846`): none check `root._clarityWmAvailable`, all call `root._enqueueHypr(["hyprctl", "clarity", ...])` and immediately mutate UI state via `_optimisticMarkMinimized` / `_optimisticMarkRestored`. Check what `_enqueueHypr` does when `hyprctl clarity ...` returns non-zero (silent discard vs error logging/notification/rollback).
   - **`_pollStartSeq !== _mutationSeq` staleness & race**:
     - Trace `_pollStartSeq` vs `_mutationSeq` (`L634`, `L717`) and `minRefreshTimer` (`35ms`) vs `settledRefreshTimer` (`260ms`): can rapid `minimizeAll` / `activateApp` or `hyprQueueProc` drop or delay real state updates, or leave optimistic state desynced if `clarity-wm` rejects/fails an action?
   - **`allClients` vs `Hyprland.toplevels` desync**: Check `toplevelsForClients` (`L603`) and `hasVisibleOnActiveWs` / `isRunning` when `_clarityWmAvailable` flips or `allClients` contains stale/unnormalized addresses.
2. Read `quickshell/ShellState.qml` (`L1–234`) and `quickshell/Ipc.qml`:
   - Audit `updatesFile` (`FileView` on `updates-status.json`, `L134–145`): behavior on missing file at boot, atomic rename (`os.replace` in `clarity-updater` -> inode swap: does `FileView` `watchChanges: true` reliably detect `os.replace` vs in-place write?), and `updatesCheckedAt` / `pendingUpdatesCount` stale state on `onLoadFailed`.
   - Audit `Ipc.qml` for any `dock` / `core` / `shell` reload handlers interacting with `clarity-wm` or `ShellState`.
3. Classify every confirmed finding (`P0`–`P3`) with `file:line`, failure scenario, empirical proof, and minimal recommended fix direction.

## Verification Gate
- `hyprctl clarity ping 2>&1 || true` and `hyprctl clarity windows 2>&1 | head -n 20 || true` -> expected: read-only check of live IPC output format vs `DockState.qml` parser expectations.
- `stat -c '%n %Y %s' ~/.local/state/clarity/updates-status.json 2>&1 || true` -> expected: verify live `updates-status.json` presence/permissions read-only.
- `rg -n "_clarityWmAvailable|_optimisticMark|_enqueueHypr|_pollStartSeq|_mutationSeq" quickshell/` -> expected: verify all callers/consumers across `quickshell/`.
- `git status --short` -> expected: no new modifications to any repo files.

## Blocker Policy
If a command or file needed for read-only inspection is missing or inaccessible, report `STATUS: BLOCKED` with exact error output; never modify files.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: `none`
- `FINDINGS`: list of findings, each containing:
  - `ID` & `Severity` (`P0` | `P1` | `P2` | `P3`)
  - `Location` (`file:line`)
  - `Title` & `Failure Scenario`
  - `Empirical Proof` (exact code trace or read-only command output)
  - `Minimal Fix Direction`
- `VERIFICATION`: exact command(s), exit code, and observed output summary
- `RISKS_OR_NOTES`: boundary observations for `T001`/`T002`/`T003`
