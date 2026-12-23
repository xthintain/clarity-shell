# T001 Report — Quickshell Core Singletons Fixes

- **Task**: `T001-quickshell-core-fixes`
- **Executor Model**: `Gemini Helium (High)` (`TypeName: self`, `Workspace: inherit`)
- **Remediation Rounds**: `1` (Round 1 replaced QML `property bool _scanQueued` with signal-free `readonly property var _priv: ({ scanQueued: false })` after Tier 1 live log verification caught a binding loop)
- **STATUS**: `DONE`
- **CHANGED_FILES**:
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/IconFallback.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/DockState.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/Ipc.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/ScreenshotState.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/AudioBus.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/ClipboardState.qml`

## Summary
- `IconFallback.qml` (`T002-06`): Deferred `scheduleScan(false)` via `Qt.callLater` guarded by signal-free `readonly property var _priv: ({ scanQueued: false })` without reading `scanProc.running`/`scanTimer.running` inside `resolve()`; eliminated all live QML binding-loop warnings.
- `DockState.qml` (`T001-01`): Removed blind `sleep 1.2; pkill -i -x` from `quitApp()`.
- `Ipc.qml` (`T001-02`, `T001-04`, `T001-10`): Replaced raw `Number(v)` with `ipcRoot._parseFiniteNumber(v)` in `settings.applyPref()` (rejecting `""` / whitespace as `"invalid"`); shared `wpctl`/`pactl` `_volumeUpCmd()` (capped `<= 100%`) and `_volumeDownCmd()` across `osd.*` and `audio.*`.
- `ScreenshotState.qml` (`T001-03`): Added `_grabGen`/`_cropGen`/`_cancelled` guards, stopped `cropper` on `cancel()`, and ignored stale `onExited` callbacks.
- `AudioBus.qml` (`T001-04`): Imported `Quickshell.Services.Pipewire` directly (avoiding singleton cycle with `AudioState`) and added `pactl` fallbacks for `setStreamVolume`, `setDefaultSink`, `setDefaultSource`, and `setDefaultDevices`.
- `ClipboardState.qml` (`T001-05`): Detected Bearer tokens, JWTs (`<=8192`), token prefixes (`<=4096`), credentialed URLs, and sensitive query params before length/whitespace/URL early returns.
