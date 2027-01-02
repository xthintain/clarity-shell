- **VERDICT**: `ISSUES_FOUND`
- **LENS**: `Security, Reliability & Quality`
- **FILES_INSPECTED**:
  - `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/runs/2027-01-02T06-44-51/review/round-4/delta.patch`
  - `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/runs/2027-01-02T06-44-51/review/round-3/FINDINGS.md`
  - `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/plan/SPEC.md`
  - `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/plan/PLAN.md`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_core.rs` (lines 1580–1635, 2050–2230, 2950–3030, 3340–3730)
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/prefs.rs` (lines 1–270, 575–1195, 1475–1660, plus unit tests via `delta.patch` / grep)
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/window.rs` (lines 1330–1665)
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-common/src/env.rs` (lines 1–220)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/PowerPanel.qml` (lines 1–80, 350–397)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/ControlCenter.qml` (lines 45–90)
  - `/home/xthintain/gitRepo/clarity-shell/hypr/scripts/refresh-cycle.sh` (lines 1–323)
  - `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/runs/2027-01-02T06-44-51/review/round-4/diff.patch` (file headers verified)
  - Read-only check: `cargo test --manifest-path /home/xthintain/gitRepo/clarity-shell/apps/Cargo.toml --workspace --locked --no-run` exited `0` (all test binaries compiled cleanly).

- **PRIOR_FINDINGS_CHECK**:
  - `R3-01`: `VERIFIED_FIXED` — `window.rs:1538-1639` gates `kbLayout`, `keyRepeatRate`, `keyRepeatDelay`, and all 4 touchpad controls on `prev.get(k) != merged.get(k)` (or `!prev_custom_*` transition), and gates key-repeat / touchpad disk-to-UI sync on `hasCustomKeyRepeat` / `hasCustomTouchpad`.
  - `R3-02`: `VERIFIED_FIXED` — `window.rs:1344-1356` triggers `flush_touchpad_on_close(had_sens_timer)` whenever `tp_sens_timer` was `Some` OR any `tp_*_dirty` flag is `true`, and skips `hyprctl eval` for sensitivity when `had_sens_timer == false`.
  - `R3-03`: `VERIFIED_FIXED` — `prefs.rs:769-797` holds `MONITORS_DROPIN_STATE` across `remove_monitors_dropin_at`, `next_monitors_write_gen()` + `state.fence_reset(reset_gen)`, and the `hyprctl eval` reset loop (no lock ordering cycle since `next_monitors_write_gen` is atomic); `pages_core.rs:2169-2181` guards UI updates and `refresh_displays()` on `st.disp_gen.get() == ui_gen`.
  - `R3-04`: `VERIFIED_FIXED` — `pages_core.rs:2074-2090, 2169-2181, 3593-3619, 3694-3713` gate status bar updates (and display refreshes) strictly on `disp_gen == ui_gen` / `tp_gen == seq` and log superseded failures to stderr.
  - `R3-05`: `VERIFIED_FIXED` — `window.rs:1432-1438` includes `kb_rate_dirty`, `kb_delay_dirty`, `tp_sens_dirty`, `tp_nat_dirty`, `tp_tap_dirty`, and `tp_dwt_dirty` in `locally_pending`.
  - `R3-06`: `VERIFIED_FIXED` — `window.rs:1545-1556` inserts missing normalized `kbLayout` into `kb_layouts` and refreshes `kb_layout_dd` via `set_dropdown_items` under `syncing_controls = true` (no `RefCell` conflict).
  - `R3-07`: `VERIFIED_FIXED` — `prefs.rs:911, 1007-1013` align case-sensitive matching across `sync_file_manager_dbus_service_at` and `classify_thunar_mask_action`; `prefs.rs:1103-1135` return `io::Error` when `systemctl` is missing or `systemctl --user list-units` fails for `Mask` or `Unmask` with mask symlinks (surfaced as UI warning at `pages_core.rs:1589-1627`); `masked-runtime` passes `--runtime` to `unmask` (residual dual-mask edge case filed as `SRQ-R4-02`).
  - `R3-08`: `VERIFIED_FIXED` — `window.rs:1369-1400` and `pages_core.rs:3503-3554` move blocking `hyprctl` and `MONITORS_DROPIN_STATE` close-time work off the GTK main thread behind bounded `recv_timeout` deadlines (`800ms`/`1200ms`/`1500ms`) with no deadlock (residual enqueue-before-deadline budget mismatch filed as `SRQ-R4-01`).
  - `R3-09`: `VERIFIED_FIXED` — `PowerPanel.qml:46-56` wraps `bodyCol` in a `Flickable` matching `ControlCenter.qml:52-60` with `clip: true`, `interactive: contentHeight > height`, and `boundsBehavior: Flickable.StopAtBounds`.
  - `R3-10`: `VERIFIED_FIXED` — `refresh-cycle.sh:130-200` tracks `brace_depth` inside `check_block()` and only records `output =` / `vrr =` at depth `1`. Verified every branch strictly advances `i` or returns (`skip_short_string` returns `>= pos + 1`, `len + 1` at EOF; `skip_long_bracket` returns `0` -> early return or `> pos`), so no infinite loop is possible; `TARGET_MON` is passed via env and `mon_lua` is `@json`-escaped.

