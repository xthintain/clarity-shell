# T002: Re-Audit Updater Takeover, Stale-Lib Detection & Settings UI (`402faf2`)

- **Mode**: `READ-ONLY`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `self` (allows read-only CLI checks such as `python3 -m py_compile`, `diff -u`, `systemctl --user show`, and `/proc/<pid>/maps` inspection; zero edits permitted)
- **Workspace**: `inherit`
- **Depends On**: `-`

## Goal
Verify prior findings `T002-01` through `T002-08` plus the Round 1 `--quiet` JSON fix in commit `402faf2`, and hunt for new regressions, Contract 1 drift, or repo-vs-deployed runtime/binary drift across `scripts/clarity-updater`, `system/clarity-update-check.{service,timer}`, and `apps/clarity-settings/src/pages_updates.rs`.

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/wm-updater-takeover-reaudit/plan/PLAN.md`
- Baseline audit: `/home/xthintain/gitRepo/clarity-shell/docx/wm-updater-takeover-audit/runs/2026-12-29T00-14-35/T002-report.md`
- Fix spec: `/home/xthintain/gitRepo/clarity-shell/docx/wm-updater-takeover-fixes/plan/PLAN.md`
- Round 1 verify note: `/home/xthintain/gitRepo/clarity-shell/docx/wm-updater-takeover-fixes/runs/2026-12-29T00-33-50/VERIFY.md`
- Disjoint Read Scope:
  - `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-updater` (focus on `_updater_lock` L178+, `_maps_line_has_stale_lib` L1690+, `_find_stale_proc_pids` L1707+, `_parse_clarity_wm_status` L1755+, `_post_system_upgrade_takeover` L1827+, `_is_offline_error` L1973+, `_upgrade_one_app` L2300–2590, CLI handlers L2595–2860+)
  - `/home/xthintain/gitRepo/clarity-shell/system/clarity-update-check.service` (lines 1–9)
  - `/home/xthintain/gitRepo/clarity-shell/system/clarity-update-check.timer` (lines 1–10)
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_updates.rs` (lines 1–808, especially `TIMEOUT_ACTION_MS` L17, `has_warning_text` L123, `extract_ok_entry_warning` L141, `upd_upgrade_all` L360+, `upd_upgrade_one` L450+)
  - Diff reference (read-only): `git show 402faf2 -- scripts/clarity-updater system/clarity-update-check.service system/clarity-update-check.timer apps/clarity-settings/src/pages_updates.rs`

## Owned Paths (Strict Scope)
- Allowed to modify:
  - `(none — strictly READ-ONLY re-audit)`
- Forbidden / Non-goals:
  - Do NOT create, edit, or delete any file in the workspace (including `docx/`).
  - Do NOT run `clarity-updater upgrade`, `pkexec`, `cargo build`, `systemctl --user start/restart/enable`, `git commit`, or `git push`.
  - Do NOT audit `scripts/clarity-wm-ensure.sh` (`T001`), `plugins/clarity-wm/` / `hypr/hyprland.lua` (`T003`), or `quickshell/*.qml` (`T004`).

## Research Steps
1. Inspect `git show 402faf2` for the 4 owned files and read all modified/added regions in `scripts/clarity-updater`, `system/clarity-update-check.{service,timer}`, and `apps/clarity-settings/src/pages_updates.rs`.
2. Verify each prior finding (`T002-01`..`T002-08` + Round 1 `--quiet` JSON fix) and classify as `FIXED` | `PARTIAL` | `REGRESSED` | `OPEN`:
   - `T002-01`: `_parse_clarity_wm_status` (`L1755`) & `_post_system_upgrade_takeover` (`L1827`) handling all 6 `CLARITY_WM_STATUS=` tokens and fallback exit codes (`0`, `75`, `1`, missing output).
   - `T002-02`: `TIMEOUT_ACTION_MS` (`apps/clarity-settings/src/pages_updates.rs:17` = `1_800_000`) vs `clarity-updater` `1200s + 240s + refresh`.
   - `T002-03`: `has_warning_text` (`L123`), `extract_ok_entry_warning` (`L141`), `upd_upgrade_all` (`L373–430`), and `upd_upgrade_one` (`L466–510`) surfacing warnings/restart advice on `ok: true`.
   - `T002-04`: `_maps_line_has_stale_lib` (`L1690`), `_find_stale_proc_pids` (`L1707`), `-u uid`, `/proc/<pid>/exe` `(deleted)` check, expanded markers for `quickshell` and `Hyprland`.
   - `T002-05`: `_post_system_upgrade_takeover` coverage across `system-pkg`, `rpm-app`, and `clarity-git`.
   - `T002-06`: `clarity-update-check.service` removal of `network-online.target`, `StandardOutput=null`, and `_is_offline_error` (`L1973`) gating `updater-fail-count`.
   - `T002-07`: `_updater_lock` (`L178`) `fcntl.flock` wrapping mutating CLI commands (`L2601–2840`).
   - `T002-08` + Round 1 `--quiet` fix: `TimeoutExpired` handlers across adapters, notification dedupe (`--no-notify` / cooldown), and `cmd_check --quiet` + `--json` behavior (`tests/check.sh` contract).
