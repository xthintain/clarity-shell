# Specification: Clarity WM Rebuild, Updater Takeover & Hot-Reload Audit

## 1. Goal
Conduct a deep, strictly `READ-ONLY` end-to-end audit of Clarity Shell's `clarity-wm` self-healing rebuild/load/reload pipeline, `clarity-updater` post-upgrade takeover and stale-library detection, `hypr/hyprland.lua` startup/keybind wiring, `plugins/clarity-wm/` hot-reload safety, `quickshell` fallback and resync logic, and systemd/pacman/installer deployment—specifically scrutinizing commits `25a9d3e` and `21bcbac` and all integration boundaries.

## 2. Scope

### In Scope
1. **Rebuild & Upgrade Triggers (`T001`)**:
   - `scripts/clarity-wm-ensure.sh` (`wait_for_pkg_manager`, `current_hypr_stamp`, `rebuild_plugin`, `try_load_plugin`, `flock`, exit-code propagation under `set -euo pipefail`, `--wait-pkg`, `--reload-if-rebuilt`, `--rebuild-only`, `--force`, `--reload`).
   - `system/clarity-wm-rebuild.path`, `system/clarity-wm-rebuild.service`, `system/clarity-wm-rebuild.hook`.
   - `install.sh` WM staging, hook/unit installation, and live hot-load functions (`build_wm_plugin`, `install_wm_rebuild_hooks`, `ensure_wm_plugin_loaded`, `resolve_live_hyprland_env`).
2. **Updater Takeover, Timers & Settings UI (`T002`)**:
   - `scripts/clarity-updater` (`_post_system_upgrade_takeover`, `_quickshell_has_stale_libs`, `_upgrade_one_app` system-pkg/clarity-git paths, notification/detail surfacing, lock/timeout interaction with `clarity-wm-rebuild.service`).
   - `system/clarity-update-check.service`, `system/clarity-update-check.timer`, and `install.sh` `deploy_updater` / `activate_autostart_session`.
   - `apps/clarity-settings/src/pages_updates.rs` handling of `detail` and multi-note takeover messages in single/batch upgrade flows.
3. **Hyprland Wiring & Native Plugin Hot-Reload (`T003`)**:
   - `hypr/hyprland.lua` startup command (`clarity-wm-ensure.sh` invocation, logging, `hl.plugin.clarity` vs `hyprctl clarity` fallbacks).
   - `plugins/clarity-wm/src/{main,ipc,wm_core,titlebar,snap,geom_memory,xwayland_drag}.cpp`, `{compat,state,wm_core,titlebar,snap,geom_memory,ipc,xwayland_drag}.hpp`, and `plugins/clarity-wm/Makefile` for `PLUGIN_INIT` / `PLUGIN_EXIT` hot-reload safety, active window/drag/minimize state preservation, hook/listener cleanup, and `GeomMemory` flush/load races.
4. **Quickshell Fallback, Resync & IPC (`T004`)**:
   - `quickshell/DockState.qml` (`_clarityWmAvailable`, `_applyClarityWindows`, `_applyFallbackClients`, `minRefreshTimer`, `settledRefreshTimer`, optimistic mutation rollback/resync, `hyprctl clarity` command failure behavior).
   - `quickshell/ShellState.qml` (`_updatesStatusPath`, `FileView` watching, native app launch error surfacing).
   - `quickshell/Ipc.qml` reload/IPC interactions affecting WM or update-state visibility.

### Explicit Non-Goals
- **Strictly `READ-ONLY`**: Zero modifications to any production source code, configs, systemd units, live Hyprland/Quickshell state, or existing `docx/` files outside `docx/wm-updater-takeover-audit/`.
- Do **NOT** touch `/home/xthintain/gitRepo/clarity-shell/docx/{AUDIT,PLAN,SPEC,TASKS}.md`, `dispatch*.json`, `runs/`, `app-updater/`, `logic-audit/`, or `logic-audit-fixes/`.
- Do **NOT** run `git commit`, `git push`, or alter remotes.
- Do **NOT** re-report already-fixed issues documented in `docx/logic-audit-fixes/` unless a regression or new interaction with `25a9d3e` / `21bcbac` exists.

## 3. Acceptance Scenarios & Convergence Gates
1. **Disjoint Read-Only Coverage**: All 4 Wave 1 tasks complete with `STATUS: DONE`, `CHANGED_FILES: none`, and zero overlap in primary audited files.
   - Verified by: `git status --short` -> expected: only untracked files under `docx/wm-updater-takeover-audit/`.
2. **Evidence-Backed Findings**: Every reported finding includes exact `file:line` citations, concrete failure scenario, `P0`/`P1`/`P2`/`P3` severity, empirical proof (exact code trace or read-only tool output), and minimal recommended fix direction.
   - Verified by: Tier 1 review of all 4 subagent reports and `runs/<timestamp>/VERIFY.md`.
3. **Read-Only Syntax & Live Inspection Baseline**: All read-only validation commands execute cleanly with zero side effects.
   - Verified by: `bash -n scripts/clarity-wm-ensure.sh install.sh`, `python3 -m py_compile scripts/clarity-updater`, `luac -p hypr/hyprland.lua` (if `luac` installed), `git show --stat 25a9d3e 21bcbac`, and read-only `systemctl --user show` / `hyprctl` / `stat` / `strings` checks.
