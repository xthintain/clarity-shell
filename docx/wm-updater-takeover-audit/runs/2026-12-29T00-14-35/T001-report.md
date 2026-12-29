# T001 Report — Rebuild/Ensure Script & Upgrade Triggers

- **Model**: `Gemini Helium (High)`
- **STATUS**: `DONE`
- **CHANGED_FILES**: `none`

## Findings

| ID | Severity | Location | Title & Failure Scenario | Empirical Proof | Minimal Fix Direction |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `T001-01` | `P1` | `scripts/clarity-wm-ensure.sh:210-219,221-266` | **Build failure `BUILD_RC` silently dropped when `REBUILD_ONLY=false`**: `BUILD_RC=1` is only checked when `REBUILD_ONLY=true`. Under `--wait-pkg --reload-if-rebuilt`, `clarity-updater`, and `hyprland.lua`, execution falls through to `L221+`, falsely exiting `0` if `disk_id != run_id` or `ping` passes, or triggering a duplicate second rebuild (`L241-250`). | Trace of `L195-266` + `git show 21bcbac -- system/clarity-wm-rebuild.service`; verified by Tier 1 (`scripts/clarity-wm-ensure.sh:213-215`). | Exit `$BUILD_RC` right after `L212` when `BUILD_RC != 0`. |
| `T001-02` | `P1` | `scripts/clarity-wm-ensure.sh:198,221-265` | **Lock timeout exits `0` & live unload/load runs outside `flock`**: `flock -w 60 9 \|\| exit 0` masks timeout as success and proceeds into `unload`/`load` without holding the lock. | Trace of `L198-210` (fd 9 closes before `L221`); verified by Tier 1. | Hold `flock` across build+unload+load (or return distinct non-zero exit e.g. `75` on lock timeout). |
| `T001-03` | `P1` | `scripts/clarity-wm-ensure.sh:162,233-239` | **`install -Dm755` overwrites `$SO_PATH` before `unload` with no rollback**: Failed `unload` (`\|\| true`) leaves old in-memory plugin running against new disk `.so` and exits `0`; failed `try_load_plugin` after `unload` leaves no plugin loaded and no `.bak`. | Trace of `L162`, `L228-259`; verified by Tier 1. | Stage `.so`, keep `.bak`, verify `unload` completed via `plugin list`, restore `.bak` if load fails. |
| `T001-04` | `P1` | `system/clarity-wm-rebuild.hook:11`, `scripts/clarity-wm-ensure.sh:41` | **Arch pacman hook lock mismatch, `fs.protected_regular=1` risk, and reload suppression**: Unset `XDG_RUNTIME_DIR` puts lock in `/tmp/clarity-wm-build.lock` (disjoint from `/run/user/<uid>/`); `--force` updates stamp before user `.service` runs, suppressing reload. | `/proc/sys/fs/protected_regular` = `1`; `LOCK_FILE` uses `${XDG_RUNTIME_DIR:-/tmp}`. | Use per-user fallback lock path and pass `XDG_RUNTIME_DIR` in hook. |
| `T001-05` | `P2` | `scripts/clarity-wm-ensure.sh:105-128`, `system/clarity-wm-rebuild.path:5-7` | **Stamp & `.path` blind to independent companion `-devel` / `PluginAPI.hpp` changes**: `version.h` macros belong to `hyprland-devel`, not companion `*-devel` packages; `PluginAPI.hpp` mtime/size is missing from stamp. | `rpm -qf` proved separate ownership of `*.pc` vs `version.h`/`PluginAPI.hpp`. | Include `pkg-config --modversion aquamarine hyprutils hyprgraphics hyprcursor hyprlang` and `stat` of `PluginAPI.hpp` in stamp. |
| `T001-06` | `P2` | `scripts/clarity-wm-ensure.sh:49-67` | **`wait_for_pkg_manager()` misses `packagekitd` / non-matching updaters**: `pgrep -x` matches `dnf5` properly, but misses live `packagekitd`, `rpm-ostree`, `zypper`, `flatpak`, and Python-wrapped managers. | `pgrep --version` = `procps-ng 4.0.6`; `ps -eo comm` shows live `packagekitd`. | Add `packagekitd` / check DB lock files alongside `pgrep`. |
| `T001-07` | `P2` | `scripts/clarity-wm-ensure.sh:241-250,260-264` | **Retry path leaves `REBUILT=false` and suppresses takeover notification**; retry failure emits duplicate alerts. | Trace of `L236-260`. | Track `RETRY_REBUILT`, deduplicate failure alerts, notify on recovery. |
| `T001-08` | `P2` | `install.sh:2250-2285` vs `scripts/clarity-wm-ensure.sh:38,235-239` | **State/stamp drift & weaker load check in `install.sh`**: `clarity-wm.loaded.sha256` (`0d197f...`, Dec 15) drifts from `clarity-wm.so` (`a4a5ab...`); `install.sh` checks `plugin list` not `clarity ping`. | Live `cat` + `sha256sum` comparison. | Delegate `install.sh` load/reload to `clarity-wm-ensure.sh --reload`. |
| `T001-09` | `P3` | `scripts/clarity-wm-ensure.sh:150-177` | **No `trap` cleanup for `$build_dir`**, silent attempt-2 race exit, redundant `stamp_before` call. | `git show 25a9d3e`. | Restore `RETURN` cleanup trap, notify on attempt-2 race, avoid redundant call. |
| `T001-10` | `P3` | `system/clarity-wm-rebuild.service:4-6` | **Hypothesis correction + missing explicit timeout & socket check**: `Type=oneshot` uses `TimeoutStartUSec=infinity` (not 90s); `Environment=` empty relies on imported user env. | `systemctl --user show clarity-wm-rebuild.service`. | Set `TimeoutStartSec=300` and verify Hyprland socket exists before `hyprctl`. |

## Verification Summary
- `bash -n scripts/clarity-wm-ensure.sh install.sh` -> exit `0`
- `systemctl --user show clarity-wm-rebuild.{path,service}` -> exit `0` (`.path` `active/waiting`, `.service` `Type=oneshot`, `TimeoutStartUSec=infinity`)
- `diff -u` repo vs installed -> exit `0` (zero drift)
- `git status --short` -> only `?? docx/wm-updater-takeover-audit/`
