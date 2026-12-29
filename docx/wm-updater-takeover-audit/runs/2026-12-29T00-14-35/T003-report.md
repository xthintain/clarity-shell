# T003 Report — Hyprland Config & Native Plugin Hot-Reload Safety

- **Model**: `Gemini Helium (High)`
- **STATUS**: `DONE`
- **CHANGED_FILES**: `none`

## Baseline Confirmed Clean
- `0` `STB_GNU_UNIQUE` symbols and no `DF_1_NODELETE` in `~/.local/lib/clarity-wm.so`.
- `GeomMemory` writer thread joined & flushed synchronously before `PLUGIN_EXIT()` returns.
- `IPCBridge::registerAll()`/`unregisterAll()` match 1:1.

## Findings

| ID | Severity | Location | Title & Failure Scenario | Empirical Proof | Minimal Fix Direction |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `T003-F01` | `P1` | `plugins/clarity-wm/src/main.cpp:209-219` | **Hot-reload unminimizes all minimized windows & wipes LIFO order**: `PLUGIN_EXIT()` unconditionally calls `setHidden(false)`, `setSuspended(false)`, `setMinimized(false)` because it cannot distinguish permanent unload from live reload. | Verified by Tier 1 (`main.cpp:208-218`). | Write short-lived reload snapshot (or reload marker) in `$XDG_RUNTIME_DIR/clarity/`; restore `minimized`/`minimizedSeq` in `PLUGIN_INIT()` and emit `claritywm` sync event. |
| `T003-F02` | `P1` | `plugins/clarity-wm/src/main.cpp:42-43,233`, `wm_core.cpp:313-320,535-539`, `geom_memory.cpp:480-494` | **Hot-reload loses `maximized`, `snappedZone`, `savedBox`, and `savedMonitorName`**: Maximized windows lose pre-maximize box; snapped windows revert to `NONE`. | `wm_core.cpp:535-539`. | Serialize transient WM window state keyed by address + Hyprland instance signature on `PLUGIN_EXIT()`, restore & unlink in `PLUGIN_INIT()` if fresh (<30s). |
| `T003-F03` | `P2` | `plugins/clarity-wm/src/state.hpp:29-99`, `main.cpp:204-236` | **Hot-reload resets runtime IPC config** (`theme`, `snapEnabled`, `titlebarEnabled`, `titlebarClasses`); live `theme` is `"warm"`, default is `"dark"`. | Live `hyprctl clarity status` vs `state.hpp:29`. | Persist runtime prefs in reload snapshot (and/or re-sync from `clarity-shell` on rising edge). |
| `T003-F04` | `P2` | `hypr/hyprland.lua:548-605` | **Keybind `pcall` swallow, unconditional Dock bounce, and inconsistent `snap_direct_*` path**. | Trace of `hypr/hyprland.lua:552-605`. | Check `local ok = pcall(...)` and fall back to `hyprctl clarity`; gate `dock bounceClass` on success. |
| `T003-F05` | `P2` | `plugins/clarity-wm/src/main.cpp:44-48,150-170,230-234`, `geom_memory.cpp:639-651` | **Mid-drag hot-reload drops `GeomMemory` capture and clears Snap preview**. | Trace of `evDragEnded` + `geom_memory.cpp:639-651`. | Seed `activeDragWindow`/`activeDragMode` from `g_layoutManager->dragController()` in `PLUGIN_INIT()`. |
| `T003-F06` | `P2` | `plugins/clarity-wm/src/main.cpp:204-235`, `titlebar.cpp:351-358` | **`PLUGIN_EXIT()` teardown ordering & missing decoration refresh**: Resets 9 global `ev*` listeners *after* `Titlebar::removeAll()` and unhiding windows. | `main.cpp:205-233`. | Reset global `ev*` listeners first before hooks/IPC/decorations teardown; refresh/damage in `removeAll()`. |
| `T003-F07` | `P3` | `hypr/hyprland.lua:58-71` | **Startup ordering**: `hyprpm reload -n` blocks before `clarity-wm-ensure.sh`; log lacks timestamps/size cap and no `--wait-pkg`. | `git show 25a9d3e -- hypr/hyprland.lua`. | Run `hyprpm` after or backgrounded; add timestamp + size cap. |
| `T003-F08` | `P3` | `plugins/clarity-wm/src/main.cpp:179-189`, `wm_core.cpp:458-552` | **Redundant attach on unmanaged windows & ignored `XWaylandDrag::installHook()` return**. | `main.cpp:180-189`. | Guard loop with `WM::isManagedWindow(win)`, skip duplicate `syncForWindow`, warn if hook fails. |
| `T003-F09` | `P3` | `plugins/clarity-wm/src/main.cpp:33-40,191-195` | **No `claritywm` Socket2 readiness event on `PLUGIN_INIT()`**; `g_state.handle` assigned before hash check. | `main.cpp:33-40,191-195`. | Emit `Compat::postSocket2Event("claritywm", "ready")` at end of `PLUGIN_INIT()`; assign `handle` after check. |

## Verification Summary
- `luac -p hypr/hyprland.lua` -> exit `0`
- `hyprctl plugin list` / `clarity ping` / `clarity status` / `configerrors` -> exit `0`
- `readelf -d` / `STB_GNU_UNIQUE` count -> `0` unique symbols, no `NODELETE`
- `sha256sum` repo vs `~/.config/hypr/hyprland.lua` -> identical
- `git status --short` -> only `?? docx/wm-updater-takeover-audit/`
