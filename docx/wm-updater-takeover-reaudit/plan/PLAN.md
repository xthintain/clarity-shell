# Technical Plan: Clarity WM & Updater Takeover Re-Audit (`402faf2`)

## 1. Affected Files & Disjoint Read Boundaries

All 4 Wave 1 `READ-ONLY` tasks operate on strictly disjoint file sets (`ownedPaths: none` for all tasks):

- **`T001`** (`scripts/clarity-wm-ensure.sh` L1–526, `system/clarity-wm-rebuild.path` L1–22, `system/clarity-wm-rebuild.service` L1–7, `system/clarity-wm-rebuild.hook` L1–11, `install.sh` L975–1050, L1406–1435, L2252–2310)
- **`T002`** (`scripts/clarity-updater` L1–2860+, `system/clarity-update-check.service` L1–9, `system/clarity-update-check.timer` L1–10, `apps/clarity-settings/src/pages_updates.rs` L1–808)
- **`T003`** (`plugins/clarity-wm/src/main.cpp` L1–613, `plugins/clarity-wm/src/state.hpp` L1–119, `plugins/clarity-wm/src/wm_core.cpp` L1–614, `plugins/clarity-wm/src/titlebar.cpp` L1–414, `plugins/clarity-wm/src/ipc.cpp` L1–348, `hypr/hyprland.lua` L1–791)
- **`T004`** (`quickshell/DockState.qml` L1–2292, `quickshell/ShellState.qml` L1–258, `quickshell/Ipc.qml` L1–1579, `quickshell/shell.qml` L1–657)

---

## 2. Cross-Task Contracts Under Re-Audit

Each executor verifies its own side of the contract and flags any mismatch for Tier 1 cross-checking:

1. **Contract 1: `CLARITY_WM_STATUS=` (`T001` producer -> `T002` consumer)**
   - Producer (`scripts/clarity-wm-ensure.sh:64-73`, `emit_status`): every exit path must print exactly one final `CLARITY_WM_STATUS=<reloaded|up-to-date|relogin-required|skipped|lock-timeout|failed>` line on stdout with matching exit code (`0`, `75` for `lock-timeout`, `1` for `failed`), and zero trailing stdout after `emit_status`.
   - Consumer (`scripts/clarity-updater:1755-1900`, `_parse_clarity_wm_status` / `_post_system_upgrade_takeover`): parses the last non-empty `CLARITY_WM_STATUS=` line from `stdout` without masking `lock-timeout`, `relogin-required`, or `failed`, and surfaces `warning`/`restartRecommended` through `pages_updates.rs` (`extract_ok_entry_warning`).
2. **Contract 2: Hot-Reload Marker & Snapshot (`T001` marker writer -> `T003` state saver/restorer)**
   - Shared path rule: `${XDG_RUNTIME_DIR}/clarity-wm-reload.{pending,state.tsv}` if `XDG_RUNTIME_DIR` is non-empty, else `/tmp/clarity-wm-reload-<uid>.{pending,state.tsv}`.
   - `T001` (`scripts/clarity-wm-ensure.sh:56,88-105`, `RELOAD_MARKER_CREATED` + `cleanup_on_exit` trap) must create the marker right before `hyprctl plugin unload` and clean it up on exit/failure—hunting specifically for the race when `unload` succeeds (`T003` `PLUGIN_EXIT` writes `.state.tsv`), `load` of `.so.new` fails, `.bak` is restored, and `try_load_plugin` loads `.bak` (or fails).
   - `T003` (`plugins/clarity-wm/src/main.cpp:161-340`, `writeReloadSnapshot` / `consumeReloadSnapshot`) must verify `O_NOFOLLOW`, `fstat` ownership/regular-file checks, `< 60s` freshness, `mkstemp`/`rename` atomicity (`0600`), TSV escaping/parsing of `titlebarClasses` / `savedMonitorName`, `HYPRLAND_INSTANCE_SIGNATURE` + `getpid()` match, and unlinking of both files on consume/mismatch.
3. **Contract 3: Socket2 Readiness Event (`T003` emitter -> `T004` consumer)**
   - `T003` (`plugins/clarity-wm/src/main.cpp:555-570`) must emit `Compat::postSocket2Event("claritywm", "ready")` at the end of `PLUGIN_INIT()` after all windows/prefs/IPC are attached.
   - `T004` (`quickshell/DockState.qml` `onRawEvent` + `clarityProbeTimer` + `quickshell/shell.qml:471-510` `on_ClarityWmAvailableChanged`) must immediately restart `minRefreshTimer`, reset backoff probing, clear fallback mode, and trigger `syncBarTheme()` on initial or rising-edge availability.

