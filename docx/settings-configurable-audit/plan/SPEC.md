# Specification: Settings Configurable Audit & Remediation (`134b0d1`)

## 1. Goal
Conduct a thorough, iterative multi-agent code review audit—and remediate every verified actionable finding until `AUDIT_STATUS: CLEAN`—of commit `134b0d1` (`feat(settings): convert hardcoded and read-only settings into interactive user options`, relative to baseline `ee77eef`) across `clarity-settings` and `quickshell`, including all related callers, callees, Hyprland Lua drop-ins, fontconfig/MIME/locale/timedate integrations, IPC contracts, and unit tests.

## 2. Scope
### In Scope
Audit and remediate (where verified defective) all 7 feature areas converted in `134b0d1` and their cross-component integrations:
1. **Language & Region** (`apps/clarity-settings/src/pages_core.rs`, `prefs.rs`):
   - System locale (`localectl` parsing/set-locale + `~/.config/environment.d/99-locale.conf` + user `systemd`/`D-Bus` environment sync).
   - System timezone (`timedatectl` + `/usr/share/zoneinfo` fallback), NTP toggle (`timedatectl set-ntp`), 24h clock toggle (`use24h`), `lang_busy` gating, and Polkit failure/cancellation rollback.
2. **Desktop & Dock** (`apps/clarity-settings/src/pages_core.rs`):
   - Default file manager (`gio::AppInfo::all_for_type("inode/directory")` + `xdg-mime`/`gio mime`), dock icon size (`20..48` px).
3. **Displays** (`apps/clarity-settings/src/pages_core.rs`, `prefs.rs`):
   - Resolution & refresh rate (`availableModes`), scale presets + custom `SpinButton` (debounced), rotation (`transform`), VRR (`0..3`), persistence to `~/.config/hypr/monitors.lua`, and reset/removal.
4. **Fonts** (`apps/clarity-settings/src/pages_core.rs`, `prefs.rs`, `window.rs`):
   - Searchable `fc-list` dropdowns for UI font (`uiFont`), Mono font (`monoFont`), and CJK fallback font (`cjkFont` -> `~/.config/fontconfig/conf.d/65-clarity-fonts.conf`), live preview, dynamic CSS font stack in `clarity-settings`, and reset.
5. **Keyboard & Touchpad** (`apps/clarity-settings/src/pages_core.rs`, `quickshell/ShellState.qml`, `quickshell/Ipc.qml`, `quickshell/shell.qml`):
   - Searchable XKB layout (`kbLayout` -> `kb_layout`), debounced key repeat rate/delay (`10..80`, `100..1000` ms) with live compositor apply, touchpad `natural_scroll`, `tap_to_click`, `disable_while_typing`, and debounced `pointerSensitivity` (`-1.0..1.0`).
6. **Wallpaper, Power, Notifications, Autostart** (`apps/clarity-settings/src/pages_core.rs`, `pages_managers.rs`):
   - User-selectable `wallpaperDir` + reset, dynamic hardware power profiles via `powerprofilesctl list`, aligned `toastCount` (`1..10`), custom `SpinButton` (`0..300` s) for autostart delay.
7. **Shared UI & IPC Persistence** (`apps/clarity-settings/src/widgets.rs`, `prefs.rs`, `quickshell/ShellState.qml`, `quickshell/Ipc.qml`, `quickshell/shell.qml`):
   - `make_searchable_dropdown`, `set_dropdown_items`, `make_status_bar`, `set_status_bar`, `push_shell_pref` stdout `"ok"` validation, Quickshell `settings.json` persistence, startup restore, and live Hyprland compositor apply.
8. **Related Integrations & Unit Tests**:
   - Interaction with `hypr/hyprland.lua`, `hypr/scripts/refresh-cycle.sh`, `hypr/scripts/touchpad-toggle.sh`, `quickshell/Theme.qml`, `quickshell/panels/Dock.qml`, `quickshell/panels/LockScreen.qml`, `quickshell/NotificationStore.qml`, `install.sh`, and `apps/clarity-common`.

### Explicit Non-Goals
- Do not refactor unrelated clarity apps (`clarity-term`, `clarity-files`, `clarity-monitor`, `clarity-network`) or unrelated scripts (`scripts/clarity-wm-ensure.sh`).
- Do not alter pre-existing unrelated files or subdirectories under `/home/xthintain/gitRepo/clarity-shell/docx/`.
- Do not add brand-new unrelated settings pages beyond verifying and fixing defects in the converted settings and their related code paths.
- Do not run `git commit`, `git push`, or alter git remotes inside subagent tasks.

## 3. Acceptance Scenarios & Convergence Gates
1. **Rust Workspace Compile Gate**: All Rust crates compile cleanly without warnings after any remediation edit.
   - Verified by: `cargo check --manifest-path /home/xthintain/gitRepo/clarity-shell/apps/Cargo.toml --workspace --locked` -> expected: exit `0`, zero compiler warnings.
2. **Rust Unit Test Gate**: All workspace unit tests pass, including locale/fontconfig/monitors.lua/parsing/settings tests in `clarity-settings`.
   - Verified by: `cargo test --manifest-path /home/xthintain/gitRepo/clarity-shell/apps/Cargo.toml --workspace --locked` -> expected: exit `0`, `0` failures.
3. **Release Build Gate**: Release binary of `clarity-settings` builds cleanly.
   - Verified by: `cargo build --manifest-path /home/xthintain/gitRepo/clarity-shell/apps/Cargo.toml --release -p clarity-settings --locked` -> expected: exit `0`.
4. **QML Lint Gate**: Modified Quickshell QML files pass `qmllint-qt6` without errors or new warnings on changed lines.
   - Verified by: `qmllint-qt6 quickshell/ShellState.qml quickshell/Ipc.qml quickshell/shell.qml` -> expected: zero errors and zero new warnings on changed lines.
5. **Iterative Audit Convergence Gate**: Multi-agent code review rounds (Correctness & Edge Cases, Impact & Related-Code, Security/Reliability & Quality) converge cleanly.
   - Verified by: `runs/2027-01-02T06-44-51/review/AUDIT-SUMMARY.md` -> expected: `Final Audit Status: CLEAN`, `0` open actionable findings (`CRITICAL`/`HIGH`/`MEDIUM`/`LOW`), `0` blocked items.
