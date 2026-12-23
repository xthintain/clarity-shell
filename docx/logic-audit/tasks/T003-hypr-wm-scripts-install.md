# T003: Audit Hyprland Lua, C++ WM Plugin, Scripts, Installer & System Config

- **Mode**: `READ-ONLY`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `research`
- **Workspace**: `inherit`
- **Depends On**: `-`

## Goal
Perform a deep read-only logic audit of the Hyprland Lua config, C++ `clarity-wm` plugin, helper scripts, `install.sh`, `keyd`, `system` units/PAM, and `tests/check.sh` at HEAD `d005731` to uncover memory/lifetime/Z-order/snap/minimize bugs, Lua `pcall`/event/dispatcher bugs, shell quoting/injection/idempotency flaws, and deployment/test gate gaps.

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/logic-audit/plan/PLAN.md`
- Relevant files (33 files, 13,294 lines total):
  - Hyprland & scripts (`hypr/` — 4 files, 926 lines):
    - `/home/xthintain/gitRepo/clarity-shell/hypr/hyprland.lua` (lines 1-750: `pcall` resilience, GPU/VM drop-ins, event/dispatcher hooks, keybinds)
    - `/home/xthintain/gitRepo/clarity-shell/hypr/hyprlock.conf` (lines 1-41)
    - `/home/xthintain/gitRepo/clarity-shell/hypr/scripts/refresh-cycle.sh` (lines 1-42)
    - `/home/xthintain/gitRepo/clarity-shell/hypr/scripts/touchpad-toggle.sh` (lines 1-93)
  - C++ WM Plugin (`plugins/clarity-wm/src/` — 14 files, 3,075 lines):
    - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/main.cpp` (lines 1-236)
    - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/wm_core.cpp` (lines 1-611) & `wm_core.hpp` (lines 1-39)
    - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/geom_memory.cpp` (lines 1-852) & `geom_memory.hpp` (lines 1-20)
    - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/snap.cpp` (lines 1-329) & `snap.hpp` (lines 1-21)
    - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/titlebar.cpp` (lines 1-409) & `titlebar.hpp` (lines 1-57)
    - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/ipc.cpp` (lines 1-348) & `ipc.hpp` (lines 1-8)
    - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/xwayland_drag.cpp` (lines 1-130) & `xwayland_drag.hpp` (lines 1-9)
    - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/compat.hpp` (lines 1-412) & `state.hpp` (lines 1-119)
  - Helper scripts (`scripts/` — 6 files, 4,736 lines):
    - `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-app-launch` (lines 1-740)
    - `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-autostart-helper` (lines 1-722)
    - `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper` (lines 1-2045)
    - `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-keybinds-helper` (lines 1-570)
    - `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-wm-ensure.sh` (lines 1-145)
    - `/home/xthintain/gitRepo/clarity-shell/scripts/pkg` (lines 1-514)
  - Installer (`install.sh` — 3,084 lines):
    - `/home/xthintain/gitRepo/clarity-shell/install.sh` (notably `preflight_platform` line 469, `deploy_hypr_hardware_overrides` line 1437, `deploy_pam_lock` line 1958, plus package/portal/keyd/service/build steps)
  - Input & System (`keyd/`, `system/`, `tests/` — 9 files, 1,473 lines):
    - `/home/xthintain/gitRepo/clarity-shell/keyd/default.conf` (lines 1-30) & `app.conf` (lines 1-17)
    - `/home/xthintain/gitRepo/clarity-shell/system/clarity-lock.pam` (lines 1-5), `99-ideapad-keyboard.rules` (lines 1-6), `clarity-session.target` (lines 1-7), `clarity-wm-rebuild.hook` (lines 1-11), `clarity-wm-rebuild.path` (lines 1-9), `clarity-wm-rebuild.service` (lines 1-6)
    - `/home/xthintain/gitRepo/clarity-shell/tests/check.sh` (lines 1-1272)

## Owned Paths (Strict Scope)
- Allowed to modify (READ-ONLY task — empty):
  - `none`
- Audited Paths (primary finding ownership):
  - `/home/xthintain/gitRepo/clarity-shell/hypr/*`
  - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/*`
  - `/home/xthintain/gitRepo/clarity-shell/scripts/*`
  - `/home/xthintain/gitRepo/clarity-shell/install.sh`
  - `/home/xthintain/gitRepo/clarity-shell/keyd/*`
  - `/home/xthintain/gitRepo/clarity-shell/system/*`
  - `/home/xthintain/gitRepo/clarity-shell/tests/check.sh`
- Forbidden / Non-goals:
  - Do NOT audit `/home/xthintain/gitRepo/clarity-shell/quickshell/` or `/home/xthintain/gitRepo/clarity-shell/apps/` as primary targets.
  - Do NOT create, edit, or delete any file in the repository (do NOT run Python without `PYTHONDONTWRITEBYTECODE=1` if checking syntax, to avoid `__pycache__` writes).
  - Do NOT run `git commit`, `git push`, `sudo`, or restart live services.

## Implementation / Research Steps
1. **C++ `clarity-wm` Plugin (`plugins/clarity-wm/src/`)**:
   - Audit `main.cpp`, `state.hpp`, `compat.hpp`, `wm_core.cpp`: pointer/`PHLWINDOW`/`PHLWINDOWREF`/`weak_ptr` validity across close/unmap/workspace-move hooks, re-entrancy when `hyprctl` or dispatchers mutate window lists mid-iteration, and plugin unload cleanup.
   - Audit `geom_memory.cpp`, `snap.cpp`, `titlebar.cpp`, `xwayland_drag.cpp`, `ipc.cpp`: minimize/unminimize Z-order & special workspace state, maximize/snap geometry restore across monitor DPI/scale/disconnect changes, titlebar decoration hit-testing & lifecycle, XWayland drag edge cases, and IPC argument parsing/bounds checks.
2. **Hyprland Lua & Scripts (`hypr/`)**:
   - Audit `hypr/hyprland.lua`: `pcall` error swallowing vs fatal misconfig, drop-in file creation/loading order, event/dispatcher argument handling, and keybind/dispatcher contracts with `clarity-wm` and `Ipc.qml`.
   - Audit `hypr/scripts/refresh-cycle.sh` and `touchpad-toggle.sh`: `jq`/JSON parsing, floating-point/integer comparisons, monitor mode selection, and quoting/race issues.
3. **Installer, Keyd & System Units (`install.sh`, `keyd/`, `system/`)**:
   - Audit `install.sh` around `preflight_platform`, `deploy_hypr_hardware_overrides`, `deploy_pam_lock`, and surrounding deployment steps: `set -euo pipefail` subshell/pipe exit pitfalls, `[[ ... ]]` / word-splitting / quoting bugs, non-idempotent appends, `pam` fallback/lockout risks (`system/clarity-lock.pam`), `keyd/default.conf` & `app.conf` alt/meta mapping regressions, and `system/clarity-wm-rebuild.*` path/service triggers.
4. **Helper Scripts (`scripts/`) & Verification Suite (`tests/check.sh`)**:
   - Audit Python scripts (`clarity-app-launch`, `clarity-autostart-helper`, `clarity-desktop-helper`, `clarity-keybinds-helper`, `pkg`) and `clarity-wm-ensure.sh`: shell/subprocess injection, unvalidated JSON/INI/desktop parsing, exception handling that silently drops state, path traversal or atomic-write gaps.
   - Audit `tests/check.sh`: false-pass checks, subshell exit masking, or assertions misaligned with current HEAD `d005731` behavior.
5. Verify every finding's exact lines and confirm `git status --short` remains clean.

## Verification Gate
- `git status --short` -> expected: exit `0`, zero modified/untracked files outside `docx/logic-audit/`.
- Read-only syntax sanity checks (zero file writes):
  - `bash -n /home/xthintain/gitRepo/clarity-shell/install.sh /home/xthintain/gitRepo/clarity-shell/hypr/scripts/*.sh /home/xthintain/gitRepo/clarity-shell/scripts/clarity-wm-ensure.sh /home/xthintain/gitRepo/clarity-shell/tests/check.sh` -> expected: exit `0`.
  - `PYTHONDONTWRITEBYTECODE=1 python3 -c "import ast, sys; [ast.parse(open(p).read(), p) for p in sys.argv[1:]]" /home/xthintain/gitRepo/clarity-shell/scripts/clarity-app-launch /home/xthintain/gitRepo/clarity-shell/scripts/clarity-autostart-helper /home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper /home/xthintain/gitRepo/clarity-shell/scripts/clarity-keybinds-helper /home/xthintain/gitRepo/clarity-shell/scripts/pkg` -> expected: exit `0`.
  - If `luac` exists: `command -v luac >/dev/null && luac -p /home/xthintain/gitRepo/clarity-shell/hypr/hyprland.lua || true`.
- Re-verify every reported finding's `abs_path:line` and quoted symbol via `sed -n '<start>,<end>p' <abs_path>` -> expected: exit `0`, 100% match.

## Blocker Policy
If blocked by unreadable files, permissions, or missing tools needed for read-only inspection, stop and return `STATUS: BLOCKED` with exact error output.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: `none`
- `FINDINGS`: Structured list/table with `ID` (`T003-01`, ...), `Severity` (`P0`/`P1`/`P2`/`P3`), `Location` (`<abs_path>:<line>`), `Mechanism / Trigger`, `Impact`, and `Recommended Fix`
- `SUMMARY`: 1–3 bullets with severity breakdown and top `file:line` references
- `VERIFICATION`: command(s), exit code, pass/fail summary
- `RISKS_OR_NOTES`: out-of-scope observations (e.g., cross-boundary contracts with `quickshell` or `clarity-settings`)
