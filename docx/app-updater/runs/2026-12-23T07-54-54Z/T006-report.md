# T006 Report — Offline Regression Tests

- **Subagent**: `1b5f0206-7e2c-4357-92d3-6aa879a19baf` (`Gemini Helium (High)`)
- **Status**: `DONE`
- **Owned Files**:
  - `tests/check.sh` (+603 lines)

## Summary
- Added `clarity-updater` `py_compile`, `clarity-update-check.{service,timer}` INI validation, and offline unit tests `6x` (`clarity-updater`), `6y` (`clarity-desktop-helper` + `clarity-app-launch`), and `6z` (`install.sh deploy_updater`).
- Caught real `clarity-app-launch` `_find_desktop_helper()` non-executable fallback defect, resolved in `T002` Round 1.

## Verification
- `PYTHONDONTWRITEBYTECODE=1 bash tests/check.sh` exited `0` (`82` `[PASS]` checks, `All checks passed.`) after both `T002` Round 1 and `T001` Round 1 edits.
