# T002: Quickshell UI Panels & Components Fixes

- **Mode**: `EDIT`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `self`
- **Workspace**: `inherit`
- **Depends On**: `-`

## Goal
Fix the P0 session-lock bypass (`T002-01`) and 4 P1/P2 UI logic bugs (`T002-02`, `T002-03` + `T002-13`, `T002-04`, `T002-05`) across `LockScreen.qml`, `ListRow.qml`, `Dock.qml`, and `TrayIcon.qml`.

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/logic-audit-fixes/plan/PLAN.md`
- Relevant files:
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/LockScreen.qml` (lines 11-30: `WlSessionLock` & `onLockedChanged`; lines 239-276: `TextInput id: pw`)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/components/ListRow.qml` (lines 1-79: `Row`, `Column`, `Text`, `slot`, `MouseArea`)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/Dock.qml` (lines 521-585: `TrayIcon` repeater & `trayChevronBtn`)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/components/TrayIcon.qml` (lines 10-60, 107-130: `openMenu()`, `MouseArea`)

## Owned Paths (Strict Scope)
- Allowed to modify:
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/LockScreen.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/components/ListRow.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/Dock.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/components/TrayIcon.qml`
- Forbidden / Non-goals:
  - Do not modify `LockState.qml`, `ShellState.qml`, `NetworkPanel.qml`, `AudioPanel.qml`, or `tests/check.sh`.
  - Do not touch unrelated P2/P3 findings outside this task.
  - Do not run `git commit`, `git push`, or alter remotes.

## Implementation Steps
1. **`LockScreen.qml` (`T002-01` P0 session-lock bypass)**:
   - At lines 25-29 (`onLockedChanged`), remove `if (!lockRoot.locked && LockState.locked) LockState.unlock();`.
   - Keep `LockState.secure = lockRoot.secure;`, and if `!lockRoot.locked && LockState.locked`, log a warning (`console.warn("LockScreen: compositor dropped ext-session-lock while LockState.locked is true");`) without ever calling `LockState.unlock()`.
2. **`LockScreen.qml` (`T002-02` broken password clearing)**:
   - On `TextInput { id: pw }` (line 254), remove the declarative `text: LockState.password` binding.
   - Add `Component.onCompleted: pw.text = LockState.password` (if non-empty) and keep `onTextChanged: if (LockState.password !== text) LockState.password = text`.
   - Add a `Connections` block inside `pw`:
     ```qml
     Connections {
         target: LockState
         function onPasswordChanged() {
             if (pw.text !== LockState.password)
                 pw.text = LockState.password;
         }
     }
     ```
   - Verify that Escape (`LockState.password = ""`) and failed PAM reset (`LockState.password = ""`) clear `pw.text` even after typing.
3. **`ListRow.qml` (`T002-03` & `T002-13` trailing slot clicks + text elision)**:
   - Add `import QtQuick.Layouts` at top of `ListRow.qml`.
   - Put `z: -1` on the full-row `MouseArea` (lines 74-78) so `slot` children (such as the Wi-Fi forget `IconButton` in `NetworkPanel.qml:465-473`) sit above it and receive pointer clicks.
   - Replace the unconstrained `Row` + `Column` (lines 29-63) with a `RowLayout` anchored on both sides:
     ```qml
     RowLayout {
         anchors.verticalCenter: parent.verticalCenter
         anchors.left: parent.left
         anchors.right: slot.left
         anchors.leftMargin: Theme.spaceSm
         anchors.rightMargin: slot.width > 0 ? Theme.spaceSm : 0
         spacing: Theme.spaceMd

         Image {
             Layout.alignment: Qt.AlignVCenter
             Layout.preferredWidth: 20
             Layout.preferredHeight: 20
             sourceSize.width: 40; sourceSize.height: 40
             fillMode: Image.PreserveAspectFit
             visible: root.iconSource !== ""
             source: root.iconSource
         }

         ColumnLayout {
             Layout.fillWidth: true
             Layout.alignment: Qt.AlignVCenter
             spacing: 1

             Text {
                 Layout.fillWidth: true
                 text: root.title
                 color: Theme.textPrimary
                 font.pixelSize: Theme.fontMd
                 elide: Text.ElideRight
             }

             Text {
                 Layout.fillWidth: true
                 text: root.subtitle
                 visible: root.subtitle !== ""
                 color: Theme.textMuted
                 font.pixelSize: Theme.fontXs
                 elide: Text.ElideRight
             }
         }
     }
     ```
   - Verify `slot` keeps `anchors.right: parent.right; anchors.rightMargin: Theme.spaceSm; width: childrenRect.width`. When `slot` has no children, `slot.left` sits at `parent.width - Theme.spaceSm`, giving proper right padding automatically.
4. **`Dock.qml` (`T002-04` multi-monitor tray popup hijacking)**:
   - On inline `TrayIcon` inside `Repeater` (lines 526-533), pass `hostScreen: dock.screen`.
   - In `trayChevronBtn`'s `Connections` (`onTrayOpenChanged`, lines 568-571), guard with `if (ShellState.trayOpen && ShellState.popoverScreen === dock.screen) trayChevronBtn.syncAnchor();`.
   - In `trayChevronBtn`'s `MouseArea.onClicked` (lines 578-582), pass `dock.screen` to `ShellState.toggleOnly("tray", dock.screen);` (note `ShellState.toggleOnly(panelKey, screenObj)` sets `_anchorScreen = screenObj` when opening; call `trayChevronBtn.syncAnchor()` after/with it or ensure `popupScreen` / `popupAnchorX` match the clicked `Dock`).
5. **`TrayIcon.qml` (`T002-05` multi-monitor context menu screen & preview clear)**:
   - Add `property var hostScreen: null` next to `hostX` / `hostY` (lines 20-21).
   - In `openMenu()` (lines 41-59): call `DockState.clearPreview();` and `if (root.hostScreen) TrayState.popupScreen = root.hostScreen;` before `TrayMenuState.openMenu(...)`.
   - In `MouseArea.onClicked` (lines 111-126): call `DockState.clearPreview();` on left/middle click paths as well (right click and `onlyMenu` go through `openMenu()`).

## Verification Gate
- Inspect diffs across all 4 files to confirm:
  - `LockScreen.qml` never calls `LockState.unlock()` inside `onLockedChanged`, and `pw` has no declarative `text: LockState.password` binding.
  - `ListRow.qml` has `z: -1` on `MouseArea` and `anchors.right: slot.left` on `RowLayout`.
  - `Dock.qml` passes `hostScreen: dock.screen` and `ShellState.toggleOnly("tray", dock.screen)`, and guards `onTrayOpenChanged` by `ShellState.popoverScreen === dock.screen`.
  - `TrayIcon.qml` sets `TrayState.popupScreen = root.hostScreen` and calls `DockState.clearPreview()`.

## Blocker Policy
If blocked by missing dependencies, ambiguity, or failures outside owned paths, stop and return `STATUS: BLOCKED` with exact error output.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: list of absolute paths (or `none`)
- `SUMMARY`: 1–3 bullets with `file:line` references
- `VERIFICATION`: command(s), exit code, pass/fail summary
- `RISKS_OR_NOTES`: out-of-scope observations (untouched)
