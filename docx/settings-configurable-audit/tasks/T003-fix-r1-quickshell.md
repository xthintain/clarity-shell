# T003: Remediate Round 1 Quickshell Findings

- **Mode**: `EDIT`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `self`
- **Workspace**: `inherit`
- **Depends On**: `T001`

## Goal
Remediate all Round 1 verified findings affecting Quickshell (`R1-01`, `R1-02` QML side, `R1-03`, `R1-04`, `R1-21` QML side, `R1-22` QML side) cleanly and pass `qmllint-qt6`.

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/plan/PLAN.md`
- Round 1 findings: `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/runs/2027-01-02T06-44-51/review/round-1/FINDINGS.md`
- Relevant files:
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/shell.qml` (imports L1-9, `settingsWriter` L156-172, `flushSettingsDetached` L230-239, `_applyDiskSettings` L267-331, `_syncPersistToState` L444-478, `applyKeyRepeat`/`applyKbLayout`/`applyTouchpadPrefs` L557-595)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/Ipc.qml` (`settings.applyPref` L200-306)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/ShellState.qml` (properties & comments L74-93)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/Theme.qml` (`dockHeight` L384, `dockIconSize` L389)

## Owned Paths (Strict Scope)
- Allowed to modify:
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/ShellState.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/Ipc.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/shell.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/Theme.qml`
- Forbidden / Non-goals:
  - Do NOT modify any Rust files under `apps/` or `hypr/scripts/refresh-cycle.sh` (owned by `T002`/`T004`).
  - Do NOT modify `quickshell/panels/Dock.qml` or other panel files unless strictly required (panels already bind to `Theme.dockHeight`).
  - Do NOT run `git commit`, `git push`, or alter remotes.

## Implementation Steps
1. **Serialize & Harden `settings.json` Writes (`quickshell/shell.qml`) — `R1-01`**:
   - In `settingsWriter` and `flushSettingsDetached`, coordinate with `clarity-settings` (`write_setting_disk_at`) by wrapping the atomic write + `mv -f` inside `flock` on `"$2.lock"` when `command -v flock >/dev/null 2>&1` (falling back gracefully only if `flock` is absent).
   - Ensure `"$tmp"` is removed (`rm -f "$tmp"`) if writing or `mv -f` fails so stale `.tmp.$$` files never accumulate.

2. **Strict IPC Validation (`quickshell/Ipc.qml`) — `R1-02` (QML side)**:
   - Add a strict boolean parser helper `_parseStrictBool(s)` (or equivalent) returning `true` for `"true"|"1"`, `false` for `"false"|"0"`, and `null`/`undefined` otherwise; use it for the newly added touchpad boolean keys (`touchpadNaturalScroll`, `touchpadTapToClick`, `touchpadDisableWhileTyping`) and return `"invalid"` on unrecognized values instead of silently coercing arbitrary strings to `false`.
   - For `uiFont` and `monoFont`, explicitly return `"invalid"` when empty/whitespace instead of falling through to `"unknown-key:*"`.

3. **Reactive `dockHeight` (`quickshell/Theme.qml`) — `R1-03`**:
   - Change `readonly property int dockHeight: 48` to `readonly property int dockHeight: Math.max(48, dockIconSize + 16)` so `dockIconSize` up to `48 px` never clips running indicator pills, focused halos, window badges, or hover lift/scale, while keeping `48 px` at the default `32 px` icon size.

4. **Re-apply Compositor Preferences After `hyprctl reload` (`quickshell/shell.qml`) — `R1-04`**:
   - Import `Quickshell.Hyprland` in `quickshell/shell.qml`.
   - Add a `Connections { target: Hyprland; function onRawEvent(event) { ... } }` handler listening for `event.name === "configreloaded"` that restarts a short debounced `Timer` (e.g. `150` ms) to re-apply `applyKeyRepeat()` (when `ShellState.hasCustomKeyRepeat`), `applyKbLayout()` (when `ShellState.kbLayout !== ""`), `applyTouchpadPrefs()` (when `ShellState.hasCustomTouchpad`), and `syncBarTheme()`.

5. **XKB Layout Normalization & Stale Comments (`quickshell/Ipc.qml`, `quickshell/shell.qml`, `quickshell/ShellState.qml`) — `R1-21`, `R1-22`**:
   - In `Ipc.qml` (`kbLayout` handler) and `shell.qml` (`_applyDiskSettings` and `applyKbLayout`), normalize comma-separated `kbLayout` strings by trimming whitespace around `,` (e.g. `"us, ru"` -> `"us,ru"`) before validating against `/^[A-Za-z0-9,_+-]+$/`.
   - Update stale range comments in `ShellState.qml` lines 74–75 (`dockIconSize` `20..48`, `toastCount` `1..10`).

## Verification Gate
- `qmllint-qt6 /home/xthintain/gitRepo/clarity-shell/quickshell/ShellState.qml /home/xthintain/gitRepo/clarity-shell/quickshell/Ipc.qml /home/xthintain/gitRepo/clarity-shell/quickshell/shell.qml /home/xthintain/gitRepo/clarity-shell/quickshell/Theme.qml` -> zero errors and zero new warnings on changed lines.

## Blocker Policy
If blocked by missing dependencies, permissions, ambiguity, or failures outside owned paths, stop and return `STATUS: BLOCKED` with exact error output.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: list of absolute paths (or `none`)
- `SUMMARY`: 1–3 bullets with `file:line` references
- `VERIFICATION`: command(s), exit code, pass/fail summary
- `RISKS_OR_NOTES`: out-of-scope observations (untouched)
