# T005 Execution Report — `clarity-settings` Round 2 Remediation

- **Executor**: `Clarity Settings R2 Fixer` (`Gemini Helium (High)`, `905b9ad9-233e-4c86-9052-dede7a9ea6de`)
- **Status**: `DONE`
- **Changed Files**:
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/prefs.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_core.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/window.rs`

## Summary
- **R2-01 (`prefs.rs:601-758`)**: Added `min_reset_gen: u64` plus `fence_reset()` / `floor_for()` to `MonitorsDropinState`; `remove_monitors_dropin()` bumps `min_reset_gen` alongside existing `output_gen` entries so unseen outputs with `seq < min_reset_gen` cannot recreate `monitors.lua`. Added regression test `min_reset_gen_fences_unseen_output_after_reset` (`prefs.rs:2075`).
- **R2-02 & R2-07 (`prefs.rs:713-743`, `pages_core.rs:2065`, `window.rs:1361`)**: Added serialized `apply_and_persist_monitor_dropin` holding `MONITORS_DROPIN_STATE` across generation-fence check, `hyprctl eval`, and atomic `monitors.lua` merge; returns `MonitorApplyResult::{Applied, Stale, HyprFailed, SaveFailed}`. `apply_monitor_entry` ignores `Stale` completions and gates `Applied` status/refresh on `disp_gen == ui_gen` (always surfacing `HyprFailed`/`SaveFailed`); `flush_and_cancel_timers` uses the same helper with a `2000` ms timeout and logs failures to stderr.
- **R2-03 Rust half & worker hygiene (`prefs.rs:1212,1325-1595`, `pages_core.rs:3351-3680`, `window.rs:828,1346`)**: Moved `pref_worker_loop` spawn to `PREF_WORKER_ONCE` (`std::sync::Once`) outside `OnceLock::get_or_init`. Extended `PrefQueue` with coalesced `PrefQueueItem::TouchpadBatch` tracking all 4 touchpad keys + `hasCustomTouchpad`, dispatching `qs -c clarity-shell ipc call settings applyTouchpad <json>` and falling back to atomic locked `write_settings_disk_batch` only on `IpcPrefOutcome::TransportError`. Added `tp_initialized` + per-control dirty flags (`tp_nat_dirty`, `tp_tap_dirty`, `tp_dwt_dirty`, `tp_sens_dirty`); pre-refresh edits resolve untouched live options (using hyphenated `"input:touchpad:tap-to-click"`), merge only into non-dirty fields, set `tp_initialized = true`, and push the merged batch only for the latest `tp_gen`; `flush_pointer_sensitivity_sync` handles close-time pending sensitivity edits. Added regression test `touchpad_batch_coalesces_and_disk_batch_writes_all_keys_atomically` (`prefs.rs:2015`).
- **R2-04 & `busctl` hygiene (`prefs.rs:956-1096`)**: Added `classify_thunar_mask_action` (`io.clarity.Files.desktop` -> `Mask`, `thunar.desktop`/`org.xfce.Thunar.desktop` -> `Unmask`, others -> `Noop`), masked/unmasked `thunar.service` via `systemctl --user` (propagating errors), reloaded D-Bus when either files or mask state changed, and logged `busctl ReloadConfig` failures to stderr. Added regression test `classify_thunar_mask_action_covers_all_manager_classes` (`prefs.rs:2143`).
- **R2-05 (`window.rs:1436-1585`, `pages_core.rs:4021`)**: Updated `font_ui_cur`, `font_mono_cur`, `font_cjk_cur` (and any populated font dropdowns via `pub(crate) sync_font_dropdown_value` under `syncing_controls`) whenever `fonts_changed` is true regardless of active page, and extended `on_settings_file_changed` to sync `"keyboard"` and `"touchpad"` controls respecting active timers, dirty flags, and in-flight prefs.
- **R2-08 (`prefs.rs:191-218`)**: Replaced `exists()` + `fs::copy` in `backup_unmanaged_file` with `OpenOptions::new().write(true).create_new(true)` (mapping `AlreadyExists` to `Ok(None)`) + `write_all` + `sync_all` (unlinking partial backup on error). Added regression test `backup_unmanaged_file_refuses_symlink_target` (`prefs.rs:2117`).
- **R2-09 (`pages_core.rs:3002`)**: Cleared `kb_rate_dirty` / `kb_delay_dirty` inside `flush_key_repeat_apply()`.
- **R2-10 (`pages_core.rs:1601`)**: Added `if st.dock_gen.get() != seq { return; }` guard at top of `set_default_file_manager`'s `done` callback.
- **R2-11 (`pages_core.rs:4373`)**: Preferred in-memory `st.settings` `use24h` over disk `lr.use24h` in `refresh_language`'s `done` callback.
- **Hygiene (`window.rs:1914`)**: Added unit test `sanitize_css_font_strips_quotes_semicolons_braces_and_control_chars`.

## Verification
- `cargo check --manifest-path apps/Cargo.toml --workspace --locked` -> exit `0`, zero compiler warnings.
- `cargo test --manifest-path apps/Cargo.toml --workspace --locked` -> exit `0`, **139 passed; 0 failed** (`clarity-settings`: 43 passed, including all 5 new R2 regression tests).
