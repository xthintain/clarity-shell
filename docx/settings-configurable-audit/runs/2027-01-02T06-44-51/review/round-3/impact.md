- `VERDICT`: `ISSUES_FOUND`
- `LENS`: `Impact & Related-Code`
- `FILES_INSPECTED`:
  - `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/runs/2027-01-02T06-44-51/review/round-3/delta.patch`
  - `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/runs/2027-01-02T06-44-51/review/round-3/diff.patch` (header & lines 1-800)
  - `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/runs/2027-01-02T06-44-51/review/round-2/FINDINGS.md`
  - `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/plan/SPEC.md`
  - `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/plan/PLAN.md`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_core.rs` (lines 1540-1645, 2960-3025, 3090-3180, 3270-3355, 3650-3705, 3980-4130)
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/prefs.rs` (lines 890-1110, 1250-1310)
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/window.rs` (lines 1385-1610)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/Ipc.qml` (lines 1-420)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/ShellState.qml` (full)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/shell.qml` (lines 150-750)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/Theme.qml` (lines 350-414)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/components/GlassPanel.qml` (full)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/PowerPanel.qml` (full)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/AudioPanel.qml` (lines 1-100)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/MediaCard.qml` (lines 1-80)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/ControlCenter.qml` (lines 1-60)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/NetworkPanel.qml` (lines 1-60)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/NotificationCenter.qml` (lines 1-50)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/ClipboardPanel.qml` (lines 1-50)
  - `/home/xthintain/gitRepo/clarity-shell/hypr/scripts/refresh-cycle.sh` (lines 1-275)
  - `/home/xthintain/gitRepo/clarity-shell/hypr/hyprland.lua` (lines 40-90, 185-210, 810-821)
  - `/home/xthintain/gitRepo/clarity-shell/install.sh` (lines 1185-1275)
- `PRIOR_FINDINGS_CHECK`:
  - `R2-01`: `VERIFIED_FIXED` (`MonitorsDropinState.min_reset_gen` + `floor_for` in `prefs.rs:601-628,666,722,756`)
  - `R2-02`: `VERIFIED_FIXED` (serialized `apply_and_persist_monitor_dropin` + `Stale` / `ui_gen` guards in `prefs.rs:713-743`, `pages_core.rs:2065-2130`)
  - `R2-03`: `VERIFIED_FIXED` (Rust `push_touchpad_prefs_batch` <-> QML `settings.applyTouchpad` <-> `ShellState.touchpadBatchRequested` <-> `shell.qml:onTouchpadBatchRequested` match on keys, types, clamping `[-1.0, 1.0]` rounded to `0.01`, `"ok"`/`"invalid"` outcomes, `hasCustomTouchpad: true` disk fallback, and `_restoringSettings` prevents premature saves per property; `tp_initialized` + per-field dirty tracking query live Hyprland options before pushing)
  - `R2-04`: `VERIFIED_FIXED` (`classify_thunar_mask_action` masks `thunar.service` with `--now` when unit exists for `io.clarity.Files.desktop`, unmasks for `thunar.desktop`/`org.xfce.Thunar.desktop`, leaves non-Thunar managers as `Noop`, reloads D-Bus when file or mask state changed, propagates mask/unmask errors, and logs `busctl ReloadConfig` failures — parity with `install.sh:1229-1231`)
  - `R2-05`: `VERIFIED_FIXED` (`on_settings_file_changed` updates `font_*_cur`, dropdowns via `sync_font_dropdown_value`, and syncs `"keyboard"` / `"touchpad"` / `"fonts"` under `syncing_controls` with timer/dirty/in-flight guards; residual multi-layout `kbLayout` dropdown gap noted as `TEMP-2`)
  - `R2-06`: `VERIFIED_FIXED` (single-pass Lua scanner in `hypr/scripts/refresh-cycle.sh` skips `--[[ ... ]]`, `--[=[ ... ]=]`, `--`, short quoted strings, and long-bracket strings in both `END` and `check_block`)
  - `R2-07`: `VERIFIED_FIXED` (`window.rs:1361` routes close-flush through `apply_and_persist_monitor_dropin` and logs failures to stderr)
  - `R2-08`: `VERIFIED_FIXED` (`backup_unmanaged_file` uses `OpenOptions::new().write(true).create_new(true)` with cleanup on write error and symlink unit test)
  - `R2-09`: `VERIFIED_FIXED` (`kb_rate_dirty` and `kb_delay_dirty` reset to `false` in `flush_key_repeat_apply` at `pages_core.rs:3002,3006`)
  - `R2-10`: `VERIFIED_FIXED` (`if st.dock_gen.get() != seq { return; }` guard added at `pages_core.rs:1601`)
  - `R2-11`: `VERIFIED_FIXED` (`refresh_language` prefers in-memory `st.settings["use24h"]` with fallback to `lr.use24h` at `pages_core.rs:4373-4380`)
  - `R2-12`: `VERIFIED_FIXED` (exact segment-splitting, trimming, empty-segment skipping, and `[A-Za-z0-9_+-]+` validation parity across `pages_core.rs:435-456`, `Ipc.qml:42-59`, and `shell.qml:618-633`)
  - `R2-13`: `VERIFIED_FIXED` (`PowerPanel.qml`, `AudioPanel.qml`, and `MediaCard.qml` bind `margins.bottom` and height caps reactively to `Theme.dockHeight`, matching `ControlCenter.qml`, `NetworkPanel.qml`, `Dock.qml`, `DockPreview.qml`, `TrayPopup.qml`, `Osd.qml`, `NotificationCenter.qml`, `ClipboardPanel.qml`; residual `PowerPanel` overflow without `Flickable` noted as `TEMP-1`)
- `FINDINGS`:
  1. `TEMP_ID`: `TEMP-1`
     `SEVERITY`: `LOW`
     `LOCATION`: `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/PowerPanel.qml:25-26,46-49`
     `TITLE`: `PowerPanel` caps `implicitHeight` without wrapping `bodyCol` in a `Flickable`
     `EVIDENCE`: The R2-13 height cap (`Math.min(bodyCol.implicitHeight + Theme.spaceLg * 2, Math.max(240, panel.screenH - Theme.dockHeight - 32))`) can constrain `PowerPanel` below its content height (~388 px on a laptop with battery, PPD, backlight, and 6 quick toggles — e.g. at 1280×720 @ 2× scale = 360 px logical height, cap is ~264 px). Unlike `ControlCenter.qml:52-60` and `AudioPanel.qml:85-92` (both wrap their `ColumnLayout` inside a `Flickable` with `clip: true`), `PowerPanel.qml:46-49` places `bodyCol` directly inside `GlassPanel`, which does not set `clip: true`. Lower toggle rows overflow past `GlassPanel`'s rounded border and are hard-clipped by the Wayland surface with no scrolling.
     `RECOMMENDED_FIX`: Wrap `bodyCol` in a `Flickable` (`anchors { fill: parent; margins: Theme.spaceLg }`, `clip: true`, `contentWidth: width`, `contentHeight: bodyCol.implicitHeight`, `interactive: contentHeight > height`, `boundsBehavior: Flickable.StopAtBounds`), matching `ControlCenter.qml:52-60`.
  2. `TEMP_ID`: `TEMP-2`
     `SEVERITY`: `LOW`
     `LOCATION`: `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/window.rs:1513-1525`
     `TITLE`: External multi-layout `kbLayout` change desyncs `kb_layout_current` from `kb_layout_dd`
     `EVIDENCE`: In `on_settings_file_changed` under `"keyboard"`, when `settings.json` receives a valid comma-separated XKB layout such as `"us,cn"` (accepted by `normalize_xkb_layouts` in `pages_core.rs:435-456` and `Ipc.qml:42-59`), `*self.kb_layout_current.borrow_mut()` updates to `"us,cn"`, but `self.kb_layouts.borrow().iter().position(|l| l == &norm)` returns `None` because `localectl list-x11-keymap-layouts` only populates single layouts. `kb_layout_dd` remains visually stuck on the prior item (e.g., `"us"`), and selecting `"us"` again fails to emit `connect_selected_notify` because index `"us"` is already selected. By contrast, `fonts` uses `sync_font_dropdown_value` to insert missing items.
     `RECOMMENDED_FIX`: When `norm` is absent from `self.kb_layouts`, insert it (labeled via `kb_layout_display_label`) and call `set_dropdown_items` under `syncing_controls` (mirroring `sync_font_dropdown_value` and `parse_x11_layouts`).
- `INFO_NOTES`:
  - `ownedPaths` compliance verified via `git status --short` and `git diff --name-only ee77eef`: all modified files are strictly within the audited Rust, Quickshell, and `refresh-cycle.sh` boundaries; zero stray edits.
  - Refactored-symbol grep confirmed zero broken callers for `write_monitor_dropin_merged`, `flush_pointer_sensitivity_apply`, `write_setting_disk_at`, and `enqueue_pref_item`, and all touchpad writes in `clarity-settings` now go exclusively through `push_touchpad_prefs_batch`.
  - All other bottom-anchored / height-aware Quickshell panels (`Dock`, `DockPreview`, `TrayPopup`, `Osd`, `ControlCenter`, `NetworkPanel`, `NotificationCenter`, `ClipboardPanel`, `Launcher`, `Switcher`) already bind dynamically to `Theme.dockHeight`. `MediaCard.qml` retains its pre-existing `Theme.dockHeight + 48` vertical offset and right-edge alignment.
