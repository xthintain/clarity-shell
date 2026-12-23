# T005 Report — Quickshell Update Watcher & ControlCenter Badge

- **Subagent**: `e4879f1e-209f-46da-aea0-c4efd418fa1b` (`Gemini Helium (High)`)
- **Status**: `DONE`
- **Owned Files**:
  - `quickshell/ShellState.qml` (+59/-? lines)
  - `quickshell/panels/ControlCenter.qml` (+55 lines)

## Summary
- Converted `ShellState.qml` root from `QtObject` to zero-size `Item` hosting `Quickshell.Io.FileView` watching `~/.local/state/clarity/updates-status.json` (`onFileChanged: reload()`), exposing `pendingUpdatesCount` and `updatesCheckedAt` via guarded JSON parsing.
- Added subtle `6×6` `Theme.accent` dot on the ControlCenter Settings button and compact `"有 N 项应用更新"` banner row above `Log Out`, shown only when `ShellState.pendingUpdatesCount > 0`. Clicking opens `clarity-settings --page updates`.

## Verification
- Deployed to `~/.config/quickshell/clarity-shell/` and reloaded cleanly (`ping: pong`, zero warnings/errors, `log.qslog` stable at 869K, `/run/user/1000` at 1%).
- Visually verified via `cc_updates.png` showing the accent dot and `"有 4 项应用更新 ›"` row.
