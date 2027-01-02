# T002: Remediate Round 1 `clarity-settings` Findings

- **Mode**: `EDIT`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `self`
- **Workspace**: `inherit`
- **Depends On**: `T001`

## Goal
Remediate all Round 1 verified findings (`R1-02` Rust side, `R1-05`, `R1-06`, `R1-07`, `R1-08`, `R1-09`, `R1-10`, `R1-11`, `R1-12`, `R1-13`, `R1-14`, `R1-15`, `R1-16`, `R1-18`, `R1-19`, `R1-20`, `R1-21` Rust side, `R1-22` Rust side) across `clarity-settings` and add comprehensive unit tests covering every fix.

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/plan/PLAN.md`
- Round 1 findings: `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/runs/2027-01-02T06-44-51/review/round-1/FINDINGS.md`
- Relevant files:
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/prefs.rs` (`read_settings_result_at` L347, `write_user_locale_env_at` L53, `lua_escape_str` L104, `parse_monitors_lua_vrr` L173, `write_monitors_dropin` L208, `remove_monitors_dropin` L213, `xml_escape` L228, `format_cjk_fontconfig_xml` L244, `write_cjk_fontconfig_at` L291, `push_shell_pref` L472)
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_core.rs` (`normalize_locale_name` L224, `parse_timezones` L307, `scan_zoneinfo_fallback` L325, `parse_power_profiles` L384, `parse_x11_layouts` L453, `build_wallpaper_page` L1037, `build_dock_page` L1304, `build_displays_page` L1492, `build_power_page` L1981, `build_notifications_page` L2499, `build_keyboard_page` L2575, `build_touchpad_page` L2860, `build_fonts_page` L3111, `build_language_page` L3437, unit tests L3921-4044)
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_managers.rs` (`build_autostart_page` / `as_add_item` / `as_delay_spin` L1460+)
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/window.rs` (`build_css` L547, `SettingsWindow` timer/generation fields L745-816, `connect_close_request` L1088, `on_settings_file_changed` L1291)
  - `/home/xthintain/gitRepo/clarity-shell/install.sh` (lines 1188-1255, read-only reference for `org.freedesktop.FileManager1.service` and `xfce4/helpers.rc` formats)

## Owned Paths (Strict Scope)
- Allowed to modify:
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_core.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_managers.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/prefs.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/window.rs`
- Forbidden / Non-goals:
  - Do NOT modify any `.qml` files (`ShellState.qml`, `Ipc.qml`, `shell.qml`, `Theme.qml`) or `hypr/scripts/refresh-cycle.sh` (owned by `T003`/`T004`).
  - Do NOT modify `apps/clarity-settings/src/widgets.rs` or unrelated crates (`clarity-common`, etc.).
  - Do NOT run `git commit`, `git push`, or alter remotes.

## Implementation Steps
1. **IPC Pref Queue, Validation & Disk Fallback (`prefs.rs`, `pages_core.rs`, `window.rs`) — `R1-02`, `R1-19`, `R1-20`**:
   - Serialize `push_shell_pref` through a single FIFO background worker channel (`std::sync::mpsc` + `OnceLock` worker), coalescing consecutive queued updates for the same key while preserving cross-key FIFO order. Track an in-flight/pending key timestamp or sequence set so `on_settings_file_changed` does not clobber keys currently in flight.
   - Distinguish transport failure (`qs` binary missing, non-zero exit / timeout, empty/malformed non-protocol error) from explicit IPC rejection (`result.success()` where trimmed/unquoted stdout is `"invalid"`, `"invalid-theme"`, or starts with `"unknown-key:"`). **Never** call `write_setting_disk` when IPC explicitly rejected the value; log a warning instead.
   - Add `dock_sz_timer` and `notif_tc_timer` (120 ms debounce) in `SettingsWindow` + `pages_core.rs`: update labels and `self.settings` in memory immediately on slider change, and debounce `push_shell_pref` calls. Update `refresh_dock` and `refresh_notifications` to prefer in-memory `self.settings` values when present so rapid page switches do not race Quickshell's 150 ms disk save debounce.
   - Expose `pub fn read_settings_result() -> Result<Value, String>` in `prefs.rs` and use it in `window.rs` `on_settings_file_changed` so transient read/parse errors never overwrite `self.settings` with `json!({})`; sync visible-page lightweight controls (`notifications`, `dock`, `language` 24h, `wallpaper`) when changed externally.
   - In `window.rs` `build_css`, replace static theme tokens (`@BG@`..`@DANGER@`) **before** `@UI_FONT_STACK@` / `@MONO_FONT_STACK@` so no font family containing `@...@` tokens can ever expand theme placeholders.

