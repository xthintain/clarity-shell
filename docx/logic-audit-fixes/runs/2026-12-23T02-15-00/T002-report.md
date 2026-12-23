# T002 Report — Quickshell UI Panels & Components Fixes

- **Task**: `T002-quickshell-ui-fixes`
- **Executor Model**: `Gemini Helium (High)` (`TypeName: self`, `Workspace: inherit`)
- **Remediation Rounds**: `0`
- **STATUS**: `DONE`
- **CHANGED_FILES**:
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/LockScreen.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/components/ListRow.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/Dock.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/components/TrayIcon.qml`

## Summary
- `LockScreen.qml` (`T002-01` P0, `T002-02` P1): Removed `LockState.unlock()` from `onLockedChanged` (logs warning on protocol drop instead of bypassing PAM); replaced broken declarative `text: LockState.password` binding with `Connections { target: LockState; function onPasswordChanged() ... }`.
- `ListRow.qml` (`T002-03` P1, `T002-13` P2): Set `z: -1` on the full-row `MouseArea` so trailing `slot` controls receive clicks, and anchored text `RowLayout`/`ColumnLayout` between `parent.left` and `slot.left` so `Text.ElideRight` elides cleanly.
- `Dock.qml` (`T002-04` P1) & `TrayIcon.qml` (`T002-05` P1): Scoped `trayChevronBtn` `onTrayOpenChanged` to `ShellState.popoverScreen === dock.screen`, passed `dock.screen` on click and as `TrayIcon.hostScreen`, updated `TrayState.popupScreen` before opening tray menus, and cleared `DockPreview` on tray click/menu open.
