# Atomic Tasks Index

> Baseline commit `134b0d1` is already implemented on `main` (`T001` = `DONE`).
> Remediation tasks (`T002-fix-r<K>-<slug>.md`, etc.) are added dynamically below when Phase 4 multi-agent code review rounds uncover verified actionable findings, preserving strictly disjoint `Owned Paths` per parallel wave.

| ID | File | Wave | Depends On | Owned Paths | Author Model | Executor Model | TypeName | Workspace | Mode | Status |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| T001 | [T001-baseline-implementation-record.md](./T001-baseline-implementation-record.md) | 1 | - | `apps/clarity-settings/src/pages_core.rs`, `apps/clarity-settings/src/pages_managers.rs`, `apps/clarity-settings/src/prefs.rs`, `apps/clarity-settings/src/widgets.rs`, `apps/clarity-settings/src/window.rs`, `quickshell/Ipc.qml`, `quickshell/ShellState.qml`, `quickshell/shell.qml` | `Gemini Hydrogen (High)` | `Pre-existing (commit 134b0d1)` | `self` | `inherit` | `invoke_subagent` | `DONE` |
| T002 | [T002-fix-r1-clarity-settings.md](./T002-fix-r1-clarity-settings.md) | 2 | T001 | `apps/clarity-settings/src/pages_core.rs`, `apps/clarity-settings/src/pages_managers.rs`, `apps/clarity-settings/src/prefs.rs`, `apps/clarity-settings/src/window.rs` | `Gemini Hydrogen (High)` | `Gemini Helium (High)` | `self` | `inherit` | `invoke_subagent` | `DONE` |
| T003 | [T003-fix-r1-quickshell.md](./T003-fix-r1-quickshell.md) | 2 | T001 | `quickshell/ShellState.qml`, `quickshell/Ipc.qml`, `quickshell/shell.qml`, `quickshell/Theme.qml` | `Gemini Hydrogen (High)` | `Gemini Helium (High)` | `self` | `inherit` | `invoke_subagent` | `DONE` |
| T004 | [T004-fix-r1-refresh-cycle.md](./T004-fix-r1-refresh-cycle.md) | 2 | T001 | `hypr/scripts/refresh-cycle.sh` | `Gemini Hydrogen (High)` | `Gemini Helium (High)` | `self` | `inherit` | `invoke_subagent` | `DONE` |
| T005 | [T005-fix-r2-clarity-settings.md](./T005-fix-r2-clarity-settings.md) | 3 | T002 | `apps/clarity-settings/src/pages_core.rs`, `apps/clarity-settings/src/prefs.rs`, `apps/clarity-settings/src/window.rs` | `Gemini Hydrogen (High)` | `Gemini Helium (High)` | `self` | `inherit` | `invoke_subagent` | `DONE` |
| T006 | [T006-fix-r2-quickshell.md](./T006-fix-r2-quickshell.md) | 3 | T003 | `quickshell/Ipc.qml`, `quickshell/ShellState.qml`, `quickshell/shell.qml`, `quickshell/panels/PowerPanel.qml`, `quickshell/panels/AudioPanel.qml`, `quickshell/panels/MediaCard.qml` | `Gemini Hydrogen (High)` | `Gemini Helium (High)` | `self` | `inherit` | `invoke_subagent` | `DONE` |
| T007 | [T007-fix-r2-refresh-cycle.md](./T007-fix-r2-refresh-cycle.md) | 3 | T004 | `hypr/scripts/refresh-cycle.sh` | `Gemini Hydrogen (High)` | `Gemini Helium (High)` | `self` | `inherit` | `invoke_subagent` | `DONE` |
