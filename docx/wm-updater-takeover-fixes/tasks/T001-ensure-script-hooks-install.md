# T001: Remediate Ensure Script, Systemd Units, Pacman Hook & Install Ordering

- **Mode**: `EDIT`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `self`
- **Workspace**: `inherit`
- **Depends On**: `-`

## Goal
Harden `scripts/clarity-wm-ensure.sh`, `system/clarity-wm-rebuild.{path,service,hook}`, and `install.sh` to implement the `CLARITY_WM_STATUS=` and hot-reload marker contracts, atomic `.so` rollback, proper `flock` scope, companion `-devel` stamp coverage, and `install.sh` environment/plugin-load alignment (`T001-01`..`T001-10` + `T002-08`).

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/wm-updater-takeover-fixes/plan/PLAN.md` (Contracts 1 & 2)
- Audit findings: `/home/xthintain/gitRepo/clarity-shell/docx/wm-updater-takeover-audit/runs/2026-12-29T00-14-35/T001-report.md`
- Relevant files:
  - `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-wm-ensure.sh` (lines 1-266: CLI flags, `LOCK_FILE`, `wait_for_pkg_manager`, `current_hypr_stamp`, `rebuild_plugin`, `try_load_plugin`, `flock`, reload/retry flow)
  - `/home/xthintain/gitRepo/clarity-shell/system/clarity-wm-rebuild.path` (lines 1-11: `PathChanged` watch paths)
  - `/home/xthintain/gitRepo/clarity-shell/system/clarity-wm-rebuild.service` (lines 1-6: `Type=oneshot` service)
  - `/home/xthintain/gitRepo/clarity-shell/system/clarity-wm-rebuild.hook` (lines 1-11: Arch pacman `PostTransaction` hook)
  - `/home/xthintain/gitRepo/clarity-shell/install.sh` (lines 1407-1431: `activate_autostart_session`; lines 2250-2290: `ensure_wm_plugin_loaded`)

## Owned Paths (Strict Scope)
- Allowed to modify:
  - `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-wm-ensure.sh`
  - `/home/xthintain/gitRepo/clarity-shell/system/clarity-wm-rebuild.path`
  - `/home/xthintain/gitRepo/clarity-shell/system/clarity-wm-rebuild.service`
  - `/home/xthintain/gitRepo/clarity-shell/system/clarity-wm-rebuild.hook`
  - `/home/xthintain/gitRepo/clarity-shell/install.sh`
- Forbidden / Non-goals:
  - Do NOT modify `scripts/clarity-updater`, `plugins/clarity-wm/**`, `hypr/**`, `quickshell/**`, or `docx/**`.
  - Do NOT deploy files to `~/.local/` or `~/.config/`, restart services, or call live `hyprctl plugin unload/load`.
  - Do NOT run `git commit`, `git push`, or alter remotes.

## Implementation Steps
1. **Per-user lock & hot-reload marker paths (`T001-04`, Contract 2)**:
   - Update `LOCK_FILE`: use `${XDG_RUNTIME_DIR}/clarity-wm-build.lock` when `XDG_RUNTIME_DIR` is non-empty, else `/tmp/clarity-wm-build-$(id -u).lock`.
   - Define `RELOAD_MARKER`: `${XDG_RUNTIME_DIR}/clarity-wm-reload.pending` when `XDG_RUNTIME_DIR` is non-empty, else `/tmp/clarity-wm-reload-$(id -u).pending`.
   - Define `LOADED_SHA_PATH="$STATE_HOME/clarity/clarity-wm.loaded.sha256"`.
2. **`wait_for_pkg_manager()` & `current_hypr_stamp()` (`T001-05`, `T001-06`)**:
   - In `wait_for_pkg_manager()`, expand `pgrep -x` to include `packagekitd|rpm-ostree|zypper` alongside `dnf|dnf5|rpm|pacman|yay|paru|apt|apt-get|dpkg` (and check `/var/lib/pacman/db.lck` or `/var/lib/rpm/.rpm.lock` / `fuser`-free lock detection where safe, or python-wrapped `dnf` via `pgrep -f` carefully).
   - In `current_hypr_stamp()`, include `pkg-config --modversion aquamarine hyprutils hyprgraphics hyprcursor hyprlang` (gracefully handling missing modules) and `stat -c '%Y:%s' /usr/include/hyprland/src/plugins/PluginAPI.hpp` (when readable).
   - In `system/clarity-wm-rebuild.path`, verify/add companion header/pc watch paths if safe (note systemd `.path` ignores non-existent paths; keep existing 3 paths intact).
3. **`rebuild_plugin()` staging & cleanup trap (`T001-03`, `T001-09`)**:
   - Stage the built binary to a temporary path (`SO_STAGED="$SO_PATH.new.$$"`) instead of immediately overwriting `$SO_PATH`. Note: support keeping `$build_dir` cleanup via a `RETURN` trap (`trap 'rm -rf -- "$build_dir"' RETURN`) and avoid calling `current_hypr_stamp` redundantly on `attempt == 1` when `$want_stamp` is non-empty.
   - Log clearly on attempt-2 header/binary race.
   - Deduplicate `notify-send` alerts using a flag so one script run never sends multiple failure notifications.
4. **Unified `flock` critical section, rollback, marker & `CLARITY_WM_STATUS=` (`T001-01`, `T001-02`, `T001-03`, `T001-07`, `T001-10`, Contract 1 & 2)**:
   - Hold `flock -w 60 9` across the entire build + unload + load (and retry) sequence.
   - On `flock` timeout: emit `CLARITY_WM_STATUS=lock-timeout` and exit `75`.
   - When rebuild is needed (`$FORCE == true || ! -f "$SO_PATH" || "$want_stamp" != "$have_stamp"`): run `rebuild_plugin`; if it fails (`BUILD_RC != 0`), clean up staged files, emit `CLARITY_WM_STATUS=failed`, and exit `$BUILD_RC` immediately (never fall through).
   - If `$REBUILD_ONLY == true`: finalize staged `.so` (`install -Dm755 "$SO_STAGED" "$SO_PATH"` + write `$STAMP_PATH`), emit `CLARITY_WM_STATUS=skipped`, and exit `0`.
   - Check Hyprland socket existence (`[[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" && -S "${XDG_RUNTIME_DIR:-/tmp}/hypr/$HYPRLAND_INSTANCE_SIGNATURE/.socket.sock" ]]`). If headless / no active Hyprland socket (even if `$SO_STAGED` was installed): commit `$SO_STAGED` -> `$SO_PATH` + `$STAMP_PATH`, emit `CLARITY_WM_STATUS=skipped`, and exit `0`.
   - Compare `disk_hypr_id` vs `running_hypr_id`: if both non-empty and `disk_id != run_id`, commit `$SO_STAGED` -> `$SO_PATH` + `$STAMP_PATH`, notify if `$REBUILT == true`, emit `CLARITY_WM_STATUS=relogin-required`, and exit `0`.
   - Detect whether live reload is needed: `$RELOAD == true` OR (`$RELOAD_IF_REBUILT == true` AND (`$REBUILT == true` OR on-disk/staged sha256 differs from `$LOADED_SHA_PATH`)).
   - If live reload is needed and `clarity-wm` is in `hyprctl plugin list`:
     - Write `$RELOAD_MARKER` (`printf '%s %s\n' "$(date +%s)" "$$" > "$RELOAD_MARKER"`) and register `EXIT` cleanup to remove `$RELOAD_MARKER` and any leftover `$SO_STAGED`.
     - Run `hyprctl plugin unload "$SO_PATH"`; verify `clarity-wm` is no longer in `hyprctl plugin list`. If `unload` fails, clean up `$SO_STAGED` and `$RELOAD_MARKER`, emit `CLARITY_WM_STATUS=failed`, and exit `1`.
   - Install `$SO_STAGED` -> `$SO_PATH` after saving `$SO_PATH.bak` (if `$SO_PATH` existed), and write `$STAMP_PATH`.
   - Verify `hyprctl clarity ping`:
     - If already loaded and answering `clarity ping` (and no reload was needed): emit `CLARITY_WM_STATUS=up-to-date` and exit `0`.
     - Otherwise call `try_load_plugin`:
       - If it fails and `$REBUILT == false`, attempt one `RETRY_REBUILT` rebuild -> stage -> load (`T001-07`).
       - If load still fails, restore `$SO_PATH.bak` -> `$SO_PATH` (if `.bak` exists) and try loading the backup, clean up `$RELOAD_MARKER`, emit at most one failure notification, emit `CLARITY_WM_STATUS=failed`, and exit `1`.
     - On successful load/reload: remove `$SO_PATH.bak`, update `$LOADED_SHA_PATH` with `sha256sum "$SO_PATH"`, notify appropriately on `$REBUILT == true` or `$RETRY_REBUILT == true` under `--reload-if-rebuilt`, emit `CLARITY_WM_STATUS=reloaded`, and exit `0`.
5. **Systemd service, pacman hook & `install.sh` (`T001-04`, `T001-10`, `T001-08`, `T002-08`)**:
   - In `system/clarity-wm-rebuild.service`, add `TimeoutStartSec=300` under `[Service]`.
   - In `system/clarity-wm-rebuild.hook`, pass `XDG_RUNTIME_DIR="/run/user/$(id -u "$u")"` (when `/run/user/$uid` is a directory) to `su`, and run `--rebuild-only` cleanly (without `--force` breaking stamp comparison, or paired with the `loaded.sha256` check above).
   - In `install.sh`:
     - In `activate_autostart_session()`, move `dbus-update-activation-environment` and `systemctl --user import-environment` **before** `systemctl --user enable --now clarity-update-check.timer` (`T002-08`).
     - In `ensure_wm_plugin_loaded()`, delegate live load/reload to `$HOME/.local/bin/clarity-wm-ensure.sh --reload` (or fallback/repo script path) after the `DRY_RUN` check, or verify `clarity ping` and update `$STATE_DIR/clarity-wm.loaded.sha256` identically (`T001-08`).

## Verification Gate
- `bash -n scripts/clarity-wm-ensure.sh install.sh` -> expected: exit `0`
- Run a focused bash unit test script in `/tmp` using fake `PATH` shims (`Hyprland`, `hyprctl`, `notify-send`, `pkg-config`, `make`) verifying:
  1. Build failure exits `$BUILD_RC` (non-zero) and prints `CLARITY_WM_STATUS=failed` without calling `unload`.
  2. `flock` contention times out with exit `75` and prints `CLARITY_WM_STATUS=lock-timeout`.
  3. Live reload creates reload marker before `unload`, cleans it up, updates `clarity-wm.loaded.sha256`, and prints `CLARITY_WM_STATUS=reloaded`.
  4. Load failure after `unload` restores `.so.bak`, prints `CLARITY_WM_STATUS=failed`, and exits `1`.
  5. `disk_id != run_id` prints `CLARITY_WM_STATUS=relogin-required` and exits `0`.
  (Clean up `/tmp` test files after running.)

## Blocker Policy
If blocked by missing dependencies, permissions, ambiguity, or failures outside owned paths, stop and return `STATUS: BLOCKED` with exact error output.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: list of absolute paths (or `none`)
- `SUMMARY`: 1–3 bullets with `file:line` references
- `VERIFICATION`: command(s), exit code, pass/fail summary
- `RISKS_OR_NOTES`: out-of-scope observations (untouched)
