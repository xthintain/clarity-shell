# Technical Plan: Clarity Shell Read-Only Logic Audit

## 1. Affected Files & Boundaries

All 4 audit tasks are **READ-ONLY** (`Owned Paths` for modification: `none`). Each task inspects a strictly disjoint subtree of `/home/xthintain/gitRepo/clarity-shell`:

| Task | Audited Paths (Disjoint Read Scope) | File Count | Approx Lines |
| :--- | :--- | ---: | ---: |
| `T001` | `/home/xthintain/gitRepo/clarity-shell/quickshell/*.qml`, `/home/xthintain/gitRepo/clarity-shell/quickshell/qmldir` | 31 | 12,175 |
| `T002` | `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/*.qml`, `/home/xthintain/gitRepo/clarity-shell/quickshell/components/*.qml`, `/home/xthintain/gitRepo/clarity-shell/quickshell/components/qmldir` | 32 | 8,406 |
| `T003` | `/home/xthintain/gitRepo/clarity-shell/hypr/*`, `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/*`, `/home/xthintain/gitRepo/clarity-shell/scripts/*`, `/home/xthintain/gitRepo/clarity-shell/install.sh`, `/home/xthintain/gitRepo/clarity-shell/keyd/*`, `/home/xthintain/gitRepo/clarity-shell/system/*`, `/home/xthintain/gitRepo/clarity-shell/tests/check.sh` | 33 | 13,294 |
| `T004` | `/home/xthintain/gitRepo/clarity-shell/apps/Cargo.toml`, `/home/xthintain/gitRepo/clarity-shell/apps/clarity-{common,files,monitor,network,settings,term}/src/*.rs` | 46 | 29,481 |

## 2. Design Details & Contracts

### 2.1 Severity Rubric
- **P0 (Critical)**: Crash, lockscreen bypass/deadlock, data loss, command injection, memory corruption/UB, or unrecoverable session wedge.
- **P1 (High)**: Functional breakage under common real-world conditions (multi-monitor hotplug, missing optional daemon, rapid re-entry, non-ASCII/UTF-8 panic, partial installer failure, stuck grab/focus/overlay).
- **P2 (Medium)**: Observable logic glitch, binding loop, race leaving stale UI/state, wrong fallback order, non-idempotent config write, or resource/timer leak.
- **P3 (Low)**: Edge-case mismatch, subtle off-by-one/clamping defect, or misleading diagnostic/status under rare conditions.

### 2.2 False-Positive Discipline
Every task executor MUST enforce these verification rules before reporting any finding:
1. **Direct observation only**: Read the actual target lines and surrounding guards before claiming a bug. Never infer behavior from function names or `rg` matches alone.
2. **Prove the trigger path**: Trace concrete inputs/events from entry point to faulty state/output, confirming no upstream sanitizer, lock, `running` check, or fallback prevents it.
3. **Verify exact line numbers**: Re-confirm every reported `abs_path:line` against the file at HEAD `d005731` during the Verification Gate.
4. **No scope bleed**: If investigating a caller/callee in another task's directory reveals a cross-boundary contract mismatch, report the defect in the owned file's side or record the external suspicion in `RISKS_OR_NOTES` rather than claiming ownership of the other domain's file.

### 2.3 Required Structured Return Contract
Every Tier 3 subagent must return:
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: `none`
- `FINDINGS`: Structured table or bulleted entries containing for every issue:
  - `ID` (e.g. `T001-01`)
  - `Severity` (`P0` | `P1` | `P2` | `P3`)
  - `Location` (`<abs_path>:<line>`)
  - `Mechanism / Trigger` (exact symbol/line sequence + concrete trigger)
  - `Impact`
  - `Recommended Fix`
- `SUMMARY`: 1–3 bullets summarizing severity counts and highest-risk patterns with `file:line` references
- `VERIFICATION`: exact read-only commands executed, exit codes, pass/fail summary
- `RISKS_OR_NOTES`: cross-domain contract observations or areas needing runtime-only reproduction

## 3. Risks & Mitigations

| Risk | Impact | Mitigation | Enforced In |
| :--- | :--- | :--- | :--- |
| R-01: Read-only audit accidentally dirties workspace (`__pycache__`, `Cargo.lock`, `target/`) | Violates strict read-only constraint and pollutes `git status` | Ban write commands; run Python checks with `PYTHONDONTWRITEBYTECODE=1` and check `git status --short` in every Verification Gate | `T001`–`T004` |
| R-02: Large files (`DockState.qml`, `Ipc.qml`, `install.sh`, `pages_managers.rs`, `window.rs`) cause context truncation or shallow skimming | Missed bugs in middle/tail sections | Explicitly mandate reading targeted logical sections in `150`–`250` line chunks after `rg` symbol mapping | `T001`–`T004` |
| R-03: False positives on recent compat patches (`abf24a3`..`d005731`) | Noisy audit report with non-bugs | Require quoting the exact guard/branch at HEAD `d005731` and proving why the guard fails | `T001`–`T004` |
| R-04: Cross-domain overlap between `quickshell/` singletons and `quickshell/panels/` | Duplicate findings across `T001` and `T002` | `T001` owns root `quickshell/*.qml` logic/contracts; `T002` owns `panels/` & `components/` UI/bindings/grabs; cross-boundary notes go in `RISKS_OR_NOTES` | `T001`, `T002` |

## 4. Execution Strategy & Wave Graph

- **Wave 1 (Parallel, 4 disjoint `research` subagents)**:
  - `T001`: Quickshell core state & IPC (`quickshell/*.qml`, `quickshell/qmldir`)
  - `T002`: Quickshell UI panels & components (`quickshell/panels/*.qml`, `quickshell/components/*`)
  - `T003`: Hyprland Lua, C++ WM plugin, scripts, installer & system config (`hypr/`, `plugins/clarity-wm/src/`, `scripts/`, `install.sh`, `keyd/`, `system/`, `tests/check.sh`)
  - `T004`: Native Rust/GTK4 apps (`apps/`)
- **Post-Wave 1 (Tier 1 Convergence)**:
  - Tier 1 verifies `git status --short` clean, cross-checks `T001`–`T004` findings (especially cross-domain boundaries such as `Ipc.qml` ↔ `panels/`, `hyprland.lua` ↔ `clarity-wm` ↔ `clarity-settings`, `install.sh` ↔ `LockState.qml`), and archives `runs/<timestamp>/VERIFY.md`.
