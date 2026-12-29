# Specification: Clarity WM & Updater Takeover Re-Audit (`402faf2`)

## 1. Goal
Execute a rigorous, strictly `READ-ONLY` re-audit verifying commit `402faf2` (`fix(wm,updater,shell): remediate all 11 P1 and key P2/P3 takeover & hot-reload audit findings`) against the baseline audit ([original VERIFY.md](../../wm-updater-takeover-audit/runs/2026-12-29T00-14-35/VERIFY.md)) and remediation plan ([fix PLAN.md](../../wm-updater-takeover-fixes/plan/PLAN.md)), uncovering any incomplete/bypassed fixes, newly introduced regressions or edge-case bugs, cross-task contract drift, and repo-vs-deployed runtime drift.

## 2. Scope
### In Scope
- Verify every prior finding ID across the 4 disjoint domains:
  - **`T001`**: `T001-01` through `T001-10` plus the `T002-08` `install.sh` ordering fix (`scripts/clarity-wm-ensure.sh`, `system/clarity-wm-rebuild.{path,service,hook}`, `install.sh`).
  - **`T002`**: `T002-01` through `T002-08` plus the Round 1 `--quiet` JSON compatibility fix (`scripts/clarity-updater`, `system/clarity-update-check.{service,timer}`, `apps/clarity-settings/src/pages_updates.rs`).
  - **`T003`**: `T003-F01` through `T003-F09` (`plugins/clarity-wm/src/{main,wm_core,titlebar,ipc}.cpp`, `plugins/clarity-wm/src/state.hpp`, `hypr/hyprland.lua`).
  - **`T004`**: `T004-F1` through `T004-F8` plus `quickshell/shell.qml` rising-edge `syncBarTheme()` (`quickshell/{DockState,ShellState,Ipc,shell}.qml`).
- Classify each prior finding ID strictly as `FIXED` | `PARTIAL` | `REGRESSED` | `OPEN` with exact `file:line` and empirical proof.
- Hunt for and report **New Findings** (`NEW-T00X-N`) introduced or exposed by `402faf2`, classified with severity (`P0`–`P3`), exact `file:line`, concrete trigger scenario, empirical proof, and minimal fix direction.
- Verify the 3 cross-task contracts (`CLARITY_WM_STATUS=`, `clarity-wm-reload.{pending,state.tsv}`, `claritywm>>ready`) on both producer and consumer sides.
- Verify repo-vs-deployed runtime parity (`diff -u`, binary mtime vs source mtime, `systemctl --user show`, read-only `hyprctl`, `/proc/<pid>/maps`, and Quickshell log inspection).

### Explicit Non-Goals
- Strictly `READ-ONLY`: zero modifications to production source code, tests, configs, existing `docx/` directories (`wm-updater-takeover-audit`, `wm-updater-takeover-fixes`), or live user/system state.
- Do NOT execute state-mutating or disruptive commands: no `systemctl start/restart/enable`, no `hyprctl plugin unload/load`, no `clarity-wm-ensure.sh` direct invocation, no `clarity-updater upgrade`, no `pkexec`, no `git commit`, and no `git push`.
- Do NOT edit files outside `/home/xthintain/gitRepo/clarity-shell/docx/wm-updater-takeover-reaudit/` (and Tier 3 audit executors have `ownedPaths: none`).

## 3. Acceptance Scenarios & Convergence Gates
1. **Strict Read-Only Workspace Hygiene**: After all 4 Wave 1 executors complete, no tracked or untracked files outside `docx/wm-updater-takeover-reaudit/` are modified or created.
   - Verified by: `git status --short` -> expected: only `?? docx/wm-updater-takeover-reaudit/`.
2. **100% Prior Finding & New-Regression Coverage**: Every prior finding ID (`T001-01`..`T001-10`, `T002-01`..`T002-08`, `T003-F01`..`T003-F09`, `T004-F1`..`T004-F8`, plus `T002-08` `install.sh`, Round 1 `--quiet` JSON fix, and `shell.qml` `syncBarTheme()`) has an explicit status (`FIXED` | `PARTIAL` | `REGRESSED` | `OPEN`) backed by post-`402faf2` code/runtime evidence, and any newly introduced edge-case bugs are logged as `NEW-T00X-N`.
   - Verified by: Tier 1 cross-check of `T001`–`T004` reports against `git show 402faf2` and the 3 contracts.
3. **Syntax & Read-Only Runtime Checks Pass**: All read-only static checks (`bash -n`, `python3 -m py_compile`, `luac -p`) and read-only live inspections (`diff -u` repo vs deployed, `systemctl --user show`, `hyprctl` read-only queries, `/proc/<pid>/maps`, Quickshell log check) complete with exit codes and verbatim evidence recorded.
   - Verified by: `bash -n scripts/clarity-wm-ensure.sh install.sh && python3 -m py_compile scripts/clarity-updater && luac -p hypr/hyprland.lua` -> expected: exit `0`.
