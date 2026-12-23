# Atomic Tasks Index

| ID | File | Wave | Depends On | Owned Paths | Author Model | Executor Model | TypeName | Workspace | Mode | Status |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| T001 | [T001-updater-engine.md](./T001-updater-engine.md) | 1 | - | `scripts/clarity-updater`, `system/clarity-update-check.service`, `system/clarity-update-check.timer` | `Gemini Hydrogen (High)` | `Gemini Helium (High)` | `self` | `inherit` | `invoke_subagent` | `DONE` |
| T002 | [T002-desktop-helper-and-launch-hook.md](./T002-desktop-helper-and-launch-hook.md) | 1 | - | `scripts/clarity-desktop-helper`, `scripts/clarity-app-launch` | `Gemini Hydrogen (High)` | `Gemini Helium (High)` | `self` | `inherit` | `invoke_subagent` | `DONE` |
| T003 | [T003-installer-integration.md](./T003-installer-integration.md) | 1 | - | `install.sh` | `Gemini Hydrogen (High)` | `Gemini Helium (High)` | `self` | `inherit` | `invoke_subagent` | `DONE` |
| T004 | [T004-settings-updates-page.md](./T004-settings-updates-page.md) | 2 | `T001, T002, T003` | `apps/clarity-settings/src/pages_updates.rs`, `apps/clarity-settings/src/main.rs`, `apps/clarity-settings/src/window.rs`, `apps/clarity-settings/src/prefs.rs` | `Gemini Hydrogen (High)` | `Gemini Helium (High)` | `self` | `inherit` | `invoke_subagent` | `DONE` |
| T005 | [T005-quickshell-update-badge.md](./T005-quickshell-update-badge.md) | 2 | `T001, T002, T003` | `quickshell/ShellState.qml`, `quickshell/panels/ControlCenter.qml` | `Gemini Hydrogen (High)` | `Gemini Helium (High)` | `self` | `inherit` | `invoke_subagent` | `DONE` |
| T006 | [T006-updater-tests.md](./T006-updater-tests.md) | 3 | `T004, T005` | `tests/check.sh` | `Gemini Hydrogen (High)` | `Gemini Helium (High)` | `self` | `inherit` | `invoke_subagent` | `DONE` |

## Disjoint Ownership Verification
- **Wave 1**: `T001` (`scripts/clarity-updater`, `system/clarity-update-check.*`) ∩ `T002` (`scripts/clarity-desktop-helper`, `scripts/clarity-app-launch`) ∩ `T003` (`install.sh`) = ∅.
- **Wave 2**: `T004` (`apps/clarity-settings/src/*`) ∩ `T005` (`quickshell/*`) = ∅.
- **Wave 3**: `T006` (`tests/check.sh`) is disjoint from all Wave 1 & Wave 2 paths.
