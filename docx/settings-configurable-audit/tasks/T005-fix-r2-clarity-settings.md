# T005: Remediate Round 2 `clarity-settings` Findings

- **Mode**: `EDIT`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `self`
- **Workspace**: `inherit`
- **Depends On**: `T002`

## Goal
Remediate all Round 2 verified findings affecting `clarity-settings` (`R2-01`, `R2-02`, `R2-03` Rust half, `R2-04`, `R2-05`, `R2-07`, `R2-08`, `R2-09`, `R2-10`, `R2-11`) plus minor hygiene items (`sanitize_css_font` unit test, clean `Once` worker spawn, `busctl` stderr logging), and add regression unit tests for every fix.

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/plan/PLAN.md`
- Round 2 findings: `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/runs/2027-01-02T06-44-51/review/round-2/FINDINGS.md`
- Relevant files:
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/prefs.rs` (`backup_unmanaged_file` L191-206, `MonitorsDropinState` & `write_monitor_dropin_merged_at` & `remove_monitors_dropin` L588-683, `sync_file_manager_dbus_service` L878-907, `PrefQueue` & `PREF_QUEUE` L1100-1235)
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_core.rs` (`set_default_file_manager` L1521-1639, `apply_monitor_entry` L2040-2111, `kb_rate_dirty`/`kb_delay_dirty`/`flush_key_repeat_apply` L2878-3112, touchpad controls & `refresh_touchpad` L3210-3545, `apply_font_selection` L3804-3809, `refresh_language` L4151-4208)
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/window.rs` (`flush_and_cancel_timers` L1340-1365, `on_settings_file_changed` L1367-1460)
  - `/home/xthintain/gitRepo/clarity-shell/install.sh` (read-only reference: lines 1229-1231 for `systemctl --user mask --now thunar.service`)

