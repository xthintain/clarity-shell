# Technical Plan: Settings Configurable Audit & Remediation (`134b0d1`)

## 1. Affected Files & Boundaries

### Commit `134b0d1` Changed Files (Primary Audit Targets)
- `apps/clarity-settings/src/pages_core.rs` (4044 lines; +2743/-? in `134b0d1`):
  - Pure parsers & helpers (`parse_localectl_lang`, `normalize_locale_name`, `parse_locales`, `locale_display_label`, `parse_timezones`, `scan_zoneinfo_fallback`, `current_timezone_fallback`, `parse_power_profiles`, `parse_fc_list_families`, `parse_x11_layouts`, `kb_layout_display_label`, `parse_monitor_mode_spec`, `monitor_transform_label`, `list_directory_apps`, Hyprland option JSON helpers).
  - Interactive settings pages & async refresh/apply handlers: `build_wallpaper_page` (`wallpaperDir` + reset), `build_dock_page` (`dockIconSize` `20..48`, default `inode/directory` file manager), `build_displays_page` (resolution/refresh/scale/transform/VRR + `monitors.lua` persistence & reset), `build_power_page` (`powerprofilesctl list` dynamic profiles), `build_notifications_page` (`toastCount` `1..10`), `build_keyboard_page` (`kbLayout`, debounced `keyRepeatRate` `10..80` & `keyRepeatDelay` `100..1000`), `build_touchpad_page` (`natural_scroll`, `tap_to_click`, `disable_while_typing`, debounced `pointerSensitivity` `-1.0..1.0`), `build_fonts_page` (`fc-list` UI/Mono/CJK dropdowns, preview, `65-clarity-fonts.conf`, reset), `build_language_page` (`localectl`, `99-locale.conf`, `timedatectl` timezone/NTP, `use24h`, `lang_busy` & Polkit rollback), plus unit tests (`#cfg(test)` starting at line 3921).
- `apps/clarity-settings/src/pages_managers.rs` (2295 lines; `134b0d1` lines ~1460-1585):
  - `build_autostart_page` custom `gtk::SpinButton` (`0..300` s) synced bidirectionally with preset buttons via `syncing_controls` and `as_set_delay`.
- `apps/clarity-settings/src/prefs.rs` (859 lines):
  - `wallpaper_dir`, `user_locale_env_file` (`~/.config/environment.d/99-locale.conf`), `read_user_locale_env*`, `write_user_locale_env*`, `MonitorDropinEntry`, `monitors_dropin_file` (`~/.config/hypr/monitors.lua`), `lua_escape_str`, `format_scale_lua`, `format_monitor_lua_call`, `format_monitors_lua`, `parse_monitors_lua_vrr`, `read_monitors_dropin_vrr`, `write_monitors_dropin`, `remove_monitors_dropin`, `cjk_fontconfig_file` (`~/.config/fontconfig/conf.d/65-clarity-fonts.conf`), `xml_escape`, `format_cjk_fontconfig_xml`, `write_cjk_fontconfig*`, `push_shell_pref` (IPC stdout `"ok"` validation + disk fallback), and unit tests (`#cfg(test)` starting at line 625).
- `apps/clarity-settings/src/widgets.rs` (252 lines):
  - `make_searchable_dropdown`, `set_dropdown_items`, `make_status_bar`, `set_status_bar`.
- `apps/clarity-settings/src/window.rs` (1593 lines):
  - `sanitize_css_font`, `format_font_stack`, `build_css`, `SettingsWindow` state fields for font/language/keyboard/touchpad controls, `on_settings_file_changed`, `reload_css`, `apply_theme`, and `switch_page` refresh dispatch (`notifications`, `keyboard`, `fonts`, `language`, `touchpad`, `displays`, `power`).
- `quickshell/ShellState.qml` (266 lines):
  - Preference properties `dockIconSize`, `toastCount`, `use24h`, `uiFont`, `monoFont`, `cjkFont`, `wallpaperPath`, `wallpaperDir`, `keyRepeatRate`, `keyRepeatDelay`, `hasCustomKeyRepeat`, `kbLayout`, `hasCustomTouchpad`, `touchpadNaturalScroll`, `touchpadTapToClick`, `touchpadDisableWhileTyping`, `pointerSensitivity`.
- `quickshell/Ipc.qml` (1616 lines):
  - `settings.applyPref(key, value)` handlers for `cjkFont`, `wallpaperDir`, `kbLayout` (regex `/^[A-Za-z0-9,_+-]+$/`), `touchpadNaturalScroll`, `touchpadTapToClick`, `touchpadDisableWhileTyping`, `pointerSensitivity` (`[-1.0, 1.0]` rounded to `0.01`), `dockIconSize` (`20..48`), `toastCount` (`1..10`).
