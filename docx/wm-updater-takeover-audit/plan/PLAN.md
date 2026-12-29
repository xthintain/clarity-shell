# Technical Plan: Clarity WM Rebuild, Updater Takeover & Hot-Reload Audit

## 1. Affected Files & Disjoint Audit Partitions

| Task | Primary Read Scope (Disjoint) | Key Integration Focus |
| :--- | :--- | :--- |
| `T001` | `scripts/clarity-wm-ensure.sh`, `system/clarity-wm-rebuild.{path,service,hook}`, `install.sh` (`L970-1045`, `L2170-2290`) | Rebuild locking, `wait_for_pkg_manager`, header/ABI stamping, reload flags, pacman/systemd env & path triggers |
| `T002` | `scripts/clarity-updater`, `system/clarity-update-check.{service,timer}`, `install.sh` (`L1365-1425`), `apps/clarity-settings/src/pages_updates.rs` | `_post_system_upgrade_takeover()`, `_quickshell_has_stale_libs()`, race with `clarity-wm-rebuild.service`, UI `detail` rendering |
| `T003` | `hypr/hyprland.lua`, `plugins/clarity-wm/Makefile`, `plugins/clarity-wm/src/*.{cpp,hpp}` | Startup `clarity-wm-ensure.sh` exec, keybind fallback, `PLUGIN_INIT`/`PLUGIN_EXIT` hot-reload state/listeners/hooks |
| `T004` | `quickshell/DockState.qml`, `quickshell/ShellState.qml`, `quickshell/Ipc.qml` (read-only cross-check of `quickshell/panels/Dock.qml` consumers if needed) | `_clarityWmAvailable` transitions, fallback polling, `minimized` state loss/resync on reload, silent `hyprctl clarity` failures |

## 2. Boundary Contracts & Subtle Edge-Case Matrix

