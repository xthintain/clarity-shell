# T003: Remediate Native `clarity-wm` Hot-Reload Safety & `hyprland.lua`

- **Mode**: `EDIT`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `self`
- **Workspace**: `inherit`
- **Depends On**: `-`

## Goal
Implement Contract 2 & 3 hot-reload state preservation and `claritywm>>ready` emission in `plugins/clarity-wm/src/`, fix `PLUGIN_EXIT()`/`PLUGIN_INIT()` lifecycle ordering and drag/titlebar bugs, and harden `hypr/hyprland.lua` keybind fallbacks, Dock bounce gating, and startup logging (`T003-F01`..`T003-F09`).

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/wm-updater-takeover-fixes/plan/PLAN.md` (Contracts 2 & 3)
- Audit findings: `/home/xthintain/gitRepo/clarity-shell/docx/wm-updater-takeover-audit/runs/2026-12-29T00-14-35/T003-report.md`
- Relevant files:
  - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/main.cpp` (lines 33-236: `PLUGIN_INIT`, event listeners, window loop, `PLUGIN_EXIT`)
  - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/state.hpp` (lines 13-119: `STitlebarTheme`, `SClarityWindowEntry`, `SPluginState`)
  - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/wm_core.cpp` (lines 300-340, 455-555: `setMaximized`, `ensureEntry`)
  - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/titlebar.cpp` (lines 349-409: `removeAll`, `setTheme`)
  - `/home/xthintain/gitRepo/clarity-shell/hypr/hyprland.lua` (lines 58-75: `hyprland.start` autostart; lines 548-605: `minimize`, `restore_minimized`, `maximize`, `snap_*`, `snap_direct_*`)

## Owned Paths (Strict Scope)
- Allowed to modify:
  - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/main.cpp`
  - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/state.hpp`
  - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/wm_core.cpp`
  - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/titlebar.cpp`
  - `/home/xthintain/gitRepo/clarity-shell/hypr/hyprland.lua`
- Forbidden / Non-goals:
  - Do NOT overwrite `~/.local/lib/clarity-wm.so`, deploy `hyprland.lua` to `~/.config/hypr/`, or run `hyprctl plugin unload/load`.
  - Do NOT modify `plugins/clarity-wm/src/{compat.hpp,ipc.cpp,snap.cpp,geom_memory.cpp,xwayland_drag.cpp}` unless strictly needed—Wait: those files are NOT in `ownedPaths`; keep all edits strictly within the 5 files above!
  - Do NOT run `git commit`, `git push`, or alter remotes.

## Implementation Steps
1. **Reload marker & snapshot serialization (`T003-F01`, `T003-F02`, `T003-F03`, Contract 2)**:
   - Implement Contract 2 path resolution (`XDG_RUNTIME_DIR` -> `${XDG_RUNTIME_DIR}/clarity-wm-reload.{pending,state.tsv}`, else `/tmp/clarity-wm-reload-<uid>.{pending,state.tsv}`).
   - In `PLUGIN_EXIT()`:
     - Reset all 9 global `ev*` listeners **first** (`evRenderStage`..`evWindowOpen`) before hooks/IPC/decorations teardown (`T003-F06`).
     - Check reload marker existence and mtime freshness (`< 60s`). When fresh, atomically write (`0600` temp file + `rename`) the `.state.tsv` snapshot keyed by `HYPRLAND_INSTANCE_SIGNATURE` and `getpid()`, recording `theme.mode`, `snapEnabled`, `titlebarEnabled`, `titlebarClasses`, `minimizeSeq`, and per-window `addrHex`, `minimized`, `minimizedSeq`, `maximized`, `snappedZone`, `savedBox` (`x,y,w,h`), `savedMonitorName` (escaping tabs/newlines safely).
     - When preserving reload state, **skip** `setHidden(false)`, `setSuspended(false)`, and `backend().setMinimized(false)` on minimized windows; when no fresh reload marker exists, retain existing safe unhide + damage behavior.
   - In `Titlebar::removeAll()` (`titlebar.cpp`): after removing each window decoration, call `g_pDecorationPositioner->onWindowUpdate(win)` (if non-null) and `Compat::damageWindowAndMonitor(win)` (`T003-F06`).
2. **`PLUGIN_INIT()` ordering, drag seeding, guards & `claritywm>>ready` (`T003-F05`, `T003-F08`, `T003-F09`, Contract 3)**:
   - Perform `__hyprland_api_get_hash()` vs `__hyprland_api_get_client_hash()` check **before** `g_state.handle = handle;` (`T003-F09`).
   - Load & immediately unlink the `.state.tsv` snapshot (and `.pending` marker) if fresh (`< 60s`) and matching `HYPRLAND_INSTANCE_SIGNATURE` + `getpid()`. Restore `g_state.snapEnabled`, `g_state.titlebarEnabled`, `g_state.titlebarClasses`, `Titlebar::setTheme(mode)`, and `g_state.minimizeSeq`.
   - Seed `g_state.activeDragWindow` and `g_state.activeDragMode` from `g_layoutManager->dragController()` if a drag target is already active at `PLUGIN_INIT()` (`T003-F05`).
   - In the `ws->windows()` loop (`T003-F08`): skip unmanaged windows with `if (!WM::isManagedWindow(win)) continue;`, avoid duplicate `Titlebar::syncForWindow` calls, restore per-window snapshot state (`minimized`, `minimizedSeq`, `maximized`, `snappedZone`, `savedBox`, `savedMonitorName`, `Compat::syncClientMaximized(win, entry->maximized)`), and call `Titlebar::syncAll()` after restoring config/entries.
   - Check the bool return of `XWaylandDrag::installHook()` and log a warning if it returns `false` (`T003-F08`).
   - Emit `Compat::postSocket2Event("claritywm", "ready");` at the end of `PLUGIN_INIT()` (`T003-F09`).
3. **`hypr/hyprland.lua` fallback, bounce gating & startup hygiene (`T003-F04`, `T003-F07`)**:
   - In `hyprland.start` (`L58-71`): run `hyprpm reload -n` backgrounded or after `clarity-wm-ensure.sh`; pass `--wait-pkg` to `clarity-wm-ensure.sh` if appropriate for boot safety; prepend timestamps to `clarity-wm-load.log` and cap log size (e.g. truncate/keep tail when > 256 KB).
   - In `minimize`, `restore_minimized`, `maximize`, and `bind_snap_step` (`L548-605`): check `local ok = false` from `pcall(hl.plugin.clarity.<fn>)` and dispatch `hyprctl clarity ...` fallback when `not ok`; for `minimize`, gate `qs -c clarity-shell ipc call dock bounceClass` on confirmed success (both `pcall` true or `hyprctl clarity minimize` exit `0`). Review `snap_direct_*` binds for consistency.

## Verification Gate
- `luac -p hypr/hyprland.lua` -> expected: exit `0`
- Copy `plugins/clarity-wm` to a `/tmp` staging dir (e.g. `/tmp/clarity-wm-build-check`), run `make -C /tmp/clarity-wm-build-check all`, and remove `/tmp/clarity-wm-build-check` -> expected: exit `0`, zero compiler errors (never overwrite `~/.local/lib/clarity-wm.so`).

## Blocker Policy
If blocked by missing dependencies, permissions, ambiguity, or failures outside owned paths, stop and return `STATUS: BLOCKED` with exact error output.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: list of absolute paths (or `none`)
- `SUMMARY`: 1–3 bullets with `file:line` references
- `VERIFICATION`: command(s), exit code, pass/fail summary
- `RISKS_OR_NOTES`: out-of-scope observations (untouched)
