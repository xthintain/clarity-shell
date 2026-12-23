# App Update Engine (`app-updater`)

- **Status**: `DONE`
- **Tier 1 (Plan & Verify)**: Main conversation model
- **Tier 2 (Doc & Task Author)**: `Gemini Hydrogen (High)`
- **Tier 3 (Atomic Executor)**: `Gemini Helium (High)`
- **Execution Mode**: `wave-subagents`
- **Created**: `2026-12-23`

## Directory Map

- [plan/SPEC.md](./plan/SPEC.md) — 目标、范围、真实宿主机契约、非目标与验收场景
- [plan/PLAN.md](./plan/PLAN.md) — 技术架构、JSON 契约、安全不变量、波次 DAG 与风险缓解
- [tasks/INDEX.md](./tasks/INDEX.md) — 6 个原子任务清单、波次、依赖、独占路径与状态
- [tasks/T001-updater-engine.md](./tasks/T001-updater-engine.md) — `clarity-updater` 核心引擎与 systemd 用户定时器
- [tasks/T002-desktop-helper-and-launch-hook.md](./tasks/T002-desktop-helper-and-launch-hook.md) — `clarity-desktop-helper` 暂存/应用/回滚与 `clarity-app-launch` 启动前应用钩子
- [tasks/T003-installer-integration.md](./tasks/T003-installer-integration.md) — `install.sh` 部署与定时器启用集成
- [tasks/T004-settings-updates-page.md](./tasks/T004-settings-updates-page.md) — `clarity-settings` 原生 GTK4「软件更新」页面
- [tasks/T005-quickshell-update-badge.md](./tasks/T005-quickshell-update-badge.md) — Quickshell 状态监听与控制中心极简更新提示
- [tasks/T006-updater-tests.md](./tasks/T006-updater-tests.md) — `tests/check.sh` 离线单元测试与回归门禁
- [runs/2026-12-23T07-54-54Z/VERIFY.md](./runs/2026-12-23T07-54-54Z/VERIFY.md) — Tier 1 独立复核、端到端实测与截图验收记录（含 `T001-report.md`–`T006-report.md`）
