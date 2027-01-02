# Round 1 Audit Report — Correctness & Edge Cases

- **Auditor**: `Correctness & Edge Cases Auditor` (`Gemini Helium (High)`, `b4de456a-4cfc-4494-8ce2-4607d425bfbe`)
- **Verdict**: `ISSUES_FOUND`
- **Lens**: `Correctness & Edge Cases`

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
- `/home/xthintain/gitRepo/clarity-shell/quickshell/Theme.qml`
- `/home/xthintain/gitRepo/clarity-shell/quickshell/NotificationStore.qml`
- `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/Dock.qml`
- `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/LockScreen.qml`
- `/home/xthintain/gitRepo/clarity-shell/hypr/hyprland.lua`
- `/home/xthintain/gitRepo/clarity-shell/hypr/scripts/refresh-cycle.sh`
- `/home/xthintain/gitRepo/clarity-shell/hypr/scripts/touchpad-toggle.sh`

## Findings

1. **`HIGH`** — `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_core.rs:3411-3432` — **`reset_fonts()` immediately re-reads stale `settings.json` and reverts dropdowns and `font_*_cur`**
   - **Evidence**: `reset_fonts()` calls `self.refresh_fonts()` right after spawning async `push_shell_pref` threads; `refresh_fonts()` reads `settings.json` from disk before Quickshell writes it, reverting UI and `font_*_cur` back to stale values.
   - **Recommended Fix**: Pass target values from `self.settings` (or sync dropdowns directly / `refresh_fonts_with_values`) instead of reading stale disk state right after `reset_fonts()`.

2. **`MEDIUM`** — `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/prefs.rs:487-496` — **`push_shell_pref()` writes explicitly rejected IPC values to `settings.json`**
   - **Evidence**: When `Ipc.qml` returns `"invalid"` / `"invalid-theme"` / `"unknown-key:..."` with exit code `0`, `ok` is false and `write_setting_disk` persists the rejected value.
   - **Recommended Fix**: Fall back to disk only on transport/unreachable failure (`!result.success()` or `qs` missing), never on explicit IPC rejection.

3. **`MEDIUM`** — `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_core.rs:1856-1866` — **Single shared `disp_scale_timer` cancels pending scale edits across monitors and drops edits on window close / races refresh**
   - **Evidence**: Shared single `SourceId` cancels monitor A's scale change when editing monitor B; `refresh_displays()` does not reconcile pending timers; `connect_close_request` drops pending debounced edits.
   - **Recommended Fix**: Key pending scale timers/entries by output name, cancel/reconcile on refresh/reset, and flush or clean up timers on `connect_close_request`.

4. **`MEDIUM`** — `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_core.rs:3575-3707` — **Stale async refresh callbacks overwrite newer user edits (missing `lang_busy` check in `done` and missing generation guards)**
   - **Evidence**: `refresh_language()`, `refresh_dock()`, `refresh_keyboard()`, `refresh_touchpad()`, and `refresh_fonts()` lack generation counters; `refresh_language()` doesn't re-check `lang_busy` in `done`; dragging `rate_sc` before `refresh_keyboard()` finishes overwrites `repeat_delay` with fallback `600`.
   - **Recommended Fix**: Add per-page generation counters bumped on refresh and user mutation, re-check `lang_busy` in `refresh_language` `done`, and send only the changed key-repeat field (or track dirty flags).

5. **`MEDIUM`** — `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_core.rs:1527-1645` — **`refresh_displays()` matches the first mode within 0.6 Hz instead of closest, and `apply_monitor_entry()` drops disconnected monitors from `monitors.lua`**
   - **Evidence**: Breaks on first match within `0.6 Hz` (mis-matching `59.94` vs `60.00`); `apply_monitor_entry()` rewrites `monitors.lua` solely from currently connected monitors, dropping disconnected/disabled monitors.
   - **Recommended Fix**: Select the closest `(r - hz).abs()` match within tolerance; merge existing `monitors.lua` entries by output name on write.

