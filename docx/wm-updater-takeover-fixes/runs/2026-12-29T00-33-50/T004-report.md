# T004 Report — Quickshell Fallback, Resync & Rising-Edge Theme Sync

- **Model**: `Gemini Helium (High)`
- **STATUS**: `DONE`
- **CHANGED_FILES**:
  - `quickshell/DockState.qml`
  - `quickshell/ShellState.qml`
  - `quickshell/Ipc.qml`
  - `quickshell/shell.qml`

## Summary
- Added `stderr: StdioCollector` and `_lastHyprCmd` logging/recovery to `hyprQueueProc` (clearing `_pendingMinimizeUntil` and restarting `minRefreshTimer` on non-zero exit).
- Gated `restoreMinimized`, `restoreLastOnActiveWs`, `restoreAllMinimized`, and `minimizeAll` on `root._clarityWmAvailable` (and disabled `Minimize All` in `menuItems`).
- Added `clarityProbeTimer` (`1s -> 2s -> 5s` backoff, not gated by `LockState.locked`) + immediate `claritywm` event reset (Contract 3), and exposed public `clarityWmAvailable` on `DockState` and in `dock.dynamicState()`.
- Fixed `_applyClarityWindows` error-vs-sequence ordering & `_minRefreshQueued` leak; populated `active` in `_applyFallbackClients`; removed dead `_minimizedAddrs`; lowercased `_normalizedAddress`; stopped `restoreLastOnActiveWs` dispatching when `best === null`.
- Hardened `ShellState.qml` `updates-status.json` `FileView` (strict integer parsing, preserve state on transient read error, reset only on `FileViewError.FileNotFound`, 60s recovery reload timer, fixed `toggleOnly("settings")`).
- Added rising-edge `Connections` on `DockState.onClarityWmAvailableChanged` in `quickshell/shell.qml` calling `root.syncBarTheme()`.

## Verification
- Python lexical/brace/paren/import validator on all 4 QML files -> exit `0`
- `rg` checks confirmed `_minimizedAddrs` removed (`0` matches) and all gates/wiring present
- Tier 1 live restart of Quickshell: zero warnings/errors in log (`h2f1mrksqt/log.log`), `dock.dynamicState` returns `"clarityWmAvailable":true`.
