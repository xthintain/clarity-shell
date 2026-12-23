# T003: Integrate `clarity-updater` & Timer Deployment into `install.sh`

- **Mode**: `EDIT`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `self`
- **Workspace**: `inherit`
- **Depends On**: `-`

## Goal
Deploy `scripts/clarity-updater` and `system/clarity-update-check.{service,timer}` in `install.sh` and enable the user timer when `systemctl --user` is reachable.

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/app-updater/plan/PLAN.md`
- Relevant files:
  - `/home/xthintain/gitRepo/clarity-shell/install.sh`:
    - lines 1291-1378 (`deploy_desktop_helper`, `deploy_app_launch_helper`, `deploy_autostart_manager`, `deploy_pkg_manager`)
    - lines 1380-1397 (`activate_autostart_session`)
    - lines 2404-2409 (`step_deploy_helpers`)

## Owned Paths (Strict Scope)
- Allowed to modify:
  - `/home/xthintain/gitRepo/clarity-shell/install.sh`
- Forbidden / Non-goals:
  - Do not modify `scripts/clarity-updater`, `system/*`, `tests/check.sh`, or any Rust/QML files.
  - Do not fail installation in headless/chroot environments where `systemctl --user` is unreachable or `DRY_RUN=true`.
  - Do not run `git commit`, `git push`, or alter remotes.

## Implementation Steps
1. Add `deploy_updater()` near `deploy_autostart_manager()` (`install.sh:1350-1365`):
   - Source script: `$SCRIPT_DIR/scripts/clarity-updater`
   - Systemd units: `$SCRIPT_DIR/system/clarity-update-check.service` and `$SCRIPT_DIR/system/clarity-update-check.timer`
   - Target unit dir: `${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user`
   - If `scripts/clarity-updater` exists, `run mkdir -p "$HOME/.local/bin"` and `run install -Dm755 "$upd_src" "$HOME/.local/bin/clarity-updater"`.
   - Install `.service` and `.timer` (`install -Dm644`) into `$unit_dir` when present.
   - If `"$DRY_RUN" != "true"` and `command -v python3 >/dev/null 2>&1` and `[[ -x "$HOME/.local/bin/clarity-updater" ]]`:
     - Best-effort `try "$HOME/.local/bin/clarity-updater" init-config --merge >/dev/null` (must never abort `install.sh` on error).
2. Wire `deploy_updater` into `step_deploy_helpers()` (`install.sh:2404-2409`).
3. In `activate_autostart_session()` (`install.sh:1380-1397`), right after `try systemctl --user daemon-reload`:
   - If `systemctl --user list-unit-files clarity-update-check.timer >/dev/null 2>&1` (or `[[ -f "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/clarity-update-check.timer" ]]`):
     - `try systemctl --user enable --now clarity-update-check.timer`
   - Respect `DRY_RUN=true` via existing `try`/`run` helpers.

## Verification Gate
- `bash -n /home/xthintain/gitRepo/clarity-shell/install.sh` -> exit `0`
- `shellcheck -x /home/xthintain/gitRepo/clarity-shell/install.sh` -> exit `0` (if `shellcheck` is installed)
- `bash /home/xthintain/gitRepo/clarity-shell/install.sh --dry-run --only deploy_helpers` -> exits `0` and mentions `clarity-updater` / `clarity-update-check.timer`

## Blocker Policy
If blocked by missing dependencies, permissions, ambiguity, or failures outside owned paths, stop and return `STATUS: BLOCKED` with exact error output.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: list of absolute paths
- `SUMMARY`: 1–3 bullets with `file:line` references
- `VERIFICATION`: command(s), exit code, pass/fail summary
- `RISKS_OR_NOTES`: out-of-scope observations (untouched)
