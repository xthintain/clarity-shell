# T006: Regression Tests in `tests/check.sh`

- **Mode**: `EDIT`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `self`
- **Workspace**: `inherit`
- **Depends On**: `T001, T002, T003, T004, T005`

## Goal
Add automated regression tests to `/home/xthintain/gitRepo/clarity-shell/tests/check.sh` covering the fixed installer, desktop-helper, autostart-helper, and clipboard-masking behaviors, and verify the full `tests/check.sh` suite passes.

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/logic-audit-fixes/plan/PLAN.md`
- Relevant files:
  - `/home/xthintain/gitRepo/clarity-shell/tests/check.sh` (lines 750-1272: existing `6k`, `6l`, `6n`, `6o`, `6p`, `6q`, `6r` test sections)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/ClipboardState.qml` (read-only reference for `looksSensitive`)
  - `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper` (read-only reference)
  - `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-autostart-helper` (read-only reference)
  - `/home/xthintain/gitRepo/clarity-shell/install.sh` (read-only reference)

## Owned Paths (Strict Scope)
- Allowed to modify:
  - `/home/xthintain/gitRepo/clarity-shell/tests/check.sh`
- Forbidden / Non-goals:
  - Do not modify any production files (`install.sh`, `scripts/*`, `quickshell/*`, `apps/*`, `plugins/*`).
  - Do not run `git commit`, `git push`, or alter remotes.

## Implementation Steps
1. Read `/home/xthintain/gitRepo/clarity-shell/tests/check.sh` around lines 740-1035 and 1250-1272 to match the exact `if ...; then pass "..."; else fail "..."; fi` style and `$UT_DIR` temp layout.
2. Add regression test blocks (e.g. `6s`..`6w`, or integrated cleanly after `6r`) covering every required regression check:
   - **`install.sh` non-zero failure exit propagation (`T003-03`)**:
     - Execute `install.sh` in a subshell / synthetic harness where `main` runs a failing step (or invoke `main` with mocked `INSTALL_STEPS` and `CLARITY_STATE_DIR="$UT_DIR/..."` + mocked `preflight_platform` / `check_versions` / `ensure_sudo` no-ops if needed, or run a focused subshell testing the exact `main()` step loop) and assert that when `run_step` returns a non-zero status (e.g. `42` or `1`), `install.sh` / `main()` exits non-zero (NOT `0`)!
   - **`preflight_platform` `pacman -Si` non-zero handling (`T003-04`)**:
     - In a `bash -euo pipefail` subshell sourcing `install.sh`, mock `DISTRO_ID=arch`, `DISTRO_LIKE=arch`, `SKIP_VERSION_CHECK=false`, and put a stub `pacman` on `PATH` that exits `1` for `-Si`, then call `preflight_platform` and verify it emits a warning and returns `0` instead of aborting under `set -euo pipefail`.
   - **`clarity-desktop-helper` tar escape rejection & `dst_bin` pre-validation without wiping existing `dst_root` (`T003-02`, `T003-07`)**:
     - Build synthetic `.tar.gz` archives containing:
       1. A symlink escaping the archive root (`pkg/escape -> ../../outside`) and/or a member with `..` or device/FIFO or newline filename. Assert `extract_archive_full` / `cmd_install` rejects the archive with non-zero exit and does NOT write outside `staging_dir`.
       2. A valid archive installed to `apps_target/<slug>` with sentinel file `keep.txt` already present in `dst_root`, then run `install --overwrite` with an invalid `--archive-exec does-not-exist`. Assert `install` fails (`returncode != 0`) AND `dst_root / "keep.txt"` still exists untouched!
   - **`clarity-autostart-helper` newline injection rejection & `%`/`$` escaping (`T003-06`)**:
     - Invoke `clarity-autostart-helper add` with `\nExecStart=/bin/evil` in `--name` (or `--comment` / `--icon`) and assert it fails (`returncode != 0`) and never writes an injected directive to disk.
     - Invoke `clarity-autostart-helper add` with an executable/argument containing `%` and `$` (e.g. `--exec "/bin/echo 100% $HOME"`) and assert the generated `.service` file's `ExecStart=` contains `%%` and `$$` without unescaped `%`/`$` or raw newlines.
   - **`ClipboardState.looksSensitive` JWT/Bearer/URL secret checks (`T001-05`)**:
     - Test `ClipboardState.looksSensitive` (e.g. by running `qs` if headless QML eval works, or extracting the `function looksSensitive(text) { ... }` JS body directly from `quickshell/ClipboardState.qml` and evaluating it with `node` / `python3` / `qml` — check which runtime is installed, or parse the JS function cleanly) against:
       - A realistic >150-char JWT (`eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkpvaG4gRG9lIiwiaWF0IjoxNTE2MjM5MDIyfQ.SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c`) -> must return `true`.
       - `Bearer eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.abc123def456` -> must return `true`.
       - `https://alice:s3cr3tPass@example.com/path` -> must return `true`.
       - `https://example.com/callback?token=abcdef123456` -> must return `true`.
       - Normal URL `https://example.com/docs/getting-started` -> must return `false`.
3. Note: Keep `tests/check.sh` compatible with `bash -n` and avoid leaving `__pycache__` behind.

## Verification Gate
- `bash -n /home/xthintain/gitRepo/clarity-shell/tests/check.sh` -> expected: exit `0`.
- `bash /home/xthintain/gitRepo/clarity-shell/tests/check.sh` -> expected: exit `0` (`All checks passed.`).

## Blocker Policy
If any Wave 1 fix fails a regression test, do NOT modify production code outside `tests/check.sh`; return `STATUS: FAILED` with the exact failing test name and output so Tier 1 can re-dispatch remediation.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: list of absolute paths (or `none`)
- `SUMMARY`: 1–3 bullets with `file:line` references
- `VERIFICATION`: command(s), exit code, pass/fail summary
- `RISKS_OR_NOTES`: out-of-scope observations (untouched)
