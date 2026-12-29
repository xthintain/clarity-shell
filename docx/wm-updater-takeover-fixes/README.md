# Clarity WM & Updater Takeover Fixes

- **Status**: `DONE`
- **Tier 1 (Plan & Verify)**: Main conversation model
- **Tier 2 (Doc & Task Author)**: `Gemini Hydrogen (High)`
- **Tier 3 (Atomic Executor)**: `Gemini Helium (High)`
- **Execution Mode**: `parallel-subagents` (Wave 1: `T001`–`T004` strictly disjoint)
- **Created**: `2026-12-29`
- **Audit Input**: [VERIFY.md](../wm-updater-takeover-audit/runs/2026-12-29T00-14-35/VERIFY.md)

## Directory Map

- [plan/SPEC.md](./plan/SPEC.md) — Remediation goals, scope, explicit non-goals, and acceptance scenarios
- [plan/PLAN.md](./plan/PLAN.md) — Cross-task contracts, technical design, module boundaries, and risks
- [tasks/INDEX.md](./tasks/INDEX.md) — Atomic task index, wave schedule, disjoint `ownedPaths`, and status
- [tasks/T001-ensure-script-hooks-install.md](./tasks/T001-ensure-script-hooks-install.md) — Rebuild/ensure script, systemd units, pacman hook, and `install.sh`
- [tasks/T002-updater-takeover-settings-ui.md](./tasks/T002-updater-takeover-settings-ui.md) — `clarity-updater`, systemd timer unit, and `clarity-settings` Updates UI
- [tasks/T003-clarity-wm-hot-reload-lua.md](./tasks/T003-clarity-wm-hot-reload-lua.md) — Native `clarity-wm` C++ plugin hot-reload safety and `hyprland.lua`
- [tasks/T004-quickshell-fallback-resync.md](./tasks/T004-quickshell-fallback-resync.md) — Quickshell Dock fallback guards, recovery probing, `ShellState`, and `shell.qml` theme resync
- [runs/](./runs/.gitkeep) — Execution reports and Tier 1 independent verification records
