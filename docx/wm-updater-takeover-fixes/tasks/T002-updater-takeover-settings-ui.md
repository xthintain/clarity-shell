# T002: Remediate Updater Takeover, Stale-Lib Detection, Locking & Settings UI

- **Mode**: `EDIT`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `self`
- **Workspace**: `inherit`
- **Depends On**: `-`

## Goal
Update `scripts/clarity-updater`, `system/clarity-update-check.service`, and `apps/clarity-settings/src/pages_updates.rs` to parse `CLARITY_WM_STATUS=`, raise the UI action timeout, surface takeover warnings/restart hints on `ok: true`, harden stale-library checks, add `fcntl.flock` concurrency protection, and fix timer/timeout/`--quiet` bugs (`T002-01`..`T002-08`).

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/wm-updater-takeover-fixes/plan/PLAN.md` (Contract 1)
- Audit findings: `/home/xthintain/gitRepo/clarity-shell/docx/wm-updater-takeover-audit/runs/2026-12-29T00-14-35/T002-report.md`
- Relevant files:
  - `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-updater` (lines 1580-1655: `_quickshell_has_stale_libs`, `_post_system_upgrade_takeover`, `_send_notification`; lines 1990-2175: `rpm-app`, `system-pkg`, `flatpak`, `clarity-git` upgrades; lines 2260-2470: `cmd_check`, `cmd_upgrade`, `cmd_apply_staged`, `cmd_rollback`, `main`)
  - `/home/xthintain/gitRepo/clarity-shell/system/clarity-update-check.service` (lines 1-10: `network-online.target`)
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_updates.rs` (lines 15-20: `TIMEOUT_ACTION_MS`; lines 220-248: `upd_set_status`; lines 325-435: `upd_upgrade_all`, `upd_upgrade_one`)

## Owned Paths (Strict Scope)
- Allowed to modify:
  - `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-updater`
  - `/home/xthintain/gitRepo/clarity-shell/system/clarity-update-check.service`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_updates.rs`
- Forbidden / Non-goals:
  - Do NOT modify `install.sh` (handled by `T001`), `scripts/clarity-wm-ensure.sh`, `apps/clarity-common/`, `quickshell/`, or `docx/**`.
  - Do NOT run `systemctl --user`, deploy binaries, or modify live `~/.local/` state.
  - Do NOT run `git commit`, `git push`, or alter remotes.

## Implementation Steps
1. **Parse `CLARITY_WM_STATUS=` in `_post_system_upgrade_takeover()` (`T002-01`, Contract 1)**:
   - Parse the last `CLARITY_WM_STATUS=<val>` line from `proc.stdout` across all 6 defined states:
     - `reloaded`, `up-to-date`, `relogin-required`, `skipped`, `lock-timeout`, `failed` (plus fallback to `proc.returncode` if missing).
   - Never treat `lock-timeout` (`75`), `relogin-required`, `skipped`, or `failed` as `"clarity-wm 已校验接管"`.
   - Track structured warnings/restart flags so callers (`system-pkg`, `rpm-app`, `clarity-git`) can populate `warning` / `restartRecommended` fields on the upgrade result entry alongside `detail`.
2. **Harden `_quickshell_has_stale_libs()` + add Hyprland check (`T002-04`)**:
   - Use `["pgrep", "-u", str(os.getuid()), "-x", "quickshell"]`.
   - Inspect `/proc/<pid>/exe` (`os.readlink`) for `" (deleted)"`.
   - Inspect `/proc/<pid>/maps` lines containing `"(deleted)"` and `".so"` (or `".so."`) with markers: `"/quickshell"`, `"/libQt6"`, `"/qt6/plugins/"`, `"/qt6/qml/"`, `"/libwayland-"`, `"/libEGL"`, `"/libGL"`, `"/libgallium"`, `"/libgbm"`, `"/libdrm"`, `"/libxkbcommon"`, `"/libicu"`, `"/libstdc++"`.
   - Add `_hyprland_has_stale_libs()` checking `pgrep -u <uid> -x Hyprland` (`/proc/<pid>/exe` and `/proc/<pid>/maps` with Wayland/Mesa/DRM/Hyprland markers) so `_post_system_upgrade_takeover()` can emit a re-login recommendation when the running compositor holds deleted libraries.
3. **Extend takeover/stale-lib checks to `rpm-app` & `clarity-git` (`T002-05`)**:
   - Run `_post_system_upgrade_takeover()` after `rpm-app` succeeds (not only `system-pkg`), attaching takeover/restart notes and `warning`/`restartRecommended`.
   - After `clarity-git` (`install.sh --update`) succeeds, check `clarity-wm` status / stale libs (without breaking `install.sh`'s own load) and attach any restart/warning note.
4. **Concurrency lock, `TimeoutExpired`, `--quiet`, notification dedupe (`T002-06`, `T002-07`, `T002-08`)**:
   - Remove `After=network-online.target` and `Wants=network-online.target` from `system/clarity-update-check.service`.
   - Add an `fcntl.flock` context manager using `get_state_dir() / "updater.lock"` for mutating commands (`check`, `upgrade`, `apply-staged`, `rollback`, `set-policy`, `init-config`): under `check --quiet`, use `LOCK_EX | LOCK_NB` and exit `0` gracefully if another instance holds the lock; for interactive commands, block briefly or return a clear JSON `{"ok": false, "error": "..."}` error if busy.
   - Catch `subprocess.TimeoutExpired` in `rpm-app`, `system-pkg`, `flatpak`, and `clarity-git` upgrade handlers and return structured error dicts.
   - Fix `cmd_check` (`exit_code = 0 if (args.quiet or True) else 0`): when `args.quiet` is set and `args.json` is not set, avoid dumping the full multi-KB JSON payload to stdout/journald; keep full JSON when `--json` is passed or `--quiet` is false.
   - Deduplicate notifications so `clarity-updater` and `clarity-wm-ensure.sh` do not double-fire alerts for the same takeover event.
5. **Settings UI timeout & warning surfacing (`T002-02`, `T002-03`)**:
   - In `apps/clarity-settings/src/pages_updates.rs`:
     - Raise `TIMEOUT_ACTION_MS` from `600_000` to `1_800_000`.
     - In `upd_upgrade_all()` (and verify `upd_upgrade_one()`), inspect `warning`, `restartRecommended`, and non-empty takeover/restart `detail` on `ok: true` entries, include them in the status banner text, and avoid using `"success"` banner styling when warnings/restart advice are present (use `"info"` or `"error"` per `upd_set_status` CSS classes).

## Verification Gate
- `python3 -m py_compile scripts/clarity-updater` -> expected: exit `0`
- Run a focused `/tmp` Python unit check importing/testing `_quickshell_has_stale_libs`, `_post_system_upgrade_takeover` (mocking `subprocess.run` across all 6 `CLARITY_WM_STATUS=` outputs), and `fcntl.flock` behavior -> expected: exit `0` (remove `/tmp` test file afterward)
- `cargo check -p clarity-settings` -> expected: exit `0`

## Blocker Policy
If blocked by missing dependencies, permissions, ambiguity, or failures outside owned paths, stop and return `STATUS: BLOCKED` with exact error output.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: list of absolute paths (or `none`)
- `SUMMARY`: 1–3 bullets with `file:line` references
- `VERIFICATION`: command(s), exit code, pass/fail summary
- `RISKS_OR_NOTES`: out-of-scope observations (untouched)
