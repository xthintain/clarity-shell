# T004 Report — Clarity WM Geometry Memory Sync Fix

- **Task**: `T004-clarity-wm-geom-fix`
- **Executor Model**: `Gemini Helium (High)` (`TypeName: self`, `Workspace: inherit`)
- **Remediation Rounds**: `0`
- **STATUS**: `DONE`
- **CHANGED_FILES**:
  - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/geom_memory.cpp`

## Summary
- `plugins/clarity-wm/src/geom_memory.cpp` (`T003-05` P1): Updated `stopWriterSync()` to drain any remaining `g_pendingWrite` payload synchronously via `writePayloadSync()` after joining any active worker thread (or immediately when `!worker.joinable()`), ensuring geometry queued by `saveAllOpen()` during `PLUGIN_EXIT` is never lost.
- Built cleanly with `make -C plugins/clarity-wm` (exit `0`, zero warnings).