2. **Escaping, Non-Managed File Protection, Drop-in Parsing & Serialization (`prefs.rs`, `pages_core.rs`) — `R1-08`, `R1-09`, `R1-10`, `R1-13`, `R1-15`, `R1-18`**:
   - In `xml_escape` and `lua_escape_str`, strip all `ch.is_control()` characters (preserving intended escaping for XML entities and Lua quotes/backslashes).
   - In `write_user_locale_env_at`, return `Ok(String::new())` only when `err.kind() == std::io::ErrorKind::NotFound`, and propagate all other `io::Error`s.
   - In `write_monitors_dropin`, `remove_monitors_dropin`, and `write_cjk_fontconfig_at` (plus testable `*_at` helpers): check for the `clarity-settings-managed` marker header.
     - On `remove`: if the file exists and lacks `clarity-settings-managed`, refuse to delete and return an explicit `Err(...)` surfaced to the user in the UI status bar.
     - On `write`: if an existing file lacks `clarity-settings-managed`, create a one-time backup at `<path>.bak.pre-clarity` (without overwriting an existing `.bak.pre-clarity`) before writing the managed file, and surface a clear status note when a backup was created.
   - In `format_cjk_fontconfig_xml`, keep `mode="prepend" binding="strong"` with `{ui}` + `{cjk}` on `sans-serif` and `{mono}` + `{cjk}` on `monospace`, and change the `serif` rule to `mode="append"` so a sans-serif CJK font does not override Latin serif text.
   - Rewrite `parse_monitors_lua_vrr` into a proper Lua `hl.monitor({...})` block parser that handles single- and multi-line `hl.monitor({...})` blocks, escaped `\"` inside string literals, and ignores `vrr=` inside quoted string values. Also add a parser for full `MonitorDropinEntry` records from `monitors.lua` and serialize writes behind a `Mutex` (with generation check), merging existing entries for disconnected/disabled outputs by `output` name so they are preserved on display edits.

3. **Input Validation, Zoneinfo Safety & Locale/XKB Normalization (`pages_core.rs`) — `R1-07`, `R1-11`, `R1-21`**:
   - In `scan_zoneinfo_fallback`, use `entry.file_type()` (non-following) for directory recursion with a max recursion depth (`<= 4`), and check `p.is_file()` only for leaf entries so symlink loops in `/usr/share/zoneinfo` cannot cause stack overflow.
   - Reject leading `-` (and `..` or control chars for timezones) in `parse_timezones`, `parse_power_profiles`, `set_default_file_manager`, `apply_system_timezone`, and `set_power_profile`.
   - In `normalize_locale_name`, normalize `.utf8@` and `.UTF8@` -> `.UTF-8@` (e.g. `sr_RS.utf8@latin` -> `sr_RS.UTF-8@latin`) in addition to trailing `.utf8`/`.UTF8`.
   - Normalize comma-separated XKB layouts by trimming whitespace around `,` (e.g. `"us, ru"` -> `"us,ru"`) in `parse_x11_layouts`, `refresh_keyboard`, and `apply_kb_layout`.