- **FINDINGS**:
  1. **`TEMP_ID`**: `SRQ-R4-01`
     - **`SEVERITY`**: `LOW`
     - **`LOCATION`**: `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_core.rs:3497-3555` (and `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/window.rs:1355, 1403`)
     - **`TITLE`**: Uninitialized `flush_touchpad_on_close` can exceed its `1200ms` wait deadline before enqueueing `push_touchpad_prefs_batch`, dropping dirty edits on close
     - **`EVIDENCE`**: When `self.tp_initialized.get() == false`, the close worker calls `Self::query_live_touchpad_options_timeout(400)`, which runs 4 sequential `hyprctl getoption` commands (`4 * 400ms = 1600ms` worst-case) **even for fields that are already dirty** (including when all 4 are dirty), and only calls `push_touchpad_prefs_batch(...)` after all 4 finish. The main thread waits only `1200ms` (`rx.recv_timeout(Duration::from_millis(1200))`) before continuing to `flush_pref_queue(1200ms)`. If Hyprland is slow (>300ms per query) or hung, `flush_touchpad_on_close` returns before the worker enqueues the batch, `flush_pref_queue` sees an empty queue and returns immediately, and the process can exit having silently dropped the user's dirty touchpad changes.
     - **`RECOMMENDED_FIX`**: In the `!tp_initialized` branch of `flush_touchpad_on_close`, skip `hyprctl getoption` calls for any field whose `*_dirty` flag is already `true` (skipping Hyprland queries entirely if all 4 are dirty), and enforce a shared deadline budget (e.g., `<= 800ms` total across untouched queries) so `push_touchpad_prefs_batch` is reliably enqueued before the main thread's `recv_timeout` expires and `flush_pref_queue` runs.

  2. **`TEMP_ID`**: `SRQ-R4-02`
     - **`SEVERITY`**: `LOW`
     - **`LOCATION`**: `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/prefs.rs:1015-1028, 1163-1188`
     - **`TITLE`**: `sync_file_manager_dbus_service` only unmasks persistent mask when both persistent and runtime `thunar.service` masks exist
     - **`EVIDENCE`**: `classify_thunar_mask_state` returns a single `ThunarMaskState` enum where `state == "masked" || persistent_symlink_is_dev_null` takes precedence over `MaskedRuntime`. When switching back to `thunar.desktop` or `org.xfce.Thunar.desktop`, if both `~/.config/systemd/user/thunar.service -> /dev/null` and `$XDG_RUNTIME_DIR/systemd/user/thunar.service -> /dev/null` exist simultaneously, `unmask_args` only executes `systemctl --user unmask thunar.service` (without `--runtime`). The runtime `/dev/null` symlink remains in place, leaving `thunar.service` in `masked-runtime`.
     - **`RECOMMENDED_FIX`**: Track persistent and runtime mask states independently (e.g., return `(unmask_persistent: bool, unmask_runtime: bool)`) and run `systemctl --user unmask thunar.service` and/or `systemctl --user unmask --runtime thunar.service` as needed so both mask layers are cleared on switch back to Thunar.

- **INFO_NOTES**:
  - `pref_worker_loop(pq)` (`prefs.rs:1485-1620`) passes `pq: &'static PrefQueue` directly without re-entering `pref_queue()` / `PREF_WORKER_ONCE.call_once`. Clean.
  - `-0.0` normalization is consistently applied across `query_live_touchpad_options_timeout`, `merge_live_touchpad_into_untouched`, `push_all_touchpad_prefs`, `current_touchpad_values`, `flush_touchpad_on_close`, and `window.rs:1631`.
  - New unit tests in `prefs.rs:2260-2336` genuinely cover exact case sensitivity, all `classify_thunar_mask_state` branches, and `apply_and_persist_monitor_dropin_with_state` stale-gen short-circuiting without creating `monitors.lua`.
  - `PowerPanel.qml`, `write_text_atomic`, and `refresh-cycle.sh` show no injection, symlink-overwrite, or non-termination defects in the reviewed scope.
