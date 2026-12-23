# T004 Report — `clarity-settings` Updates Page

- **Subagent**: `ab906999-cefe-404c-92cd-74cb9acf427d` (`Gemini Helium (High)`)
- **Status**: `DONE`
- **Owned Files**:
  - `apps/clarity-settings/src/pages_updates.rs` (new, 720 lines)
  - `apps/clarity-settings/src/main.rs` (+1 line)
  - `apps/clarity-settings/src/prefs.rs` (+14 lines)
  - `apps/clarity-settings/src/window.rs` (+28 lines)

## Summary
- Added native GTK4「软件更新」page (`"updates"` route) backed asynchronously by `clarity-updater` (`clarity_updater_path()` / `run_updater_json()`).
- Displays overview card (pending count, last check timestamp, Check / Update All), grouped rows (用户应用 / 第三方 RPM / 系统更新 / Clarity Shell), per-app policy dropdowns, and Upgrade / Rollback buttons.

## Verification
- `cargo check --locked` and `cargo test --locked` passed via `tests/check.sh`.
- Release binary installed to `~/.local/bin/clarity-settings` (2,147,416 bytes); visually verified via `settings_updates.png` (`io.clarity.Settings | 系统设置 — 软件更新`).
