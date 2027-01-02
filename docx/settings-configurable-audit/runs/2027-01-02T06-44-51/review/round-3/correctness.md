- `VERDICT`: `ISSUES_FOUND`
- `LENS`: `Correctness & Edge Cases`
- `FILES_INSPECTED`:
  - `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/runs/2027-01-02T06-44-51/review/round-3/delta.patch`
  - `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/runs/2027-01-02T06-44-51/review/round-2/FINDINGS.md`
  - `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/plan/SPEC.md`
  - `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/plan/PLAN.md`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_core.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/prefs.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/window.rs`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/Ipc.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/shell.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/Theme.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/PowerPanel.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/AudioPanel.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/MediaCard.qml`
  - `/home/xthintain/gitRepo/clarity-shell/hypr/scripts/refresh-cycle.sh`
- `PRIOR_FINDINGS_CHECK`:
  - `R2-01`: `VERIFIED_FIXED` (`min_reset_gen` + `fence_reset()` + `floor_for()` correctly fences unseen outputs after Reset; unit test passes by inspection)
  - `R2-02`: `STILL_OPEN` (partial: `apply_and_persist_monitor_dropin` serializes normal edits and `Applied` suppresses stale UI/refresh, **but** `reset_displays()` still runs its live `hyprctl eval` loop outside `MONITORS_DROPIN_STATE` and ignores `ui_gen`, and `apply_monitor_entry()` does not suppress stale `HyprFailed`/`SaveFailed` UI updates — see `C-02`, `C-03`)
  - `R2-03`: `STILL_OPEN` (partial: atomic `settings.applyTouchpad` batch IPC + disk batch fallback + `tp_initialized`/dirty tracking work while the window stays open, **but** closing the window while deferred pre-init `apply_touchpad_bool` or post-timer `flush_pointer_sensitivity_apply` is in flight drops persistence, and `on_settings_file_changed()` does not protect dirty touchpad keys in `self.settings` — see `C-01`, `C-04`)
  - `R2-04`: `VERIFIED_FIXED` (unmasks on Thunar, masks `--now` on `io.clarity.Files.desktop` when unit exists, reloads D-Bus when either file or mask state changed; minor case/runtime-mask notes in `INFO_NOTES`)
  - `R2-05`: `VERIFIED_FIXED` (`font_*_cur` + visible font dropdowns sync on `fonts_changed`; `keyboard` and `touchpad` pages sync respecting timers/dirty flags)
  - `R2-06`: `VERIFIED_FIXED` (verified 38/40 tricky Lua cases against the extracted `awk` script including `--[[ ]]`, `--[=[ ]=]`, quoted/long strings, escaped quotes/backslashes, comments inside calls, line comments with apostrophes; remaining nested-table edge case tracked as `C-05`)
  - `R2-07`: `VERIFIED_FIXED` (`flush_and_cancel_timers()` uses `apply_and_persist_monitor_dropin()` and logs `HyprFailed`/`SaveFailed` to stderr)
  - `R2-08`: `VERIFIED_FIXED` (`backup_unmanaged_file()` uses `OpenOptions::new().write(true).create_new(true)` and cleans up on write/`sync_all` failure)
  - `R2-09`: `VERIFIED_FIXED` (`kb_rate_dirty` / `kb_delay_dirty` cleared in `flush_key_repeat_apply()`)
  - `R2-10`: `VERIFIED_FIXED` (`set_default_file_manager()` checks `if st.dock_gen.get() != seq { return; }` in `done`)
  - `R2-11`: `VERIFIED_FIXED` (`refresh_language()` prefers in-memory `st.settings["use24h"]`, falling back to `lr.use24h`)
  - `R2-12`: `VERIFIED_FIXED` (`_normalizeKbLayout` in `Ipc.qml:42-60` and `shell.qml:618-633` matches Rust `normalize_xkb_layouts` at `pages_core.rs:490-510`, rejecting empty-only inputs like `","` in `Ipc.qml`)
  - `R2-13`: `VERIFIED_FIXED` (`PowerPanel.qml:21-26`, `AudioPanel.qml:19-24`, `MediaCard.qml:44` bind `margins.bottom` and height caps to `Theme.dockHeight`)

