# T003: Re-Audit `clarity-wm` Hot-Reload Safety & `hyprland.lua` (`402faf2`)

- **Mode**: `READ-ONLY`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `self` (allows read-only CLI checks such as `luac -p`, `hyprctl`, `readelf`, and `sha256sum`; zero edits permitted)
- **Workspace**: `inherit`
- **Depends On**: `-`

## Goal
Verify prior findings `T003-F01` through `T003-F09` in commit `402faf2`, and hunt for new regressions, Contract 2/3 drift, or repo-vs-deployed runtime drift across `plugins/clarity-wm/src/` and `hypr/hyprland.lua`.

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/wm-updater-takeover-reaudit/plan/PLAN.md`
- Baseline audit: `/home/xthintain/gitRepo/clarity-shell/docx/wm-updater-takeover-audit/runs/2026-12-29T00-14-35/T003-report.md`
- Fix spec: `/home/xthintain/gitRepo/clarity-shell/docx/wm-updater-takeover-fixes/plan/PLAN.md`
- Disjoint Read Scope:
  - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/main.cpp` (lines 1–613)
  - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/state.hpp` (lines 1–119)
  - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/wm_core.cpp` (lines 1–614)
  - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/titlebar.cpp` (lines 1–414)
  - `/home/xthintain/gitRepo/clarity-shell/plugins/clarity-wm/src/ipc.cpp` (lines 1–348)
  - `/home/xthintain/gitRepo/clarity-shell/hypr/hyprland.lua` (lines 1–791)
  - Diff reference (read-only): `git show 402faf2 -- plugins/clarity-wm/ hypr/hyprland.lua`

## Owned Paths (Strict Scope)
- Allowed to modify:
  - `(none — strictly READ-ONLY re-audit)`
- Forbidden / Non-goals:
  - Do NOT create, edit, or delete any file in the workspace (including `docx/`).
  - Do NOT run `make`, `hyprctl plugin unload/load`, `hyprctl reload`, `git commit`, or `git push`.
  - Do NOT audit `scripts/clarity-wm-ensure.sh` (`T001`), `scripts/clarity-updater` (`T002`), or `quickshell/*.qml` (`T004`).

## Research Steps
1. Inspect `git show 402faf2 -- plugins/clarity-wm/ hypr/hyprland.lua` and read `plugins/clarity-wm/src/main.cpp`, `state.hpp`, `wm_core.cpp`, `titlebar.cpp`, `ipc.cpp`, and `hypr/hyprland.lua`.
2. Verify each prior finding (`T003-F01`..`T003-F09`) and classify as `FIXED` | `PARTIAL` | `REGRESSED` | `OPEN`:
   - `T003-F01` & `T003-F02`: `writeReloadSnapshot()` (`main.cpp:161`) & `consumeReloadSnapshot()` (`main.cpp:219`) preserving `minimized`, `minimizedSeq`, `maximized`, `snappedZone`, `savedBox`, and `savedMonitorName`; skipping `setHidden(false)`/`setSuspended(false)`/`setMinimized(false)` when `preservingReloadState == true` (`L591+`).
   - `T003-F03`: Preserving runtime prefs (`theme`, `snapEnabled`, `titlebarEnabled`, `titlebarClasses`, `minimizeSeq`) across reload.
   - `T003-F04`: `hypr/hyprland.lua` (`L555–640`) `pcall` + `hyprctl clarity` fallback, `dock bounceClass` gated on success, and `snap_direct_*` consistency.
   - `T003-F05`: Mid-drag hot-reload seeding `activeDragWindow` / `activeDragMode` from `g_layoutManager->dragController()` in `PLUGIN_INIT()`.
   - `T003-F06`: `PLUGIN_EXIT()` (`L575–613`) resetting all 9 global `ev*` listeners first before hooks/IPC/`Titlebar::removeAll()`, plus damage/refresh in `titlebar.cpp`.
   - `T003-F07`: `hypr/hyprland.lua` (`L54–85`) backgrounded `hyprpm reload -n`, timestamped `clarity-wm-load.log` with size trim/cap, and `--wait-pkg`.
   - `T003-F08`: `WM::isManagedWindow(win)` guard in `PLUGIN_INIT()` attachment loop, duplicate `syncForWindow` removal in `wm_core.cpp`, and `XWaylandDrag::installHook()` failure logging.
   - `T003-F09`: Assigning `g_state.handle` after ABI hash check, and emitting `Compat::postSocket2Event("claritywm", "ready")` at the end of `PLUGIN_INIT()`.
3. Hunt specifically for **new regressions & edge cases** in `402faf2`:
   - `writeReloadSnapshot` / `consumeReloadSnapshot` (`main.cpp:161–340`):
     - TSV escaping/parsing: what happens if `titlebarClasses`, `savedMonitorName`, or `HYPRLAND_INSTANCE_SIGNATURE` contains `\t`, `\n`, `\r`, or empty fields?
     - Security & atomicity: verify `O_NOFOLLOW`, `fstat` (`S_ISREG`, `st_uid == getuid()`, mode checks), `mkstemp` + `chmod`/`0600` + `rename`, and whether `writeReloadSnapshot` leaves stale temp files on write failure.
     - Marker freshness & deletion race: in `PLUGIN_EXIT()`, `reloadMarkerPath()` is checked via `isFreshRegularFile`, then `writeReloadSnapshot()` runs. If `unload` succeeds and `T001` then fails `hyprctl plugin load` on `.so.new` and rolls back to `.so.bak`, what happens when `.so.bak` loads (`PLUGIN_INIT()`)? Does `consumeReloadSnapshot()` unlink the marker/snapshot cleanly even if signature/pid mismatches or parse fails?
   - `PLUGIN_EXIT()` teardown order (`main.cpp:575–613`): does `GeomMemory::saveAllOpen()` or `Titlebar::removeAll()` interact safely with `preservingReloadState` (e.g. minimized windows having titlebar decorations removed and re-attached on `PLUGIN_INIT()` without unhiding them)?
   - `PLUGIN_INIT()` (`main.cpp:341–574`): check window attach order vs `restoreSnap` vs `Titlebar::syncAll()` vs `Compat::syncClientMaximized`, mid-drag seeding edge cases, and `claritywm>>ready` emission timing.
   - `hypr/hyprland.lua`: check `shell_quote` / quoting in log trimming (`L60–85`), `pcall(hl.plugin.clarity.<fn>)` vs 0-return-value Lua C functions in `plugins/clarity-wm/src/ipc.cpp` (e.g., does `hl.plugin.clarity.minimize` actually exist or return false/nil when noop, causing `dock bounceClass` to still fire spuriously on non-minimizable windows?).
4. Check live repo-vs-deployed runtime drift (read-only): `diff -u` `hypr/hyprland.lua` vs `~/.config/hypr/hyprland.lua`, `stat` plugin source vs `~/.local/lib/clarity-wm.so`, and run read-only `hyprctl plugin list`, `hyprctl clarity ping`, `hyprctl clarity status`, `hyprctl configerrors`.

## Verification Gate
- `luac -p hypr/hyprland.lua` -> expected: exit `0`.
- `diff -u hypr/hyprland.lua ~/.config/hypr/hyprland.lua 2>&1 || true` -> expected: verify zero repo-vs-deployed drift.
- `stat -c '%n %Y %s' plugins/clarity-wm/src/main.cpp ~/.local/lib/clarity-wm.so 2>&1 || true` -> expected: confirm `.so` compiled after latest `402faf2` source edits.
- `hyprctl plugin list 2>&1 || true; hyprctl clarity ping 2>&1 || true; hyprctl clarity status 2>&1 || true; hyprctl configerrors 2>&1 || true` -> expected: read-only live plugin verification.
- `git status --short` -> expected: `?? docx/wm-updater-takeover-reaudit/` only.

## Blocker Policy
If `hyprctl` cannot reach a session or a file is missing, note the exact output and continue static verification; report `STATUS: BLOCKED` only if owned source files are unreadable.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: `none`
- `PRIOR_FINDING_STATUS`: table for `T003-F01`..`T003-F09` with columns: `ID`, `Status` (`FIXED` | `PARTIAL` | `REGRESSED` | `OPEN`), `Location` (`file:line`), `Verification Evidence`
- `NEW_FINDINGS`: list of `NEW-T003-N` (or `none`) with `Severity` (`P0`–`P3`), `Location` (`file:line`), `Trigger Scenario`, `Empirical Proof`, `Minimal Fix Direction`
- `CONTRACT_AND_DRIFT_CHECK`: Contract 2 (`writeReloadSnapshot`/`consumeReloadSnapshot`), Contract 3 (`claritywm>>ready`), and repo-vs-deployed `.so` / `hyprland.lua` + `hyprctl` summary
- `VERIFICATION`: exact commands, exit codes, and observed summaries