## Owned Paths (Strict Scope)
- Allowed to modify:
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_core.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/prefs.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/window.rs`
- Forbidden / Non-goals:
  - Do NOT modify any `.qml` files (`ShellState.qml`, `Ipc.qml`, `shell.qml`, `Theme.qml`, `panels/*.qml`) or `hypr/scripts/refresh-cycle.sh` (owned by `T006`/`T007`).
  - Do NOT modify `apps/clarity-settings/src/pages_managers.rs`, `widgets.rs`, or unrelated crates.
  - Do NOT run `git commit`, `git push`, or alter remotes.

## Implementation Steps
1. **Monitor Drop-in Reset Floor & Serialized Apply+Persist (`prefs.rs`, `pages_core.rs`, `window.rs`) — `R2-01`, `R2-02`, `R2-07`**:
   - In `prefs.rs` `MonitorsDropinState`: add `min_reset_gen: u64` (initialized to `0`). Inside `remove_monitors_dropin()`, bump `state.min_reset_gen = state.min_reset_gen.max(reset_gen)` alongside updating existing `output_gen` entries. In `write_monitor_dropin_merged_at` (and the serialized apply helper), fence using `let prev_gen = state.output_gen.get(&changed.output).copied().unwrap_or(0).max(state.min_reset_gen);`.
   - Add a single serialized helper in `prefs.rs` (e.g. `apply_and_persist_monitor_dropin(entry: &MonitorDropinEntry, connected_snapshot: &[MonitorDropinEntry], seq: u64, hypr_timeout_ms: u64) -> MonitorApplyResult`) that holds `MONITORS_DROPIN_STATE` (or coordinates under a `MONITORS_APPLY_MUTEX` + `MONITORS_DROPIN_STATE`):
     1. Checks `seq < prev_gen.max(state.min_reset_gen)` **before** invoking `hyprctl eval` and returns `Stale` if superseded.
     2. Invokes `hyprctl eval` with `format_monitor_lua_call(entry)` (`hypr_timeout_ms`).
     3. Only when `rc.success()`, merges and writes `monitors.lua` atomically and updates `state.output_gen.insert(entry.output.clone(), seq)`.
     4. Distinguishes outcomes (`Applied { backup }`, `Stale`, `HyprFailed(CmdResult)`, `SaveFailed { err }`).
   - Use this helper from BOTH `apply_monitor_entry` (`pages_core.rs`) and `flush_and_cancel_timers` (`window.rs`):
     - In `apply_monitor_entry`'s `done` callback: if `Stale`, return early without overwriting the status bar or calling `refresh_displays()`. On `Applied`, update status bar only if `st.disp_gen.get() == ui_gen` (or always surface `HyprFailed` / `SaveFailed` errors) and call `st.refresh_displays()`.
     - In `flush_and_cancel_timers` (`window.rs`): pass `2000` ms timeout to the same serialized helper, log `HyprFailed` / `SaveFailed` to stderr, and never write `monitors.lua` when `hyprctl eval` fails.

2. **Atomic Touchpad Batch IPC & Pre-Refresh Init Guard (`prefs.rs`, `pages_core.rs`, `window.rs`) — `R2-03` (Rust half)**:
   - Cross-module IPC contract with `T006` (`quickshell/Ipc.qml`):
     - Command: `qs -c clarity-shell ipc call settings applyTouchpad <json_object_string>`
     - Payload keys: `{"touchpadNaturalScroll":<bool>,"touchpadTapToClick":<bool>,"touchpadDisableWhileTyping":<bool>,"pointerSensitivity":<number>}`
     - Returns `"ok"` on success, `"invalid"` on rejected payload.
   - In `prefs.rs`:
     - Spawn `pref_worker_loop` cleanly via `std::sync::Once` outside `OnceLock::get_or_init` (no recursive `pref_queue()` bootstrap inside `get_or_init`).
     - Extend `PREF_QUEUE` items to represent either `Single(String, Value)` or `TouchpadBatch { nat: bool, tap: bool, dwt: bool, sens: f64 }` (exposing `pub fn push_touchpad_prefs_batch(nat: bool, tap: bool, dwt: bool, sens: f64)`).
     - Track `pending_counts` and `last_completed_at` for all 4 touchpad keys (`touchpadNaturalScroll`, `touchpadTapToClick`, `touchpadDisableWhileTyping`, `pointerSensitivity`) plus `hasCustomTouchpad` so `is_pref_in_flight_or_recent` stays accurate across the batch.
     - Coalesce consecutive `TouchpadBatch` entries in the queue; dispatch via `qs -c clarity-shell ipc call settings applyTouchpad <json>`; on `IpcPrefOutcome::TransportError` ONLY, perform a single atomic locked `write_settings_disk_batch` (with `write_settings_disk_batch_at` testable helper) that writes all 4 keys plus `"hasCustomTouchpad": true` together (never write to disk on `IpcPrefOutcome::Rejected`).
   - In `window.rs` & `pages_core.rs`:
     - Add `tp_initialized: Cell<bool>` and per-control dirty flags (`tp_nat_dirty`, `tp_tap_dirty`, `tp_dwt_dirty`, `tp_sens_dirty`: `Cell<bool>`) on `SettingsState`.
     - In `refresh_touchpad()`, skip overwriting any control whose dirty flag is `true`, and set `tp_initialized.set(true)` when finished (only when generation matches or after seeding initial state).
     - Add a helper to resolve missing live Hyprland options (`query_hypr_option` for `"input:touchpad:natural_scroll"`, `"input:touchpad:tap-to-click"` [note hyphenated Hyprland option name matching `refresh_touchpad`], `"input:touchpad:disable_while_typing"`, `"input:sensitivity"`, falling back to `settings.json` values) when `!tp_initialized.get()`.
     - In `apply_touchpad_bool` and `flush_pointer_sensitivity_apply`:
       - If `tp_initialized.get()` is `true`: synchronously update `self.settings` in memory, clear flushed dirty flags, call `push_touchpad_prefs_batch(nat, tap, dwt, sens)`, and apply live via `hyprctl eval`.
       - If `tp_initialized.get()` is `false`: do NOT push uninitialized GTK defaults; resolve untouched fields from live Hyprland options (with `settings.json` fallback), combine with the user's edited value(s), apply via `hyprctl eval`, update `self.settings` and untouched widgets (under `syncing_controls`), set `tp_initialized.set(true)`, clear dirty flags, and call `push_touchpad_prefs_batch`.
     - Handle `flush_and_cancel_timers` (`window.rs`): if `!self.tp_initialized.get()` with a pending `tp_sens_timer` edit on window close, resolve untouched live fields synchronously before calling `push_touchpad_prefs_batch` and `flush_pref_queue`.

3. **File Manager `thunar.service` Mask/Unmask (`prefs.rs`) — `R2-04`**:
   - Add a pure, unit-tested decision helper in `prefs.rs` (e.g. `classify_thunar_mask_action(desktop_id: &str) -> ThunarMaskAction` with variants `Mask`, `Unmask`, `Noop`):
     - `io.clarity.Files.desktop` (case-insensitive) -> `Mask`
     - `thunar.desktop` or `org.xfce.Thunar.desktop` (case-insensitive) -> `Unmask`
     - Any other manager (e.g. `org.gnome.Nautilus.desktop`, `org.kde.dolphin.desktop`) -> `Noop` (never unmask `thunar.service` for non-Thunar managers so Thunar cannot hijack `FileManager1`).
   - In `sync_file_manager_dbus_service(desktop_id: &str)`:
     - Keep `sync_file_manager_dbus_service_at` pure for filesystem tests.
     - Outside `_at`, when `systemctl` is available and `systemctl --user list-units` succeeds:
       - `Mask`: if `systemctl --user list-unit-files thunar.service` reports `thunar.service`, run `systemctl --user mask --now thunar.service` (propagate failure as `io::Error` if non-zero).
       - `Unmask`: check whether `thunar.service` is masked (e.g., via `systemctl --user is-enabled thunar.service` or `list-unit-files thunar.service` / symlink check); if masked, run `systemctl --user unmask thunar.service` (propagating failure as `io::Error` so `set_default_file_manager` surfaces a warning).
     - Call `busctl --user call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus ReloadConfig` whenever either files changed OR `thunar.service` mask state changed; log non-zero exit / error to stderr.

4. **External `settings.json` Sync & Small Correctness Fixes (`window.rs`, `prefs.rs`, `pages_core.rs`) — `R2-05`, `R2-08`, `R2-09`, `R2-10`, `R2-11`**:
   - **`R2-05` (`window.rs`)**: In `on_settings_file_changed`, whenever `fonts_changed` is `true` (regardless of active page!), update `font_ui_cur`, `font_mono_cur`, `font_cjk_cur` (and sync visible/populated font dropdowns via `sync_font_dropdown_value` under `syncing_controls`) so `apply_font_selection` never writes stale Latin font families into `65-clarity-fonts.conf`. Also extend `match page.as_str()` to sync:
     - `"fonts"`: dropdowns + `font_*_cur` (if not already synced above).
     - `"keyboard"`: `kb_layout_dd` / `kb_layout_current` (when `!is_pref_in_flight_or_recent("kbLayout", grace)`), and `kb_rate_scale`/`kb_rate_lbl`, `kb_delay_scale`/`kb_delay_lbl` (when `kb_repeat_timer.borrow().is_none()` and not in flight).
     - `"touchpad"`: `tp_nat_scroll_sw`, `tp_tap_sw`, `tp_dwt_sw`, and `tp_sens_scale`/`tp_sens_lbl` (when `tp_sens_timer.borrow().is_none()` and not in flight).
   - **`R2-08` (`prefs.rs`)**: In `backup_unmanaged_file`, replace `if bak.exists()` + `std::fs::copy(path, &bak)` with `std::fs::OpenOptions::new().write(true).create_new(true).open(&bak)` (mapping `ErrorKind::AlreadyExists` to `Ok(None)`) and `write_all(text.as_bytes())`, removing partial `bak` if `write_all`/`sync_all` fails.
   - **`R2-09` (`pages_core.rs`)**: Clear `self.kb_rate_dirty.set(false)` and `self.kb_delay_dirty.set(false)` inside `flush_key_repeat_apply()`.
   - **`R2-10` (`pages_core.rs`)**: Add `if st.dock_gen.get() != seq { return; }` at the top of `set_default_file_manager`'s `done` callback.
   - **`R2-11` (`pages_core.rs`)**: In `refresh_language()`'s `done` callback, prefer in-memory `st.settings.borrow().get("use24h").and_then(Value::as_bool)` before falling back to `lr.use24h`.

5. **Required Regression Unit Tests (`prefs.rs`, `window.rs`)**:
   - `prefs.rs`:
     1. `min_reset_gen` fences an unseen output after `remove_monitors_dropin` / reset (`write_monitor_dropin_merged_at` with `seq < min_reset_gen` returns `Ok((false, None))` and does not recreate the file).
     2. `backup_unmanaged_file` refuses to overwrite or follow a symlink placed at `<path>.bak.pre-clarity`.
     3. `TouchpadBatch` queue coalescing + `write_settings_disk_batch_at` atomically writes all 4 touchpad keys + `"hasCustomTouchpad": true`.
     4. `classify_thunar_mask_action` covers `io.clarity.Files.desktop` -> `Mask`, `thunar.desktop` / `org.xfce.Thunar.desktop` -> `Unmask`, and `org.gnome.Nautilus.desktop` / `org.kde.dolphin.desktop` -> `Noop`.
   - `window.rs`:
     5. Direct unit test for `sanitize_css_font` covering quotes, semicolons, braces, and control characters.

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
