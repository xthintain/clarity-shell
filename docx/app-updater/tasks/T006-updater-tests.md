# T006: Add Offline App Updater Unit Tests & Checks to `tests/check.sh`

- **Mode**: `EDIT`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `self`
- **Workspace**: `inherit`
- **Depends On**: `T004, T005`

## Goal
Add syntax/file presence checks and comprehensive offline unit tests for the App Update Engine, `clarity-desktop-helper` stage/apply/rollback, `clarity-app-launch` auto-apply, and `install.sh` `deploy_updater` to `tests/check.sh`.

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/app-updater/plan/PLAN.md`
- Relevant files:
  - `/home/xthintain/gitRepo/clarity-shell/tests/check.sh` (lines 144-150: Python `py_compile` & systemd unit checks; lines 1556-1594: final unit tests and pass/fail summary)

## Owned Paths (Strict Scope)
- Allowed to modify:
  - `/home/xthintain/gitRepo/clarity-shell/tests/check.sh`
- Forbidden / Non-goals:
  - Do not modify any production code (`scripts/*`, `system/*`, `install.sh`, `apps/*`, `quickshell/*`) unless fixing a test bug in `tests/check.sh` itself (if production code has a bug, report `STATUS: FAILED` with exact error!).
  - Tests must be 100% offline (mock/fixture HTTP or local functions, no live network calls) and use `PYTHONDONTWRITEBYTECODE=1` inside `$UT_DIR`.
  - Do not run `git commit`, `git push`, or alter remotes.

## Implementation Steps
1. Near `tests/check.sh:144-150`, add checks:
   - `python3 -m py_compile "$ROOT/scripts/clarity-updater"`
   - Presence checks for `$ROOT/system/clarity-update-check.service` and `$ROOT/system/clarity-update-check.timer`
2. Append offline unit test blocks (`6x`, `6y`, `6z` or cleanly grouped) before the final summary in `tests/check.sh:1589`:
   - **Unit test 1 (`clarity-updater` core logic & security)**:
     - Load `scripts/clarity-updater` via `importlib.machinery.SourceFileLoader` (with `sys.dont_write_bytecode = True` / `PYTHONDONTWRITEBYTECODE=1`).
     - Version comparison assertions: `1.19.0+65 < 1.19.1`, `2.41.1 < 2.43.0`, `0.9.6+2026121510 < 0.9.7`, `2.6.0-1 == 2.6.0`, `v0.9.7 == 0.9.7`, `1.0.0-rc1 < 1.0.0`.
     - Adapter parsing assertions (pure fixtures, zero network):
       - `antigravity-hub` releases JSON list -> picks newest `{version, execution_id}` and builds expected GCS tarball URL; ASAR `package.json` fixture parsed to `2.41.1` (ignoring fake `version` file `44.9.1`).
       - `github-release` JSON fixture -> matches `asset_regex` and extracts `sha256:...` digest.
       - `http-manifest` JSON fixture -> extracts `{version, url, sha256}`.
       - `dnf5 check-upgrade` text fixture -> parses upgrade count & package highlights.
       - `local-downloads` directory fixture -> detects newer tarball/RPM matching slug.
     - Security assertions:
       - `download_verified` rejects `http://` and `file://` URLs.
       - Mocked local HTTPS/urlopen or stream verification helper: valid SHA256 passes, mismatched SHA256 fails and deletes the temp file.
     - Policy assertions:
       - `pin` skips check (`status == "pinned"`).
       - `check-only` reports `"update-available"` without calling `stage-archive`.
       - `auto-stage` invokes staging for `user-app` (never for `system` / `rpm-app`).
   - **Unit test 2 (`clarity-desktop-helper` stage/apply/rollback + `clarity-app-launch` auto-apply)**:
     - Build a valid fixture `.tar.gz` in `$UT_DIR` and install a test app via `clarity-desktop-helper install --app-version 1.0.0 ...`.
     - Verify `stage-archive` with a malicious `../escape` tar fails and preserves live app untouched.
     - Verify `stage-archive` with valid v2.0.0 `.tar.gz` creates `<root>.staged` + `.staged.meta.json`.
     - Run `clarity-app-launch launch --desktop-id clarity-app-<slug> ...` and verify `.staged` is automatically applied (`<root>` updated to v2.0.0, `.bak-1.0.0` created, `X-Clarity-Version=2.0.0` in `.desktop`).
     - Run `clarity-desktop-helper rollback --slug <slug>` and verify v1.0.0 is restored.
   - **Unit test 3 (`install.sh` `deploy_updater` tempdir test)**:
     - Source or run `install.sh --dry-run --only deploy_helpers` (or invoke `deploy_updater` in isolated `HOME="$UT_DIR/fake-home"` `DRY_RUN=false` with `PATH` stub) to verify `~/.local/bin/clarity-updater` (`-x`) and `~/.config/systemd/user/clarity-update-check.{service,timer}` are installed cleanly.
3. Ensure `tests/check.sh` passes `bash -n`, `shellcheck` (if checked), and full execution!

## Verification Gate
- `bash -n /home/xthintain/gitRepo/clarity-shell/tests/check.sh` -> exit `0`
- `PYTHONDONTWRITEBYTECODE=1 bash /home/xthintain/gitRepo/clarity-shell/tests/check.sh` (or `CLARITY_CHECK_HEADLESS=true` when outside Hyprland) -> exit `0` with `All checks passed.`

## Blocker Policy
If blocked by missing dependencies, permissions, ambiguity, or failures outside owned paths, stop and return `STATUS: BLOCKED` with exact error output.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: list of absolute paths
- `SUMMARY`: 1–3 bullets with `file:line` references
- `VERIFICATION`: command(s), exit code, pass/fail summary
- `RISKS_OR_NOTES`: out-of-scope observations (untouched)
