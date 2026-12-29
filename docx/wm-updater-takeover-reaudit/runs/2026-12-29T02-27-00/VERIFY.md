# Post-Execution Verification (Re-Audit of `402faf2`)

- **Run ID**: `2026-12-29T02-27-00`
- **Target Commit**: `402faf2` (`fix(wm,updater,shell): remediate all 11 P1 and key P2/P3 takeover & hot-reload audit findings`)
- **Overall Verdict**: `PASSED_WITH_MINOR_FOLLOWUPS` (**0 `P0`**, **1 `P1`** edge-case regression, **7 `P2`**, **14 `P3`**; **zero repo-vs-deployed drift**; live runtime healthy)

## Per-Task Re-Audit Summary

| Task | Executor (`Helium High`) | Scope (`ownedPaths: none`) | Prior Items (`37` tracked incl. `shell.qml` + Round 1) | New Findings |
| :--- | :--- | :--- | :--- | :--- |
| T001 | `DONE` | PASS (no edits) | `8 FIXED` / `3 PARTIAL` / `0 REGRESSED` | `1 P1`, `3 P2`, `4 P3` |
| T002 | `DONE` | PASS (no edits) | `7 FIXED` / `2 PARTIAL` / `0 REGRESSED` | `2 P2`, `3 P3` |
| T003 | `DONE` | PASS (no edits) | `8 FIXED` / `1 PARTIAL` / `0 REGRESSED` | `1 P2`, `4 P3` |
| T004 | `DONE` | PASS (no edits) | `6 FIXED` / `3 PARTIAL` / `0 REGRESSED` | `1 P2`, `3 P3` |
| **Total** | **4/4 `DONE`** | **PASS** | **29 `FIXED` / 9 `PARTIAL` / 0 `REGRESSED`** *(note: `T002-08` split across T001+T002)* | **0 `P0` / 1 `P1` / 7 `P2` / 14 `P3`** |

## Independent Tier 1 Verification Output

- `git status --short`: `?? docx/wm-updater-takeover-reaudit/` (zero edits outside re-audit docs).
- Confirmed exact source lines for top new findings:
  - `NEW-T001-1` (`P1`): `scripts/clarity-wm-ensure.sh:174` (`[[ -n "$json" ]] && extract_json_id "$json"` exits `1` under `set -euo pipefail` when `json` is empty).
  - `NEW-T002-01` (`P2`): `scripts/clarity-updater:1764-1765` (returns benign `last_status` even when `returncode != 0`).
  - `NEW-T004-1` (`P2`): `quickshell/DockState.qml:172-173` (wipes all `_pendingMinimizeUntil` and restarts `minRefreshTimer` even while `_hyprQueue.length > 0`).
- **Live Repo-vs-Deployed Sync**:
  - `scripts/clarity-wm-ensure.sh`, `scripts/clarity-updater`, `system/clarity-wm-rebuild.{path,service}`, `system/clarity-update-check.{service,timer}`, `hypr/hyprland.lua`, `quickshell/{DockState,ShellState,Ipc,shell}.qml`: **all 100% identical** (`diff -u` exit `0`).
  - `~/.local/bin/clarity-settings` newer than `apps/clarity-settings/src/pages_updates.rs`.
  - `~/.local/lib/clarity-wm.so` matches `~/.local/state/clarity/clarity-wm.loaded.sha256` (`a36d0009...`), `clarity-wm 0.4.0-alpha` live with `theme: "warm"`, zero `configerrors`, zero QML/`FileViewError` warnings, zero stale `.so` mappings in `quickshell`/`Hyprland`.

## Recommended Targeted Follow-Up Queue (Next Pass If Desired)

### P1 (1 item — 1-line fix)
1. **`NEW-T001-1`** (`scripts/clarity-wm-ensure.sh:174`): Replace `[[ -n "$json" ]] && extract_json_id "$json"` with `if [[ -n "$json" ]]; then extract_json_id "$json"; fi`.

### P2 (7 small surgical fixes)
2. **`NEW-T001-2`** (`scripts/clarity-wm-ensure.sh:110`): Drop bare `packagekitd` from `pgrep -x` so idle daemon (305s) never stalls `wait_for_pkg_manager()` for 180s.
3. **`NEW-T001-3`** (`scripts/clarity-wm-ensure.sh:310-318,476-478`): Never write `clarity-wm.loaded.sha256` on shortcut when `REBUILT=true` without reload.
4. **`NEW-T001-4`** (`system/clarity-wm-rebuild.hook:11`): Clear `XDG_RUNTIME_DIR=` when `/run/user/$uid` is absent and derive `home` from `$d`.
5. **`NEW-T002-01`** (`scripts/clarity-updater:1755-1770`): Validate status tokens against `_CLARITY_WM_STATUS_VALUES` and reject benign tokens when `returncode != 0`.
6. **`NEW-T002-03`** (`scripts/clarity-updater:1842-1848` + `clarity-wm-ensure.sh`): Pass `--no-notify` from updater takeover to eliminate duplicate alerts.
7. **`NEW-T003-1`** (`plugins/clarity-wm/src/ipc.cpp:285-318` + `hypr/hyprland.lua:562-568`): Return boolean from Lua `hl.plugin.clarity.*` callbacks so `SUPER+M` only bounces on actual minimize.
8. **`NEW-T004-1`** (`quickshell/DockState.qml:172-173`): Avoid wiping unrelated `_pendingMinimizeUntil` and restarting `minRefreshTimer` while `_hyprQueue.length > 0`.

### P3 (14 hygiene items)
- Tracked individually in `T001-report.md`..`T004-report.md` (`NEW-T001-5..8`, `NEW-T002-02,04,05`, `NEW-T003-2..5`, `NEW-T004-2..4`).
