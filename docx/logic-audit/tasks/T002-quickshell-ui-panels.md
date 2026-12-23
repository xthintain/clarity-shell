# T002: Audit Quickshell UI Panels & Components Logic

- **Mode**: `READ-ONLY`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `research`
- **Workspace**: `inherit`
- **Depends On**: `-`

## Goal
Perform a deep read-only logic audit of all Quickshell panels (`quickshell/panels/*.qml`) and components (`quickshell/components/*`) at HEAD `d005731` to uncover QML binding loops, multi-monitor/hotplug regressions, small-screen clamping & `Flickable` scroll math bugs, keyboard/focus grab traps, menu mutual-exclusion races, and animation/state-sync defects.

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/logic-audit/plan/PLAN.md`
- Relevant files (32 files, 8,406 lines total):
  - Panels (`quickshell/panels/` — 21 files, 6,866 lines):
    - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/Dock.qml` (lines 1-879: per-screen dock instances, workspace dots, hover/reveal, known binding-loop risk)
    - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/DockPreview.qml` (lines 1-562: thumbnail/window preview, positioning, known binding-loop risk)
    - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/DockPeek.qml` (lines 1-66)
    - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/DockMenu.qml` (lines 1-153)
    - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/Launcher.qml` (lines 1-477: keyboard navigation, gliding highlight, search input focus, small-screen clamping)
    - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/ClipboardPanel.qml` (lines 1-520: gliding highlight, reveal-secret toggle, scroll math, keyboard navigation)
    - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/ControlCenter.qml` (lines 1-675: small-screen clamping, quick toggles, embedded cards)
    - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/AudioPanel.qml` (lines 1-260)
    - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/NetworkPanel.qml` (lines 1-613: NM availability banner/empty state, password input, clamping)
    - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/PowerPanel.qml` (lines 1-386: two-step Logout/power confirmation, PPD diagnostics/fallback)
    - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/NotificationCenter.qml` (lines 1-270)
    - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/Notifications.qml` (lines 1-85)
    - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/Osd.qml` (lines 1-126)
    - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/LockScreen.qml` (lines 1-433: multi-monitor `WlSessionLockSurface`, input focus, password clearing, keyboard grab)
    - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/Switcher.qml` (lines 1-197: Alt-Tab highlight, release/cancel handling, clamping)
    - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/ScreenshotOverlay.qml` (lines 1-257: multi-screen geometry, drag selection, cancel/Escape)
    - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/MediaCard.qml` (lines 1-237)
    - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/MenuCatcher.qml` (lines 1-31: backdrop click dismissal)
    - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/TrayPopup.qml` (lines 1-177), `TrayMenuPopup.qml` (lines 1-250), `TraySubmenuPopup.qml` (lines 1-168)
  - Components (`quickshell/components/` — 11 files, 1,540 lines):
    - `qmldir`, `GlassPanel.qml`, `HistoryCard.qml`, `IconButton.qml`, `ListRow.qml`, `SectionHeader.qml`, `SliderRow.qml`, `TintedIcon.qml`, `ToastCard.qml`, `ToggleRow.qml`, `TrayIcon.qml`

## Owned Paths (Strict Scope)
- Allowed to modify (READ-ONLY task — empty):
  - `none`
