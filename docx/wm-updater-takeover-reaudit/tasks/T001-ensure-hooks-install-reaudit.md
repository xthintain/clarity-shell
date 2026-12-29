# T001: Re-Audit Ensure Script, Systemd Units, Pacman Hook & Installer (`402faf2`)

- **Mode**: `READ-ONLY`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `self` (allows read-only CLI checks such as `bash -n`, `diff -u`, `systemctl --user show`, and `stat`; zero edits permitted)
- **Workspace**: `inherit`
- **Depends On**: `-`

## Goal
Verify prior findings `T001-01` through `T001-10` plus the `T002-08` `install.sh` ordering fix in commit `402faf2`, and hunt for new regressions, Contract 1/2 drift, or repo-vs-deployed runtime drift across `scripts/clarity-wm-ensure.sh`, `system/clarity-wm-rebuild.{path,service,hook}`, and `install.sh`.

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/wm-updater-takeover-reaudit/plan/PLAN.md`
- Baseline audit: `/home/xthintain/gitRepo/clarity-shell/docx/wm-updater-takeover-audit/runs/2026-12-29T00-14-35/T001-report.md`
- Fix spec: `/home/xthintain/gitRepo/clarity-shell/docx/wm-updater-takeover-fixes/plan/PLAN.md`
- Disjoint Read Scope:
  - `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-wm-ensure.sh` (lines 1–526)
  - `/home/xthintain/gitRepo/clarity-shell/system/clarity-wm-rebuild.path` (lines 1–22)
  - `/home/xthintain/gitRepo/clarity-shell/system/clarity-wm-rebuild.service` (lines 1–7)
  - `/home/xthintain/gitRepo/clarity-shell/system/clarity-wm-rebuild.hook` (lines 1–11)
  - `/home/xthintain/gitRepo/clarity-shell/install.sh` (`build_wm_plugin` L975+, `install_wm_rebuild_hooks` L1018+, `activate_autostart_session` L1406+, `ensure_wm_plugin_loaded` L2252+)
  - Diff reference (read-only): `git show 402faf2 -- scripts/clarity-wm-ensure.sh system/clarity-wm-rebuild.path system/clarity-wm-rebuild.service system/clarity-wm-rebuild.hook install.sh`

## Owned Paths (Strict Scope)
- Allowed to modify:
  - `(none — strictly READ-ONLY re-audit)`
- Forbidden / Non-goals:
  - Do NOT create, edit, or delete any file in the workspace (including `docx/`).
  - Do NOT run `systemctl --user start/restart/enable`, `hyprctl plugin unload/load`, `clarity-wm-ensure.sh`, `install.sh`, `git commit`, or `git push`.
  - Do NOT audit `scripts/clarity-updater`, `apps/clarity-settings/`, `plugins/clarity-wm/`, `hypr/hyprland.lua`, or `quickshell/*.qml` internals (note boundary contracts only).

## Research Steps
1. Inspect `git show 402faf2` for the 5 owned files and read `scripts/clarity-wm-ensure.sh` (`L1–526`), `system/clarity-wm-rebuild.{path,service,hook}`, and the 4 `install.sh` functions completely.
2. Verify each prior finding (`T001-01`..`T001-10` + `T002-08` `install.sh` reordering) and classify as `FIXED` | `PARTIAL` | `REGRESSED` | `OPEN`:
   - `T001-01`: `BUILD_RC != 0` handling after `rebuild_plugin` (`L390–410`, `L485–520`) — check every branch (`--rebuild-only`, `--reload`, `--reload-if-rebuilt`, retry path).
   - `T001-02`: Unified `flock` across build + unload + load (`L370–526`) and `lock-timeout` exit `75`.
   - `T001-03`: Atomic `.so` staging (`$SO_PATH.new.$$`), `unload` verification, `.bak` backup & rollback (`L240–370`, `L450–526`).
   - `T001-04`: `system/clarity-wm-rebuild.hook` (`XDG_RUNTIME_DIR`, quoting, `--wait-pkg --rebuild-only` without `--force`), per-uid `/tmp` lock fallback, and `loaded_sha_differs` (`L310–325`, `L452`).
   - `T001-05`: `current_hypr_stamp()` (`L179–215`) companion `pkg-config` versions + `PluginAPI.hpp` stat; `clarity-wm-rebuild.path` (`L1–22`).
   - `T001-06`: `pkg_manager_busy()` (`L108–145`) covering `packagekitd`, `rpm-ostree`, `zypper`, lock files.
   - `T001-07`: Retry path `RETRY_REBUILT` tracking & `notify-send` dedupe/recovery (`L485–526`).
   - `T001-08` & `T002-08`: `install.sh` (`ensure_wm_plugin_loaded` delegating/syncing `clarity-wm.loaded.sha256`, `activate_autostart_session` running `import-environment` before `enable --now clarity-update-check.timer`).
   - `T001-09`: Cleanup trap for `$build_dir`, staged `.so`, and reload marker (`RELOAD_MARKER_CREATED`, `L56–105`).
   - `T001-10`: `clarity-wm-rebuild.service` `TimeoutStartSec=300` and Hyprland socket `-S` guard before `hyprctl`.
3. Hunt specifically for **new regressions & edge cases** in `402faf2`:
   - `emit_status` (`L64–73`): can any early `exit`, `set -e` failure, `cleanup_on_exit` trap, or retry branch emit zero lines, two `CLARITY_WM_STATUS=` lines, or trailing stdout after `emit_status`?
   - `flock` + `fd 9` subshell/exec interactions (`L375–390`): does `exec 9>"$LOCK_FILE"` leak fd 9 into backgrounded processes (e.g. `notify-send`) or fail under `set -e`?
   - `RELOAD_MARKER_CREATED` (`L56,92–98`) & `.bak` rollback: if `unload` succeeds (`T003` consumes marker & writes `.state.tsv`), then `try_load_plugin` fails on `.so.new` and rolls back to `.so.bak` and retries `try_load_plugin`, is the reload marker/snapshot still intact or already unlinked/cleaned prematurely?
   - `loaded_sha_differs` (`L310`) & `pkg_manager_busy()` (`L108`): behavior if `$SO_PATH` or `clarity-wm.loaded.sha256` does not exist yet, or if `/var/lib/rpm/.rpm.lock` is unreadable by unprivileged user (`fuser`/`lsof` vs readable `flock`/proc checks).
   - `current_hypr_stamp()` (`L179`): behavior under `set -euo pipefail` if one `pkg-config` or `stat` target is missing.
   - `system/clarity-wm-rebuild.hook` (`L1–11`): `su -s /bin/sh "$u" -c ...` quoting, `$XDG_RUNTIME_DIR` when `/run/user/$uid` doesn't exist, or `PATH` inside pacman chroot/hook env.
4. Check live repo-vs-deployed runtime drift (read-only): `diff -u` against `~/.local/bin/clarity-wm-ensure.sh`, `~/.config/systemd/user/clarity-wm-rebuild.{path,service}`, and `/etc/pacman.d/hooks/clarity-wm-rebuild.hook` (if present), plus `systemctl --user show` and `~/.local/state/clarity/clarity-wm.loaded.sha256` vs `sha256sum ~/.local/lib/clarity-wm.so`.

## Verification Gate
- `bash -n scripts/clarity-wm-ensure.sh install.sh` -> expected: exit `0`.
- `diff -u scripts/clarity-wm-ensure.sh ~/.local/bin/clarity-wm-ensure.sh 2>&1 || true` and `diff -u system/clarity-wm-rebuild.path ~/.config/systemd/user/clarity-wm-rebuild.path 2>&1 || true` and `diff -u system/clarity-wm-rebuild.service ~/.config/systemd/user/clarity-wm-rebuild.service 2>&1 || true` -> expected: verify zero repo-vs-deployed drift.
- `systemctl --user show clarity-wm-rebuild.path clarity-wm-rebuild.service -p ActiveState -p UnitFileState -p TimeoutStartUSec -p PathChanged 2>&1 || true` -> expected: inspect live unit configuration.
- `sha256sum ~/.local/lib/clarity-wm.so 2>&1; cat ~/.local/state/clarity/clarity-wm.loaded.sha256 2>&1; stat -c '%n %Y %s' ~/.local/lib/clarity-wm.stamp 2>&1 || true` -> expected: inspect deployed state parity.
- `git status --short` -> expected: `?? docx/wm-updater-takeover-reaudit/` only.

## Blocker Policy
If a required read-only file or system unit is missing or inaccessible, report `STATUS: BLOCKED` (or note unprivileged read limits accurately) without modifying files or elevating privileges to mutate state.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: `none`
- `PRIOR_FINDING_STATUS`: table for `T001-01`..`T001-10` and `T002-08` (`install.sh`) with columns: `ID`, `Status` (`FIXED` | `PARTIAL` | `REGRESSED` | `OPEN`), `Location` (`file:line`), `Verification Evidence`
- `NEW_FINDINGS`: list of `NEW-T001-N` (or `none`) with `Severity` (`P0`–`P3`), `Location` (`file:line`), `Trigger Scenario`, `Empirical Proof`, `Minimal Fix Direction`
- `CONTRACT_AND_DRIFT_CHECK`: Contract 1 (`emit_status`), Contract 2 (reload marker creation/trap), and repo-vs-deployed diff + systemd unit summary
- `VERIFICATION`: exact commands, exit codes, and observed summaries