---

## 3. Targeted Regression & Edge-Case Hunt Matrix

| Area | Specific Regression / Edge-Case Vectors to Hunt | Assigned Task |
| :--- | :--- | :--- |
| Ensure & Hooks | Unified `flock` FD inheritance/subshell boundary, `emit_status` double-emission or `EXIT` trap overwrite, `.so.bak` rollback leaving stale marker/stamp, `loaded_sha_differs` when `.so` missing or `loaded.sha256` stale, `RELOAD_MARKER_CREATED` cleanup race on `SIGPIPE`/early exit, `pkg_manager_busy` lock checks without root perms, `current_hypr_stamp` error fallback, pacman hook `su` quoting + `XDG_RUNTIME_DIR` fallback, repo vs deployed diff & `systemctl --user show` | `T001` |
| Updater & UI | `_parse_clarity_wm_status` fallback on unexpected output/nonzero rc, `_post_system_upgrade_takeover` timeout/flag interaction (`--no-notify` vs `RELOAD_IF_REBUILT`), `_maps_line_has_stale_lib` & `_find_stale_proc_pids` false positives/negatives + permissions, `_updater_lock` re-entrancy when `cmd_upgrade` calls `_refresh_cached_status` or nested functions, `_is_offline_error` false matches, `staleAlerts` cooldown/dedupe persistence, `TimeoutExpired` across all adapters, `cmd_check --quiet --json` (`check.sh`), `pages_updates.rs` `has_warning_text` / `extract_ok_entry_warning` / `TIMEOUT_ACTION_MS`, deployed binary mtime vs `pages_updates.rs` | `T002` |
| WM Plugin & Lua | `writeReloadSnapshot`/`consumeReloadSnapshot` TSV delimiter/newline injection or truncated parse, `O_NOFOLLOW` + `fstat` UID/mode checks, `mkstemp`/`rename` permissions/cleanup, reload marker consumed/deleted if `unload` succeeds & `.bak` fallback reloads, `PLUGIN_EXIT()` listener reset order vs `Titlebar::removeAll()` & `GeomMemory`, `PLUGIN_INIT()` `WM::isManagedWindow` + mid-drag seeding + `XWaylandDrag::installHook()` failure path + `claritywm>>ready` timing, `hyprland.lua` log trim/quoting (`shell_quote` vs `exec_cmd`) + `pcall` + `dock bounceClass`, live deployed `.so` & `hyprctl` state | `T003` |
| Quickshell & Theme | `hyprQueueProc` stderr/nonzero exit handling + queue drain on error, `_clarityWmAvailable` gating across all callers + `clarityProbeTimer` backoff step reset + `LockState.locked` interaction, `_applyClarityWindows` queue-drain deferral vs `_enterFallbackMode` oscillation, `_applyFallbackClients` `active` matching (`focusHistoryID === 0` vs `activeToplevel`), `ShellState.qml` `FileViewError.FileNotFound` enum validity in Quickshell `0.3.2` + `updatesReloadTimer` + `toggleOnly("settings")`, `shell.qml` `on_ClarityWmAvailableChanged` initial load vs rising-edge firing, repo vs deployed QML diff & live Quickshell log | `T004` |

---

## 4. Execution Strategy & Wave Graph

- **Wave 1 (Parallel, Disjoint `READ-ONLY`)**: `T001`, `T002`, `T003`, `T004`
  - All 4 tasks run concurrently (`Depends On: -`, `TypeName: self`, `Workspace: inherit`, `ownedPaths: none`).
  - Each writes its findings exclusively in its `send_message` report back to Tier 1 (and Tier 1 writes `runs/<timestamp>/T00X-report.md` and `VERIFY.md`, leaving workspace clean).
- **Phase 3 (Tier 1 Synthesis & Cross-Check)**:
  - Reconcile Contract 1 (`T001`<->`T002`), Contract 2 (`T001`<->`T003`), and Contract 3 (`T003`<->`T004`).
  - Deduplicate findings across tasks, validate all `NEW-T00X-N` repro proofs read-only, and verify `git status --short` shows only `?? docx/wm-updater-takeover-reaudit/`.
