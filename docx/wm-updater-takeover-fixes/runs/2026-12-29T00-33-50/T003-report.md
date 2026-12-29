# T003 Report — `clarity-wm` Hot-Reload State Preservation & `hyprland.lua`

- **Model**: `Gemini Helium (High)`
- **STATUS**: `DONE`
- **CHANGED_FILES**:
  - `plugins/clarity-wm/src/main.cpp`
  - `plugins/clarity-wm/src/wm_core.cpp`
  - `plugins/clarity-wm/src/titlebar.cpp`
  - `hypr/hyprland.lua`
  - (`plugins/clarity-wm/src/state.hpp` required no changes)

## Summary
- Implemented Contract 2 hot-reload marker/snapshot (`mkstemp` + `fchmod 0600` + `rename` / `O_NOFOLLOW` + `fstat`, `< 60s`, matched on `HYPRLAND_INSTANCE_SIGNATURE` + `getpid()`) preserving `minimized`, `minimizedSeq`, `maximized`, `snappedZone`, `savedBox`, `savedMonitorName`, `theme.mode`, `snapEnabled`, `titlebarEnabled`, `titlebarClasses`, and `minimizeSeq`.
- Reset all 9 global `ev*` listeners first in `PLUGIN_EXIT()`, skipped unhiding minimized windows when preserving reload state (still unhiding on normal unload), and added `onWindowUpdate`/`damageWindowAndMonitor` in `Titlebar::removeAll()`.
- Seeded `activeDragWindow`/`activeDragMode` from `dragController()` in `PLUGIN_INIT()`, guarded window attach loop with `WM::isManagedWindow(win)`, avoided redundant `Titlebar::syncForWindow`, warned on `!XWaylandDrag::installHook()`, moved `g_state.handle` assignment after ABI hash check, and emitted `Compat::postSocket2Event("claritywm", "ready")` (Contract 3).
- Hardened `hypr/hyprland.lua`: timestamped & capped `clarity-wm-load.log`, `clarity-wm-ensure.sh --wait-pkg` before backgrounded `hyprpm reload -n`, `local ok = pcall(...)` fallback to `hyprctl clarity`, and gated `dock bounceClass`.

## Verification
- `luac -p hypr/hyprland.lua` & inner/outer `sh -n` -> exit `0`
- `/tmp` clean build of `plugins/clarity-wm` -> exit `0` (zero errors/warnings)
- Tier 1 live hot-reload test: `theme: "warm"` preserved verbatim across `clarity-wm-ensure.sh --reload` (`CLARITY_WM_STATUS=reloaded`), marker/snapshot cleaned up.
