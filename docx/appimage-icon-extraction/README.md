# AppImage Icon & Metadata Extraction Fix

- **Status**: `DONE`
- **Tier 1 (Plan, Triage & Verify)**: Main conversation model
- **Tier 2 (Doc & Task Author)**: `Gemini Hydrogen (High)`
- **Tier 3 (Atomic Executor & Fixer)**: `Gemini Helium (High)`
- **Tier 3 (Code Review Auditors)**: Parallel read-only `Gemini Helium (High)` (`TypeName="research"`)
- **Execution Mode**: `wave-subagents`
- **Created**: `2027-01-01`

## Directory Map

- [plan/SPEC.md](./plan/SPEC.md) — 目标、范围、非目标与验收场景
- [plan/PLAN.md](./plan/PLAN.md) — 技术设计、模块边界、契约与风险缓解
- [tasks/INDEX.md](./tasks/INDEX.md) — 原子任务清单、波次、依赖与状态
- [tasks/T001-appimage-icon-extraction.md](./tasks/T001-appimage-icon-extraction.md) — Wave 1: 修复 `scripts/clarity-desktop-helper` 的 AppImage、`.DirIcon`、`.ico` 与图标安装逻辑
- [tasks/T002-appimage-ico-regression-tests.md](./tasks/T002-appimage-ico-regression-tests.md) — Wave 2: 在 `tests/check.sh` 新增 AppImage 与 `.ico`/`.DirIcon` 回归测试
- `runs/<timestamp>/review/` — 多 Agent 迭代 Code Review 审计快照、各视角报告、分诊清单与收敛汇总（Tier 1 归档）
- `runs/<timestamp>/VERIFY.md` — 执行报告与主对话独立复核记录（Tier 1 归档）
