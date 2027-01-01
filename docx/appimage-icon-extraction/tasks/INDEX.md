# Atomic Tasks Index

| ID | File | Wave | Depends On | Owned Paths | Author Model | Executor Model | TypeName | Workspace | Mode | Status |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| T001 | [T001-appimage-icon-extraction.md](./T001-appimage-icon-extraction.md) | 1 | - | `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper` | `Gemini Hydrogen (High)` | `Gemini Helium (High)` | `self` | `inherit` | `invoke_subagent` | `DONE` |
| T002 | [T002-appimage-ico-regression-tests.md](./T002-appimage-ico-regression-tests.md) | 2 | T001 | `/home/xthintain/gitRepo/clarity-shell/tests/check.sh` | `Gemini Hydrogen (High)` | `Gemini Helium (High)` | `self` | `inherit` | `invoke_subagent` | `DONE` |
| T003 | [T003-fix-r1-helper.md](./T003-fix-r1-helper.md) | 3 | T001, T002 | `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper` | `Gemini Hydrogen (High)` | `Gemini Helium (High)` | `self` | `inherit` | `invoke_subagent` | `DONE` |
| T004 | [T004-fix-r1-tests.md](./T004-fix-r1-tests.md) | 4 | T003 | `/home/xthintain/gitRepo/clarity-shell/tests/check.sh` | `Gemini Hydrogen (High)` | `Gemini Helium (High)` | `self` | `inherit` | `invoke_subagent` | `DONE` |
