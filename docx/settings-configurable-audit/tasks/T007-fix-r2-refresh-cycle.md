# T007: Remediate Round 2 `refresh-cycle.sh` Finding

- **Mode**: `EDIT`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `self`
- **Workspace**: `inherit`
- **Depends On**: `T004`

## Goal
Remediate Round 2 finding `R2-06` in `hypr/scripts/refresh-cycle.sh` by replacing the line-oriented comment stripper and naive scanner with a proper single-pass Lua lexical scanner that skips long-bracket comments, single-line comments, and all string literals.

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/plan/PLAN.md`
- Round 2 findings: `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/runs/2027-01-02T06-44-51/review/round-2/FINDINGS.md`
- Relevant files:
  - `/home/xthintain/gitRepo/clarity-shell/hypr/scripts/refresh-cycle.sh` (lines 45-150)

## Owned Paths (Strict Scope)
- Allowed to modify:
  - `/home/xthintain/gitRepo/clarity-shell/hypr/scripts/refresh-cycle.sh`
- Forbidden / Non-goals:
  - Do NOT modify any Rust or QML files (owned by `T005`/`T006`).
  - Do NOT run `git commit`, `git push`, or alter remotes.

## Implementation Steps
1. **Rewrite `awk` Lua Scanner (`hypr/scripts/refresh-cycle.sh`) — `R2-06`**:
   - Accumulate the input lines into `raw` and perform a single-pass lexical scan over `raw` in `END` (or state-machine across lines):
     - Skip Lua long-bracket comments `--[=[ ... ]=]` (including `--[[ ... ]]` across multiple lines, matching exact equal-sign counts `=`).
     - Skip single-line `-- ...` comments to the end of the line.
     - Skip double-quoted `"..."` and single-quoted `'...'` strings (respecting backslash escapes) AND Lua long-bracket strings `[=[ ... ]=]` so `hl.monitor(...)` inside any comment or string literal can never be matched.
     - Emit a sanitized code buffer (`clean_code`) where comments and string contents do not trigger `hl.monitor(` (while preserving quoted strings inside extracted `hl.monitor({...})` blocks, OR tracking `hl.monitor(` token positions directly during the lexical scan and extracting each balanced `(...)` table argument!).
     - Note: if tracking token positions directly during the single-pass lexical scan, verify identifier boundary before `hl.monitor` (not preceded by `[A-Za-z0-9_.]`) and balanced parentheses `(...)` respecting comments/strings inside the call. Preserve existing `check_block(block)` logic for matching `output == target` and extracting `vrr`.

## Verification Gate
- `sh -n /home/xthintain/gitRepo/clarity-shell/hypr/scripts/refresh-cycle.sh` -> exit `0`
- `shellcheck /home/xthintain/gitRepo/clarity-shell/hypr/scripts/refresh-cycle.sh` -> exit `0`
- Run empirical `awk`/mock-environment tests verifying:
  1. Multiline `--[[\n hl.monitor({ output = "eDP-1", vrr = 0 })\n]]` after `hl.monitor({ output = "eDP-1", vrr = 2 })` returns `2` (NOT `0`).
  2. Long-bracket `--[=[\n hl.monitor({ output = "eDP-1", vrr = 0 })\n]=]` is skipped.
  3. Quoted strings `"hl.monitor({ output = \"eDP-1\", vrr = 3 })"` and `'hl.monitor({ output = "eDP-1", vrr = 3 })'` (and `[[hl.monitor({ output = "eDP-1", vrr = 3 })]]`) are skipped.
  4. Valid multiline `hl.monitor({\n  output = "eDP-1",\n  vrr = 3,\n})` returns `3`.

## Blocker Policy
If blocked by missing dependencies, permissions, ambiguity, or failures outside owned paths, stop and return `STATUS: BLOCKED` with exact error output.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: list of absolute paths (or `none`)
- `SUMMARY`: 1–3 bullets with `file:line` references
- `VERIFICATION`: command(s), exit code, pass/fail summary
- `RISKS_OR_NOTES`: out-of-scope observations (untouched)
