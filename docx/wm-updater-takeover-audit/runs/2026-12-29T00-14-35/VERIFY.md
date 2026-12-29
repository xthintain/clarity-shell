# Post-Execution Verification (Read-Only Audit)

- **Run ID**: `2026-12-29T00-14-35`
- **Overall Status**: `PASSED` (Audit completed; **11 `P1`**, **16 `P2`**, **9 `P3`**, **0 `P0`** confirmed findings awaiting remediation decision)

## Per-Task Audit

| Task | Executor (`Helium High`) | Scope Check (`ownedPaths: none`) | Gate Check | Remediation Round |
| :--- | :--- | :--- | :--- | :--- |
| T001 | `DONE` | PASS (no edits) | PASS | 0 |
| T002 | `DONE` | PASS (no edits) | PASS | 0 |
| T003 | `DONE` | PASS (no edits) | PASS | 0 |
| T004 | `DONE` | PASS (no edits) | PASS | 0 |

## Independent Tier 1 Verification Output

- `git status --short`: `?? docx/wm-updater-takeover-audit/` (zero production or existing `docx/` files modified).
- Direct source spot-checks confirmed:
  - `T001-01` / `T001-02` / `T001-03`: `scripts/clarity-wm-ensure.sh:198` (`flock -w 60 9 || exit 0`), `:213-215` (`BUILD_RC` only checked when `REBUILD_ONLY=true`), `:228-231` (`unload` runs outside `flock`, errors discarded after `install -Dm755`).
  - `T002-02` / `T002-03`: `apps/clarity-settings/src/pages_updates.rs:17` (`TIMEOUT_ACTION_MS = 600_000` vs `clarity-updater` `1200 + 240s`), `:354-367` (`upd_upgrade_all()` ignores `detail` on `ok: true`).
  - `T003-F01`: `plugins/clarity-wm/src/main.cpp:208-218` (`PLUGIN_EXIT()` unconditionally unhides/unsuspends all minimized windows).
  - `T004-F1`: `quickshell/DockState.qml:1756-1760,2060-2071` (unconditional `hyprctl clarity` + bogus optimistic state + dock bounce).

## Prioritized Remediation Summary (Cross-Task Deduplicated)

### P1 — Fix First (High-Impact Regressions & Hot-Reload Data Loss)
1. **`clarity-wm-ensure.sh` exit-code, locking & atomic reload (`T001-01`, `T001-02`, `T001-03`)**: Exit immediately on `BUILD_RC != 0`, keep `flock` across build+unload+load (return non-zero e.g. `75` on lock timeout), stage `.so` with `.bak` rollback, and verify `unload`.
2. **`clarity-wm-ensure.sh` <-> `clarity-updater` takeover contract (`T002-01`)**: Return structured status (`reloaded` / `relogin-required` / `lock-timeout` / `skipped`) instead of treating `exit 0` as `"已校验接管"`.
3. **Settings UI upgrade timeout & batch warnings (`T002-02`, `T002-03`)**: Raise `TIMEOUT_ACTION_MS` above `1500_000` ms and surface takeover warnings/restart advice on `ok: true` in `upd_upgrade_all()`.
4. **Hot-reload transient window state preservation (`T003-F01`, `T003-F02` + `T003-F03` / `T003-F09`)**: Snapshot `minimized`, `minimizedSeq`, `maximized`, `snappedZone`, `savedBox`, `savedMonitorName`, and runtime prefs across reload; emit `claritywm,ready` in `PLUGIN_INIT()`.
5. **`DockState.qml` fallback guards & fast recovery (`T004-F1`, `T004-F2`)**: Gate minimize/restore on `_clarityWmAvailable`, capture `hyprQueueProc` exit/stderr, and add bounded backoff recovery probe (not blocked indefinitely by `LockState.locked`).
6. **Arch pacman hook locking (`T001-04`)**: Use per-user fallback lock path and pass `XDG_RUNTIME_DIR` in `system/clarity-wm-rebuild.hook`.

### P2 — Next Wave (Hardening & Observability)
- `T001-05` / `T001-06` / `T001-07` / `T001-08`: Companion `-devel` + `PluginAPI.hpp` in stamp; `packagekitd`/lock-file wait; retry flag/deduped alerts; align `install.sh` with `clarity-wm-ensure.sh`.
- `T002-04` / `T002-05` / `T002-06` / `T002-07`: Expand `_quickshell_has_stale_libs()` (`-u uid`, Mesa/DRM/Qt6 plugins, exe check); run takeover after `rpm-app`/`clarity-git`; remove dead `network-online.target`; add `fcntl.flock` to `clarity-updater`.
- `T003-F03` / `T003-F04` / `T003-F05` / `T003-F06`: Theme/prefs persistence (plus `shell.qml` rising-edge `syncBarTheme()`); `hyprland.lua` `pcall` fallback + gated bounce; mid-drag seed in `PLUGIN_INIT()`; reset `ev*` listeners first in `PLUGIN_EXIT()`.
- `T004-F3` / `T004-F4` / `T004-F5` / `T004-F6`: Fix `_applyClarityWindows` error-vs-seq ordering & `_minRefreshQueued`; harden `ShellState.qml` `updates-status.json` `FileView`; improve fallback `active` & TOCTOU retry.

### P3 — Hygiene & Minor Polish
- `T001-09`–`10`, `T002-08`, `T003-F07`–`09`, `T004-F7`–`8`.
- Key hypothesis correction from `T001-10`: `clarity-wm-rebuild.service` uses `Type=oneshot`, so `TimeoutStartUSec=infinity` (not 90s).
