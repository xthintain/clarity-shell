# T004 Report — Quickshell Fallback, Resync & Live Status Integration

- **Model**: `Gemini Helium (High)`
- **STATUS**: `DONE`
- **CHANGED_FILES**: `none`

## Findings

| ID | Severity | Location | Title & Failure Scenario | Empirical Proof | Minimal Fix Direction |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `T004-F1` | `P1` | `quickshell/DockState.qml:162-171,1756-1760,1782-1802,1846-1850,2069-2071`, `Ipc.qml:1514-1561` | **Unconditional `hyprctl clarity` dispatch & silent failure with bogus optimistic state**: `minimizeAll`/`restore*` omit `_clarityWmAvailable` guard, bounce dock, set 500ms `_pendingMinimizeUntil`, mutate state, and ignore `hyprQueueProc` exit code/stderr. | Verified by Tier 1 (`DockState.qml:1756-1760,2060-2071`). | Gate on `_clarityWmAvailable`; capture exit code/stderr in `hyprQueueProc` to log, clear pending TTL, and resync. |
| `T004-F2` | `P1` | `quickshell/DockState.qml:629-656,750-765,788-814,832-838` | **Hot-reload/cold-start fallback wipes `minimized` state & stalls recovery up to 30s (indefinite while locked)**: No `claritywm` event emitted by `PLUGIN_INIT()`, and safety-net timer has `running: !LockState.locked`. | Code trace of `DockState.qml:629-656,788-838`. | Add bounded retry/backoff probe while `!_clarityWmAvailable` and pair with `T003-F09` `claritywm,ready` event. |
| `T004-F3` | `P2` | `quickshell/DockState.qml:629-639,709-722,766-769,840-845` | **`_applyClarityWindows` checks `code !== 0` before `_pollStartSeq !== _mutationSeq` (35ms fallback ping-pong) and leaks `_minRefreshQueued`**. | Direct control-flow trace. | Clear `_minRefreshQueued` on early returns and skip fallback ping-pong while queue is active. |
| `T004-F4` | `P2` | `quickshell/ShellState.qml:99-145` | **`updates-status.json` `FileView` zeroes status on `onLoadFailed`, suppresses errors, and lacks recovery timer for missing-at-boot / atomic `rename` swaps**. | `stat updates-status.json` + `quickshell --version` (`0.3.2`). | Preserve prior status on transient read errors, log unexpected errors, add slow fallback reload timer. |
| `T004-F5` | `P2` | `quickshell/DockState.qml:729-747,876-914,501-565` | **Fallback mode hardcodes `active: false` and drops `special:*`**, degrading focus & preview matching for duplicate class+title windows. | Code trace. | Populate `active` in fallback path and guard UI fallbacks while `!_clarityWmAvailable`. |
| `T004-F6` | `P2` | `quickshell/DockState.qml:1867-1875,2087-2093,2127-2137,2158-2168` | **TOCTOU silent failure** in `focusAddress`/`closeWindow`/`closeAppOnWorkspace`/`quitApp` when `clarity-wm` unloads between poll and click. | Code trace. | Handle non-zero exit in `hyprQueueProc` with immediate `minPoll` refresh (+ optional Lua fallback retry). |
| `T004-F7` | `P3` | `quickshell/Ipc.qml:1459-1470`, `DockState.qml:616,624-627,1782-1785` | **Observability & hygiene**: `dock.dynamicState` omits `_clarityWmAvailable`, `_minimizedAddrs` is dead write-only state, `_normalizedAddress` skips lowercase, `restoreLastOnActiveWs` dispatches when `best === null`. | `rg -n "_minimizedAddrs" quickshell/`. | Expose `_clarityWmAvailable`, drop dead `_minimizedAddrs`, normalize lowercase. |
| `T004-F8` | `P3` | `quickshell/ShellState.qml:123,195,226`, `Ipc.qml:191-194` | **Minor `ShellState`/`Ipc` mismatches**: `toggleOnly("settings")` always sees `settingsOpen == false`; `parseInt` accepts `"2abc"`; `updatesCheckedAt` unused. | Code trace. | Tighten integer parsing; reconcile `toggleOnly("settings")` semantics. |

## Cross-Boundary Note
- `quickshell/shell.qml:473-483`: `syncBarTheme()` does not re-run when `_clarityWmAvailable` transitions `false -> true` after external hot-reload, so native titlebar theme resets (`T003-F03`) until `Theme.variant` changes.

## Verification Summary
- `hyprctl clarity ping` -> `clarity-wm 0.4.0-alpha` (exit `0`)
- `hyprctl clarity windows` -> valid JSON matching `DockState.qml:661-687`
- `stat updates-status.json` -> `4346` bytes, mode `644`
- `git status --short` -> only `?? docx/wm-updater-takeover-audit/`
