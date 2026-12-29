# Clarity WM & Updater Takeover Re-Audit (`402faf2`)

- **Status**: `DONE`
- **Tier 1 (Plan & Verify)**: Main conversation model
- **Tier 2 (Doc & Task Author)**: `Gemini Hydrogen (High)`
- **Tier 3 (Atomic Executor)**: `Gemini Helium (High)`
- **Execution Mode**: `parallel-subagents` (Wave 1: 4 disjoint `READ-ONLY` audit tasks)
- **Target Commit**: `402faf2` (`fix(wm,updater,shell): remediate all 11 P1 and key P2/P3 takeover & hot-reload audit findings`)
- **Created**: `2026-12-29`

## Directory Map

- [plan/SPEC.md](./plan/SPEC.md) — Re-audit goals, scope, non-goals, classification rubric, and convergence gates
- [plan/PLAN.md](./plan/PLAN.md) — Disjoint audit boundaries, 3 cross-task contracts under verification, regression hunt matrix, and wave graph
- [tasks/INDEX.md](./tasks/INDEX.md) — Atomic task inventory, wave assignment, read scopes, and execution status
- [tasks/T001-ensure-hooks-install-reaudit.md](./tasks/T001-ensure-hooks-install-reaudit.md) — `T001` (`clarity-wm-ensure.sh`, systemd rebuild units, pacman hook, `install.sh`)
- [tasks/T002-updater-takeover-settings-reaudit.md](./tasks/T002-updater-takeover-settings-reaudit.md) — `T002` (`clarity-updater`, update check timer/service, `pages_updates.rs`)
- [tasks/T003-clarity-wm-hotreload-lua-reaudit.md](./tasks/T003-clarity-wm-hotreload-lua-reaudit.md) — `T003` (`clarity-wm` C++ plugin hot-reload safety & `hyprland.lua`)
- [tasks/T004-quickshell-fallback-resync-reaudit.md](./tasks/T004-quickshell-fallback-resync-reaudit.md) — `T004` (`DockState.qml`, `ShellState.qml`, `Ipc.qml`, `shell.qml`)
- `runs/<timestamp>/` — Tier 3 re-audit reports and Tier 1 independent cross-check (`VERIFY.md`)