- Audited Paths (primary finding ownership):
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/panels/*.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/components/*.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/components/qmldir`
- Forbidden / Non-goals:
  - Do NOT report defects inside root `/home/xthintain/gitRepo/clarity-shell/quickshell/*.qml` as primary findings (owned by `T001`; you may read root singletons read-only only to verify signal/property contracts, and note any root-singleton defect in `RISKS_OR_NOTES`).
  - Do NOT create, edit, or delete any file in the repository.
  - Do NOT run `git commit`, `git push`, or restart live services.

## Implementation / Research Steps
1. **QML Binding Loops & Layout Cycles**:
   - Inspect `Dock.qml` and `DockPreview.qml` (explicitly flagged for binding-loop warnings in prior logs) as well as `ControlCenter.qml`, `NetworkPanel.qml`, `TrayMenuPopup.qml`, `TraySubmenuPopup.qml`, `HistoryCard.qml`, and `ToastCard.qml` for `implicitWidth`/`width`/`height`/`x`/`y`/`anchors`/`contentHeight` circular dependencies.
2. **Multi-Monitor & Small-Screen Clamping**:
   - Inspect `Dock.qml` per-screen `Variants`/model instantiation, workspace dots filtering per monitor, and screen-removal cleanup.
   - Inspect `screen.width` / `screen.height` clamping and `Flickable` / `ListView` `contentY` / `ensureVisible` math across `Launcher.qml`, `ClipboardPanel.qml`, `ControlCenter.qml`, `NetworkPanel.qml`, `PowerPanel.qml`, `NotificationCenter.qml`, `Switcher.qml`, `ScreenshotOverlay.qml`, and `LockScreen.qml` (division by zero, negative dimensions on tiny outputs, off-screen popup coordinates).
3. **Focus, Keyboard Grab, Escape & Dismissal Races**:
   - Audit `WlrLayerShell` `keyboardFocus`, `HyprlandFocusGrab` / `MenuCatcher.qml` dismissal ordering, and `Keys.onEscapePressed` across all popovers (`Launcher`, `ClipboardPanel`, `DockMenu`, `DockPreview`, `TrayPopup`, `TrayMenuPopup`, `TraySubmenuPopup`, `ControlCenter`, `AudioPanel`, `NetworkPanel`, `PowerPanel`, `NotificationCenter`, `ScreenshotOverlay`).
   - Audit `LockScreen.qml` across multi-monitor lock surfaces (e.g., focus stealing, shared vs per-surface input text state, error/unlock race).
4. **Animations, Highlight Drift & Two-Step Controls**:
   - Audit gliding selection highlight (`Launcher.qml`, `ClipboardPanel.qml`, `Switcher.qml`) when model rows filter/mutate mid-animation or `ListView` recycles delegates.
   - Audit `ClipboardPanel.qml` secret-reveal toggle state across item deletion/refresh/close, and `PowerPanel.qml` two-step Logout / confirm timer reset when panel closes or switches action.
5. **Components & Delegate Lifecycle**:
   - Audit `HistoryCard.qml`, `SliderRow.qml`, `ToggleRow.qml`, `TrayIcon.qml`, `TintedIcon.qml`, and `ToastCard.qml` for `onClicked`/drag-binding loops (e.g. `SliderRow` updating value while bound to external state), dangling `Timer`s, or null `modelData` access during delegate destruction.
6. Confirm each finding directly in the exact lines of code and verify every path/line in the Verification Gate.

## Verification Gate
- `git status --short` -> expected: exit `0`, zero modified/untracked files outside `docx/logic-audit/`.
- Re-verify every reported finding's `abs_path:line` and quoted symbol via `sed -n '<start>,<end>p' <abs_path>` (or `rg -n` on `quickshell/panels` and `quickshell/components`) -> expected: exit `0`, 100% of cited paths, symbols, and line numbers match HEAD `d005731`.
- Optional read-only syntax check (only if `qmllint` exists): `command -v qmllint >/dev/null && qmllint /home/xthintain/gitRepo/clarity-shell/quickshell/panels/*.qml /home/xthintain/gitRepo/clarity-shell/quickshell/components/*.qml || true` -> inspect any relevant binding/type warnings without modifying files.

## Blocker Policy
If blocked by unreadable files, permissions, or missing tools needed for read-only inspection, stop and return `STATUS: BLOCKED` with exact error output.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: `none`
- `FINDINGS`: Structured list/table with `ID` (`T002-01`, ...), `Severity` (`P0`/`P1`/`P2`/`P3`), `Location` (`<abs_path>:<line>`), `Mechanism / Trigger`, `Impact`, and `Recommended Fix`
- `SUMMARY`: 1–3 bullets with severity breakdown and top `file:line` references
- `VERIFICATION`: command(s), exit code, pass/fail summary
- `RISKS_OR_NOTES`: out-of-scope observations (e.g., root-singleton issues for `T001`)
