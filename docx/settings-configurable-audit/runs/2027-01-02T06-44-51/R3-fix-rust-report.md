# Wave 4 Remediation Report — `clarity-settings` (`R3-01`..`R3-08`)

- **Executor**: `Clarity Settings R3 Fixer` (`Gemini Helium (High)`, `3c40722d-f58e-4446-aa25-3b5cb1a848ad`)
- **Status**: `DONE`
- **Fixed IDs**: `R3-01, R3-02, R3-03, R3-04, R3-05, R3-06, R3-07, R3-08`
- **Changed Files**:
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_core.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/prefs.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/window.rs`

## Summary
- **`R3-01`** (`window.rs:1539-1653`): Gated `"keyboard"` (`kbLayout`, `keyRepeatRate`, `keyRepeatDelay`) and `"touchpad"` external syncs on actual value change + `hasCustomKeyRepeat`/`hasCustomTouchpad`, preserving timer/dirty/in-flight guards and normalizing `-0.0` to `0.0`.
- **`R3-02` & `R3-08`** (`window.rs:1344-1404`, `pages_core.rs:595-606, 3350-3379, 3497-3553`): Replaced close-time flush with `flush_touchpad_on_close(had_sens_timer)` triggered whenever `had_sens_timer || any_tp_dirty`, using bounded worker threads (`query_live_touchpad_options_timeout(400)`, `hyprctl eval` 700 ms, `recv_timeout(1200ms)`); moved `pending_disp` flush loop onto a bounded worker thread (`hypr_timeout_ms = 800`, `recv_timeout(1500ms)`).
- **`R3-03`** (`prefs.rs:769-798`, `pages_core.rs:2141-2206`): Added `reset_and_remove_monitors_dropin()` holding `MONITORS_DROPIN_STATE` across `remove_monitors_dropin_at`, `fence_reset`, and default `hyprctl eval` loop; guarded `reset_displays()`'s `done` UI update & refresh with `st.disp_gen.get() == ui_gen`.
- **`R3-04`** (`pages_core.rs:2066-2139, 3600-3621, 3695-3715`): Gated `HyprFailed`/`SaveFailed` monitor UI updates & refresh on `disp_gen == ui_gen`, and touchpad failure UI updates on `tp_gen == seq` (logging superseded errors to stderr).
- **`R3-05`** (`window.rs:1428-1439`): Added all 6 dirty flags (`kb_rate_dirty`, `kb_delay_dirty`, `tp_nat_dirty`, `tp_tap_dirty`, `tp_dwt_dirty`, `tp_sens_dirty`) to `locally_pending` in `on_settings_file_changed()`.
- **`R3-06`** (`window.rs:1544-1556`): Inserted missing external multi-layout `kbLayout` into `kb_layouts` and rebuilt `kb_layout_dd` via `set_dropdown_items` under `syncing_controls`.
- **`R3-07`** (`prefs.rs:1001-1180, 2248-2308`): Aligned `classify_thunar_mask_action` to exact case-sensitive matching; added `ThunarMaskState` (`NotMasked`, `MaskedPersistent`, `MaskedRuntime`) using `--runtime` when unmasking runtime masks; returned descriptive `io::Error` when `systemctl` is unavailable or `list-units` fails while masking/unmasking is required.
- **Hygiene**: Passed `pq` directly to `pref_worker_loop(pq)`, normalized `-0.0` to `0.0` in touchpad live-query helpers, and added unit test `apply_and_persist_monitor_dropin_short_circuits_stale_gen`.

## Verification
- `cargo check --manifest-path apps/Cargo.toml --workspace --locked` -> exit `0`, 0 warnings.
- `cargo test --manifest-path apps/Cargo.toml --workspace --locked` -> exit `0`, **140 passed; 0 failed** (`clarity-settings`: 44 passed).
