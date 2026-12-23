# T001: Quickshell Core State & IPC Fixes

- **Mode**: `EDIT`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `self`
- **Workspace**: `inherit`
- **Depends On**: `-`

## Goal
Fix 6 verified defects in Quickshell core singletons and IPC (`T002-06`, `T001-01`, `T001-02`, `T001-03`, `T001-04` + `T001-10`, and `T001-05`).

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/logic-audit-fixes/plan/PLAN.md`
- Relevant files:
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/IconFallback.qml` (lines 49-101: `scheduleScan()` / `resolve()`)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/DockState.qml` (lines 2146-2193: `quitApp()`)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/Ipc.qml` (lines 17-31: `_parseFiniteNumber`; lines 170-246: `settings.applyPref()`; lines 876-918: `osd.*` and `_pactlRead()`; lines 1185-1240: `audio.*`)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/ScreenshotState.qml` (lines 86-250, 268-321: `grabber`, `start()`, `cancel()`, `cropper`, `confirm()`)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/AudioBus.qml` (lines 1-158: `wpctl`/`pactl` execution and device/stream methods)
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/ClipboardState.qml` (lines 69-96: `looksSensitive()`)

## Owned Paths (Strict Scope)
- Allowed to modify:
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/IconFallback.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/DockState.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/Ipc.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/ScreenshotState.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/AudioBus.qml`
  - `/home/xthintain/gitRepo/clarity-shell/quickshell/ClipboardState.qml`
- Forbidden / Non-goals:
  - Do not modify `quickshell/AudioState.qml`, `quickshell/panels/*`, `quickshell/components/*`, or `tests/check.sh`.
  - Do not touch unrelated P2/P3 findings outside this task.
  - Do not run `git commit`, `git push`, or alter remotes.

## Implementation Steps
1. **`IconFallback.qml` (`T002-06` binding-loop fix)**:
   - Add `property bool _scanQueued: false` near `_forceNextScan` (line 29).
   - In `resolve(name)` (line 99), replace `root.scheduleScan(false);` with a deferred `Qt.callLater` queue so `resolve()` never reads/writes `scanTimer.running` or `_forceNextScan` synchronously inside an active QML binding:
     ```qml
     if (!root._scanQueued && !scanProc.running && !scanTimer.running) {
         root._scanQueued = true;
         Qt.callLater(function () {
             root._scanQueued = false;
             root.scheduleScan(false);
         });
     }
     ```
2. **`DockState.qml` (`T001-01` blind `pkill` removal)**:
   - In `quitApp(app)` (lines 2174-2191), remove the `bin` extraction and `Quickshell.execDetached(["sh", "-c", "sleep 1.2; pkill -i -x -- \"$1\" 2>/dev/null || true", "_", bin]);` block completely. Closing windows via `hyprctl clarity close` / `hl.dsp.window.close` is safe and respects unsaved-changes prompts; keep lines 2151-2172 and `return true;`.
3. **`Ipc.qml` (`T001-02` `Number(v)` -> `_parseFiniteNumber(v)`)**:
   - In `settings.applyPref(key, rawVal)` at lines 189 (`dockIconSize`), 195 (`toastCount`), 213 (`keyRepeatRate`), 220 (`keyRepeatDelay`), and 236 (`idle*Timeout`), replace `var x = Number(v); if (!isFinite(x)) return "invalid";` with `var x = ipcRoot._parseFiniteNumber(v); if (isNaN(x)) return "invalid";`.
   - Ensure `applyPref("idleLockTimeout", "")` and `applyPref("idleLockTimeout", "   ")` return `"invalid"` instead of `0`.
4. **`ScreenshotState.qml` (`T001-03` cancel generation tokens & `cropper` stop)**:
   - Add `property int _grabGen: 0`, `property int _cropGen: 0`, and `property bool _cancelled: false` on `root`.
   - Add `property int gen: 0` on both `grabber` and `cropper`.
   - In `start()`: set `root._cancelled = false; root._grabGen += 1; grabber.gen = root._grabGen;` before launching `grabber`.
   - In `grabber.onExited(code)`: capture `var g = grabber.gen; var dir = grabber.targetDir; var names = grabber.expectedScreens;`. If `g !== root._grabGen || root._cancelled`: clean up `dir` if non-empty (`Quickshell.execDetached(["rm", "-rf", dir])`), clear `grabber.targetDir = ""; grabber.expectedScreens = [];`, and `return;` WITHOUT mutating `root.errorText`, `root.active`, or calling `_notifyError()`. Only set `root.busy = false` when `g === root._grabGen`.
   - In `confirm(mode)`: increment `root._cropGen += 1; cropper.gen = root._cropGen; root._cancelled = false;`.
   - In `cropper.onExited(code)`: if `cropper.gen !== root._cropGen || root._cancelled`, `return;` (after clearing `root.busy = false` only if `cropper.gen === root._cropGen`).
   - In `cancel()`: set `root._cancelled = true; root._grabGen += 1; root._cropGen += 1;`. Stop `grabber` if running (clearing `targetDir` / `expectedScreens` and removing `pendingDir`). Stop `cropper` if `cropper.running` (`cropper.running = false;`). Set `root.busy = false; root.active = false; root.selW = 0; root.selH = 0; root.selScreenName = ""; root.lastAction = "cancelled"; root._cleanup();`.
