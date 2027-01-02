# T004: Remediate Round 1 `refresh-cycle.sh` Finding

- **Mode**: `EDIT`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `self`
- **Workspace**: `inherit`
- **Depends On**: `T001`

## Goal
Remediate Round 1 finding `R1-17` in `hypr/scripts/refresh-cycle.sh` so cycling refresh rates preserves display rotation (`transform`) and VRR (`vrr`), and safely quotes/escapes the monitor output name for Lua.

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/plan/PLAN.md`
- Round 1 findings: `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/runs/2027-01-02T06-44-51/review/round-1/FINDINGS.md`
- Relevant files:
  - `/home/xthintain/gitRepo/clarity-shell/hypr/scripts/refresh-cycle.sh` (lines 1-42)
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/prefs.rs` (read-only reference for `monitors.lua` `hl.monitor({...})` format)

## Owned Paths (Strict Scope)
- Allowed to modify:
  - `/home/xthintain/gitRepo/clarity-shell/hypr/scripts/refresh-cycle.sh`
- Forbidden / Non-goals:
  - Do NOT modify any Rust or QML files (owned by `T002`/`T003`).
  - Do NOT run `git commit`, `git push`, or alter remotes.

## Implementation Steps
1. **Read `transform` and `vrr` from `hyprctl monitors -j` (`hypr/scripts/refresh-cycle.sh`) — `R1-17`**:
   - Extract `.transform // 0` and `.vrr` (handling boolean or integer JSON values; `true` -> `1`, `false` -> `0` if boolean, or numeric if integer) from the focused monitor JSON.
   - If `${XDG_CONFIG_HOME:-$HOME/.config}/hypr/monitors.lua` exists and contains an `hl.monitor` block for the focused monitor with a numeric `vrr=<n>` setting, prefer that numeric VRR mode (so VRR `2` fullscreen-only / `3` fullscreen-video is not downgraded to `1`).
2. **Safely Escape `mon` & Include `transform` / `vrr` in `hl.monitor` (`hypr/scripts/refresh-cycle.sh`)**:
   - Quote/escape `mon` safely as a Lua string literal (e.g. via `jq -Rr @json` or equivalent safe escaping).
   - Include `transform=$transform` (validated integer) and `vrr=$vrr` (when determined) in the `hyprctl eval "hl.monitor({...})"` call so pressing `Fn+R` preserves both rotation and VRR.

## Verification Gate
- `sh -n /home/xthintain/gitRepo/clarity-shell/hypr/scripts/refresh-cycle.sh` -> exit `0`
- `shellcheck /home/xthintain/gitRepo/clarity-shell/hypr/scripts/refresh-cycle.sh` -> exit `0` (if `shellcheck` is installed; report if absent)

## Blocker Policy
If blocked by missing dependencies, permissions, ambiguity, or failures outside owned paths, stop and return `STATUS: BLOCKED` with exact error output.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: list of absolute paths (or `none`)
- `SUMMARY`: 1–3 bullets with `file:line` references
- `VERIFICATION`: command(s), exit code, pass/fail summary
- `RISKS_OR_NOTES`: out-of-scope observations (untouched)
