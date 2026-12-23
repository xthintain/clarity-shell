# Specification: Clarity Shell Logic Audit Remediation

## 1. Goal
Remediate all **3 P0** and **19 P1** confirmed logic defects from [docx/logic-audit/runs/2026-12-23T01-44-00/VERIFY.md](../logic-audit/runs/2026-12-23T01-44-00/VERIFY.md), plus the live Quickshell `IconFallback` binding-loop defect (`T002-06`) and `ListRow` text-elide constraint (`T002-13`), and lock the fixes with automated regression tests in `tests/check.sh`.

## 2. Scope
### In Scope
- **Quickshell Core (`T001`)**:
  - `T002-06`: Defer `IconFallback.scheduleScan(false)` out of `resolve()` via `Qt.callLater` (`IconFallback.qml`).
  - `T001-01`: Remove blind `sleep 1.2; pkill -i -x -- "$1"` from `DockState.quitApp()` (`DockState.qml`).
  - `T001-02`: Parse numeric settings with `ipcRoot._parseFiniteNumber(v)` instead of `Number(v)` in `Ipc.qml` `settings.applyPref()`.
  - `T001-03`: Add `_grabGen`/`_cropGen` + `_cancelled` guards and stop `cropper` inside `ScreenshotState.cancel()` (`ScreenshotState.qml`).
  - `T001-04` (plus `T001-10` 100% cap): Complete `pactl` fallback in `AudioBus.qml` (`setStreamVolume`, `setDefaultSink`, `setDefaultSource`, `setDefaultDevices`) and `Ipc.qml` (`audio.volumeUp`/`audio.volumeDown`, plus `<= 100%` cap in `pactl` volume-up).
  - `T001-05`: Mask JWTs (`eyJ...`), `Bearer ...` tokens, credentialed URLs (`scheme://user:pass@host`), and query secret parameters in `ClipboardState.looksSensitive()` before length/whitespace/URL early returns (`ClipboardState.qml`).
- **Quickshell UI (`T002`)**:
  - `T002-01` (P0): Remove `LockState.unlock()` from `WlSessionLock.onLockedChanged` (`LockScreen.qml`).
  - `T002-02` (P1): Replace broken declarative `text: LockState.password` on `TextInput id: pw` with imperative `Connections { target: LockState; function onPasswordChanged() ... }` sync (`LockScreen.qml`).
  - `T002-03` + `T002-13`: Set `z: -1` on `ListRow`'s full-row `MouseArea` and constrain the text row right edge to `slot.left` so trailing controls receive clicks and long titles elide (`ListRow.qml`).
  - `T002-04`: Guard `Dock.qml` `trayChevronBtn`'s `onTrayOpenChanged` with `ShellState.popoverScreen === dock.screen`, pass `dock.screen` to `ShellState.toggleOnly("tray", dock.screen)`, and pass `hostScreen: dock.screen` to inline `TrayIcon` (`Dock.qml`).
  - `T002-05`: Add `hostScreen` to `TrayIcon`, update `TrayState.popupScreen` in `openMenu()`, and call `DockState.clearPreview()` on menu/click actions (`TrayIcon.qml`).
- **Scripts & Installer (`T003`)**:
  - `T003-01` (P0): Remove untrusted ELF `--appimage-extract` execution fallback in `clarity-desktop-helper` (use `unsquashfs` only) and add `squashfs-tools` to `arch_packages()` and `fedora_packages()` in `install.sh`.
  - `T003-02` (P0): Replace `tar -tvf` regex parsing and raw `tar -xf` in `clarity-desktop-helper` with validated Python `tarfile` inspection & extraction.
  - `T003-07` (P1): Validate `dst_bin` inside `extract_root` before deleting `dst_root` in `archive` mode, and reject ancestor/descendant overlap between `dst_root` and `src_parent` before `rmtree` in `dir` mode (`clarity-desktop-helper`).
  - `T003-06` (P1): Strip/reject `\r`/`\n` in unit header fields and escape `\`, `"`, `%`, `$` per `systemd.syntax(7)` in `ExecStart=` (`clarity-autostart-helper`).
  - `T003-03` (P1): Preserve `run_step` non-zero exit code in `install.sh` `main()`.
  - `T003-04` (P1): Guard `pacman -Si ... | awk ...` with `|| true` in `preflight_platform()` and guard `Hyprland --version` / `qs --version` pipelines under `pipefail` (`install.sh`).