### 2.1 Rebuild & Takeover Race (`T001` <-> `T002`)
- **Contract**: System upgrade (`dnf`/`dnf5`/`pacman` via `pkexec` in `clarity-updater`) triggers kernel/VFS changes to `/usr/bin/Hyprland` and `/usr/include/hyprland/src/{version.h,plugins/PluginAPI.hpp}`, waking `clarity-wm-rebuild.path` -> `clarity-wm-rebuild.service` (`clarity-wm-ensure.sh --wait-pkg --reload-if-rebuilt`), **and** upon `pkexec` exit, `clarity-updater` synchronously runs `_post_system_upgrade_takeover()` invoking `clarity-wm-ensure.sh --wait-pkg --reload-if-rebuilt` with `timeout=240`.
- **Audit Checkpoints**:
  - `flock -w 60 9 || exit 0` (`clarity-wm-ensure.sh:L201`): If process B times out waiting on lock, it exits `0` with `REBUILT=false`, yet proceeds to reload/load checks (`L221+`). If process A is still running or failed (`exit 1`), what does `clarity-updater` report?
  - `pgrep -x 'dnf|dnf5|rpm|pacman|yay|paru|apt|apt-get|dpkg'` (`L50`): Linux `/proc/<pid>/comm` is truncated to 15 chars, and `pgrep -x` uses full-string match on `comm` (e.g., Python/wrapped `dnf` or `packagekitd` or `systemd-inhibit`? What is `dnf5`'s actual `comm`?).
  - `current_hypr_stamp()` (`L102-122`): Checks `/usr/include/hyprland/src/version.h` macros (`AQUAMARINE_VERSION`, `HYPRUTILS_VERSION`, etc.) and `Hyprland` binary `stat`. Does `version.h` update when *only* `hyprutils-devel` / `aquamarine-devel` / `hyprgraphics-devel` / `gcc` / `glibc` upgrades independently, or are those macros baked into `hyprland-devel`'s `version.h` at Hyprland build time?
  - `stamp_before` vs `stamp_after` (`L137-155`): If `want_stamp` was captured *outside* or at start, and `REBUILT=true` vs `REBUILT=false` interacts with `--reload-if-rebuilt` and the retry path (`L239-250`, where `rebuild_plugin` does NOT set `REBUILT=true`).
  - `install.sh` (`L1021-1033`) vs `clarity-wm-rebuild.service`: `PATH`, `HYPRLAND_INSTANCE_SIGNATURE`, `WAYLAND_DISPLAY`, `DISPLAY` in systemd user manager, plus Arch `clarity-wm-rebuild.hook` running `su -s /bin/sh "$u" -c "\"$bin\" --rebuild-only --force"` with `--force` while `clarity-wm-rebuild.path` may simultaneously fire `clarity-wm-rebuild.service`.
  - Duplicate desktop notifications: `clarity-wm-ensure.sh` (`L226-230`, `L260-264`) sends `notify-send` on takeover/reboot-needed **and** `clarity-updater` appends takeover notes to `detail` (rendered in `clarity-settings`) plus `_quickshell_has_stale_libs()` `notify-send`.

### 2.2 Stale-Lib Detection & Updater Lifecycle (`T002`)
- **Contract**: `_quickshell_has_stale_libs()` scans `pgrep -x quickshell` -> `/proc/<pid>/maps` for `(deleted)` + `markers = ("/quickshell", "/libQt6", "/libwayland-", "/libEGL", "/libGL")`.
- **Audit Checkpoints**:
  - Process name truncation/matching (`quickshell` <= 15 chars, what about `quickshell` symlink/wrapper or multiple sessions/users?), `/proc/<pid>/maps` false positives (e.g., memfd/JIT/QML cache/shader cache vs `.so` files, or `libQt6*.so*` vs `/usr/lib64/qt6/plugins/...` or `libmesa` / `libEGL_mesa` / `libGLX` / `libdrm` / `libvulkan` / `libxkbcommon` / `libicu` missed by `markers`).
  - `timeout=240` in `_post_system_upgrade_takeover()` vs `wait_for_pkg_manager` `max_wait=180` + two builds/retries + `TIMEOUT_ACTION_MS` in `apps/clarity-settings/src/pages_updates.rs`.
  - Non-interactive execution / D-Bus absence / `detail` truncation or formatting in `pages_updates.rs` (`L379`, `L404-419`).

### 2.3 Hyprland Config & Native Plugin Hot-Reload (`T003`)
- **Contract**: `hypr/hyprland.lua` launches `clarity-wm-ensure.sh` asynchronously at `hyprland.start` (`L65-72`), and keybinds (`L542-598`) invoke `hl.plugin.clarity.*` with fallback to `hyprctl clarity ...`. On live reload (`hyprctl plugin unload "$SO_PATH"` then `hyprctl plugin load "$SO_PATH"`), `PLUGIN_EXIT()` tears down state and `PLUGIN_INIT()` re-attaches to open windows.
- **Audit Checkpoints**:
  - `PLUGIN_EXIT()` (`main.cpp:L207-235`): Unhides & unsuspends all `minimized` windows (`win->setHidden(false)`, `win->setSuspended(false)`, `win->backend().setMinimized(false)`), causing minimized windows to flash/unminimize across workspaces on hot-reload—and `PLUGIN_INIT()` (`L187-194`) re-attaches them as visible, permanently losing minimized state!
  - `hyprctl plugin unload "$SO_PATH"` path matching: If `$SO_PATH` (`~/.local/lib/clarity-wm.so`) vs symlink or `install -Dm755` inode replacement before `unload` (note `clarity-wm-ensure.sh` installs new `.so` via `install -Dm755` **before** calling `hyprctl plugin unload "$SO_PATH"`!). Does Hyprland match `unload` by path string or handle, and what happens to `dlopen`/`dlclose` or `PLUGIN_EXIT` if the `.so` file on disk was replaced before `unload`?
  - Active drag (`evDragMotion`/`evDragEnded`), `Snap::clearPreview()`, per-window `SClarityWindowEntry` listeners (`stateReqListener`, `resizeListener`), `XWaylandDrag::uninstallHook()`, `IPCBridge::unregisterAll()`, `Titlebar::removeAll()`, `GeomMemory::saveAllOpen()` / `load()` race.
  - `hypr/hyprland.lua` `exec_cmd` fallback if `clarity-wm` is dead or `hl.plugin.clarity` is stale after unload.

### 2.4 Quickshell Fallback & Resync (`T004`)
- **Contract**: `DockState.qml` polls `hyprctl clarity windows` (`minPoll`) and falls back to `hyprctl clients -j` (`fallbackPoll`) when `clarity-wm` fails; `ShellState.qml` watches `updates-status.json` via `FileView`.
- **Audit Checkpoints**:
  - During `unload` -> `load` window of `clarity-wm.so`, `minPoll` (`hyprctl clarity windows`) fails -> `_clarityWmAvailable = false` -> `fallbackPoll` wipes `minimizedClients = []` (`L756-759`) and `_minimizedAddrs = ({})`. When `clarity-wm.so` reloads, `PLUGIN_INIT` emits no `claritywm` event, so `DockState` waits up to `30000ms` safety-net timer (`L833`) unless another window event fires!
  - `minimizeAll()` (`L2069`), `restoreMinimized()` (`L1756`), `restoreLastOnActiveWs()` (`L1782`), `restoreAllMinimized()` (`L1846`) unconditionally call `hyprctl clarity ...` without checking `_clarityWmAvailable`, performing `_optimisticMarkMinimized` / `_optimisticMarkRestored` even when the command silently fails!
  - `_clarityWmAvailable` transition flapping, `allClients` staleness during `_pollStartSeq !== _mutationSeq` (`L634`), and `ShellState.qml` `updates-status.json` missing/atomic-rename `FileView` behavior.

## 3. Risks & Mitigations
| Risk | Impact | Mitigation | Enforced In |
| :--- | :--- | :--- | :--- |
| R-01 | Subagent edits a source file during audit | Strict `READ-ONLY` mode, empty `ownedPaths`, Tier 1 `git status` check | `T001`–`T004` |
| R-02 | Duplicate findings across boundary files | Disjoint primary file scopes + explicit cross-task interface handoff notes | `T001`–`T004` |
| R-03 | Speculative claims without proof | Require exact `file:line`, trace/command output, and severity rubric (`P0`–`P3`) | `T001`–`T004` |
| R-04 | Re-reporting fixed bugs from `logic-audit-fixes` | Explicit check against `docx/logic-audit-fixes/` baseline unless regression exists | `T001`–`T004` |

## 4. Execution Strategy & Wave Graph
- **Wave 1 (4 Disjoint Parallel `READ-ONLY` Subagents)**:
  - `T001`: Rebuild/Ensure Script & System/Pacman Triggers (`scripts/clarity-wm-ensure.sh`, `system/clarity-wm-rebuild.*`, `install.sh` WM sections)
  - `T002`: Updater Takeover, Stale-Lib Detection & Settings UI (`scripts/clarity-updater`, `system/clarity-update-check.*`, `install.sh` updater sections, `apps/clarity-settings/src/pages_updates.rs`)
  - `T003`: Hyprland Wiring & Native Plugin Hot-Reload Safety (`hypr/hyprland.lua`, `plugins/clarity-wm/`)
  - `T004`: Quickshell Fallback, Resync & Live Status Integration (`quickshell/DockState.qml`, `quickshell/ShellState.qml`, `quickshell/Ipc.qml`)
- **Post-Wave 1 (Tier 1 Convergence)**:
  - Deduplicate cross-boundary findings, rank `P0`–`P3`, verify `git status` shows zero non-doc edits, and record `runs/<timestamp>/VERIFY.md`.
