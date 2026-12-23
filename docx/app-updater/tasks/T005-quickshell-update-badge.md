# T005: Add Update Badge & Conditional Row to `ShellState.qml` & `ControlCenter.qml`

- **Mode**: `EDIT`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `self`
- **Workspace**: `inherit`
- **Depends On**: `T001, T002, T003`

## Goal
Expose `pendingUpdatesCount` and `updatesCheckedAt` reactively in `ShellState.qml` from `updates-status.json` and render a subtle update indicator in `ControlCenter.qml` only when updates are pending.

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/app-updater/plan/PLAN.md`
- Relevant files:
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/ShellState.qml` (lines 1-177: singleton properties & `launchNativeApp`)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/KittyTheme.qml` (lines 11-16, 69-76: `Item` root required to declare child `FileView`, plus `onLoaded`/`onFileChanged: reload()`)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/PowerState.qml` (lines 66-76: `FileView` reload pattern)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/ControlCenter.qml` (lines 75-97: top-right Settings gear button; lines 604-672: bottom Log Out section)

## Owned Paths (Strict Scope)
- Allowed to modify:
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/ShellState.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/ControlCenter.qml`
- Forbidden / Non-goals:
  - Do not modify `shell.qml`, `Theme.qml`, `Dock.qml`, Rust code, Python scripts, or `tests/check.sh`.
  - Keep Control Center visually identical when `pendingUpdatesCount === 0` (zero visual clutter).
  - Do not run `git commit`, `git push`, or alter remotes.

## Implementation Steps
1. In `/home/xthintain/gitRepo/clarity-shell/quickshell/ShellState.qml`:
   - Add `import Quickshell.Io`.
   - Change the root element from `QtObject` to `Item { id: state; width: 0; height: 0; ... }` (per `KittyTheme.qml:11` / `PowerState.qml:10`, only `Item` accepts a declared child `FileView`).
   - Add properties:
     - `property int pendingUpdatesCount: 0`
     - `property string updatesCheckedAt: ""`
     - `readonly property string _updatesStatusPath`: resolves `${XDG_STATE_HOME}` or `HOME + "/.local/state"` + `"/clarity/updates-status.json"` (empty string if `HOME` and `XDG_STATE_HOME` are both unset).
   - Add `function _parseUpdatesStatus(raw)` wrapped in `try { ... } catch (e) { state.pendingUpdatesCount = 0; state.updatesCheckedAt = ""; }`:
     - Parse JSON object; set `pendingUpdatesCount = Math.max(0, parseInt(data.pendingCount || 0, 10) || 0)` and `updatesCheckedAt = String(data.checkedAt || "")`.
   - Declare child `FileView`:
     ```qml
     FileView {
         id: updatesFile
         path: state._updatesStatusPath
         watchChanges: true
         printErrors: false
         preload: true
         onLoaded: state._parseUpdatesStatus(updatesFile.text())
         onFileChanged: updatesFile.reload()
         onLoadFailed: {
             state.pendingUpdatesCount = 0;
             state.updatesCheckedAt = "";
         }
     }
     ```
2. In `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/ControlCenter.qml`:
   - Inside the top-right Settings gear `Rectangle` (`ControlCenter.qml:76-97`), add a `6x6` circular accent dot (`radius: 3`, `color: Theme.accent`, `visible: ShellState.pendingUpdatesCount > 0`) anchored at `top: parent.top; right: parent.right; margins: 3`.
   - Add a compact clickable update row (e.g., right above the bottom `Log Out` button, around line 604) with `visible: ShellState.pendingUpdatesCount > 0`, `Layout.fillWidth: true`, `Layout.preferredHeight: 34`, `radius: Theme.radiusCard`, `color: updHover.hovered ? Theme.accentSoft33 : Theme.accentTile`, `border.width: 1`, `border.color: Theme.accentBorder`:
     - Icon (`software-update-available-symbolic`) + text `"有 " + ShellState.pendingUpdatesCount + " 项应用更新"` + chevron/hint.
     - `MouseArea` `onClicked`:
       ```qml
       ShellState.closeAll();
       ShellState.launchNativeApp("clarity-settings", ["--page", "updates"]);
       ```

## Verification Gate
- Verify valid QML syntax / no load errors: if `qs` is runnable in session or via `qmlformat`/`qmllint` (if installed), check `ShellState.qml` and `ControlCenter.qml` parse cleanly; verify `tests/check.sh` QML checks pass in T006.

## Blocker Policy
If blocked by missing dependencies, permissions, ambiguity, or failures outside owned paths, stop and return `STATUS: BLOCKED` with exact error output.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: list of absolute paths
- `SUMMARY`: 1–3 bullets with `file:line` references
- `VERIFICATION`: command(s), exit code, pass/fail summary
- `RISKS_OR_NOTES`: out-of-scope observations (untouched)
