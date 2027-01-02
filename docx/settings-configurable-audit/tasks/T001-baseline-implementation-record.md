# T001: Baseline Implementation Record (Commit `134b0d1`)

- **Mode**: `EDIT` (Historical baseline already committed in `134b0d1`)
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Pre-existing (commit 134b0d1)`
- **TypeName**: `self`
- **Workspace**: `inherit`
- **Depends On**: `-`

## Goal
Record the exact implemented scope, owned paths, key symbols, and verification gates of commit `134b0d1` (`feat(settings): convert hardcoded and read-only settings into interactive user options`, relative to baseline `ee77eef`) as the baseline entering Phase 4 iterative multi-agent code review.

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/plan/PLAN.md`
- Baseline commit: `ee77eef`
- Target commit: `134b0d1`
- Changed files & key entry points:
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_core.rs` (4044 lines: `parse_localectl_lang` L199, `parse_locales` L246, `parse_timezones` L307, `scan_zoneinfo_fallback` L325, `parse_power_profiles` L384, `parse_fc_list_families` L434, `parse_x11_layouts` L453, `parse_monitor_mode_spec` L506, `list_directory_apps` L581, `build_wallpaper_page` L1037, `build_dock_page` L1304, `build_displays_page` L1492, `build_power_page` L1981, `build_notifications_page` L2499, `build_keyboard_page` L2575, `build_touchpad_page` L2860, `build_fonts_page` L3111, `build_language_page` L3437, unit tests L3921-4044)
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_managers.rs` (2295 lines: `build_autostart_page` custom delay `SpinButton` L1460+, `as_set_delay` L1568+)
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/prefs.rs` (859 lines: `wallpaper_dir` L18, `user_locale_env_file`/`read_user_locale_env*`/`write_user_locale_env*` L28-89, `MonitorDropinEntry`/`monitors_dropin_file`/`format_*_lua*`/`parse_monitors_lua_vrr`/`write_monitors_dropin`/`remove_monitors_dropin` L91-220, `cjk_fontconfig_file`/`xml_escape`/`format_cjk_fontconfig_xml`/`write_cjk_fontconfig*` L221-311, `push_shell_pref` L472-498, unit tests L625-859)
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/widgets.rs` (252 lines: `make_searchable_dropdown` L173, `set_dropdown_items` L191, `make_status_bar` L203, `set_status_bar` L216)
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/window.rs` (1593 lines: `sanitize_css_font` L525, `format_font_stack` L533, `build_css` L547, `on_settings_file_changed` L1291, `reload_css` L1312, `apply_theme` L1331, `switch_page` refresh dispatch L1555-1565)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/Ipc.qml` (1616 lines: `settings.applyPref` handlers for `cjkFont`, `wallpaperDir`, `kbLayout`, `touchpadNaturalScroll`, `touchpadTapToClick`, `touchpadDisableWhileTyping`, `pointerSensitivity`, `dockIconSize`, `toastCount`)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/ShellState.qml` (266 lines: preference properties L74-102)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/shell.qml` (786 lines: `PersistentProperties` L40-65, `Binding`s L88-121, `_buildSettingsPayload` / `_applyDiskSettings` / `_syncPersistToState`, `applyKeyRepeat`, `applyKbLayout`, `applyTouchpadPrefs` L554-595)
- Key related files (read-only context unless a remediation task explicitly claims ownership):
  - `/home/xthintain/gitRepo/clarity-shell/hypr/hyprland.lua`
  - `/home/xthintain/gitRepo/clarity-shell/hypr/scripts/refresh-cycle.sh`
  - `/home/xthintain/gitRepo/clarity-shell/hypr/scripts/touchpad-toggle.sh`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/Theme.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/Dock.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/LockScreen.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/NotificationStore.qml`
  - `/home/xthintain/gitRepo/clarity-shell/install.sh`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-common/src/env.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-common/src/proc_util.rs`

## Owned Paths (Strict Scope)
- Files changed in baseline commit `134b0d1`:
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_core.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_managers.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/prefs.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/widgets.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/window.rs`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/Ipc.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/ShellState.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/shell.qml`
- Forbidden / Non-goals:
  - Do not refactor unrelated clarity apps (`clarity-term`, `clarity-files`, `clarity-monitor`, `clarity-network`) or unrelated scripts (`scripts/clarity-wm-ensure.sh`).
  - Do not alter pre-existing unrelated files under `/home/xthintain/gitRepo/clarity-shell/docx/`.
  - Do not run `git commit`, `git push`, or alter remotes.

## Implementation / Research Steps
1. Baseline commit `134b0d1` is already present on `main` (`git show --stat 134b0d1` confirms 8 files, `+3409/-220`).
2. Proceed directly to Phase 4 iterative multi-agent code review against `git diff ee77eef..134b0d1` and related integrations, logging each round under `runs/2027-01-02T06-44-51/review/round-<K>/`.

## Verification Gate
- `cargo check --manifest-path /home/xthintain/gitRepo/clarity-shell/apps/Cargo.toml --workspace --locked` -> expected: exit `0`, zero warnings
- `cargo test --manifest-path /home/xthintain/gitRepo/clarity-shell/apps/Cargo.toml --workspace --locked` -> expected: exit `0`, `0` failures
- `cargo build --manifest-path /home/xthintain/gitRepo/clarity-shell/apps/Cargo.toml --release -p clarity-settings --locked` -> expected: exit `0`
- `qmllint-qt6 quickshell/ShellState.qml quickshell/Ipc.qml quickshell/shell.qml` -> expected: zero errors and zero new warnings on changed lines

## Blocker Policy
If blocked by missing dependencies, permissions, ambiguity, or failures outside owned paths, stop and return `STATUS: BLOCKED` with exact error output.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: list of absolute paths (or `none`)
- `SUMMARY`: 1–3 bullets with `file:line` references
- `VERIFICATION`: command(s), exit code, pass/fail summary
- `RISKS_OR_NOTES`: out-of-scope observations (untouched)