- `FINDINGS`:
  1. `TEMP_ID`: `C-01`
     - `SEVERITY`: `MEDIUM`
     - `LOCATION`: `apps/clarity-settings/src/window.rs:1344-1348`, `apps/clarity-settings/src/pages_core.rs:3506-3527,3598-3623`
     - `TITLE`: Window close drops deferred touchpad preference persistence when `tp_initialized == false`
     - `EVIDENCE`: Wave 3 defers calling `push_all_touchpad_prefs()` inside `apply_touchpad_bool()` (`pages_core.rs:3604-3608`) and `flush_pointer_sensitivity_apply()` (`pages_core.rs:3511-3515`) until the background `spawn_async` finishes querying live Hyprland options whenever `tp_initialized` is `false`. However, `flush_and_cancel_timers()` (`window.rs:1344-1348`) only calls `flush_pointer_sensitivity_sync()` when `self.tp_sens_timer.borrow_mut().take()` is `Some(...)`. Two concrete loss scenarios: (1) user opens Touchpad, toggles `natural_scroll`/`tap_to_click`/`disable_while_typing` before `refresh_touchpad()` completes (`tp_sens_timer` is `None`), and closes the window before the 4-command `query_live_touchpad_options()` + `hyprctl eval` finishes; (2) user drags `pointerSensitivity` before `tp_initialized == true`, waits >120 ms so `tp_sens_timer` has fired (`None`) while `flush_pointer_sensitivity_apply()`'s `spawn_async` is still in flight, and closes the window. In both cases `flush_pref_queue()` sees an empty queue and returns immediately, silently losing persistence to `settings.json` / Quickshell.
     - `RECOMMENDED_FIX`: In `flush_and_cancel_timers()`, flush touchpad state synchronously whenever `tp_sens_timer` was `Some` **or** any of `tp_nat_dirty`/`tp_tap_dirty`/`tp_dwt_dirty`/`tp_sens_dirty` is `true` (skipping the extra `hyprctl eval` if only a bool switch was pending and `tp_sens_timer` was `None`), and set `flushed_prefs = true`.

  2. `TEMP_ID`: `C-02`
     - `SEVERITY`: `MEDIUM`
     - `LOCATION`: `apps/clarity-settings/src/pages_core.rs:2135-2208`, `apps/clarity-settings/src/prefs.rs:749-759`
     - `TITLE`: `reset_displays()` runs live `hyprctl eval` resets outside `MONITORS_DROPIN_STATE` and ignores `ui_gen` in `done`
     - `EVIDENCE`: `remove_monitors_dropin()` (`prefs.rs:749-759`) holds `MONITORS_DROPIN_STATE` only while deleting `monitors.lua` and bumping `min_reset_gen`, then releases the lock before `reset_displays()` executes `hyprctl eval` for each output (`pages_core.rs:2161-2179`). If a user clicks Reset and immediately applies a new edit (`write_gen > reset_gen`), `apply_and_persist_monitor_dropin()` can acquire the lock, apply the new edit live (e.g. `scale=1.5`), and write `monitors.lua`; then `reset_displays()`'s background thread executes `hyprctl eval` resetting that output to `mode="preferred", position="auto", scale=1.0, transform=0, vrr=0`, leaving live compositor desynced from `monitors.lua`. Also, `reset_displays()`'s `done` callback (`pages_core.rs:2182-2206`) does not check `st.disp_gen.get() == ui_gen`, so a superseded reset overwrites the newer edit's status bar and triggers a redundant `refresh_displays()`.
     - `RECOMMENDED_FIX`: Move the delete + `fence_reset()` + default `hyprctl eval` loop into a single helper in `prefs.rs` holding `MONITORS_DROPIN_STATE`, and guard status bar updates + `refresh_displays()` in `reset_displays()`'s `done` callback with `st.disp_gen.get() == ui_gen`.

  3. `TEMP_ID`: `C-03`
     - `SEVERITY`: `LOW`
     - `LOCATION`: `apps/clarity-settings/src/pages_core.rs:2066-2130`
     - `TITLE`: Superseded `HyprFailed` / `SaveFailed` completions overwrite newer status bar state and trigger redundant refresh
     - `EVIDENCE`: `apply_monitor_entry()` guards `Applied` branches with `if st.disp_gen.get() == ui_gen`, but `HyprFailed` (`pages_core.rs:2076-2084`) and `SaveFailed` (`pages_core.rs:2085-2092`) always overwrite the status bar and keep `should_refresh = true`. If Edit A (`ui_gen=10`) fails `hyprctl eval` (never updating `state.output_gen`) and Edit B (`ui_gen=11`) starts before Edit A's `done` callback executes on the main thread, Edit A's error replaces Edit B's in-progress/success status bar and fires an unnecessary `refresh_displays()`.
     - `RECOMMENDED_FIX`: Guard status bar updates and `should_refresh` in `HyprFailed` / `SaveFailed` with `if st.disp_gen.get() == ui_gen` (optionally logging superseded errors to stderr).

  4. `TEMP_ID`: `C-04`
     - `SEVERITY`: `LOW`
     - `LOCATION`: `apps/clarity-settings/src/window.rs:1407-1416`
     - `TITLE`: `on_settings_file_changed()` does not preserve dirty touchpad keys in `self.settings` during deferred pre-init push
     - `EVIDENCE`: While `tp_initialized == false` and an async `apply_touchpad_bool()` or post-timer `flush_pointer_sensitivity_apply()` is in flight, `tp_*_dirty` is `true` and `self.settings` holds the user's new value, but `push_touchpad_prefs_batch()` has not yet been called (`is_pref_in_flight_or_recent` is `false`) and `tp_sens_timer` may be `None`. The `locally_pending` check (`window.rs:1408-1413`) omits `tp_nat_dirty`, `tp_tap_dirty`, `tp_dwt_dirty`, and `tp_sens_dirty`, so an unrelated `settings.json` reload overwrites `self.settings` back to the stale disk value (masked while GTK widgets are alive, inconsistent for any fallback read).
     - `RECOMMENDED_FIX`: Include `tp_nat_dirty`, `tp_tap_dirty`, `tp_dwt_dirty`, `tp_sens_dirty` (and `kb_rate_dirty`/`kb_delay_dirty`) in the `locally_pending` check at `window.rs:1408-1413`.

  5. `TEMP_ID`: `C-05`
     - `SEVERITY`: `LOW`
     - `LOCATION`: `hypr/scripts/refresh-cycle.sh:131-185`
     - `TITLE`: `check_block()` does not track `{`/`}` nesting depth for nested tables inside `hl.monitor({...})`
     - `EVIDENCE`: Empirically verified with the extracted `awk` script (38/40 cases passed; 2 failed):
       - `hl.monitor({ output = "DP-1", vrr = 2, extra = { vrr = 0 } })` outputs `0` instead of `2`.
       - `hl.monitor({ output = "DP-1", vrr = 2, meta = { output = "HDMI-A-1" } })` outputs `""` instead of `2`.
       Does not affect flat Clarity-generated `monitors.lua` entries, only hand-edited configs with nested tables.
     - `RECOMMENDED_FIX`: Track `{`/`}` brace depth in `check_block()` and only match `output =` / `vrr =` at depth `1`.

