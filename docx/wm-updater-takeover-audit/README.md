# Clarity WM Self-Healing Rebuild, Updater Takeover & Hot-Reload Audit

- **Status**: `DONE`
- **Tier 1 (Plan & Verify)**: Main conversation model
- **Tier 2 (Doc & Task Author)**: `Gemini Hydrogen (High)`
- **Tier 3 (Atomic Executor)**: `Gemini Helium (High)`
- **Execution Mode**: `parallel-subagents`
- **Created**: `2026-12-29`
- **Target Commits**: `25a9d3e` (`fix(clarity-wm): prevent mid-upgrade rebuild race and silent plugin load failures`), `21bcbac` (`feat(updater,clarity-wm): auto-takeover plugin reload and stale-lib detection after system upgrades`)

## Directory Map

- [plan/SPEC.md](./plan/SPEC.md) — Audit goals, strictly read-only scope, non-goals, and acceptance criteria
- [plan/PLAN.md](./plan/PLAN.md) — Technical integration map, boundary contracts, risk matrix, and Wave 1 execution graph
- [tasks/INDEX.md](./tasks/INDEX.md) — Disjoint Wave 1 audit task roster (`T001`–`T004`), read scopes, and execution status
- [tasks/T001-rebuild-ensure-and-triggers-audit.md](./tasks/T001-rebuild-ensure-and-triggers-audit.md) — `clarity-wm-ensure.sh`, systemd path/service, pacman hook, and `install.sh` WM deployment
- [tasks/T002-updater-takeover-and-timer-audit.md](./tasks/T002-updater-takeover-and-timer-audit.md) — `clarity-updater` post-upgrade takeover, stale-lib detection, timer units, and `clarity-settings` update UI display
- [tasks/T003-hyprland-and-plugin-hotreload-audit.md](./tasks/T003-hyprland-and-plugin-hotreload-audit.md) — `hypr/hyprland.lua` wiring and `plugins/clarity-wm/` `PLUGIN_INIT`/`PLUGIN_EXIT` hot-reload safety
- [tasks/T004-quickshell-fallback-and-resync-audit.md](./tasks/T004-quickshell-fallback-and-resync-audit.md) — `DockState.qml`, `ShellState.qml`, and `Ipc.qml` fallback, resync, and transition behavior
- `runs/` — Execution reports and Tier 1 `VERIFY.md` archive
