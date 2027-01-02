# Code Review Audit Findings — Round 4

- **Run ID**: `2027-01-02T06-44-51`
- **Round**: `4`
- **Diff Snapshots**:
  - Cumulative: `./diff.patch` (`ee77eef..working-tree`)
  - Delta since Round 3: `./delta.patch` (`round-3..round-4`)
- **Reviewers** (Fresh Round 4 `Gemini Helium (High)` read-only auditors):
  - `Correctness & Edge Cases Auditor (R4)`: `ISSUES_FOUND` (`./correctness.md`)
  - `Impact & Related-Code Auditor (R4)`: **`PASS`** (`./impact.md`)
  - `Security, Reliability & Quality Auditor (R4)`: `ISSUES_FOUND` (`./security-quality.md`)
- **Round Result**: `ISSUES_FOUND` (0 `CRITICAL`, 0 `HIGH`, 2 `MEDIUM`, 1 `LOW`, 0 `DISMISSED_FALSE_POSITIVE`, 0 `BLOCKED`) — **Quickshell QML, panels, and `refresh-cycle.sh` are 100% CLEAN; only 3 localized Rust edge cases remain.**

## Prior Round 3 Closure Summary
- **Fully Verified Fixed (8 of 10)**: `R3-01`, `R3-04`, `R3-05`, `R3-06`, `R3-07` (dual-mask edge case tracked in `R4-03`), `R3-08`, `R3-09`, `R3-10`.
- **Residual Rust Edge Cases (tracked below)**: `R3-02` → `R4-02`, `R3-03` → `R4-01`.

## Triaged Findings

| ID | Severity | Status | File:Line | Lens | Issue & Evidence | Remediation Target |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| R4-01 | `MEDIUM` | `FIXED` | `apps/clarity-settings/src/pages_core.rs:2141-2166`, `apps/clarity-settings/src/prefs.rs:769-797` | Correctness | `reset_displays()` does not allocate `reset_gen` on the UI thread; `reset_and_remove_monitors_dropin()` mints `next_monitors_write_gen()` only after acquiring `MONITORS_DROPIN_STATE` without checking `max_gen`. A rapid Apply after Reset can acquire the lock first and persist `monitors.lua`, and then the older Reset thread acquires the lock, deletes `monitors.lua`, and resets Hyprland back to defaults. Fix: allocate `reset_gen = next_monitors_write_gen()` on the UI thread in `reset_displays()`, pass it into `reset_and_remove_monitors_dropin(&outputs, reset_gen, 4000)`, compute `max_gen = state.output_gen.values().copied().fold(state.min_reset_gen, u64::max)` under lock, and return `MonitorResetResult::Stale` without deleting `monitors.lua` or calling `hyprctl eval` when `reset_gen < max_gen`. Add unit test covering stale reset short-circuiting. | Template D Fixer (Rust — existing `T005` `ownedPaths`) |
| R4-02 | `MEDIUM` | `FIXED` | `apps/clarity-settings/src/pages_core.rs:3497-3555` | Correctness + Security | When `tp_initialized == false`, `flush_touchpad_on_close()` runs all 4 sequential `hyprctl getoption` calls (`4 × 400 ms = 1600 ms` worst case) even for fields already marked dirty, before calling `push_touchpad_prefs_batch()`, while the main thread waits only `1200 ms`. On a slow/hung compositor, `recv_timeout` expires before anything is enqueued and `flush_pref_queue()` returns on an empty queue, losing dirty edits on close. Fix: skip `hyprctl getoption` for dirty fields (skipping all queries if all 4 are dirty) and enforce a shared `700 ms` total deadline budget across untouched queries (falling back to `settings.json` once exhausted) so `push_touchpad_prefs_batch()` always runs well before `1200 ms`. | Template D Fixer (Rust — existing `T005` `ownedPaths`) |
| R4-03 | `LOW` | `FIXED` | `apps/clarity-settings/src/prefs.rs:1015-1028, 1163-1188` | Security + Correctness | `classify_thunar_mask_state` returns a single enum where persistent mask shadows runtime mask. If both `~/.config/systemd/user/thunar.service -> /dev/null` and `$XDG_RUNTIME_DIR/systemd/user/thunar.service -> /dev/null` exist simultaneously, switching to Thunar only calls `systemctl --user unmask thunar.service` and leaves `masked-runtime` active. Fix: return independent `(persistent, runtime)` flags (`ThunarMaskFlags { persistent: bool, runtime: bool }`) and unmask persistent and/or `--runtime` as needed, with unit test for dual masks. | Template D Fixer (Rust — existing `T005` `ownedPaths`) |

## Non-Blocking Hygiene Items Folded Into Wave 5 (`INFO`)
- `window.rs:1545-1556`: drop `RefMut` borrow on `self.kb_layouts` before calling `set_dropdown_items(dd, &labels, Some(0))`.
- `window.rs:1367-1402`: enforce a shared `1300 ms` deadline budget across queued `pending_disp` close flushes (allocating `write_gen` on the main thread) so a slow first monitor cannot starve remaining monitors past `1500 ms`.
