# T003: Audit Hyprland Wiring & Native Plugin Hot-Reload Safety

- **Mode**: `READ-ONLY`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `self` (selected so read-only CLI checks like `luac -p`, `hyprctl`, and `strings` can run; zero edits permitted)
- **Workspace**: `inherit`
- **Depends On**: `-`

## Goal
Produce a complete, evidence-backed `READ-ONLY` audit of `hypr/hyprland.lua` startup/keybind integration with `clarity-wm-ensure.sh` / `clarity-wm.so`, and `plugins/clarity-wm/` hot-reload safety across `PLUGIN_INIT()`, `PLUGIN_EXIT()`, IPC, hooks, listeners, and `GeomMemory`.

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/wm-updater-takeover-audit/plan/PLAN.md`
- Disjoint Read Scope:
  - `/home/xthintain/gitRepo/clarity-shell/hypr/hyprland.lua` (lines 1–753, especially `L55–100` startup & `L429–605` native WM + keybinds)
  - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/Makefile`
  - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/main.cpp` (lines 1–236)
  - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/state.hpp` (lines 1–119)
  - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/compat.hpp`
  - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/ipc.{cpp,hpp}`
  - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/wm_core.{cpp,hpp}`
  - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/titlebar.{cpp,hpp}`
  - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/snap.{cpp,hpp}`
  - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/geom_memory.{cpp,hpp}`
  - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/xwayland_drag.{cpp,hpp}`
- Reference commit (read-only): `git show 25a9d3e -- hypr/hyprland.lua`

## Owned Paths (Strict Scope)
- Allowed to modify:
  - `(none — strictly READ-ONLY audit)`
- Forbidden / Non-goals:
  - Do NOT edit, create, or delete any file in the workspace (including `docx/`).
  - Do NOT run `make`, `hyprctl plugin unload/load`, `hyprctl reload`, `git commit`, or `git push`.
  - Do NOT audit `scripts/clarity-wm-ensure.sh` (`T001`), `scripts/clarity-updater` (`T002`), or `quickshell/*.qml` (`T004`).

## Research Steps
1. Read `hypr/hyprland.lua` (`L50–105`, `L425–615`, and any `hl.plugin` or `reload` handlers) plus `git show 25a9d3e -- hypr/hyprland.lua`:
   - Check startup `bg` subshell: `clarity-wm-ensure.sh >>$load_log 2>&1 || true` vs fallback `hyprctl plugin load ~/.local/lib/clarity-wm.so`. What happens if `hyprland.start` runs before `HYPRLAND_INSTANCE_SIGNATURE` / `PATH` / `DISPLAY` is exported or while `quickshell` starts immediately?
   - Check `hl.plugin.clarity.*` vs `hl.dispatch(hl.dsp.exec_cmd("hyprctl clarity ..."))` in `minimize`, `restore_minimized`, `maximize`, `snap_*`, and `snap_direct_*`—behavior if `clarity-wm` is dead, unloaded, or reloaded mid-session (e.g. does `hl.plugin.clarity` exist at all in Hyprland Lua API, or does it silently fall through to `hyprctl clarity` which fails silently via `exec_cmd`?).
2. Read `plugins/clarity-wm/src/main.cpp` and `state.hpp` completely, then inspect every teardown/re-init path in `wm_core.cpp`, `ipc.cpp`, `titlebar.cpp`, `snap.cpp`, `geom_memory.cpp`, `xwayland_drag.cpp`, and `compat.hpp`:
   - **Minimized windows on `PLUGIN_EXIT()`** (`main.cpp:L214–223`): `win->setHidden(false); win->setSuspended(false); win->backend().setMinimized(false);` unminimizes every minimized window during hot-reload (`--reload` / `--reload-if-rebuilt`), causing minimized windows to flash onto the screen and permanently lose minimized state in `PLUGIN_INIT()`! Also check `maximized` / `snappedZone` / `savedBox` loss across `PLUGIN_EXIT()` -> `PLUGIN_INIT()`.
   - **Active drag / snap state**: What happens if hot-reload triggers while a window is being dragged/resized or while `Snap` preview overlay is active?
   - **Listener & hook leaks / double-registration**: Check `SClarityWindowEntry::stateReqListener`, `resizeListener`, `titlebarDeco`, `g_state.ev*` (9 global listeners), `IPCBridge::registerAll()`/`unregisterAll()`, `XWaylandDrag::installHook()`/`uninstallHook()`, and `Titlebar::removeAll()` (especially whether `window->removeWindowDeco` or raw pointer destruction is safe during `PLUGIN_EXIT()`).
   - **`GeomMemory` flush/load race**: `GeomMemory::saveAllOpen()` in `PLUGIN_EXIT()` vs `GeomMemory::load()` + `trackExisting(win)` in `PLUGIN_INIT()`, plus `g_state.minimizeSeq` reset to `0`.
   - **ABI / `PLUGIN_API_VERSION()` / `__hyprland_api_get_hash()`** (`main.cpp:L28–40`): Verify what happens on `hyprctl plugin load` when `clarity-wm.so` is loaded after `install -Dm755` replaced the file on disk before `unload`, or when Hyprland upgraded in-place vs on disk.
3. Classify every confirmed finding (`P0`–`P3`) with `file:line`, failure scenario, empirical proof, and minimal recommended fix direction.

## Verification Gate
- `luac -p hypr/hyprland.lua 2>&1 || true` (and `command -v luac` check) -> expected: syntax check without executing Lua config.
- `hyprctl version -j 2>&1 || true` and `hyprctl plugin list 2>&1 || true` -> expected: read-only check of currently loaded plugin state if Hyprland session is reachable.
- `strings ~/.local/lib/clarity-wm.so 2>/dev/null | grep -E 'clarity-wm|0\.4\.0|PLUGIN_' | head -n 20 || true` -> expected: read-only symbol/version verification.
- `git status --short` -> expected: no new modifications to any repo files.

## Blocker Policy
If a command or file needed for read-only inspection is missing or inaccessible, report `STATUS: BLOCKED` with exact error output; never modify files.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: `none`
- `FINDINGS`: list of findings, each containing:
  - `ID` & `Severity` (`P0` | `P1` | `P2` | `P3`)
  - `Location` (`file:line`)
  - `Title` & `Failure Scenario`
  - `Empirical Proof` (exact code trace or read-only command output)
  - `Minimal Fix Direction`
- `VERIFICATION`: exact command(s), exit code, and observed output summary
- `RISKS_OR_NOTES`: boundary observations for `T001`/`T002`/`T004`
