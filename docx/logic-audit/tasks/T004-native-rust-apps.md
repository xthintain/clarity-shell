# T004: Audit Native Rust / GTK4 Applications Logic

- **Mode**: `READ-ONLY`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `research`
- **Workspace**: `inherit`
- **Depends On**: `-`

## Goal
Perform a deep read-only logic audit of all Rust crates under `apps/` at HEAD `d005731` to identify panic vectors (`unwrap`/`expect`/UTF-8 & slice indexing), GTK main-thread vs worker-thread races, `hyprctl eval` escaping/injection issues, `settings.json` read/write races, D-Bus/subprocess error handling gaps, file-operation edge cases, and memory/timer leaks.

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/logic-audit/plan/PLAN.md`
- Relevant files (46 files, 29,481 lines total):
  - Workspace manifest: `/home/xthintain/gitRepo/clarity-shell/apps/Cargo.toml` (lines 1-24)
  - `clarity-common` (6 files, 2,161 lines):
    - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-common/src/` (`lib.rs`, `env.rs`, `fmt.rs`, `proc_util.rs`, `theme.rs`, `ui.rs`)
  - `clarity-settings` (9 files, 8,970 lines):
    - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/` (`main.rs`, `async_util.rs`, `pages_core.rs` — including `hyprctl` calls around lines 189-205, 702-715, 812-880, `pages_managers.rs`, `prefs.rs`, `shortcuts.rs`, `sound.rs`, `widgets.rs`, `window.rs`)
  - `clarity-files` (9 files, 6,238 lines):
    - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-files/src/` (`main.rs`, `actions.rs`, `css.rs`, `model.rs`, `ops.rs`, `sidebar.rs`, `thumbs.rs`, `ui.rs`, `window.rs`)
  - `clarity-monitor` (11 files, 6,836 lines):
    - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-monitor/src/` (`main.rs`, `collector.rs`, `nvml.rs`, `perf.rs`, `proc_row.rs`, `procs.rs`, `services.rs`, `spark.rs`, `theme.rs`, `tree.rs`, `window.rs`)
  - `clarity-network` (4 files, 3,619 lines):
    - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-network/src/` (`main.rs`, `new_dialog.rs`, `nmcli.rs`, `window.rs`)
  - `clarity-term` (4 files, 2,294 lines):
    - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-term/src/` (`main.rs`, `kitty_conf.rs`, `ssh_detect.rs`, `vte_spawn.rs`)

## Owned Paths (Strict Scope)
- Allowed to modify (READ-ONLY task — empty):
  - `none`
- Audited Paths (primary finding ownership):
  - `/home/xthintain/gitRepo/clarity-shell/apps/Cargo.toml`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-common/src/*.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-files/src/*.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-monitor/src/*.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-network/src/*.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/*.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-term/src/*.rs`
- Forbidden / Non-goals:
  - Do NOT audit `quickshell/`, `hypr/`, `plugins/`, `scripts/`, or `install.sh` as primary targets.
  - Do NOT create, edit, or delete any file in the repository (do NOT run `cargo build` or mutating `cargo` commands that alter `apps/Cargo.lock` or build artifacts).
  - Do NOT run `git commit`, `git push`, or restart live services.

## Implementation / Research Steps
1. **Common Utilities (`clarity-common`)**:
   - Audit `proc_util.rs`, `env.rs`, `fmt.rs`, `theme.rs`, `ui.rs`: timeout/kill/waitpid leaks on child processes, `std::fs` error handling, string slicing/UTF-8 safety, `RefCell` borrow panics, and shared widget/CSS helpers.
2. **Panic & Concurrency Sweep Across All 5 Apps**:
   - Search and inspect all `.unwrap()`, `.expect(`, direct slice indexing (`[..]`, `[0]`), byte-offset slicing on non-ASCII strings (file names, Wi-Fi SSIDs, process cmdlines, window titles, terminal text), `RefCell::borrow_mut()` across GTK signal callbacks, and `glib::MainContext` / `mpsc` / `Arc<Mutex<...>>` thread-safety bugs.
3. **`clarity-settings` Deep Audit**:
   - Inspect `pages_core.rs` (`hyprctl eval` escaping/quoting, `hyprctl hyprpaper` / `monitors` JSON parsing, `settings.json` concurrent read-modify-write races).
   - Inspect `prefs.rs`, `pages_managers.rs`, `shortcuts.rs`, `sound.rs`, `async_util.rs`, `window.rs`: stale async callbacks updating destroyed/switched UI pages, `pactl`/D-Bus/helper command failures, shortcut serialization/conflict logic.
4. **`clarity-files` Deep Audit**:
   - Inspect `ops.rs`, `actions.rs`, `model.rs`, `thumbs.rs`, `sidebar.rs`, `window.rs`: copy/move/trash/delete onto self or descendant directories, symlink handling, partial failure cleanup, thumbnail worker cancellation/races, `gio`/UI stale model updates.
5. **`clarity-monitor` Deep Audit**:
   - Inspect `collector.rs`, `procs.rs`, `tree.rs`, `nvml.rs`, `perf.rs`, `services.rs`, `spark.rs`, `window.rs`: unbounded history/VecDeque/HashMap growth (memory leaks), `glib::timeout_add*` timer leaks on close/tab switch, PID reuse races, `nvml`/lib loading & FFI safety (`unsafe`), division-by-zero in CPU/GPU/network deltas.
6. **`clarity-network` & `clarity-term` Deep Audit**:
   - Inspect `clarity-network` (`nmcli.rs`, `new_dialog.rs`, `window.rs`): `nmcli -t` colon/escape parsing when SSIDs contain `:` or `\`, password handling, concurrent scan/connect races, D-Bus/NM absence handling.
   - Inspect `clarity-term` (`main.rs`, `kitty_conf.rs`, `ssh_detect.rs`, `vte_spawn.rs`): PTY/VTE spawn error paths, `ssh_detect` `/proc` parsing edge cases, `kitty_conf` parsing/reloading, tab close cleanup.
7. Verify every reported finding's exact line numbers and ensure `git status --short` stays clean.

## Verification Gate
- `git status --short` -> expected: exit `0`, zero modified/untracked files outside `docx/logic-audit/`.
- Re-verify every reported finding's `abs_path:line` and quoted symbol via `sed -n '<start>,<end>p' <abs_path>` (or `rg -n` on `apps/`) -> expected: exit `0`, 100% of cited paths, symbols, and line numbers match HEAD `d005731`.
- Read-only panic/unsafe inventory sanity check: `rg -n "unsafe |unwrap\(|expect\(|borrow_mut\(" /home/xthintain/gitRepo/clarity-shell/apps/*/src/*.rs | wc -l` -> use to cross-check coverage (do NOT report raw counts as bugs without proving triggerability).

## Blocker Policy
If blocked by unreadable files, permissions, or missing tools needed for read-only inspection, stop and return `STATUS: BLOCKED` with exact error output.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: `none`
- `FINDINGS`: Structured list/table with `ID` (`T004-01`, ...), `Severity` (`P0`/`P1`/`P2`/`P3`), `Location` (`<abs_path>:<line>`), `Mechanism / Trigger`, `Impact`, and `Recommended Fix`
- `SUMMARY`: 1–3 bullets with severity breakdown and top `file:line` references
- `VERIFICATION`: command(s), exit code, pass/fail summary
- `RISKS_OR_NOTES`: out-of-scope observations (e.g., cross-boundary contracts with `hyprland.lua` or `scripts/`)
