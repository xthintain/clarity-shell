# Round 1 Audit Report — Security, Reliability & Quality

- **Auditor**: `Security, Reliability & Quality Auditor` (`Gemini Helium (High)`, `88917d2f-5ac0-49ae-8c10-65c94c7ff0d9`)
- **Verdict**: `ISSUES_FOUND`
- **Lens**: `Security, Reliability & Quality`

## Files Inspected
- `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/runs/2027-01-02T06-44-51/review/round-1/diff.patch`
- `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/plan/SPEC.md`
- `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/plan/PLAN.md`
- `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_core.rs`
- `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_managers.rs`
- `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/prefs.rs`
- `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/widgets.rs`
- `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/window.rs`
- `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/async_util.rs`
- `/home/xthintain/gitRepo/clarity-shell/apps/clarity-common/src/env.rs`
- `/home/xthintain/gitRepo/clarity-shell/apps/clarity-common/src/proc_util.rs`
- `/home/xthintain/gitRepo/clarity-shell/quickshell/Ipc.qml`
- `/home/xthintain/gitRepo/clarity-shell/quickshell/ShellState.qml`
- `/home/xthintain/gitRepo/clarity-shell/quickshell/shell.qml`
- `/home/xthintain/gitRepo/clarity-shell/hypr/hyprland.lua`
- `/home/xthintain/gitRepo/clarity-shell/hypr/scripts/refresh-cycle.sh`
- `/home/xthintain/gitRepo/clarity-shell/hypr/scripts/touchpad-toggle.sh`

## Findings

1. **`HIGH`** — `/home/xthintain/gitRepo/clarity-shell/quickshell/shell.qml:163` (also `:235`, `:145`) — **Cross-process `settings.json` race and lost updates between Quickshell and `clarity-settings`**
   - **Evidence**: `write_setting_disk_at` (`prefs.rs:413-449`) acquires `settings.json.lock`, whereas `settingsWriter` (`shell.qml:163-178`) and `flushSettingsDetached` (`shell.qml:235-244`) never lock, overwrite with the full in-memory snapshot, and leak `"$tmp"` on failure; `settingsFile` (`shell.qml:145-153`) lacks `watchChanges: true`.
   - **Recommended Fix**: Coordinate Quickshell writes via `flock` on `settings.json.lock`, clean up `"$tmp"` on failure, and serialize `flushSettingsDetached` with `settingsWriter`.

2. **`HIGH`** — `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/prefs.rs:472` (`:492-496`; callers `pages_core.rs:1326`, `:2540`) — **`push_shell_pref` persists IPC-rejected invalid values, spawns unbounded threads, and races out of order**
   - **Evidence**: `if !ok { write_setting_disk(&key_owned, &value); }` writes rejected values (`"invalid"`, `"invalid-theme"`, `"unknown-key:..."`) straight to disk; un-debounced `dock_sz_scale` / `notif_tc_scale` spawn concurrent threads that can complete out of order.
   - **Recommended Fix**: Distinguish transport errors from IPC validation rejections; serialize/coalesce `push_shell_pref` on a single worker channel and debounce `dock_sz_scale` / `notif_tc_scale`.

3. **`HIGH`** — `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_core.rs:344` — **Unbounded symlink-following recursion in `scan_zoneinfo_fallback()` can stack-overflow crash**
   - **Evidence**: `if p.is_dir()` follows symlinks without depth limit or visited-inode tracking.
   - **Recommended Fix**: Use `entry.file_type()` (non-following) and enforce a bounded max depth (`<= 4`).

4. **`MEDIUM`** — `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/prefs.rs:208` (`:213`, `:291`) — **Unconditional overwrite/deletion of potentially user-authored `monitors.lua` and `65-clarity-fonts.conf`**
   - **Evidence**: Neither `write_monitors_dropin`, `remove_monitors_dropin`, nor `write_cjk_fontconfig_at` checks for the `clarity-settings-managed` header before overwriting/deleting.
   - **Recommended Fix**: Verify the `clarity-settings-managed` marker before modifying/removing; otherwise back up or refuse and report to the status bar.

5. **`MEDIUM`** — `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/prefs.rs:228` (`:104`) — **`xml_escape` passes XML 1.0 illegal control characters into `65-clarity-fonts.conf`**
   - **Evidence**: `xml_escape` and `lua_escape_str` strip only `\n`, `\r`, `\0`, leaving other control chars intact.
   - **Recommended Fix**: Strip `ch.is_control()` in both helpers and add tests.

