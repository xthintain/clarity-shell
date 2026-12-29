# T001: Audit Rebuild/Ensure Script & Upgrade Triggers

- **Mode**: `READ-ONLY`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `self` (selected so read-only CLI checks like `bash -n`, `systemctl --user show`, and `stat` can run; zero edits permitted)
- **Workspace**: `inherit`
- **Depends On**: `-`

## Goal
Produce a complete, evidence-backed `READ-ONLY` audit of `clarity-wm-ensure.sh`, systemd path/service units, the Arch pacman hook, and `install.sh` WM deployment/loading paths—focusing on commits `25a9d3e` and `21bcbac`.

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/wm-updater-takeover-audit/plan/PLAN.md`
- Disjoint Read Scope:
  - `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-wm-ensure.sh` (lines 1–266)
  - `/home/xthintain/gitRepo/clarity-shell/system/clarity-wm-rebuild.path` (lines 1–11)
  - `/home/xthintain/gitRepo/clarity-shell/system/clarity-wm-rebuild.service` (lines 1–6)
  - `/home/xthintain/gitRepo/clarity-shell/system/clarity-wm-rebuild.hook` (lines 1–11)
  - `/home/xthintain/gitRepo/clarity-shell/install.sh` (lines 970–1045 `build_wm_plugin`/`install_wm_rebuild_hooks`, lines 2170–2290 `ensure_wm_plugin_loaded`/`resolve_live_hyprland_env`, plus `hyprland_matches_running` helper)
- Reference commits (read-only): `git show 25a9d3e 21bcbac -- scripts/clarity-wm-ensure.sh system/clarity-wm-rebuild.path system/clarity-wm-rebuild.service`

## Owned Paths (Strict Scope)
- Allowed to modify:
  - `(none — strictly READ-ONLY audit)`
- Forbidden / Non-goals:
  - Do NOT edit, create, or delete any file in the workspace (including `docx/`).
  - Do NOT run `systemctl --user start/restart/enable`, `hyprctl plugin load/unload`, `clarity-wm-ensure.sh` directly, `git commit`, or `git push`.
  - Do NOT audit `scripts/clarity-updater`, `hypr/hyprland.lua`, `plugins/clarity-wm/`, or `quickshell/` internals (handled by `T002`–`T004`; note boundary contracts only).

## Research Steps
1. Read `scripts/clarity-wm-ensure.sh` end-to-end (`L1–266`) and inspect `git show 25a9d3e` and `git show 21bcbac`.
2. Audit `bash` `set -euo pipefail` + `flock` + exit-code traps:
   - Subshell `flock -w 60 9 || exit 0` (`L201`) behavior when lock times out vs `rebuild_plugin || exit 1` (`L210`) vs `BUILD_RC` (`L212–216`).
   - `REBUILT` flag when `try_load_plugin` fails and the retry path (`L239–250`) calls `rebuild_plugin`—does `REBUILT` stay `false`, skipping notifications or `--reload-if-rebuilt`?
   - `install -Dm755 "$build_dir/clarity-wm.so" "$SO_PATH"` (`L157`) overwriting `$SO_PATH` on disk *before* `hyprctl plugin unload "$SO_PATH"` (`L235`) runs—check whether unloading after overwriting the mapped `.so` causes `dlclose`/symbol/unload issues.
3. Audit `wait_for_pkg_manager()` (`L46–64`):
   - `pgrep -x 'dnf|dnf5|rpm|pacman|yay|paru|apt|apt-get|dpkg'` against Linux 15-char `/proc/<pid>/comm` truncation, Python-wrapped `dnf`, `packagekitd`, `flatpak`, or `pkexec` transactions.
   - `max_wait=180` vs systemd `TimeoutStartSec` default (90s!) in `clarity-wm-rebuild.service`! Check `systemctl --user show clarity-wm-rebuild.service` (read-only) to verify default timeout!
4. Audit `current_hypr_stamp()` (`L102–122`) and `rebuild_plugin()` (`L124–170`):
   - Does `/usr/include/hyprland/src/version.h` (`VERSION_H`) reflect independent upgrades of `aquamarine-devel` / `hyprutils-devel` / `hyprgraphics-devel` / `hyprcursor-devel` / `hyprlang-devel` if `hyprland-devel` itself was not rebuilt?
   - Check `stamp_before` vs `stamp_after` (`L137–156`), `want_stamp` reuse on `attempt == 1`, and failure notification duplication.
   - Check `clarity-wm-rebuild.path` (`PathChanged=` behavior on atomic RPM/pacman file replacement vs directory deletion/recreate) and `clarity-wm-rebuild.service` (`PATH`, `HYPRLAND_INSTANCE_SIGNATURE`, `WAYLAND_DISPLAY`, `DISPLAY` availability in user systemd environment).
   - Check `clarity-wm-rebuild.hook` (`L11`): `su -s /bin/sh "$u" -c "\"$bin\" --rebuild-only --force"` racing with `clarity-wm-rebuild.path`, missing `XDG_RUNTIME_DIR` / `DBUS_SESSION_BUS_ADDRESS` (`LOCK_FILE` falls back to `/tmp/clarity-wm-build.lock`, which may collide across users or miss user lock!).
   - Check `install.sh` (`L970–1045`, `L2170–2290`) for divergence between `ensure_wm_plugin_loaded` (uses `clarity-wm.loaded.sha256` and `hyprland_matches_running`) vs `clarity-wm-ensure.sh` (uses `clarity-wm.stamp` and `disk_hypr_id != running_hypr_id`), plus stale `.o` files or missing `systemd` reload/env.
5. Classify every confirmed finding (`P0`–`P3`) with `file:line`, failure scenario, empirical proof, and minimal recommended fix direction.

## Verification Gate
- `bash -n scripts/clarity-wm-ensure.sh install.sh` -> expected: exit `0`.
- `systemctl --user show clarity-wm-rebuild.path clarity-wm-rebuild.service -p ActiveState -p UnitFileState -p TimeoutStartUSec -p Environment 2>&1 || true` -> expected: inspect live unit config without modifying anything.
- `stat -c '%n %Y %s' /usr/bin/Hyprland /usr/include/hyprland/src/version.h ~/.local/lib/clarity-wm.so ~/.local/lib/clarity-wm.stamp 2>&1 || true` -> expected: inspect actual installed timestamps/presence.
- `git status --short` -> expected: no new modifications to any tracked or untracked repo files by this task.

## Blocker Policy
If a command or file needed for read-only inspection is missing or inaccessible, report `STATUS: BLOCKED` with exact command output; never modify files or bypass permissions.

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
- `RISKS_OR_NOTES`: boundary observations for `T002`/`T003`/`T004`