- `quickshell/shell.qml` (786 lines):
  - `PersistentProperties` (`persist`), `Binding`s, `_buildSettingsPayload`, `_applyDiskSettings`, `ShellState` signal handlers (including `keyRepeatApplyTimer`, `touchpadApplyTimer`, immediate `applyKbLayout`), `_syncPersistToState`, and Hyprland live-apply helpers `applyKeyRepeat`, `applyKbLayout`, `applyTouchpadPrefs`.

### Related Callers, Callees, Drop-ins & Consumers (Context & Remediation Scope)
- `hypr/hyprland.lua` (821 lines):
  - Default `hl.monitor` (lines 43-48), `hl.on("hyprland.start")` running `touchpad-toggle.sh --apply` (lines 83-85), default `input` block (`kb_layout = "us"`, `sensitivity = 0`, `touchpad = { natural_scroll = true, tap_to_click = true }`, lines 191-203), and tail `load_dropin("gpu.lua")`, `load_dropin("monitors.lua")`, `load_dropin("input.lua")` (lines 819-821).
- `hypr/scripts/touchpad-toggle.sh` (93 lines):
  - Toggles/applies touchpad enabled state via `hl.device({name=...,enabled=...})` and `${XDG_CACHE_HOME:-$HOME/.cache}/hypr_touchpad_state`.
- `quickshell/Theme.qml` (lines 384-391):
  - `dockHeight` (remediation target for `R1-03`: compute `Math.max(48, dockIconSize + 16)` so `dockIconSize` up to `48 px` never clips dock indicators/badges/hover lift), `dockIconSize`, `dockIcon`, `dockIconImage`.
- `quickshell/NotificationStore.qml` (lines 18, 46), `quickshell/panels/Dock.qml` (line 28), `quickshell/panels/LockScreen.qml` (lines 119, 131), `quickshell/panels/PowerPanel.qml` (lines 22-24), `quickshell/panels/AudioPanel.qml` (lines 20-22), `quickshell/panels/MediaCard.qml` (lines 44-48):
  - Live consumers of `toastCount`/`maxToasts`, `uiFont`/`monoFont`, `dockHeight`, and `use24h` (`PowerPanel`/`AudioPanel`/`MediaCard` remediated in `T006` to bind `margins.bottom` and height caps reactively to `Theme.dockHeight`).
- `hypr/scripts/refresh-cycle.sh` (42 lines):
  - Cycles focused monitor refresh rate via `hyprctl eval "hl.monitor({...})"`; remediation target for `R1-17` to preserve `transform` and `vrr` (including numeric mode from `monitors.lua`) and safely escape `mon`.
- `install.sh` (lines 1186, 1462-1585, 1591, 2444):
  - `configure_default_file_manager`, `deploy_hypr_hardware_overrides` (writes `~/.config/hypr/input.lua` with `kb_layout` if non-US), and `deploy_wallpaper`.
- `apps/clarity-common/src/env.rs`, `apps/clarity-common/src/proc_util.rs`:
  - Shared path/config/XDG helpers and `run_cmd_timeout` / `which` used by `clarity-settings`.

## 2. Design Details & Contracts

### Contract A: `clarity-settings` <-> Quickshell IPC & `settings.json` Persistence
- `push_shell_pref(key, value)` spawns a background thread calling `qs -c clarity-shell ipc call settings applyPref <key> <raw>`.
- Success requires `result.success()` AND `result.stdout.trim().trim_matches('"') == "ok"`. If Quickshell is unreachable, exits non-zero, or returns `"invalid"` / unexpected output, `push_shell_pref` falls back to `write_setting_disk(&key_owned, &value)` (atomic locked write to `settings.json`).
- Invariant to audit: concurrent `push_shell_pref` threads vs `write_setting_disk` vs Quickshell's `saveSettingsTimer` / `saveSettingsNow()`, and whether returning `"invalid"` from `Ipc.qml` causes `push_shell_pref` to write an invalid value to `settings.json` on disk.
- `shell.qml` synchronizes disk JSON (`_applyDiskSettings`), `PersistentProperties` (`_syncPersistToState`), and `ShellState` via `_restoringSettings` / `_diskLoaded` guards; debounces slider saves (`scheduleSettingsSave`) and Hyprland applies (`keyRepeatApplyTimer`, `touchpadApplyTimer`, 80 ms).