- `INFO_NOTES`:
  - `prefs.rs:873` vs `964`: `sync_file_manager_dbus_service_at` checks `desktop_id.trim() == "io.clarity.Files.desktop"` (case-sensitive) whereas `classify_thunar_mask_action` uses `eq_ignore_ascii_case("io.clarity.Files.desktop")`; aligning both avoids a theoretical mixed-case mismatch removing Clarity's D-Bus override while masking `thunar.service`.
  - `prefs.rs:1063`: `is_thunar_service_masked()` detects `masked-runtime`, but `systemctl --user unmask thunar.service` omits `--runtime`, so a runtime mask would remain masked.
  - `pages_core.rs:3365-3368,3373`: `query_live_touchpad_options()` and `merge_live_touchpad_into_untouched()` do not normalize `-0.0` to `0.0` (unlike `push_all_touchpad_prefs()` and `current_touchpad_values()`), so a value like `-0.001` can display as `"-0.00"`.
  - `window.rs:1339-1342`: `flush_and_cancel_timers()` invokes async `flush_key_repeat_apply()` on close; `push_shell_pref()` is safely flushed via `flush_pref_queue()`, while its redundant `spawn_async` `hyprctl eval` may be aborted on exit (Quickshell applies it live within 80 ms via IPC).
  - `pages_core.rs:1525-1640`: `set_default_file_manager()` guards its UI `done` callback with `dock_gen`, though overlapping rapid switches still run `xdg-mime` / `systemctl mask/unmask` concurrently on background threads without serialization.
  - `window.rs:1512-1525`: On `"keyboard"` external sync, multi-layout `kbLayout` values not present in `kb_layouts` update `kb_layout_current` without inserting the entry into `kb_layout_dd`.
  - `quickshell/panels/PowerPanel.qml:24-26`: When capped by `screenH - Theme.dockHeight - 32` on very short displays, `bodyCol` is not wrapped in a `Flickable` (pre-existing layout structure).