3. Hunt specifically for **new regressions & edge cases** in `402faf2`:
   - `_updater_lock` (`L178`): is it re-entrant if a locked command calls another helper that touches `updates-status.json` or acquires `_updater_lock`? Check `LOCK_EX | LOCK_NB` polling loop, file mode/permissions (`0600` vs `0644`), and whether `cmd_check --quiet` exiting `0` when locked prints valid JSON if `--quiet --json` was passed.
   - `_post_system_upgrade_takeover` (`L1827`): does `clarity-wm-ensure.sh` support `--no-notify` if passed (cross-check flag name against `T001` contract), and what happens if `subprocess.TimeoutExpired` fires on `clarity-wm-ensure.sh` itself (`timeout=240`)?
   - `_maps_line_has_stale_lib` & `_find_stale_proc_pids` (`L1690–1754`): check whether `(deleted)` matching handles trailing whitespace, `memfd:` / `/tmp/` false positives, or `.so` versioned paths (`libQt6Core.so.6.x.x (deleted)`), and whether `pgrep -u <uid> -x` handles process names cleanly.
   - `staleAlerts` (`L1809–1826`): check key granularity, timestamp/cooldown pruning, and whether `staleAlerts` persists across `updates-status.json` rewrites or gets wiped by `cmd_check`.
   - `_is_offline_error` (`L1973`): check substring false positives (e.g. a package/repo error message containing `"timeout"` or `"connection"` on a non-network failure vs true offline).
   - `pages_updates.rs` (`L123–175`, `L373–510`): check whether `has_warning_text` matches benign English/Chinese words or misses real warning cases when `clarity-updater` emits structured `warning`/`restartRecommended` vs `detail` strings; check whether `upd_upgrade_one` vs `upd_upgrade_all` handle `detail` vs `warning` consistently.
4. Check live repo-vs-deployed runtime drift (read-only): `diff -u` against `~/.local/bin/clarity-updater` and `~/.config/systemd/user/clarity-update-check.{service,timer}`, check `clarity-settings` deployed binary mtime vs `apps/clarity-settings/src/pages_updates.rs` mtime, and inspect `/proc/<qs_pid>/maps` & `/proc/<hypr_pid>/maps` read-only.

## Verification Gate
- `python3 -m py_compile scripts/clarity-updater` -> expected: exit `0`.
- `diff -u scripts/clarity-updater ~/.local/bin/clarity-updater 2>&1 || true` and `diff -u system/clarity-update-check.service ~/.config/systemd/user/clarity-update-check.service 2>&1 || true` -> expected: verify zero repo-vs-deployed drift.
- `systemctl --user show clarity-update-check.service clarity-update-check.timer -p ActiveState -p UnitFileState -p After -p Wants -p StandardOutput 2>&1 || true` -> expected: inspect live unit configuration.
- `stat -c '%n %Y %s' apps/clarity-settings/src/pages_updates.rs ~/.local/bin/clarity-settings ~/.local/state/clarity/updates-status.json 2>&1 || true` -> expected: inspect binary freshness vs source.
- `git status --short` -> expected: `?? docx/wm-updater-takeover-reaudit/` only.

## Blocker Policy
If a required read-only file or binary is missing or inaccessible, report `STATUS: BLOCKED` (or note unprivileged read limits accurately) without modifying files.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: `none`
- `PRIOR_FINDING_STATUS`: table for `T002-01`..`T002-08` and Round 1 `--quiet` JSON fix with columns: `ID`, `Status` (`FIXED` | `PARTIAL` | `REGRESSED` | `OPEN`), `Location` (`file:line`), `Verification Evidence`
- `NEW_FINDINGS`: list of `NEW-T002-N` (or `none`) with `Severity` (`P0`–`P3`), `Location` (`file:line`), `Trigger Scenario`, `Empirical Proof`, `Minimal Fix Direction`
- `CONTRACT_AND_DRIFT_CHECK`: Contract 1 (`_parse_clarity_wm_status` + `pages_updates.rs`), repo-vs-deployed diff, binary mtime vs source, and live `/proc` stale-lib check
- `VERIFICATION`: exact commands, exit codes, and observed summaries
