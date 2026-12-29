# Specification: Clarity WM & Updater Takeover Fixes

## 1. Goal
Remediate all **11 `P1`** and the confirmed **`P2`/`P3`** defects identified in [VERIFY.md](../../wm-updater-takeover-audit/runs/2026-12-29T00-14-35/VERIFY.md) across the self-healing `clarity-wm` build/load pipeline, `clarity-updater` + `clarity-settings` upgrade takeover, native `clarity-wm` hot-reload state preservation, `hyprland.lua` bindings, and Quickshell fallback/recovery logic.

## 2. Scope

### In Scope
- **`T001` (`scripts/clarity-wm-ensure.sh`, `system/clarity-wm-rebuild.{path,service,hook}`, `install.sh`)**:
  - Remediate `T001-01` through `T001-10` plus `T002-08`'s `install.sh` `import-environment` ordering fix.
  - Emit the machine-readable `CLARITY_WM_STATUS=` contract, hold `flock` across build + unload + load, stage `.so` with `.bak` rollback, harden pacman hook locking/env, expand companion `-devel` and `PluginAPI.hpp` stamp coverage, wait on `packagekitd`/`rpm-ostree`/`zypper`, fix retry accounting/notification deduplication and `$build_dir` cleanup trap, set `TimeoutStartSec=300` + socket check in `clarity-wm-rebuild.service`, and align `install.sh` `ensure_wm_plugin_loaded()`.
- **`T002` (`scripts/clarity-updater`, `system/clarity-update-check.service`, `apps/clarity-settings/src/pages_updates.rs`)**:
  - Remediate `T002-01` through `T002-08` (excluding the `install.sh` line owned by `T001`).
  - Parse `CLARITY_WM_STATUS=` in `_post_system_upgrade_takeover()`, raise `TIMEOUT_ACTION_MS` in `pages_updates.rs` to `1_800_000`, surface takeover warnings/restart hints on `ok: true` in `upd_upgrade_all()`, harden `_quickshell_has_stale_libs()` and add `Hyprland` stale-lib check, run takeover/stale-lib check for `rpm-app` (and note `clarity-git`), drop dead `network-online.target`, add `fcntl.flock` concurrency protection, handle `subprocess.TimeoutExpired`, fix `--quiet` output behavior, and deduplicate notifications with `clarity-wm-ensure.sh`.
- **`T003` (`plugins/clarity-wm/src/{main.cpp,state.hpp,wm_core.cpp,titlebar.cpp}`, `hypr/hyprland.lua`)**:
  - Remediate `T003-F01` through `T003-F09`.
  - Implement hot-reload marker + state snapshot save/restore (`minimized`, `minimizedSeq`, `maximized`, `snappedZone`, `savedBox`, `savedMonitorName`, `theme.mode`, `snapEnabled`, `titlebarEnabled`, `titlebarClasses`), seed active drag state in `PLUGIN_INIT()`, reorder `PLUGIN_EXIT()` teardown to reset `ev*` listeners first, refresh/damage in `Titlebar::removeAll()`, guard `PLUGIN_INIT()` window loop with `WM::isManagedWindow(win)`, log `XWaylandDrag::installHook()` failure, assign `g_state.handle` after hash check, emit `claritywm>>ready`, and harden `hypr/hyprland.lua` `pcall` fallback, Dock bounce gating, startup ordering, and log timestamps.
- **`T004` (`quickshell/{DockState.qml,ShellState.qml,Ipc.qml,shell.qml}`)**:
  - Remediate `T004-F1` through `T004-F8` plus `shell.qml` rising-edge `syncBarTheme()`.
  - Gate Dock minimize/restore actions on `root._clarityWmAvailable`, capture `hyprQueueProc` exit/stderr to clear pending state and resync, react to `claritywm>>ready` + bounded backoff probe (`1s -> 2s -> 5s`), fix `_applyClarityWindows` error-vs-sequence ordering & `_minRefreshQueued` leaks, harden `ShellState.qml` `updates-status.json` `FileView`, populate fallback `active` and handle TOCTOU dispatch errors, expose `clarityWmAvailable` in `dock.dynamicState`, remove dead `_minimizedAddrs`, lowercase `_normalizedAddress`, and re-sync bar theme on `false -> true` availability transition.

### Explicit Non-Goals
- Do **NOT** modify any existing `docx/` files (`docx/wm-updater-takeover-audit/`, `docx/logic-audit*`, `docx/app-updater/`, flat `docx/*.md`).
- Do **NOT** modify `apps/clarity-common/` or any file outside each task's `ownedPaths`.
- Tier 3 tasks MUST **NOT** deploy to `~/.local/`, `~/.config/`, restart `quickshell`, or run live `hyprctl plugin unload/load` (Tier 1 performs live build, deployment, verification, and git commit/push in Phase 4).
- Do **NOT** run `git commit`, `git push`, or alter remotes inside Tier 2 or Tier 3 tasks.

## 3. Acceptance Scenarios & Convergence Gates
1. **Build Failure & Lock Timeout Safety (`T001`)**:
   - Given a failing `clarity-wm` build or lock contention in `clarity-wm-ensure.sh`, when invoked with `--wait-pkg --reload-if-rebuilt`, it exits non-zero (`$BUILD_RC` or `75`), leaves existing `.so` intact (or restores `.bak`), and prints `CLARITY_WM_STATUS=failed` or `CLARITY_WM_STATUS=lock-timeout` as the final stdout line.
   - Verified by: `bash -n scripts/clarity-wm-ensure.sh install.sh` plus fake-`PATH` unit script in `/tmp` -> expected: exit `0`, all status/exit-code/rollback assertions pass.
2. **Takeover Parsing, Stale-Lib Detection & Settings UI (`T002`)**:
   - Given `CLARITY_WM_STATUS=` outputs (`reloaded`, `up-to-date`, `relogin-required`, `skipped`, `lock-timeout`, `failed`), `_post_system_upgrade_takeover()` maps each cleanly without false `"已校验接管"`, `_quickshell_has_stale_libs()` detects deleted Mesa/DRM/Qt6 plugin mappings and `/proc/<pid>/exe (deleted)`, `clarity-updater` enforces `fcntl.flock`, and `clarity-settings` waits up to `1_800_000` ms and surfaces takeover warnings.
   - Verified by: `python3 -m py_compile scripts/clarity-updater`, `/tmp` Python unit test, and `cargo check -p clarity-settings` -> expected: exit `0`.
3. **Plugin Hot-Reload State Preservation & Lua Fallback (`T003`)**:
   - Given a pending reload marker, `PLUGIN_EXIT()` writes the transient snapshot and preserves hidden minimized windows; `PLUGIN_INIT()` restores window state and runtime prefs, emits `claritywm>>ready`, and compiles cleanly against current Hyprland headers.
   - Verified by: `luac -p hypr/hyprland.lua` and `make -C <tmp_copy> all` -> expected: exit `0` without touching `~/.local/lib/clarity-wm.so`.
4. **Quickshell Fallback Guards, Recovery & Theme Sync (`T004`)**:
   - Given `_clarityWmAvailable === false`, `minimizeAll`, `restoreMinimized`, `restoreLastOnActiveWs`, and `restoreAllMinimized` return `false` without dispatching `hyprctl clarity`, bouncing the dock, or mutating optimistic state; when `claritywm>>ready` arrives or the backoff probe succeeds, `_clarityWmAvailable` becomes `true` and `shell.qml` re-runs `syncBarTheme()`.
   - Verified by: QML syntax/lint checks + targeted `rg` verification on `quickshell/*.qml` -> expected: exit `0`.
