# Technical Plan: Clarity Shell Logic Audit Remediation

## 1. Affected Files & Boundaries
- **Wave 1 (`T001` — Quickshell Core Singletons)**:
  - `quickshell/IconFallback.qml`: Queue `scheduleScan(false)` via `Qt.callLater` from `resolve()` (`T002-06`).
  - `quickshell/DockState.qml`: Remove `sleep 1.2; pkill` from `quitApp()` (`T001-01`).
  - `quickshell/Ipc.qml`: Use `_parseFiniteNumber(v)` in `settings.applyPref()` (`T001-02`); share `wpctl`/`pactl` helper with `<= 100%` `pactl` cap across `osd.*` and `audio.volumeUp`/`audio.volumeDown` (`T001-04`, `T001-10`).
  - `quickshell/ScreenshotState.qml`: Add `_grabGen`/`_cropGen` generation tokens + `_cancelled` guard and stop `cropper` in `cancel()` (`T001-03`).
  - `quickshell/AudioBus.qml`: Import `Quickshell.Services.Pipewire` (avoiding circular `AudioState` dependency) to implement `pactl` fallbacks for `setDefaultSink`, `setDefaultSource`, `setDefaultDevices`, and `setStreamVolume` (`T001-04`).
  - `quickshell/ClipboardState.qml`: Detect JWTs, `Bearer` tokens, credentialed URLs, and secret URL query params before length/whitespace/URL early returns (`T001-05`).
- **Wave 1 (`T002` — Quickshell UI Panels & Components)**:
  - `quickshell/panels/LockScreen.qml`: Remove `LockState.unlock()` from `onLockedChanged` (`T002-01`); sync `pw.text` via `Connections` on `LockState.onPasswordChanged` instead of declarative `text:` binding (`T002-02`).
  - `quickshell/components/ListRow.qml`: Put `z: -1` on row `MouseArea` and constrain text layout width to `slot.left` (`T002-03`, `T002-13`).
  - `quickshell/panels/Dock.qml`: Scope `trayChevronBtn` `onTrayOpenChanged` to `ShellState.popoverScreen === dock.screen`, pass `dock.screen` on click, and pass `hostScreen: dock.screen` into `TrayIcon` (`T002-04`).
  - `quickshell/components/TrayIcon.qml`: Add `hostScreen`, update `TrayState.popupScreen` in `openMenu()`, and call `DockState.clearPreview()` on click/menu open (`T002-05`).
- **Wave 1 (`T003` — Python Helpers & Installer)**:
  - `scripts/clarity-desktop-helper`: Remove `--appimage-extract` execution (`T003-01`); switch `list_tar_members`, `extract_archive_subset`, and `extract_archive_full` to validated Python `tarfile` (`T003-02`); pre-validate `dst_bin` before `rmtree(dst_root)` in `archive` mode and reject ancestor/descendant overlap in `dir` mode (`T003-07`).
  - `scripts/clarity-autostart-helper`: Validate/strip `\r`/`\n` in unit header fields and escape `\`, `"`, `%` -> `%%`, `$` -> `$$` in `ExecStart=` (`T003-06`).
  - `install.sh`: Add `squashfs-tools` to `arch_packages()` and `fedora_packages()` (`T003-01`); preserve `run_step` exit status in `main()` (`T003-03`); add `|| true` to `pacman -Si ... | awk ...` and version check pipelines (`T003-04`).
- **Wave 1 (`T004` — Hyprland C++ Plugin)**:
  - `plugins/clarity-wm/src/geom_memory.cpp`: Drain remaining `g_pendingWrite` synchronously in `stopWriterSync()` after worker thread join (`T003-05`).
- **Wave 1 (`T005` — Native Rust GTK4 Apps)**:
  - `apps/clarity-settings/src/prefs.rs`: Distinguish `NotFound` from read/parse errors and hold advisory `flock` across read-modify-write (`T004-01`).
  - `apps/clarity-network/src/nmcli.rs`: Unescape `nmcli -t` key/value pairs in `fetch_connection_detail` (`T004-02`).
  - `apps/clarity-network/src/window.rs`: Preserve `selected_detail`'s `802-11-wireless-security.key-mgmt` when saving Wi-Fi (`T004-03`).
  - `apps/clarity-files/src/actions.rs`: Reject `.`/`..` and existing destination via `fs::symlink_metadata(&dst).is_ok()` in `prompt_rename()` (`T004-04`).
  - `apps/clarity-monitor/src/{collector,proc_row,tree,procs,window}.rs`: Carry `starttime: Vec<u8>` in `ProcInfo`, track selection safely, and validate live `/proc/<pid>/stat` `starttime` immediately before `libc::kill` / `pkexec kill` in `send_signal_single` and `send_signal_tree` (`T004-05`).
- **Wave 2 (`T006` — Regression Suite)**:
  - `tests/check.sh`: Add regression tests for `T003-03`, `T003-04`, `T003-02`, `T003-07`, `T003-06`, and `T001-05`.