6. **`MEDIUM`** — `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_core.rs:3723-3767` — **`apply_system_locale()` reports success when `localectl` is absent and `write_user_locale_env()` fails**
   - **Evidence**: Synthesizes `code: 0` when `localectl` is missing and still returns `ok = true` on `env_res = Err(e)`.
   - **Recommended Fix**: Return `ok = false` when `!has_localectl && env_res.is_err()`, report error, and roll back dropdown.

7. **`MEDIUM`** — `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/prefs.rs:246-281` — **`format_cjk_fontconfig_xml()` uses `binding="strong"` on `serif` (and `sans-serif`/`monospace`), overriding Latin serif glyphs**
   - **Evidence**: Prepending CJK sans font with `binding="strong"` on `serif` forces Latin serif text into sans-serif CJK glyphs.
   - **Recommended Fix**: Use `mode="append"` (or weak/lang-scoped fallback) for CJK fallback so Latin `sans-serif`/`serif`/`monospace` remain intact.

8. **`MEDIUM`** — `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/window.rs:1291-1310` — **Unserialized `push_shell_pref()` threads race with wholesale `on_settings_file_changed()` overwrite**
   - **Evidence**: Detached per-call threads can arrive out of order; `on_settings_file_changed` replaces `*self.settings` wholesale and reverts in-flight font/wallpaper edits.
   - **Recommended Fix**: Serialize `push_shell_pref()` through a single FIFO worker queue and protect in-flight keys / use fallible disk read.

9. **`LOW`** — `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/prefs.rs:173-199` — **`parse_monitors_lua_vrr()` mishandles escaped quotes in `output`, `vrr=` substrings, and multiline `hl.monitor({...})` blocks**
   - **Evidence**: `find('"')` ignores `\"`, `find("vrr=")` matches inside strings, and line-by-line parsing misses multiline tables.
   - **Recommended Fix**: Parse Lua table blocks and quoted strings properly.

10. **`LOW`** — `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_core.rs:1405-1461` — **`refresh_dock()` spoofs index 0 when no default file manager is set, and `set_default_file_manager()` ignores `gio mime` fallback success**
    - **Evidence**: Empty `current_default` selects index `0` and sets `fm_current` to app 0; `gio mime` result is discarded when `xdg-mime` fails/missing.
    - **Recommended Fix**: Add `"未设置"` placeholder when unset; treat either `xdg-mime` or `gio mime` succeeding as success.

11. **`LOW`** — `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_core.rs:453-478` — **Valid comma+space XKB layout strings (e.g. `"us, ru"`) are rejected by `parse_x11_layouts()` / `apply_kb_layout()` / `Ipc.qml`**
    - **Evidence**: Spaces around commas fail validation, causing dropdown/state divergence.
    - **Recommended Fix**: Normalize comma-separated XKB layouts by trimming whitespace around `,`.

12. **`LOW`** — `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_core.rs:224-243` — **`normalize_locale_name()` misses `.utf8@modifier` locales (e.g. `sr_RS.utf8@latin`)**
    - **Evidence**: Only `strip_suffix(".utf8")` is handled, dropping `.utf8@modifier` under `locale -a` fallback.
    - **Recommended Fix**: Also normalize `.utf8@` and `.UTF8@` to `.UTF-8@`.

13. **`LOW`** — `/home/xthintain/gitRepo/clarity-shell/hypr/scripts/refresh-cycle.sh:40` — **`refresh-cycle.sh` omits `transform` and `vrr`, resetting display rotation/VRR on `Fn+R`**
    - **Evidence**: `hl.monitor(...)` call omits `transform` and `vrr`.
    - **Recommended Fix**: Pass `.transform` and preserved `vrr` in `refresh-cycle.sh`.

## Info Notes
- `hyprctl getoption` verified empirically for all queried keys; `vrrCapable` verified as boolean.
- `quickshell/Ipc.qml:255-268`: boolean `applyPref` handlers coerce unrecognized strings to `false`; tightening validation prevents typos.
- `pages_managers.rs:1463-1479`: calling `sp.update()` before `as_add_item()` commits manually typed SpinButton text without Enter.
- `pages_core.rs:3495-3504`: `ntp_sw` can return `Propagation::Stop` when `!syncing_controls && lang_busy`.
