# T002: Audit Updater Takeover, Stale-Lib Detection & Timer Lifecycle

- **Mode**: `READ-ONLY`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `self` (selected so read-only CLI checks like `py_compile` and `systemctl --user show` can run; zero edits permitted)
- **Workspace**: `inherit`
- **Depends On**: `-`

## Goal
Produce a complete, evidence-backed `READ-ONLY` audit of `clarity-updater` post-upgrade takeover, `_quickshell_has_stale_libs()`, daily check service/timer units, and `clarity-settings` update UI handling of takeover `detail` strings—focusing on commit `21bcbac`.

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/wm-updater-takeover-audit/plan/PLAN.md`
- Disjoint Read Scope:
  - `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-updater` (focus on `L1580–1700` `_quickshell_has_stale_libs`/`_post_system_upgrade_takeover`/`_send_notification`, `L1810–2170` `_upgrade_one_app`, and callers/daemon/timer/lock paths in `clarity-updater`)
  - `/home/xthintain/gitRepo/clarity-shell/system/clarity-update-check.service` (lines 1–10)
  - `/home/xthintain/gitRepo/clarity-shell/system/clarity-update-check.timer` (lines 1–10)
  - `/home/xthintain/gitRepo/clarity-shell/install.sh` (lines 1365–1425 `deploy_updater`/`activate_autostart_session`)
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_updates.rs` (lines 1–720, especially `L325–470` `upd_upgrade_all`/`upd_upgrade_one` and `TIMEOUT_ACTION_MS` definition)
- Reference commit (read-only): `git show 21bcbac -- scripts/clarity-updater`

## Owned Paths (Strict Scope)
- Allowed to modify:
  - `(none — strictly READ-ONLY audit)`
- Forbidden / Non-goals:
  - Do NOT edit, create, or delete any file in the workspace (including `docx/`).
  - Do NOT invoke `clarity-updater upgrade`, `pkexec`, `systemctl --user start/enable`, `git commit`, or `git push`.
  - Do NOT audit `scripts/clarity-wm-ensure.sh` internals (handled by `T001`), `hypr/hyprland.lua` / `plugins/clarity-wm/` (`T003`), or `quickshell/` (`T004`).

## Research Steps
1. Inspect `git show 21bcbac -- scripts/clarity-updater` and read `scripts/clarity-updater` around `_quickshell_has_stale_libs`, `_post_system_upgrade_takeover`, `_upgrade_one_app`, and CLI entrypoints (`check`, `upgrade`, `status`, etc.).
2. Audit `_post_system_upgrade_takeover()` (`L1611–1637`) and its call site in `system-pkg` (`L2051–2056`):
   - Why does `rpm-app` (`L1993–2008`) or `clarity-git` (`L2112–2165`) NOT call `_post_system_upgrade_takeover()` (e.g., if an RPM upgrade pulls `hyprland` or `clarity-git` runs `install.sh --update`)?
   - Race between `clarity-wm-rebuild.service` (triggered by `clarity-wm-rebuild.path` during `pkexec dnf5/pacman`) and `_post_system_upgrade_takeover()` running `clarity-wm-ensure.sh --wait-pkg --reload-if-rebuilt` immediately after `pkexec` exits: inspect `timeout=240` vs `wait_for_pkg_manager` + build time, `returncode == 0` masking `flock` timeout (`exit 0`!) or skipped load when disk ABI != running ABI (`exit 0`), resulting in false `"clarity-wm 已校验接管"`!
   - Check whether `clarity-updater` sends duplicate notifications alongside `clarity-wm-ensure.sh` or fails silently in non-interactive/headless contexts.
3. Audit `_quickshell_has_stale_libs()` (`L1580–1608`):
   - `pgrep -x quickshell` (15-char comm check, multi-user host returning other users' PIDs whose `/proc/<pid>/maps` fails `PermissionError` -> ignored, or worse, another user's stale `quickshell` PID if readable!).
   - `markers = ("/quickshell", "/libQt6", "/libwayland-", "/libEGL", "/libGL")`: check false positives (deleted QML cache/memfd/fontconfig/tmp files matching substrings? `.so` vs `/quickshell` binary?) and false negatives (e.g. `libQt6*` plugins under `/usr/lib64/qt6/plugins/` if named `libqwayland-*.so` or `libkwin...`, `libxkbcommon`, `libmesa`/`libgallium`/`libGLX_mesa`, `libicu`, `libstdc++`, `libHypr*`).
   - Does `_quickshell_has_stale_libs()` run even if `clarity-wm` takeover didn't trigger, or when `Hyprland` itself also has stale libs (where restarting Quickshell alone won't fix `Hyprland` ABI mismatch)?
4. Audit `apps/clarity-settings/src/pages_updates.rs`:
   - Check `TIMEOUT_ACTION_MS` vs `1200s` (`pkexec` upgrade) + `240s` (`_post_system_upgrade_takeover()`), and how `upd_upgrade_all` vs `upd_upgrade_one` parses/displays `detail` (including `first_err` vs `ok: true` takeover notes in batch mode!).
5. Audit `system/clarity-update-check.{service,timer}` and `install.sh` (`L1365–1425`):
   - Unit flags (`After=network-online.target` in `--user` systemd where `network-online.target` may not exist in user scope!), `Persistent=true`, `PATH`, Python dependencies, concurrency lock in `clarity-updater`.
6. Classify every confirmed finding (`P0`–`P3`) with `file:line`, failure scenario, empirical proof, and minimal recommended fix direction.

## Verification Gate
- `python3 -m py_compile scripts/clarity-updater` -> expected: exit `0`.
- `systemctl --user show clarity-update-check.service clarity-update-check.timer -p ActiveState -p UnitFileState -p After -p Wants -p ExecStart 2>&1 || true` -> expected: inspect live unit state read-only.
- `rg -n "TIMEOUT_ACTION_MS" apps/clarity-settings/src/` -> expected: verify UI timeout constant against updater `1200 + 240`s budget.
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
- `RISKS_OR_NOTES`: boundary observations for `T001`/`T003`/`T004`