5. **`AudioBus.qml` & `Ipc.qml` (`T001-04` `pactl` fallback + `T001-10` 100% cap)**:
   - In `AudioBus.qml`:
     - Import `Quickshell.Services.Pipewire` (do NOT import `AudioState` — `AudioState.qml` calls `AudioBus`, so importing `AudioState` would create a singleton cycle).
     - Add `_nodeById(id)` scanning `Pipewire.nodes ? Pipewire.nodes.values : []` for `n && n.id === Number(id)`.
     - In `setDefaultSink(id)`: if `root.hasWpctl`, keep `wpctl set-default`. Otherwise resolve `n = _nodeById(id)`; if `n && n.name`, run `[["pactl", "set-default-sink", String(n.name)]]`.
     - In `setDefaultSource(id)`: if `root.hasWpctl`, keep `wpctl set-default`. Otherwise resolve `n = _nodeById(id)`; if `n && n.name`, run `[["pactl", "set-default-source", String(n.name)]]`.
     - In `setDefaultDevices(sinkId, sourceId)`: build `steps` using `wpctl` when `root.hasWpctl`, or `pactl set-default-sink` / `pactl set-default-source` with resolved node names when `!root.hasWpctl`.
     - In `setStreamVolume(id, v)`: if `root.hasWpctl`, keep `wpctl set-volume`. Otherwise resolve `n = _nodeById(id)`, extract `serial = (n && n.properties && n.properties["object.serial"]) ? String(n.properties["object.serial"]) : ""` and `nidStr = String(Math.floor(Number(id)))`, and run `["sh", "-c", ...]` with `LC_ALL=C pactl list sink-inputs` parsed via `awk` to find the `Sink Input #<idx>` block whose `object.serial = "<serial>"` or `node.id = "<nidStr>"` matches, then execute `pactl set-sink-input-volume "$idx" "$pct"`.
   - In `Ipc.qml`:
     - Extract shared helper functions (e.g. `_volumeUpCmd()` and `_volumeDownCmd()` on `ipcRoot` or `osd`) used by BOTH `osd.volumeUp`/`osd.volumeDown` (lines 887-901) AND `audio.volumeUp`/`audio.volumeDown` (lines 1191-1202).
     - In the `pactl` branch of `_volumeUpCmd()`, unmute `@DEFAULT_SINK@`, read current percentage (`pactl get-sink-volume @DEFAULT_SINK@`), clamp `next = cur + 5` to `<= 100`, apply `pactl set-sink-volume @DEFAULT_SINK@ "${next}%"`, and run `_pactlRead("sink")` (`T001-10`).
     - In the `pactl` branch of `_volumeDownCmd()`, run `pactl set-sink-volume @DEFAULT_SINK@ -5% && <pactlRead>`.
6. **`ClipboardState.qml` (`T001-05` secret detection before early-returns)**:
   - Update `looksSensitive(text)` (lines 69-96) while keeping all existing non-secret checks intact:
     - Keep `if (s.length < 4) return false;`.
     - **Before** `s.length > 128`, `/\s/.test(s)`, and `/:\/\//.test(s)`:
       1. Return `true` for Bearer / Authorization-style tokens: `/^Bearer\s+[A-Za-z0-9._~+/=-]{16,}/i.test(s)`.
       2. Return `true` for JWTs (3 base64url segments starting with `eyJ`, up to e.g. `s.length <= 8192` and no whitespace): `/^eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]*$/.test(s)`.
       3. Return `true` for well-known secret/token prefixes (`ghp_`, `gho_`, `ghs_`, `github_pat_`, `glpat-`, `sk-`, `xox[abpsr]-`, `AKIA`, `AIza`, `eyJ` up to e.g. `s.length <= 4096` when `!/\s/.test(s)`).
       4. Return `true` for credentialed URLs (`scheme://user:pass@host`, where neither `user` nor `pass` is empty: `/^[a-z][a-z0-9+.-]*:\/\/[^\/\s:@]+:[^\/\s@]+@[^\s]+$/i.test(s)`).
       5. Return `true` for URLs containing sensitive query parameter names (`token=`, `api_key=`, `apikey=`, `access_token=`, `secret=`, `password=`, `passwd=`, `auth=`, `key=`) with non-empty values (`/[?&](?:token|api_?key|access_token|secret|pass(?:word|wd)?|auth|key)=[^&#\s]{4,}/i.test(s)` when `/:\/\//.test(s)`).
     - After these checks, keep the existing `if (s.length > 128 || /\s/.test(s)) return false;` and existing OTP/URL/email/entropy checks.

## Verification Gate
- Run a quick `qml` / syntax / unit check on `ClipboardState.looksSensitive` logic if `qs` or `node`/`python3` helper check is available, and confirm `grep` shows zero `pkill` in `DockState.qml`, zero raw `Number(v)` in `Ipc.qml` `applyPref`, and `_grabGen`/`_cropGen` in `ScreenshotState.qml`.
- If `qmllint` or `qs` dry-check is available, ensure QML files load without parse errors (do NOT restart live desktop session).

## Blocker Policy
If blocked by missing dependencies, ambiguity, or failures outside owned paths, stop and return `STATUS: BLOCKED` with exact error output.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: list of absolute paths (or `none`)
- `SUMMARY`: 1–3 bullets with `file:line` references
- `VERIFICATION`: command(s), exit code, pass/fail summary
- `RISKS_OR_NOTES`: out-of-scope observations (untouched)
