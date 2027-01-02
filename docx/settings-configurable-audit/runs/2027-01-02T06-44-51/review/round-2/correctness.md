# Round 2 Audit Report — Correctness & Edge Cases

- **Auditor**: `Correctness & Edge Cases Auditor (R2)` (`Gemini Helium (High)`, `2ebf5f78-d0af-46a5-b6a4-ee899756c9b3`)
- **Verdict**: `ISSUES_FOUND`
- **Lens**: `Correctness & Edge Cases`

## Prior Findings Check
- `R1-02`: `VERIFIED_FIXED`
- `R1-05`: `STILL_OPEN` (4 sequential `qs ipc` calls can straddle Quickshell's 80 ms `touchpadApplyTimer`; missing `tp_initialized` guard)
- `R1-06`: `VERIFIED_FIXED`
- `R1-07`: `VERIFIED_FIXED`
- `R1-12`: `STILL_OPEN` (`kb_rate_dirty`/`kb_delay_dirty` never cleared; `set_default_file_manager` omits `dock_gen` check in `done`)
- `R1-13`: `STILL_OPEN` (`remove_monitors_dropin` misses outputs not yet in `output_gen`; overlapping same-output `apply_monitor_entry` can race `hyprctl eval` and ignore `_written == false`)
- `R1-14`: `VERIFIED_FIXED`
- `R1-15`: `VERIFIED_FIXED`
- `R1-17`: `STILL_OPEN` (`refresh-cycle.sh` awk parser fails on multiline `--[[ ... ]]` block comments and doesn't skip strings when matching `hl.monitor(`)
- `R1-18`: `VERIFIED_FIXED`
- `R1-19`: `VERIFIED_FIXED`
- `R1-20`: `STILL_OPEN` (`refresh_language` still reads `use24h` exclusively from disk)
- `R1-21`: `VERIFIED_FIXED`
- `R1-22`: `VERIFIED_FIXED`

## Findings

1. **`HIGH`** — `apps/clarity-settings/src/prefs.rs:588-683` — **`remove_monitors_dropin()` fails to fence in-flight writes for outputs not yet in `output_gen`**
   - **Evidence**: Only updates entries already present in `state.output_gen`, so an in-flight first edit (`seq = 1`) for an output not yet inserted passes `1 < 0 == false` and recreates `monitors.lua` after reset.
   - **Recommended Fix**: Add `min_gen: u64` to `MonitorsDropinState`, set `state.min_gen = state.min_gen.max(reset_gen)` in `remove_monitors_dropin()`, and reject `seq < prev_gen.max(state.min_gen)`.

2. **`MEDIUM`** — `apps/clarity-settings/src/pages_core.rs:2063-2110` — **Overlapping `apply_monitor_entry` calls for the same output can desync live Hyprland from `monitors.lua` and report false success for stale writes**
   - **Evidence**: `hyprctl eval` runs outside `MONITORS_DROPIN_STATE` serialization and `done` ignores `_written == false`.
   - **Recommended Fix**: Serialize monitor apply + write (or check latest generation before `hyprctl eval`) and suppress success/refresh when `written == false`.

3. **`MEDIUM`** — `apps/clarity-settings/src/pages_core.rs:3330-3385; quickshell/shell.qml:403-431,632` — **Sequential 4-key touchpad IPC push can straddle Quickshell's 80 ms `touchpadApplyTimer` and uninitialized touchpad toggles push widget defaults**
   - **Evidence**: 4 separate `qs` invocations can exceed 80 ms between keys, firing `applyTouchpadPrefs()` on a partial batch; flipping a switch before initial `refresh_touchpad()` finishes pushes defaults from `settings.json` instead of live values.
   - **Recommended Fix**: Add an atomic touchpad batch IPC (or single JSON pref / `applyTouchpad`) and guard with `tp_initialized` (plus per-field dirty tracking like Keyboard).

4. **`MEDIUM`** — `hypr/scripts/refresh-cycle.sh:101-145` — **`refresh-cycle.sh` awk parser misparses multiline `--[[ ... ]]` comments and does not skip strings when matching `hl.monitor(`**
   - **Evidence**: Empirically reproduced with `hl.monitor({ output = "eDP-1", vrr = 2 })` + `--[[\nhl.monitor({ output = "eDP-1", vrr = 0 })\n]]` returning `0`.
   - **Recommended Fix**: Skip `--[[ ... ]]` block comments and quoted string literals in a single pass.

5. **`LOW`** — `apps/clarity-settings/src/pages_core.rs:2878,2911,2949-2950,3097-3112` — **`kb_rate_dirty` and `kb_delay_dirty` are never reset to `false`**
   - **Evidence**: Permanently blocks `refresh_keyboard()` from syncing external changes after first edit.
   - **Recommended Fix**: Reset `kb_rate_dirty`/`kb_delay_dirty` to `false` inside `flush_key_repeat_apply()`.

6. **`LOW`** — `apps/clarity-settings/src/pages_core.rs:1521-1639` — **`set_default_file_manager` omits `dock_gen` guard in `done` callback**
   - **Evidence**: Overlapping `set_default_file_manager` / `refresh_dock` calls can overwrite `fm_current` or revert to wrong `prev_id`.
   - **Recommended Fix**: Check `if st.dock_gen.get() != seq { return; }` in `done`.

7. **`LOW`** — `apps/clarity-settings/src/pages_core.rs:4151,4208` — **`refresh_language()` reads `use24h` exclusively from disk**
   - **Evidence**: Ignores in-memory `self.settings` updated by `use24h_sw`, racing disk save on fast tab switch.
   - **Recommended Fix**: Prefer `self.settings` when `use24h` is present (falling back to `read_settings()`).
