# T003 Report — `install.sh` Integration

- **Subagent**: `013a8b33-78fe-4122-9c9c-a6dc5e3e741f` (`Gemini Helium (High)`)
- **Status**: `DONE`
- **Owned Files**:
  - `install.sh` (+32 lines)

## Summary
- Added `deploy_updater()` to install `scripts/clarity-updater` to `~/.local/bin/clarity-updater` (`0755`) and `system/clarity-update-check.{service,timer}` to `~/.config/systemd/user/` (`0644`).
- Wired `deploy_updater()` into `step_deploy_helpers()` and enabled `clarity-update-check.timer` in `activate_autostart_session()`.

## Verification
- `bash -n install.sh` exit 0.
- `bash install.sh --dry-run --only deploy_helpers` printed all three `[dry-run] install ...` lines cleanly.
- `tests/check.sh` test `6z` passed (`DRY_RUN=true` and real temp install).
