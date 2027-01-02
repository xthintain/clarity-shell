# T006: Remediate Round 2 Quickshell Findings

- **Mode**: `EDIT`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `self`
- **Workspace**: `inherit`
- **Depends On**: `T003`

## Goal
Remediate all Round 2 verified findings affecting Quickshell (`R2-03` QML half, `R2-12`, `R2-13`) plus minor hygiene items (`Component.onDestruction` checking `settingsWriter.running`; `_parseStrictBool` on remaining bool IPC keys) cleanly and pass `qmllint-qt6`.

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/plan/PLAN.md`
- Round 2 findings: `/home/xthintain/gitRepo/clarity-shell/docx/settings-configurable-audit/runs/2027-01-02T06-44-51/review/round-2/FINDINGS.md`
- Relevant files:
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/Ipc.qml` (`_parseStrictBool`, `settings.applyPref` L200-325)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/ShellState.qml` (signals & properties)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/shell.qml` (`Connections { target: ShellState }` L403-431, `_normalizeKbLayout` & `applyKbLayout` L590-604, `touchpadApplyTimer` & `applyTouchpadPrefs` L632-648, `Component.onDestruction` L667-670)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/PowerPanel.qml` (L21-25)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/AudioPanel.qml` (L19-23)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/MediaCard.qml` (L43-49)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/ControlCenter.qml` (read-only reference for `screenH` and `Theme.dockHeight + 16` height cap pattern)

## Owned Paths (Strict Scope)
- Allowed to modify:
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/Ipc.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/ShellState.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/shell.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/PowerPanel.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/AudioPanel.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/MediaCard.qml`
- Forbidden / Non-goals:
  - Do NOT modify any Rust files under `apps/` or `hypr/scripts/refresh-cycle.sh` (owned by `T005`/`T007`).
  - Do NOT modify `quickshell/Theme.qml` or unrelated panel files.
  - Do NOT run `git commit`, `git push`, or alter remotes.

## Implementation Steps
1. **Atomic `settings.applyTouchpad` IPC & Teardown Hygiene (`ShellState.qml`, `Ipc.qml`, `shell.qml`) — `R2-03` (QML half)**:
   - In `quickshell/ShellState.qml`: add `signal touchpadBatchRequested(var batch)`.
   - In `quickshell/Ipc.qml` (`IpcHandler { target: "settings" }`):
     - Add `function applyTouchpad(rawJson: string): string` matching the cross-module contract with `T005` (`prefs.rs`):
       1. Parse `rawJson` with `JSON.parse`; reject if not a non-null plain object (`!obj || typeof obj !== "object" || Array.isArray(obj)`).
       2. Reject empty objects (`Object.keys(obj).length === 0`) or any unknown key outside `touchpadNaturalScroll`, `touchpadTapToClick`, `touchpadDisableWhileTyping`, `pointerSensitivity`.
       3. Validate present boolean fields strictly (`typeof obj[k] === "boolean"`) and `pointerSensitivity` (`typeof obj.pointerSensitivity === "number" && isFinite(obj.pointerSensitivity)`, clamping `[-1.0, 1.0]` and rounding to `0.01`).
       4. Return `"invalid"` on any parse/validation violation.
       5. Emit `ShellState.touchpadBatchRequested(cleanObj)` and return `"ok"`.
     - Also use `ipcRoot._parseStrictBool(v)` consistently for `dndEnabled`, `use24h`, `idleEnabled`, and `idleSuspendOnAc` (returning `"invalid"` when `null`).
   - In `quickshell/shell.qml`:
     - In `Connections { target: ShellState }`, add `function onTouchpadBatchRequested(batch)` that saves `var prevRestoring = root._restoringSettings`, sets `root._restoringSettings = true`, assigns all present keys onto `ShellState.*` and sets `ShellState.hasCustomTouchpad = true`, restores `root._restoringSettings = prevRestoring`, and if `!root._restoringSettings && root._diskLoaded`, calls `touchpadApplyTimer.restart()` **once** and `root.saveSettingsNow()` **once**.
     - In `Component.onDestruction`, update the condition to `if (settingsSaveTimer.running || settingsWriter.running || root._settingsSaveDirty) root.flushSettingsDetached();`.

2. **Strict `kbLayout` Segment Normalization (`Ipc.qml`, `shell.qml`) — `R2-12`**:
   - Add/update normalization helper in BOTH `Ipc.qml` and `shell.qml`:
     - Split input on `,`, trim each segment, filter out empty segments, verify every remaining segment matches `/^[A-Za-z0-9_+-]+$/`, and rejoin with `,`.
   - In `Ipc.qml` (`applyPref` for `kbLayout`): if `v.trim() !== ""` and either zero valid segments remain (e.g. `","`, `" , , "`) OR any non-empty segment fails `/^[A-Za-z0-9_+-]+$/`, return `"invalid"`. Empty string `""` remains valid (resets to compositor default).
   - In `shell.qml`: `_normalizeKbLayout(raw)` returns `""` if invalid or zero valid segments; use it consistently in `loadSettingsFromDisk` and `applyKbLayout`.

3. **Reactive `Theme.dockHeight` Margins & Max-Height Caps (`PowerPanel.qml`, `AudioPanel.qml`, `MediaCard.qml`) — `R2-13`**:
   - `quickshell/panels/PowerPanel.qml`: add `readonly property real screenH: panel.screen ? panel.screen.height : 1200`, set `margins { bottom: Theme.dockHeight + 16; right: 16 }`, and cap `implicitHeight: Math.min(bodyCol.implicitHeight + Theme.spaceLg * 2, Math.max(240, panel.screenH - Theme.dockHeight - 32))`.
   - `quickshell/panels/AudioPanel.qml`: add `readonly property real screenH: panel.screen ? panel.screen.height : 1200`, set `margins { bottom: Theme.dockHeight + 16; right: 16 }`, and cap `implicitHeight: Math.min(Math.min(540, Math.max(360, bodyCol.implicitHeight + 92)), Math.max(240, panel.screenH - Theme.dockHeight - 32))`.
   - `quickshell/panels/MediaCard.qml`: set `margins { bottom: Theme.dockHeight + 48; right: 16 }`.

## Verification Gate
- `qmllint-qt6 /home/xthintain/gitRepo/clarity-shell/quickshell/ShellState.qml /home/xthintain/gitRepo/clarity-shell/quickshell/Ipc.qml /home/xthintain/gitRepo/clarity-shell/quickshell/shell.qml /home/xthintain/gitRepo/clarity-shell/quickshell/panels/PowerPanel.qml /home/xthintain/gitRepo/clarity-shell/quickshell/panels/AudioPanel.qml /home/xthintain/gitRepo/clarity-shell/quickshell/panels/MediaCard.qml` -> exit `0`, zero errors

## Blocker Policy
If blocked by missing dependencies, permissions, ambiguity, or failures outside owned paths, stop and return `STATUS: BLOCKED` with exact error output.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: list of absolute paths (or `none`)
- `SUMMARY`: 1–3 bullets with `file:line` references
- `VERIFICATION`: command(s), exit code, pass/fail summary
- `RISKS_OR_NOTES`: out-of-scope observations (untouched)