### Contract B: Hyprland Compositor Drop-ins & Runtime Precedence
- **Displays (`monitors.lua`)**: `clarity-settings` writes `~/.config/hypr/monitors.lua` containing `hl.monitor({output=..., mode=..., position=..., scale=..., transform=..., vrr=...})` calls escaped via `lua_escape_str`. Live apply runs `hyprctl eval` with `hl.monitor(...)`. `hypr/hyprland.lua` loads `monitors.lua` at the very end (line 820), overriding the default `hl.monitor` (lines 43-48).
- **Input (`input.lua` vs `shell.qml`)**: `install.sh` may create `~/.config/hypr/input.lua` (`hl.config({ input = { kb_layout = "..." } })`). At startup, `hyprland.lua` loads `input.lua` (line 821) and starts `quickshell`. `shell.qml` runs `applyKeyRepeat`, `applyKbLayout`, and `applyTouchpadPrefs` only when `hasCustomKeyRepeat`, `kbLayout != ""`, or `hasCustomTouchpad` are set.
- **Invariant to audit**: Lua string/identifier escaping (`lua_escape_str`, `kbLayout` regex, `monitor` fields), `parse_monitors_lua_vrr` round-trip fidelity when VRR is `0` or multiple monitors exist, reset semantics when `monitors.lua` is deleted, and `refresh-cycle.sh` / `touchpad-toggle.sh` interactions.

### Contract C: System Config Drop-ins & Privileged Commands
- **Locale & Timezone**:
  - `write_user_locale_env_at` updates `LANG=` in `~/.config/environment.d/99-locale.conf` while preserving unrelated keys.
  - System locale/timezone/NTP invoke `localectl` / `timedatectl` (Polkit-gated). `lang_busy` prevents re-entrant mutations while async `gio`/`std::thread` work is in flight, and failure/Polkit dismissal must roll back dropdown/switch state without triggering feedback loops (`syncing_controls` guard).
- **Fontconfig (`65-clarity-fonts.conf`)**:
  - `format_cjk_fontconfig_xml` emits XML for `~/.config/fontconfig/conf.d/65-clarity-fonts.conf` using `xml_escape`, and `window.rs` injects `ui_font`/`mono_font`/`cjk_font` into GTK CSS via `sanitize_css_font` + `format_font_stack`.
- **Default File Manager**:
  - Enumerates `gio::AppInfo::all_for_type("inode/directory")` and sets default via `xdg-mime` / `gio mime`.

### Contract D: GTK4 Widget & Lifecycle Safety
- `make_searchable_dropdown` + `set_dropdown_items` swap `gtk::StringList` models cleanly without emitting spurious user-change side effects when wrapped in `syncing_controls`.
- Debounce timers (`glib::timeout_add_local` for scale `SpinButton`, key repeat scales, pointer sensitivity scale) and async worker callbacks (`glib::MainContext` / `spawn_future_local` / channels) must remain safe across rapid tab switches, repeated edits, or window close.

## 3. Risks & Mitigations
| Risk | Impact | Mitigation | Audit Focus / Enforced In |
| :--- | :--- | :--- | :--- |
| R-01 | `push_shell_pref` falls back to `write_setting_disk` even when `Ipc.qml` returned `"invalid"` (or race between `clarity-settings` disk write and Quickshell `saveSettingsNow`) | Verify `"invalid"` handling, IPC stdout quoting, and `settings.json` file-lock / overwrite ordering | Correctness + Security/Quality auditors; fix in `prefs.rs` / `shell.qml` if needed |
| R-02 | Escaping or injection edge cases in Lua (`monitors.lua`, `hyprctl eval` in `pages_core.rs` / `shell.qml`), Fontconfig XML (`65-clarity-fonts.conf`), CSS (`sanitize_css_font`), or `99-locale.conf` | Audit all quote/backslash/newline/control-char handling in `lua_escape_str`, `xml_escape`, `sanitize_css_font`, `write_user_locale_env_at`, and `hyprctl eval` callers | Security/Quality + Correctness auditors |
| R-03 | `syncing_controls` or `lang_busy` missing/broken on `DropDown` `selected-notify`, `Switch` `state-set`, or `SpinButton` `value-changed`, causing infinite apply loops or wrong rollback | Trace every signal handler and rollback path in `pages_core.rs` and `pages_managers.rs` | Correctness auditor |
| R-04 | Debounce timer leaks, stale closures, or out-of-order async completion (e.g., stale `fc-list`/`localectl`/`timedatectl`/`monitors` refresh overwriting newer user edits) | Verify `SourceId` cancellation, widget weak/strong refs, and busy/generation guards | Correctness + Reliability auditors |
| R-05 | `monitors.lua` generation/parsing mismatch (fractional scale precision, transform values, disabled/disconnected outputs, VRR `0` vs omitted, `hypr/hyprland.lua` & `refresh-cycle.sh` assumptions) | Trace `MonitorDropinEntry`, `parse_monitors_lua_vrr`, `parse_monitor_mode_spec`, and `hyprland.lua` / `refresh-cycle.sh` | Impact + Correctness auditors |
| R-06 | Range or default drift across Rust UI, `ShellState.qml`, `Ipc.qml`, and `shell.qml` (`dockIconSize`, `toastCount`, `keyRepeatRate`, `keyRepeatDelay`, `pointerSensitivity`, `kbLayout`) | Cross-check clamping, step/rounding, defaults, and `hasCustom*` flags across all 4 files | Impact auditor |
| R-07 | Startup/reload ordering bugs in `shell.qml` (`_restoringSettings`, `_diskLoaded`, `_syncPersistToState`, `applyKbLayout`, `applyTouchpadPrefs` vs `hypr/hyprland.lua` & `touchpad-toggle.sh`) | Trace cold start, soft reload (`core.reloadSoft`), hard reload, and `settings.json` external edits | Impact + Correctness auditors |
| R-08 | Missing edge-case unit tests or regressions in existing parser/formatter tests | Verify existing `cargo test` coverage and add regression tests for every remediated bug | Verification gates + Fixer tasks |