## 2. Design Details & Contracts
1. **Pure QML Bindings (`IconFallback.qml`)**: `resolve()` may be invoked inside active property bindings (`Dock.qml:161`, `DockPreview.qml:316,540`). It must never mutate `scanTimer.running` or `_forceNextScan` synchronously; deferring `scheduleScan(false)` with `Qt.callLater` guarded by `_scanQueued` preserves reactive updates while eliminating binding loops.
2. **Async Process Generation Tokens (`ScreenshotState.qml`)**: `_grabGen` increments on `start()` and `cancel()`; `_cropGen` increments on `confirm()` and `cancel()`. Stale `onExited` callbacks whose `gen !== currentGen` must only remove their own temporary `targetDir` (if any) and return without altering `root.active`, `root.busy`, `root.errorText`, or emitting critical notifications.
3. **WirePlumber/PulseAudio Parity (`AudioBus.qml`, `Ipc.qml`)**:
   - `AudioBus.qml` must NOT import `AudioState` (which calls `AudioBus.setDefaultDevices` at `AudioState.qml:215`). Instead, `AudioBus.qml` imports `Quickshell.Services.Pipewire` to resolve numeric node `id` -> `n.name` / `object.serial` when `!root.hasWpctl`.
   - `Ipc.qml` shares one shell-command builder for `volumeUp` / `volumeDown` across `osd` and `audio` targets, clamping `pactl` target volume to `<= 100%`.
4. **Lock Screen Integrity (`LockScreen.qml`)**:
   - `WlSessionLock.onLockedChanged` only mirrors `LockState.secure = lockRoot.secure` and logs a warning if `!lockRoot.locked && LockState.locked`; `LockState.unlock()` is strictly gated by PAM success (or explicit test-unlock IPC).
   - `TextInput id: pw` avoids declarative `text: LockState.password` so user edits never sever programmatic clears (`LockState.password = ""`).
5. **Safe Tar Inspection & Extraction (`clarity-desktop-helper`)**:
   - No subprocess `tar -tvf` regex parsing or raw `tar -xf` extraction. All tar inspection (`list_tar_members`), subset extraction (`extract_archive_subset`), and full extraction (`extract_archive_full`) go through Python `tarfile` with explicit `TarInfo` validation: reject empty/absolute/`..` paths, reject device/FIFO special files, reject hardlinks or escaping symlinks (including chained symlink resolution inside `staging_dir`), and use `filter="data"` on Python 3.12+.
6. **Systemd Unit Safety (`clarity-autostart-helper`)**:
   - Reject or strip `\r`/`\n` in `name`, `icon`, `comment`, and `exec` tokens; escape `\`, `"`, `%` -> `%%`, `$` -> `$$` inside `ExecStart=` tokens per `systemd.syntax(7)`.
7. **Atomic Preferences & Cross-Process Locking (`prefs.rs`)**:
   - `read_settings_result(path)` distinguishes `io::ErrorKind::NotFound` -> `Ok(json!({}))` from IO errors or malformed JSON / non-object JSON -> `Err(...)`. On `Err`, `write_setting_disk_at` aborts without overwriting `settings.json`.
   - Advisory `libc::flock` (`LOCK_EX`) on sibling `<settings>.lock` protects the entire read-modify-write + `write_text_atomic` sequence against concurrent `Quickshell` / `clarity-settings` writes.
8. **PID Reuse Protection (`clarity-monitor`)**:
   - `ProcInfo` stores `starttime: Vec<u8>` directly from `ParsedProcStat`. Before any `libc::kill(pid, sig)` or `pkexec kill` in `send_signal_single` / `send_signal_tree`, re-read `/proc/<pid>/stat` via `parse_proc_stat` and verify `parsed.starttime == expected_starttime`.

## 3. Risks & Mitigations
| Risk | Impact | Mitigation | Enforced In |
| :--- | :--- | :--- | :--- |
| R-01: Circular QML singleton dependency (`AudioBus` <-> `AudioState`) | Runtime warning or undefined singleton during startup | Import `Quickshell.Services.Pipewire` directly in `AudioBus.qml` instead of `AudioState` | `T001` |
| R-02: `tarfile` refactor breaks existing `.tar.gz` Electron test (`6l`) | Regression in `inspect` / `install` for valid archives | Preserve exact `list_tar_members` dict schema and run `tests/check.sh` | `T003`, `T006` |
| R-03: Adding `starttime` to `ProcInfo` breaks test struct literals | `cargo test` compile error in `proc_row.rs` / `tree.rs` | Include `proc_row.rs` and `tree.rs` in `T005` `ownedPaths` and update struct literals | `T005` |
| R-04: `ListRow.qml` `RowLayout` sizing breaks callers without width | Collapsed text or zero-width rows | Anchor `RowLayout` left/right edges explicitly (`anchors.left: parent.left; anchors.right: slot.left`) | `T002` |
| R-05: Unescaped `$` or `%` in `clarity-autostart-helper` breaks `ExecStart=` | Systemd unit launch failure | Escape `%` -> `%%` and `$` -> `$$` and validate with unit tests in `tests/check.sh` | `T003`, `T006` |

## 4. Execution Strategy & Wave Graph
- **Wave 1 (5 parallel `EDIT` subagents, `Depends On: -`, `Workspace: inherit`, `Model: Gemini Helium (High)`)**:
  - `T001`: `quickshell/*.qml` (6 core singleton files)
  - `T002`: `quickshell/panels/*`, `quickshell/components/*` (4 UI files)
  - `T003`: `scripts/clarity-desktop-helper`, `scripts/clarity-autostart-helper`, `install.sh`
  - `T004`: `plugins/clarity-wm/src/geom_memory.cpp`
  - `T005`: `apps/*/src/*.rs` (9 Rust source files across 4 apps)
- **Wave 2 (1 `EDIT` subagent, `Depends On: T001, T002, T003, T004, T005`, `Workspace: inherit`, `Model: Gemini Helium (High)`)**:
  - `T006`: `tests/check.sh` (automated regression tests + full suite run)