4. **Touchpad, Keyboard, Displays, Fonts, Wallpaper, Dock, Language, Autostart Correctness & Lifecycle (`pages_core.rs`, `pages_managers.rs`, `prefs.rs`, `window.rs`) — `R1-05`, `R1-06`, `R1-12`, `R1-13`, `R1-14`, `R1-16`, `R1-20`, `R1-22`**:
   - **Touchpad (`R1-05`)**: In `apply_touchpad_bool` and `schedule_pointer_sensitivity_apply`, update `self.settings` in memory and push all 4 current touchpad/pointer UI values (`touchpadNaturalScroll`, `touchpadTapToClick`, `touchpadDisableWhileTyping`, `pointerSensitivity`) together.
   - **Keyboard (`R1-12`)**: Track dirty state (`kb_rate_dirty` / `kb_delay_dirty` or send only edited field(s) when uninitialized) so dragging `rate_sc` before `refresh_keyboard` finishes never overwrites a live custom `repeat_delay` with fallback `600`.
   - **Displays (`R1-12`, `R1-13`, `R1-22`)**: Replace single `disp_scale_timer` with per-output `HashMap<String, (glib::SourceId, MonitorDropinEntry)>`; in `refresh_displays`, choose the closest `(r - hz).abs()` match within `< 0.6 Hz` instead of breaking on first match; in `reset_displays`, preserve `vrr: None` (omit `vrr`) for outputs whose cached `vrr` is `None` and report `hyprctl eval` errors.
   - **Fonts (`R1-06`, `R1-14`)**: In `reset_fonts`, bump the fonts generation counter, check `write_cjk_fontconfig` error, update `self.settings` and `font_*_cur`, and directly sync the 3 dropdowns to `("Inter", "JetBrains Mono", "")` without calling `refresh_fonts()` to race disk `settings.json`.
   - **Timers & Async Generation Counters (`R1-12`)**: Cancel/flush all pending debounce timers (`disp_scale_timer` map, `kb_repeat_timer`, `tp_sens_timer`, `dock_sz_timer`, `notif_tc_timer`) in `connect_close_request` (`window.rs`) so timers never leak `Rc<SettingsWindow>` or fire after window close (and pending slider edits flush via `push_shell_pref` before close). Add per-page monotonic `Cell<u64>` generation counters for `refresh_language`, `refresh_dock`, `refresh_keyboard`, `refresh_touchpad`, `refresh_fonts`, and `refresh_displays` (bumped on refresh start and on user mutation), and re-check `!st.lang_busy.get()` inside `refresh_language` `done`.
   - **Swallowed Errors & D-Bus File Manager Sync (`R1-14`, `R1-16`, `R1-20`, `R1-22`)**:
     - `apply_system_locale`: return `ok = false` and roll back dropdown when `!has_localectl && env_res.is_err()`.
     - `set_power_profile`: use `spawn_async`, check `powerprofilesctl set` result, refresh and report error on failure.
     - `on_import_wallpaper`: check `std::fs::copy` error before `apply_wallpaper`; `on_pick_wallpaper_dir`: use `self.active_wallpaper_dir()`.
     - `refresh_dock`: insert `"未设置"` placeholder at index `0` (`fm_ids[0] = ""`, `fm_current = ""`) when `current_default` is empty instead of spoofing index `0`.
     - `set_default_file_manager`: succeed if either `xdg-mime` or `gio mime` succeeds for `inode/directory`, surface partial/total failures clearly, and call new `sync_file_manager_dbus_service(desktop_id: &str)` in `prefs.rs` (removing `~/.local/share/dbus-1/services/org.freedesktop.FileManager1.service` ONLY if it contains `clarity-files --dbus-service` and removing `FileManager=clarity-files` from `~/.config/xfce4/helpers.rc` when switching away from `io.clarity.Files.desktop`, restoring the user D-Bus service when switching back, and reloading D-Bus with `busctl --user call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus ReloadConfig`).
     - `schedule_key_repeat_apply`, `schedule_pointer_sensitivity_apply`, `apply_touchpad_bool`: run `hyprctl eval` via `spawn_async` and report failures in the page status bar.
     - `pages_managers.rs`: call `sp.update()` on `as_delay_spin` before reading `sp.value()` in `as_add_item()`.
     - `pages_core.rs` (`ntp_sw.connect_state_set`): return `glib::Propagation::Stop` when `!st.syncing_controls.get() && st.lang_busy.get()`.

5. **Unit Tests (`prefs.rs`, `pages_core.rs`, `window.rs`) — `R1-22`**:
   - Add regression tests covering: `push_shell_pref` IPC rejection vs transport-failure classification helper, `xml_escape` & `lua_escape_str` control-char stripping, `write_user_locale_env_at` non-`NotFound` error propagation, non-managed `monitors.lua` / `65-clarity-fonts.conf` backup-on-write and refuse-on-remove, `parse_monitors_lua_vrr` / monitor entry merge (multiline, `\"`, quoted `vrr=`), `format_cjk_fontconfig_xml` `serif` `mode="append"`, `sync_file_manager_dbus_service_at` (isolated temp dirs), `scan_zoneinfo_fallback` symlink-loop/depth guard, `parse_timezones` / `parse_power_profiles` leading-`-` rejection, `normalize_locale_name` `.utf8@modifier`, `parse_x11_layouts` whitespace normalization, and `build_css` token-replacement ordering.

## Verification Gate
- `cargo check --manifest-path /home/xthintain/gitRepo/clarity-shell/apps/Cargo.toml --workspace --locked` -> exit `0`, zero warnings
- `cargo test --manifest-path /home/xthintain/gitRepo/clarity-shell/apps/Cargo.toml --workspace --locked` -> exit `0`, all tests pass

## Blocker Policy
If blocked by missing dependencies, permissions, ambiguity, or failures outside owned paths, stop and return `STATUS: BLOCKED` with exact error output.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: list of absolute paths (or `none`)
- `SUMMARY`: 1–3 bullets with `file:line` references
- `VERIFICATION`: command(s), exit code, pass/fail summary
- `RISKS_OR_NOTES`: out-of-scope observations (untouched)
