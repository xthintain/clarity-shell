# Round 1 Audit Report — Impact & Related-Code

- **Auditor**: `Impact & Related-Code Auditor` (`Gemini Helium (High)`, `cb1d4c6a-beab-42dd-8e04-df49417e5845`)
- **Verdict**: `ISSUES_FOUND`
- **Lens**: `Impact & Related-Code`

## Files Inspected
- `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/runs/2027-01-02T06-44-51/review/round-1/diff.patch`
- `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/plan/SPEC.md`
- `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/plan/PLAN.md`
- `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_core.rs`
- `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_managers.rs`
- `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/prefs.rs`
- `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/widgets.rs`
- `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/window.rs`
- `/home/xthintain/gitRepo/clarity-shell/quickshell/Ipc.qml`
- `/home/xthintain/gitRepo/clarity-shell/quickshell/ShellState.qml`
- `/home/xthintain/gitRepo/clarity-shell/quickshell/shell.qml`
- `/home/xthintain/gitRepo/clarity-shell/quickshell/Theme.qml`
- `/home/xthintain/gitRepo/clarity-shell/quickshell/Motion.qml`
- `/home/xthintain/gitRepo/clarity-shell/quickshell/NotificationStore.qml`
- `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/Dock.qml`
- `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/LockScreen.qml`
- `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/Notifications.qml`
- `/home/xthintain/gitRepo/clarity-shell/hypr/hyprland.lua`
- `/home/xthintain/gitRepo/clarity-shell/hypr/scripts/refresh-cycle.sh`
- `/home/xthintain/gitRepo/clarity-shell/hypr/scripts/touchpad-toggle.sh`
- `/home/xthintain/gitRepo/clarity-shell/install.sh`
- `/home/xthintain/gitRepo/clarity-shell/apps/clarity-common/src/env.rs`
- `/home/xthintain/gitRepo/clarity-shell/apps/clarity-common/src/proc_util.rs`

## Findings

1. **`HIGH`** — `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/Dock.qml:20` (`Theme.qml:384`, `pages_core.rs:1307-1312,1374`, `Ipc.qml:219`, `shell.qml:268,444`) — **`dockIconSize` max (`48 px`) overflows and clips inside fixed `48 px` dock surface**
   - **Evidence**: `Theme.dockHeight` is hardcoded `48`; running pills (`bottomMargin: -5`), focused halos (`margins: -3`), window badges (`topMargin: -3`), and hover lift/scale clip outside `[0, 48]` above ~38 px.
   - **Recommended Fix**: Derive `Theme.dockHeight` dynamically (e.g., `Math.max(48, dockIconSize + 16)`) or cap `dockIconSize` to fit cleanly inside `dockHeight`.

2. **`HIGH`** — `/home/xthintain/gitRepo/clarity-shell/quickshell/shell.qml:325-331` (`shell.qml:472-478`, `hypr/hyprland.lua:191-203,819-821`, `scripts/clarity-keybinds-helper:271`) — **`hyprctl reload` silently reverts customized `kbLayout`, `keyRepeat*`, `touchpad*`, and `pointerSensitivity`**
   - **Evidence**: No `Hyprland.onRawEvent` listener for `configreloaded` exists in `quickshell/`, so any `hyprctl reload` (e.g., after editing a shortcut) resets compositor input settings back to `hyprland.lua`.
   - **Recommended Fix**: Listen to `Hyprland.onRawEvent` (`configreloaded`) in `shell.qml` and re-apply customized input preferences.

3. **`HIGH`** — `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_core.rs:3010-3041` (`Ipc.qml:256-274`, `shell.qml:380-406,585-595`) — **Toggling one touchpad/pointer option silently overwrites the other 3 live/`input.lua` options with defaults**
   - **Evidence**: Pushing a single touchpad key sets `hasCustomTouchpad = true`, causing `applyTouchpadPrefs()` to write all four `ShellState` fields (using untouched defaults for the other three).
   - **Recommended Fix**: Push all four current UI values together from `pages_core.rs` when any touchpad/pointer control changes.

4. **`MEDIUM`** — `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_core.rs:1424-1453` (`install.sh:1216-1255`) — **Switching default file manager leaves `org.freedesktop.FileManager1.service` and `xfce4/helpers.rc` pointing to `clarity-files`**
   - **Evidence**: `install.sh` registers Clarity's user `org.freedesktop.FileManager1.service` and `xfce4/helpers.rc`; `set_default_file_manager()` only updates `xdg-mime`/`gio mime`.
   - **Recommended Fix**: Remove/recreate Clarity-owned `org.freedesktop.FileManager1.service` (and `FileManager=clarity-files` in `xfce4/helpers.rc`) + reload user D-Bus when switching away from / back to `io.clarity.Files.desktop`.

5. **`MEDIUM`** — `/home/xthintain/gitRepo/clarity-shell/hypr/scripts/refresh-cycle.sh:40` — **`refresh-cycle.sh` drops `transform` and `vrr` when cycling refresh rate**
   - **Evidence**: `hl.monitor(...)` omits `transform` and `vrr`, resetting rotation/VRR on `Fn+R`.
   - **Recommended Fix**: Preserve `transform` and `vrr` in `refresh-cycle.sh`.

6. **`MEDIUM`** — `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/prefs.rs:488-496` (`Ipc.qml:228-303`) — **`push_shell_pref` persists IPC-rejected values (`"invalid"` / `"invalid-theme"` / `"unknown-key:*"`) to disk fallback**
   - **Evidence**: `ok = result.success() && out == "ok"` treats explicit rejection as unreachable daemon; empty `uiFont`/`monoFont` falls through to `"unknown-key:*"` in `Ipc.qml`.
   - **Recommended Fix**: Distinguish transport errors from IPC rejections; return `"invalid"` for empty `uiFont`/`monoFont` in `Ipc.qml`.

7. **`LOW`** — `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/window.rs:1291-1310` — **`on_settings_file_changed()` does not sync controls on the visible page for external `settings.json` edits**
   - **Evidence**: Only `themeVariant` and font CSS reload are handled; visible page widgets stay stale on external changes.
   - **Recommended Fix**: Sync visible page controls under `syncing_controls` for changed keys.

8. **`LOW`** — `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_core.rs:1098` — **`on_pick_wallpaper_dir` opens folder dialog at disk `wallpaperDir` instead of `active_wallpaper_dir()`**
   - **Evidence**: Reads stale disk `wallpaper_dir()` instead of in-memory `self.active_wallpaper_dir()`.
   - **Recommended Fix**: Use `self.active_wallpaper_dir()`.

9. **`LOW`** — `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_core.rs:1374` (`:2562`; `shell.qml:350-351`) — **`refresh_dock()` and `refresh_notifications()` race with `scheduleSettingsSave()` (150 ms debounce)**
   - **Evidence**: `dockIconSize` and `toastCount` don't update `self.settings` in memory, so quick page switch-back reverts to stale disk value.
   - **Recommended Fix**: Update `self.settings` optimistically in memory and read it on refresh.

## Info Notes
- Parity verified for `keyRepeatRate`, `keyRepeatDelay`, `pointerSensitivity`, `kbLayout`, `cjkFont`, `wallpaperDir`, `use24h`, `toastCount`.
- Stale comments in `ShellState.qml:74-75` and `Notifications.qml:54`.
- `ShellState.cjkFont` has no QML consumers (handled via fontconfig `65-clarity-fonts.conf`).
- `reset_displays` passes `vrr: Some(0)` unconditionally even for non-VRR monitors.