## 4. Execution Strategy & Wave Graph
- **Wave 1 (Baseline — `DONE`)**: `T001-baseline-implementation-record.md` records commit `134b0d1` (8 modified files) as the audit baseline.
- **Round 1 Audit (`ISSUES_FOUND`)**: 3 parallel read-only `Gemini Helium (High)` auditors produced 22 triaged findings (`R1-01`..`R1-22`) in `runs/2027-01-02T06-44-51/review/round-1/FINDINGS.md`.
- **Wave 2 (Round 1 Remediation — `DONE`)**:
  - `T002-fix-r1-clarity-settings.md`: Rust fixes in `apps/clarity-settings/src/{pages_core.rs,pages_managers.rs,prefs.rs,window.rs}` (`R1-02`, `R1-05`..`R1-16`, `R1-18`..`R1-22`).
  - `T003-fix-r1-quickshell.md`: QML fixes in `quickshell/{ShellState.qml,Ipc.qml,shell.qml,Theme.qml}` (`R1-01`..`R1-04`, `R1-21`, `R1-22`).
  - `T004-fix-r1-refresh-cycle.md`: Shell script fix in `hypr/scripts/refresh-cycle.sh` (`R1-17`).
- **Round 2 Audit (`ISSUES_FOUND`)**: 3 parallel read-only `Gemini Helium (High)` auditors verified 17 of 22 Round 1 findings fixed and produced 13 triaged findings (`R2-01`..`R2-13`, plus 4 minor hygiene items) in `runs/2027-01-02T06-44-51/review/round-2/FINDINGS.md`.
- **Wave 3 (Round 2 Remediation — 3 Disjoint Parallel Leaves)**:
  - `T005-fix-r2-clarity-settings.md` (dependsOn `T002`): Rust fixes in `apps/clarity-settings/src/{pages_core.rs,prefs.rs,window.rs}` (`R2-01`, `R2-02`, `R2-03` Rust half, `R2-04`, `R2-05`, `R2-07`..`R2-11` + hygiene).
  - `T006-fix-r2-quickshell.md` (dependsOn `T003`): QML fixes in `quickshell/{Ipc.qml,ShellState.qml,shell.qml,panels/{PowerPanel,AudioPanel,MediaCard}.qml}` (`R2-03` QML half, `R2-12`, `R2-13` + hygiene).
  - `T007-fix-r2-refresh-cycle.md` (dependsOn `T004`): Single-pass Lua lexical scanner in `hypr/scripts/refresh-cycle.sh` (`R2-06`).
- **Round 3+ Re-Audit & Convergence**:
  - After Wave 3 completes and passes all verification gates, Tier 1 captures `delta.patch` + updated `diff.patch` under `runs/2027-01-02T06-44-51/review/round-3/` and launches the 3 parallel read-only auditors (`Correctness & Edge Cases`, `Impact & Related-Code`, `Security, Reliability & Quality`).
  - Any subsequent findings spawn `T00N-fix-r<K>-<slug>.md` waves with disjoint `ownedPaths` until `AUDIT_STATUS: CLEAN`.
