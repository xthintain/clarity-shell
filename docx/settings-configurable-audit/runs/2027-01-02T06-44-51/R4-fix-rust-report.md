# Wave 5 Remediation Report — `clarity-settings` (`R4-01`..`R4-03`)

- **Executor**: `Clarity Settings R4 Fixer` (`Gemini Helium (High)`, `97b76875-0e6d-449d-b95e-2fb4eef22f98`)
- **Status**: `DONE`
- **Fixed IDs**: `R4-01, R4-02, R4-03`
- **Changed Files**:
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_core.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/prefs.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/window.rs`

## Summary
- **`R4-01`** (`prefs.rs:765-830`, `pages_core.rs:2141-2206`, `prefs.rs:2396-2422`): Allocated `reset_gen` on the GTK UI thread inside `reset_displays()`, added `MonitorResetResult::{Reset, Stale, RemoveFailed}` and `reset_and_remove_monitors_dropin_with_state(...)` short-circuiting as `Stale` when `reset_gen < max_gen` before removing `monitors.lua` or invoking `hyprctl eval`, and added unit test `reset_and_remove_monitors_dropin_short_circuits_stale_gen`.
- **`R4-02`** (`pages_core.rs:3504-3630`): In `!tp_initialized` `flush_touchpad_on_close()`, skipped all Hyprland queries when all 4 fields are dirty, and otherwise enforced a single shared `700 ms` deadline across untouched queries (falling back to `settings.json` once exhausted) so `push_touchpad_prefs_batch()` always runs well before `1200 ms` `recv_timeout`.
- **`R4-03`** (`prefs.rs:1035-1064, 1110-1240, 2302-2394`): Replaced `ThunarMaskState` with independent `ThunarMaskFlags { persistent, runtime }` so dual-masked `thunar.service` unmasks both persistent and `--runtime` layers; expanded unit tests.
- **Hygiene** (`window.rs:1358-1402, 1564-1582`): Allocated `pending_disp` `write_gen` on the main thread with a shared `1300 ms` deadline budget, and dropped `RefMut` on `self.kb_layouts` before calling `set_dropdown_items`.

## Verification
- `cargo check --manifest-path apps/Cargo.toml --workspace --locked` -> exit `0`, 0 warnings.
- `cargo test --manifest-path apps/Cargo.toml --workspace --locked` -> exit `0`, **141 passed; 0 failed** (`clarity-settings`: 45 passed).
