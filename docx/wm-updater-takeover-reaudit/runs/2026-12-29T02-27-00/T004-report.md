# T004 Re-Audit Report — Quickshell Fallback, Resync & Theme Sync

- **Model**: `Gemini Helium (High)`
- **STATUS**: `DONE`
- **CHANGED_FILES**: `none`

## Prior Items (`402faf2`)
- `T004-F1`: `FIXED` (`quickshell/DockState.qml:163-179,1770-1772,1794-1796,1857-1859,2027,2071-2073`)
- `T004-F2`: `FIXED` (`quickshell/DockState.qml:627-628,676-677,821-830,861-874`)
- `T004-F3`: `FIXED` (`quickshell/DockState.qml:641-677,724-727,730-798`)
- `T004-F4`: `FIXED` (`quickshell/ShellState.qml:110-165`)
- `T004-F5`: `PARTIAL` (`quickshell/DockState.qml:744-760` — `active` fixed, `special:*` still skipped)
- `T004-F6`: `PARTIAL` (`quickshell/DockState.qml:163-179,1896-1906` — logs & resyncs, no automatic single-click retry; see `NEW-T004-2`)
- `T004-F7`: `FIXED` (`quickshell/Ipc.qml:1468`, `DockState.qml:626,636-639,1812-1813`)
- `T004-F8`: `PARTIAL` (`quickshell/ShellState.qml:98,123-132,236-241` — `updatesCheckedAt` unused)
- `shell.qml` `syncBarTheme()`: `FIXED` (`quickshell/shell.qml:471-482,494-504`)

## New Findings
- **`NEW-T004-1` (`P2`)**: `quickshell/DockState.qml:167-178` — `hyprQueueProc.onExited(code !== 0)` unconditionally clears all `_pendingMinimizeUntil` and restarts `minRefreshTimer` even while `_hyprQueue.length > 0` (verified by Tier 1).
- **`NEW-T004-2` (`P3`)**: `quickshell/DockState.qml:1899-1905,2165-2170,2195-2200` — fallback `sh -c` joins with `"; "`, masking intermediate failures.
- **`NEW-T004-3` (`P3`)**: `quickshell/DockState.qml:641-649,794-797` — `_enterFallbackMode()` leaves `_minRefreshQueued = true`, causing 1 redundant `minPoll`.
- **`NEW-T004-4` (`P3`)**: `quickshell/Ipc.qml:1468`, `quickshell/shell.qml:494,499` — read private `DockState._clarityWmAvailable` instead of public `DockState.clarityWmAvailable`.

## Drift & Runtime
- All 4 QML files match `~/.config/quickshell/clarity-shell/` byte-for-byte.
- Active Quickshell instance (`h2f1mrksqt/log.log`): zero QML/JS/`FileViewError` warnings.
- Live `hyprctl clarity windows` JSON matches `DockState.qml` parser fields.