6. **`MEDIUM`** — `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/prefs.rs:65` — **`write_user_locale_env_at` swallows read errors and can wipe `99-locale.conf`**
   - **Evidence**: `std::fs::read_to_string(path).unwrap_or_default()` treats non-`NotFound` errors as empty file and overwrites unrelated env vars.
   - **Recommended Fix**: Return empty string only on `ErrorKind::NotFound`, propagate all other errors.

7. **`MEDIUM`** — `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_core.rs:1438` (`:1443`, `:1449`, `:2465`, `:3816`) — **Missing leading-`-` / `--` flag-injection guards on external CLI argv calls**
   - **Evidence**: `xdg-mime default`, `gio mime`, `timedatectl set-timezone`, and `powerprofilesctl set` do not guard leading `-` or use `--`; `parse_timezones` and `parse_power_profiles` don't reject leading `-` / `..` / control chars.
   - **Recommended Fix**: Reject leading `-` (and `..` / control chars in timezones) and pass `--` where supported.

8. **`MEDIUM`** — `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/window.rs:1088` (`:745`, `:805`, `:816`) — **Uncanceled GLib debounce timers leak `Rc<SettingsWindow>` and fire stale actions after window close**
   - **Evidence**: `connect_close_request` does not cancel `disp_scale_timer`, `kb_repeat_timer`, or `tp_sens_timer`.
   - **Recommended Fix**: `.take()` and `.remove()` all debounce timer `SourceId`s inside `connect_close_request`.

9. **`MEDIUM`** — `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_core.rs:1868` — **Concurrent `apply_monitor_entry` calls race and overwrite `monitors.lua` with stale snapshots**
   - **Evidence**: Each `apply_monitor_entry` clones `disp_monitors_cache` and spawns an unsynchronized thread to run `hyprctl eval` and write `monitors.lua`.
   - **Recommended Fix**: Serialize `monitors.lua` writes or gate writes with a monotonic generation counter.

10. **`LOW`** — `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_core.rs:2465` (`:1259`, `:1443`, `:1449`, `:2709`, `:3020`, `:3042`, `:3423`, `:3754`) — **Swallowed command/file errors report false success without rollback**
    - **Evidence**: `set_power_profile`, `reset_fonts`, `on_import_wallpaper`, `set_default_file_manager`, `schedule_key_repeat_apply`, `schedule_pointer_sensitivity_apply`, `apply_touchpad_bool`, and `apply_system_locale` (when `has_localectl == false` and `write_user_locale_env` fails) swallow errors and report success.
    - **Recommended Fix**: Propagate errors to status bars and avoid optimistic state commits / roll back on failure.

11. **`LOW`** — `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/prefs.rs:173` — **Fragile substring parsing in `parse_monitors_lua_vrr`**
    - **Evidence**: Does not handle escaped `\"` or quoted values containing `vrr=`.
    - **Recommended Fix**: Parse Lua table fields while respecting string quotes and escapes.

12. **`LOW`** — `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/window.rs:568` — **Template replacement order in `build_css` corrupts font names containing `@TOKEN@`**
    - **Evidence**: `@UI_FONT_STACK@` and `@MONO_FONT_STACK@` are replaced before `@BG@`, `@ACCENT@`, etc.
    - **Recommended Fix**: Replace static theme tokens before font stacks.

13. **`LOW`** — `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/prefs.rs:625` (`pages_core.rs:3921`) — **Missing regression tests for security/reliability edge cases**
    - **Evidence**: Missing tests for control chars, non-managed file preservation, `write_user_locale_env_at` error propagation, `parse_monitors_lua_vrr` quotes/escapes, leading `-` rejection, `sanitize_css_font`, and `push_shell_pref` rejection handling.
    - **Recommended Fix**: Add targeted regression tests alongside each fix.

## Info Notes
- `window.rs:1291-1293`: `on_settings_file_changed` replaces `self.settings` with `json!({})` on transient read error; a `Result`-returning reader avoids wiping in-memory settings.
- `pages_core.rs:1268`: pre-existing comma-in-path limitation in `hyprctl hyprpaper wallpaper`.
- `hypr/scripts/refresh-cycle.sh:40`: pre-existing unescaped `$mon` and drops `transform`/`vrr`.
- `kbLayout` regex and `sanitize_css_font` properly guard Lua/CSS breakout.
