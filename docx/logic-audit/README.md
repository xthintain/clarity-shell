# Clarity Shell Read-Only Logic Audit

- **Status**: `DONE`
- **Tier 1 (Plan & Verify)**: Main conversation model
- **Tier 2 (Doc & Task Author)**: `Gemini Hydrogen (High)`
- **Tier 3 (Atomic Executor)**: `Gemini Helium (High)`
- **Execution Mode**: `wave-subagents` (Wave 1: 4 parallel `READ-ONLY` `research` subagents)
- **Baseline Commit**: `d0057312530f3065fb2333a82448d6f9b6625e6c` (`d005731`)
- **Latest Verified Run**: [runs/2026-12-23T01-44-00/VERIFY.md](./runs/2026-12-23T01-44-00/VERIFY.md) (`84` verified findings: `3 P0`, `19 P1`, `41 P2`, `21 P3`)
- **Created**: `2026-12-23`

## Directory Map

- [plan/SPEC.md](./plan/SPEC.md) — Audit objectives, disjoint domain boundaries, explicit non-goals, and convergence gates
- [plan/PLAN.md](./plan/PLAN.md) — Domain inventory, bug-class taxonomy, false-positive discipline, and Wave 1 execution graph
- [tasks/INDEX.md](./tasks/INDEX.md) — Atomic task table (Wave 1, dependencies, scopes, models, status)
- [tasks/T001-quickshell-core-state.md](./tasks/T001-quickshell-core-state.md) — Quickshell root singletons, `shell.qml`, `Ipc.qml`, and `qmldir`
- [tasks/T002-quickshell-ui-panels.md](./tasks/T002-quickshell-ui-panels.md) — Quickshell panels and UI components
- [tasks/T003-hypr-wm-scripts-install.md](./tasks/T003-hypr-wm-scripts-install.md) — Hyprland Lua, C++ `clarity-wm` plugin, helper scripts, `install.sh`, `keyd`, `system`, `tests/check.sh`
- [tasks/T004-native-rust-apps.md](./tasks/T004-native-rust-apps.md) — Native Rust/GTK4 apps workspace (`apps/`)
- `runs/<timestamp>/` — Tier 3 execution reports and Tier 1 independent verification (`VERIFY.md`)
