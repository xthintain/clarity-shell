- `VERDICT`: `ISSUES_FOUND`
- `LENS`: `Impact & Related-Code`
- `FILES_INSPECTED`:
  - `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/runs/2027-01-02T06-44-51/review/round-2/diff.patch` (first 800 lines)
  - `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/runs/2027-01-02T06-44-51/review/round-2/delta.patch` (full 3505 lines)
  - `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/runs/2027-01-02T06-44-51/review/round-1/FINDINGS.md`
  - `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/plan/SPEC.md`
  - `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/plan/PLAN.md`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_core.rs` (relevant ranges: 1405-1530, 2115-2185, 2795-2840, 3100-3540, 3750-3920)
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_managers.rs` (1830-1865)
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/prefs.rs` (230-315, 780-910, 950-1200)
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/window.rs` (1310-1525)
  - `/home/xthintain/gitRepo/clarity-shell/hypr/scripts/refresh-cycle.sh` (full)
  - `/home/xthintain/gitRepo/clarity-shell/hypr/hyprland.lua` (full)
  - `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-keybinds-helper` (215-290)
  - `/home/xthintain/gitRepo/clarity-shell/install.sh` (1-450, 1185-1275)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/Ipc.qml` (200-310)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/ShellState.qml` (65-100)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/shell.qml` (1-100, 155-265, 280-335, 450-650)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/Theme.qml` (350-414)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/Motion.qml` (full)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/DockState.qml` (1-250, 855-875)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/Dock.qml` (full)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/DockPreview.qml` (1-250)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/DockMenu.qml` (1-100)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/TrayPopup.qml` (full)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/ControlCenter.qml` (1-250)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/NetworkPanel.qml` (1-120)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/NotificationCenter.qml` (1-120)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/Osd.qml` (1-120)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/PowerPanel.qml` (1-100)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/AudioPanel.qml` (1-35)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/MediaCard.qml` (30-60)
  - `/usr/share/dbus-1/services/org.xfce.Thunar.FileManager1.service` (full)

- `PRIOR_FINDINGS_CHECK`:
  - `R1-02`: `VERIFIED_FIXED` (`classify_ipc_pref_result` prevents disk fallback on IPC rejections; serialized FIFO `PREF_QUEUE` coalesces consecutive same-key updates; `dock_sz_scale`/`notif_tc_scale` debounced at 120ms and flushed on close; `Ipc.qml` rejects empty `uiFont`/`monoFont` and non-strict touchpad bools).
  - `R1-03`: `VERIFIED_FIXED` (for `Theme.dockHeight` = `Math.max(48, dockIconSize + 16)` and `Dock.qml` clipping — at `dockIconSize = 48`, `dockHeight = 64` fits icon + hover lift `-2` + scale `1.09` + pill/halo/badge with >=3px clearance even when `centerScroll` clips. Related panels `PowerPanel`/`AudioPanel`/`MediaCard` still hardcode bottom margins; tracked as Finding 3 below.)
  - `R1-04`: `VERIFIED_FIXED` (`shell.qml:606-629` listens to `Hyprland.onRawEvent` matching existing `DockState.qml:860` signature, waits 150ms via `configReloadTimer`, guards on `_diskLoaded || _reloaded`, and re-applies `keyRepeat`, `kbLayout`, `touchpadPrefs`, and `syncBarTheme`).
  - `R1-05`: `VERIFIED_FIXED` (for post-refresh edits: `apply_touchpad_bool` and `flush_pointer_sensitivity_apply` push all 4 keys via `push_all_touchpad_prefs`. Pre-refresh initialization race tracked as Finding 4 below.)
  - `R1-16`: `STILL_OPEN` (partial fix: `org.freedesktop.FileManager1.service` and `xfce4/helpers.rc` are synced, but `thunar.service` masked by `install.sh:1229-1231` is never unmasked when switching to Thunar — tracked as Finding 1 below.)
  - `R1-17`: `VERIFIED_FIXED` (`refresh-cycle.sh` escapes `mon` via `jq @json`, preserves `transform` `[0-7]`, and preserves `vrr` `[0-3]` preferring numeric mode from `monitors.lua`).
  - `R1-19`: `STILL_OPEN` (partial fix: `build_css` replaces `@BG@`..`@DANGER@` before font stacks, `on_settings_file_changed` uses `read_settings_result()` and preserves in-flight/recent keys, but visible-page syncing omits `fonts`, `keyboard`, and `touchpad` — tracked as Finding 2 below.)
  - `R1-20`: `VERIFIED_FIXED` (`on_pick_wallpaper_dir` uses `active_wallpaper_dir()`, `refresh_dock` inserts `("", "未设置")` when unset and `fm_dd` skips empty id, `refresh_dock`/`refresh_notifications` prefer in-memory `self.settings`).
  - `R1-21`: `VERIFIED_FIXED` (`normalize_locale_name` handles `.utf8@`/`.UTF8@`; `normalize_xkb_layouts` in Rust and `_normalizeKbLayout` / `Ipc.qml:264` normalize comma+space layouts).
  - `R1-22`: `VERIFIED_FIXED` (`as_add_item` calls `sp.update()`, `ntp_sw` returns `Propagation::Stop` when `lang_busy`, `reset_displays` sends `m.vrr.map(|_| 0)` omitting `vrr` on non-VRR outputs, `ShellState.qml:74-75` comments updated, regression tests added).

- `FINDINGS`:
  - `TEMP_ID`: `1`
    `SEVERITY`: `MEDIUM`
    `LOCATION`: `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/prefs.rs:878`
    `TITLE`: `sync_file_manager_dbus_service` never unmasks `thunar.service`, breaking `org.freedesktop.FileManager1` activation after switching to Thunar
    `EVIDENCE`: `install.sh:1229-1231` runs `systemctl --user mask --now thunar.service` so Thunar cannot hijack `org.freedesktop.FileManager1`. On the host system, `/usr/share/dbus-1/services/org.xfce.Thunar.FileManager1.service:1-4` declares `Name=org.freedesktop.FileManager1`, `Exec=/usr/bin/Thunar --gapplication-service`, and `SystemdService=thunar.service`. However, `sync_file_manager_dbus_service` (`prefs.rs:878-907`) only removes `~/.local/share/dbus-1/services/org.freedesktop.FileManager1.service` (when it contains `clarity-files --dbus-service`), updates `xfce4/helpers.rc`, and calls `busctl --user call ... ReloadConfig`. When a user switches default file manager from `io.clarity.Files.desktop` to `thunar.desktop` in Settings, D-Bus falls through to the system service file and fails because `thunar.service` is still masked to `/dev/null`. Switching back to `io.clarity.Files.desktop` also does not re-mask `thunar.service`.
    `RECOMMENDED_FIX`: In `sync_file_manager_dbus_service` (outside the `_at` unit-testable helper, when `systemctl` is present), run `systemctl --user unmask thunar.service` when switching away from `io.clarity.Files.desktop` to Thunar (`thunar.desktop` / `org.xfce.Thunar.desktop`, or any non-Clarity manager if it was masked), and keep `install.sh`'s mask semantics aligned when switching back to `io.clarity.Files.desktop`.

  - `TEMP_ID`: `2`
    `SEVERITY`: `MEDIUM`
    `LOCATION`: `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/window.rs:1412`
    `TITLE`: `on_settings_file_changed` omits `fonts`, `keyboard`, and `touchpad` visible-page syncing, leaving `font_*_cur` stale and risking `65-clarity-fonts.conf` clobber
    `EVIDENCE`: `on_settings_file_changed` (`window.rs:1412-1454`) only syncs `"notifications"`, `"dock"`, `"language"` (`use24h`), and `"wallpaper"`. When `settings.json` changes externally (e.g., via `qs -c clarity-shell ipc call settings applyPref` or external editor):
      1. On `"fonts"`, `reload_css()` (`window.rs:1407`) updates GTK CSS, but `font_ui_dd`/`font_mono_dd`/`font_cjk_dd` and `font_ui_cur`/`font_mono_cur`/`font_cjk_cur` stay stale. If the user then picks a CJK font, `apply_font_selection` (`pages_core.rs:3804-3809`) reads the stale `font_ui_cur`/`font_mono_cur` and writes the old Latin font families into `~/.config/fontconfig/conf.d/65-clarity-fonts.conf`.
      2. On `"keyboard"` (when `kb_repeat_timer` is `None`) and `"touchpad"` (when `tp_sens_timer` is `None`), visible controls (`kb_layout_dd`, `kb_rate_scale`/`kb_rate_lbl`, `kb_delay_scale`/`kb_delay_lbl`, `tp_nat_scroll_sw`, `tp_tap_sw`, `tp_dwt_sw`, `tp_sens_scale`/`tp_sens_lbl`) remain out of sync with `self.settings`.
    `RECOMMENDED_FIX`: Extend the `match page.as_str()` block in `on_settings_file_changed` to sync `"fonts"` (updating `font_ui_cur`/`font_mono_cur`/`font_cjk_cur` and dropdown selections via `sync_font_dropdown_value`), `"keyboard"` (guarding repeat scales on `kb_repeat_timer.is_none()`), and `"touchpad"` (guarding sensitivity scale on `tp_sens_timer.is_none()`) while `syncing_controls` is true.

  - `TEMP_ID`: `3`
    `SEVERITY`: `LOW`
    `LOCATION`: `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/PowerPanel.qml:22`
    `TITLE`: `PowerPanel`, `AudioPanel`, and `MediaCard` hardcode `margins.bottom` instead of binding to `Theme.dockHeight`
    `EVIDENCE`: `Theme.dockHeight` (`quickshell/Theme.qml:384`) is now dynamic (`Math.max(48, dockIconSize + 16)`, reaching `64 px` at `dockIconSize = 48`). `ControlCenter.qml:22`, `NetworkPanel.qml:24`, `Osd.qml:19`, `DockPreview.qml:108`, `TrayPopup.qml:45`, `NotificationCenter.qml:24`, `Launcher.qml:21`, `ClipboardPanel.qml:19`, and `Switcher.qml:22` all bind reactively to `Theme.dockHeight`. Three bottom-anchored panels still hardcode offsets derived from the old `48 px` dock:
      - `quickshell/panels/PowerPanel.qml:22`: `margins { bottom: 64; right: 16 }` (drifts 16 px lower than `ControlCenter`/`NetworkPanel` at `dockIconSize = 48`, and lacks a `screenH - Theme.dockHeight - 32` max height cap).
      - `quickshell/panels/AudioPanel.qml:20`: `margins { bottom: 64; right: 16 }` (same 16 px drift and missing height cap).
      - `quickshell/panels/MediaCard.qml:44`: `margins { bottom: 96; right: 16 }` with `exclusiveZone: 0` (line 48), shrinking clearance above the dock from 44 px to 28 px at `dockIconSize = 48`.
    `RECOMMENDED_FIX`: Use `Theme.dockHeight + 16` for `margins.bottom` in `PowerPanel.qml` and `AudioPanel.qml` (plus `screenH - Theme.dockHeight - 32` height capping matching `ControlCenter.qml:25`/`NetworkPanel.qml:26`), and `Theme.dockHeight + 48` in `MediaCard.qml`.

  - `TEMP_ID`: `4`
    `SEVERITY`: `LOW`
    `LOCATION`: `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_core.rs:3350`
    `TITLE`: Editing one touchpad/pointer control before `refresh_touchpad()` finishes pushes uninitialized widget defaults for the other three keys
    `EVIDENCE`: Unlike the Keyboard page (`kb_initialized`, `kb_rate_dirty`, `kb_delay_dirty`), the Touchpad page has no initialization guard. When `settings.json` has no touchpad keys yet `~/.config/hypr/input.lua` sets non-default values (e.g., `tap_to_click = false`), `build_touchpad_page` initializes widgets to defaults (`true, true, true, 0.0`). If a user toggles one switch or drags sensitivity before `refresh_touchpad()` completes, `apply_touchpad_bool` (`pages_core.rs:3442-3445`) or `flush_pointer_sensitivity_apply` (`pages_core.rs:3385-3387`) bumps `tp_gen` (cancelling the in-flight refresh) and calls `push_all_touchpad_prefs` using those default widget values, overwriting the other 3 live `input.lua` values via `shell.qml`'s `applyTouchpadPrefs()`.
    `RECOMMENDED_FIX`: Mirror the Keyboard page's pattern (`tp_initialized` plus per-control dirty flags), or only push the other 3 keys once `refresh_touchpad()` has populated the widgets from Hyprland.

- `INFO_NOTES`:
  - `quickshell/Ipc.qml:264` and `quickshell/shell.qml:590`: `_normalizeKbLayout` regex `/^[A-Za-z0-9,_+-]+$/` accepts degenerate inputs like `","` or `"us,,ru"`, whereas Rust's `normalize_xkb_layouts` strips empty segments and rejects `","`.
  - `quickshell/Ipc.qml:217-224`: pre-existing `dndEnabled` and `use24h` IPC handlers still coerce arbitrary strings via `(v === "true" || v === "1")` instead of `_parseStrictBool`.
  - `hypr/scripts/refresh-cycle.sh:100-118`: awk comment stripper handles `--` line comments but not Lua `--[[ ... ]]` block comments; harmless for `clarity-settings`-generated `monitors.lua`.
  - `apps/clarity-settings/src/prefs.rs:895`: `busctl --user call ... ReloadConfig` return status is ignored (`let _ =`).
