# Specification: Clarity Shell Read-Only Logic Audit

## 1. Goal
Conduct a comprehensive, strictly read-only logic audit of `/home/xthintain/gitRepo/clarity-shell` at HEAD `d005731` to uncover concrete defects—including state-machine bugs, async/timer/`Process` races, QML binding loops and multi-monitor edge cases, C++ WM plugin lifetime/Z-order/snap/minimize bugs, Hyprland Lua/installer/script quoting and contract flaws, and Rust GTK4 panic/concurrency/sync bugs—across four disjoint parallel domains.

## 2. Scope

### In Scope
1. **Domain 1 (`T001`) — Quickshell Core State & IPC**:
   - `/home/xthintain/gitRepo/clarity-shell/quickshell/*.qml` (30 root QML files including `shell.qml`, `Ipc.qml`, and all root state/bus/registry/theme singletons) and `/home/xthintain/gitRepo/clarity-shell/quickshell/qmldir`.
2. **Domain 2 (`T002`) — Quickshell UI Panels & Components**:
   - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/*.qml` (21 panel files) and `/home/xthintain/gitRepo/clarity-shell/quickshell/components/*.qml` (10 component files plus `qmldir`).
3. **Domain 3 (`T003`) — Hyprland Lua, C++ WM Plugin, Scripts, Installer & System Config**:
   - `/home/xthintain/gitRepo/clarity-shell/hypr/` (`hyprland.lua`, `hyprlock.conf`, `scripts/refresh-cycle.sh`, `scripts/touchpad-toggle.sh`)
   - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/` (14 C++/header files)
   - `/home/xthintain/gitRepo/clarity-shell/scripts/` (`clarity-app-launch`, `clarity-autostart-helper`, `clarity-desktop-helper`, `clarity-keybinds-helper`, `clarity-wm-ensure.sh`, `pkg`)
   - `/home/xthintain/gitRepo/clarity-shell/install.sh`
   - `/home/xthintain/gitRepo/clarity-shell/keyd/` (`app.conf`, `default.conf`)
   - `/home/xthintain/gitRepo/clarity-shell/system/` (6 systemd/udev/pam/pacman files)
   - `/home/xthintain/gitRepo/clarity-shell/tests/check.sh`
4. **Domain 4 (`T004`) — Native Rust/GTK4 Applications**:
   - `/home/xthintain/gitRepo/clarity-shell/apps/` (`Cargo.toml`, `clarity-common`, `clarity-term`, `clarity-files`, `clarity-monitor`, `clarity-network`, `clarity-settings`).

### Explicit Non-Goals
- **Zero code/config edits**: No task may modify, create, or delete any production source code, config file, build artifact, or test file.
- **No legacy `docx/` overwrites**: Do not touch or overwrite flat files in `/home/xthintain/gitRepo/clarity-shell/docx/` (`SPEC.md`, `PLAN.md`, `AUDIT.md`, `TASKS.md`, `dispatch*.json`, `runs/`).
- **No git/remote operations or live service restarts**: Do not run `git commit`, `git push`, `systemctl restart`, or `hyprctl reload` against live desktop sessions.
- **No unverified speculation**: Every reported defect must cite an exact observed `abs_path:line`, quote real code, and prove a concrete trigger mechanism.

## 3. Acceptance Scenarios & Convergence Gates
1. **Scenario 1 — Disjoint Complete Coverage**:
   - All 4 domains partition the entire tracked codebase (`63,356` lines across 142 source/config/test files) with zero overlapping owned audit targets.
   - Verified by: Tier 1 check comparing `T001`–`T004` `Location` paths against domain boundaries -> expected: 100% of findings belong to the reporting task's assigned path set (cross-domain callers noted only under `RISKS_OR_NOTES`).
2. **Scenario 2 — Strict Read-Only Integrity**:
   - None of the 4 tasks dirties the repository working tree or untracked files outside `docx/logic-audit/`.
   - Verified by: `git status --short` -> expected: no modified, staged, or untracked production files (only `docx/logic-audit/` additions exist prior to commit).
3. **Scenario 3 — Empirical Finding Verification**:
   - Every `P0`–`P3` finding cites exact observed `abs_path:line`, verified snippet/symbol names, trigger sequence, user/system impact, and minimal recommended fix.
   - Verified by: Each task's Verification Gate (line/symbol check via `rg -n` / `sed -n` and read-only static syntax/guard checks) -> expected: exit `0` with zero fabricated symbols or stale line numbers.
