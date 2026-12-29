# T002 Report — Updater Takeover, Stale-Lib Detection & Timer Lifecycle

- **Model**: `Gemini Helium (High)`
- **STATUS**: `DONE`
- **CHANGED_FILES**: `none`

## Findings

| ID | Severity | Location | Title & Failure Scenario | Empirical Proof | Minimal Fix Direction |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `T002-01` | `P1` | `scripts/clarity-updater:1611-1628` (boundary `scripts/clarity-wm-ensure.sh:198,225-231`) | **False-positive `"clarity-wm 已校验接管"` on `flock` timeout, ABI mismatch, or headless skip**: Treats `returncode == 0` as full takeover success without parsing output. | `scripts/clarity-updater:1623-1624` ignores `stdout`/`stderr`. | Emit machine-readable status line or distinct exit codes from `clarity-wm-ensure.sh` and parse them. |
| `T002-02` | `P1` | `apps/clarity-settings/src/pages_updates.rs:17,333,399`, `apps/clarity-common/src/proc_util.rs:150-153`, `scripts/clarity-updater:1620,2050,2089,2150` | **UI `TIMEOUT_ACTION_MS` (600s) is far shorter than updater budgets (`1200s + 240s = 1440s+`)**: Long upgrades are force-killed before `_post_system_upgrade_takeover()` and `_refresh_cached_status()` run. | `pages_updates.rs:17` confirmed `600_000`; `clarity-updater:2050` (`1200`) + `:1620` (`240`). | Raise UI timeout above `1500_000` ms or stream progress. |
| `T002-03` | `P1` | `apps/clarity-settings/src/pages_updates.rs:354-381` vs `scripts/clarity-updater:1625-1635,2051-2063` | **`upd_upgrade_all()` silently discards takeover failures and restart hints on `ok: true`**: Only reads `detail` when `ok == false`, hiding takeover errors/restart prompts behind green success banner. | Verified by Tier 1 (`pages_updates.rs:354-367`). | Surface warnings/`detail` from `ok: true` items (or add structured `warnings`/`restartRecommended`). |
| `T002-04` | `P2` | `scripts/clarity-updater:1580-1608` | **`_quickshell_has_stale_libs()` misses Mesa/DRM/Qt6 plugin libs, lacks `-u uid`, and uses unanchored `"/quickshell"`**. | Live `/proc/32217/maps` scan: `77` notable unmatched `.so` libs (`libgallium`, `libdrm`, `libgbm`, `libxkbcommon`, `libicu`, `qt6/plugins/*`, `qt6/qml/*`). | Add `-u uid`, check `/proc/<pid>/exe` for `(deleted)`, match `.so` paths with expanded markers, and separately check `Hyprland`. |
| `T002-05` | `P2` | `scripts/clarity-updater:1993-2008,2112-2165` | **`_post_system_upgrade_takeover()` omitted for `rpm-app` and `clarity-git` upgrades**. | Only `adapter == "system-pkg"` (`L2052`) calls it. | Run takeover/stale-lib check after `rpm-app` and surface `clarity-wm` status for `clarity-git`. |
| `T002-06` | `P2` | `system/clarity-update-check.service:3-4` | **`network-online.target` does not exist in systemd `--user` scope** (`LoadState=not-found`), allowing checks before connectivity and falsely bumping `updater-fail-count`. | `systemctl --user show network-online.target` -> `LoadState=not-found`. | Drop dead directive or detect offline state before incrementing failure counter. |
| `T002-07` | `P2` | `scripts/clarity-updater` (global) | **No concurrency lock** (`fcntl.flock`) between daily timer and interactive Settings calls on `updates-status.json`, fail counter, downloads, and `pkexec`. | `rg -n "flock\|fcntl\|lock" scripts/clarity-updater` -> none. | Guard mutating commands with `fcntl.flock` under state dir. |
| `T002-08` | `P3` | `scripts/clarity-updater:1620-1651,2050,2089,2150,2327`, `install.sh:1414-1423` | **Duplicate notifications, unhandled `TimeoutExpired` (`system-pkg`/`flatpak`/`clarity-git`), dead `--quiet` flag (`args.quiet or True`), timer enabled before `import-environment PATH`**. | `journalctl --user -u clarity-update-check.service` dumps full JSON; `cmd_check:2327`. | Consolidate notification ownership, catch `TimeoutExpired`, fix `--quiet`, reorder `install.sh`. |

## Verification Summary
- `python3 -m py_compile scripts/clarity-updater` -> exit `0`
- `systemctl --user show network-online.target` -> `LoadState=not-found`
- Live `/proc/32217/maps` scan -> `total_maps=819, deleted_matched=0, notable_unmatched_so=77`
- `diff -u` repo vs `~/.local/bin/clarity-updater` and user units -> exit `0` (zero drift)
- `git status --short` -> only `?? docx/wm-updater-takeover-audit/`
