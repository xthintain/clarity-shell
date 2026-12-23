# T002 Report — `clarity-desktop-helper` Staging/Rollback & Launch Hook

- **Subagent**: `6c43dae8-9430-4468-9135-2389181f8e97` (`Gemini Helium (High)`)
- **Status**: `DONE` (1 fix round caught by T006)
- **Owned Files**:
  - `scripts/clarity-desktop-helper` (+619 lines)
  - `scripts/clarity-app-launch` (+48 lines)

## Summary
- Extended `clarity-desktop-helper` with `--app-version`, `--update-kind`, `--update-source`, `X-Clarity-*` desktop metadata, and `stage-archive`, `apply-staged`, and `rollback` subcommands reusing safe tar extraction/validation, `/proc/[0-9]*/exe` busy detection (stripping `" (deleted)"`), max 2 `.bak-*` backups, and strict `[Desktop Entry]` INI editing with control-character rejection.
- Extended `clarity-app-launch` to read `X-Clarity-*` metadata and execute `apply-staged` pre-launch.
- **Round 1 Fix**: `_find_desktop_helper()` previously required `+x`, causing repo-local `0644` helpers to be skipped in test `6y`. Updated to check `is_file()` and fall back to `[sys.executable, helper, ...]` (matching `clarity-updater`).

## Verification
- Verified by `tests/check.sh` test `6y` (`stage-archive`, traversal guard, auto-apply on launch, and `rollback`).