- **Clarity WM Plugin (`T004`)**:
  - `T003-05` (P1): Synchronously drain any remaining `g_pendingWrite` payload in `stopWriterSync()` after joining/checking the worker thread (`plugins/clarity-wm/src/geom_memory.cpp`).
- **Native Rust Apps (`T005`)**:
  - `T004-01` (`clarity-settings/src/prefs.rs`): Distinguish `ErrorKind::NotFound` from IO/JSON parse errors (abort without overwriting `settings.json`) and hold an advisory `flock` on a sibling lockfile (`settings.json.lock`) across read-modify-write.
  - `T004-02` (`clarity-network/src/nmcli.rs`): Split on first unescaped `:` and unescape `\:` / `\\` in `fetch_connection_detail` for `con show` and `dev show`.
  - `T004-03` (`clarity-network/src/window.rs`): Preserve existing `802-11-wireless-security.key-mgmt` from loaded `selected_detail` when saving Wi-Fi, defaulting to `"wpa-psk"` only when absent/empty.
  - `T004-04` (`clarity-files/src/actions.rs`): Reject `.`/`..` and check `fs::symlink_metadata(&dst).is_ok()` before `fs::rename` in `prompt_rename()`.
  - `T004-05` (`clarity-monitor/src/{procs,collector,proc_row,tree,window}.rs`): Propagate `/proc/<pid>/stat` `starttime` on `ProcInfo` and verify live `/proc/<pid>/stat` `starttime` matches before signaling in `send_signal_single` and `send_signal_tree`.
- **Regression Tests (`T006`)**:
  - Add automated tests in `tests/check.sh` covering `install.sh` failure exit code (`T003-03`), `preflight_platform` missing `pacman -Si` entry (`T003-04`), `clarity-desktop-helper` tar escape rejection & `dst_bin` pre-validation without deleting `dst_root` (`T003-02`, `T003-07`), `clarity-autostart-helper` newline/`%`/`$` escaping (`T003-06`), and `ClipboardState.looksSensitive` JWT/Bearer/URL secret detection (`T001-05`).

### Explicit Non-Goals
- Do NOT fix unrelated `P2`/`P3` audit findings outside the enumerated items above.
- Do NOT modify existing files in `/home/xthintain/gitRepo/clarity-shell/docx/` or `/home/xthintain/gitRepo/clarity-shell/docx/logic-audit/`.
- Do NOT run `git commit`, `git push`, alter remotes, or restart live desktop services (handled by Tier 1).

## 3. Acceptance Scenarios & Convergence Gates
1. **Shell syntax gate**: Given modified `install.sh` and `tests/check.sh`, when running syntax check, then zero errors occur.
   - Verified by: `bash -n install.sh hypr/scripts/*.sh scripts/clarity-wm-ensure.sh tests/check.sh` -> expected: exit `0`.
2. **Python AST gate**: Given modified `scripts/clarity-desktop-helper` and `scripts/clarity-autostart-helper`, when parsing all Python scripts with bytecode disabled, then all parse cleanly.
   - Verified by: `PYTHONDONTWRITEBYTECODE=1 python3 -c "import ast, sys; [ast.parse(open(p).read(), p) for p in sys.argv[1:]]" scripts/clarity-app-launch scripts/clarity-autostart-helper scripts/clarity-desktop-helper scripts/clarity-keybinds-helper scripts/pkg` -> expected: exit `0`.
3. **Rust build & unit tests gate**: Given modified `apps/*/src/*.rs`, when running Cargo tests and release build, then all existing and new unit tests pass and release binaries compile cleanly.
   - Verified by: `cargo test --manifest-path /home/xthintain/gitRepo/clarity-shell/apps/Cargo.toml && cargo build --release --manifest-path /home/xthintain/gitRepo/clarity-shell/apps/Cargo.toml` -> expected: exit `0`.
4. **C++ plugin build gate**: Given modified `plugins/clarity-wm/src/geom_memory.cpp`, when building `clarity-wm.so`, then compilation succeeds with zero errors.
   - Verified by: `make -C /home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm` -> expected: exit `0`.
5. **End-to-end test suite gate**: Given all Wave 1 fixes and Wave 2 regression tests in `tests/check.sh`, when running `tests/check.sh`, then all checks pass with zero failures.
   - Verified by: `bash /home/xthintain/gitRepo/clarity-shell/tests/check.sh` -> expected: exit `0` and output ends with `All checks passed.`.
