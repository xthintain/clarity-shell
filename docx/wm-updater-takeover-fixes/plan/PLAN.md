# Technical Plan: Clarity WM & Updater Takeover Fixes

## 1. Affected Files & Boundaries

All 4 remediation tasks are strictly disjoint across repository paths:

- **`T001`**:
  - `scripts/clarity-wm-ensure.sh`
  - `system/clarity-wm-rebuild.path`
  - `system/clarity-wm-rebuild.service`
  - `system/clarity-wm-rebuild.hook`
  - `install.sh`
- **`T002`**:
  - `scripts/clarity-updater`
  - `system/clarity-update-check.service`
  - `apps/clarity-settings/src/pages_updates.rs`
- **`T003`**:
  - `plugins/clarity-wm/src/main.cpp`
  - `plugins/clarity-wm/src/state.hpp`
  - `plugins/clarity-wm/src/wm_core.cpp`
  - `plugins/clarity-wm/src/titlebar.cpp`
  - `hypr/hyprland.lua`
- **`T004`**:
  - `quickshell/DockState.qml`
  - `quickshell/ShellState.qml`
  - `quickshell/Ipc.qml`
  - `quickshell/shell.qml`

---

## 2. Shared Cross-Task Contracts (Authoritative)

### Contract 1: `CLARITY_WM_STATUS=` Contract (`T001` emits -> `T002` parses)
- `scripts/clarity-wm-ensure.sh` emits a single final stdout line:
  - `CLARITY_WM_STATUS=reloaded` (exit `0`) — rebuilt and/or hot-reloaded live, `clarity ping` verified
  - `CLARITY_WM_STATUS=up-to-date` (exit `0`) — already built and loaded & answering `clarity ping`
  - `CLARITY_WM_STATUS=relogin-required` (exit `0`) — rebuilt for new disk Hyprland, `disk_id != run_id`
  - `CLARITY_WM_STATUS=skipped` (exit `0`) — headless / `--rebuild-only` / no active Hyprland socket
  - `CLARITY_WM_STATUS=lock-timeout` (exit `75`) — `flock` timed out
  - `CLARITY_WM_STATUS=failed` (exit `1`) — rebuild, unload, or load failed
- Keep `scripts/clarity-wm-ensure.sh` backwards-compatible when callers only check exit codes.
- Implementation notes for `T001` & `T002`:
  - `T001` must ensure every exit path in `scripts/clarity-wm-ensure.sh` prints exactly one final `CLARITY_WM_STATUS=...` line on stdout (logging diagnostics to `$LOAD_LOG` / `$BUILD_LOG` / stderr, never trailing stdout after `CLARITY_WM_STATUS=`). On `BUILD_RC != 0` from `rebuild_plugin`, exit `$BUILD_RC` (which is `1`, or `75` on `flock` timeout) after printing `CLARITY_WM_STATUS=failed` / `CLARITY_WM_STATUS=lock-timeout`.
  - `T002` parses the last non-empty `CLARITY_WM_STATUS=<value>` line from `stdout` (falling back to exit code inspection if absent).

### Contract 2: Hot-Reload Marker & Snapshot Contract (`T001` writes marker -> `T003` preserves state)
- **Exact paths**:
  - When `XDG_RUNTIME_DIR` is set and non-empty:
    - Marker file: `${XDG_RUNTIME_DIR}/clarity-wm-reload.pending` (`/run/user/<uid>/clarity-wm-reload.pending`)
    - Paired snapshot file: `${XDG_RUNTIME_DIR}/clarity-wm-reload.state.tsv`
  - Fallback when `XDG_RUNTIME_DIR` is unset/empty:
    - Marker file: `/tmp/clarity-wm-reload-<uid>.pending`
    - Paired snapshot file: `/tmp/clarity-wm-reload-<uid>.state.tsv`
    - (`<uid>` = numeric UID from `id -u` in bash and `::getuid()` in C++).
- **Writer (`T001`)**:
  - Before calling `hyprctl plugin unload "$SO_PATH"` for a live reload, `T001` creates the marker file atomically (with current epoch timestamp and PID, e.g. `printf '%s %s\n' "$(date +%s)" "$$" > "$RELOAD_MARKER"`) and removes it on script exit/failure via cleanup trap (if still present).
- **Exit (`T003` `PLUGIN_EXIT()`)**:
  - Check for the reload marker file: if it exists and its `mtime` is fresh (`< 60s` old relative to current wall time):
    - Write transient state snapshot atomically (temp file + `rename`, mode `0600`) to the paired `.state.tsv` file, keyed by Hyprland instance signature (`HYPRLAND_INSTANCE_SIGNATURE`) and compositor PID (`getpid()`), capturing:
      - Global runtime prefs: `theme.mode`, `snapEnabled`, `titlebarEnabled`, `titlebarClasses`, `minimizeSeq`
      - Per-window transient state (keyed by `Compat::windowAddrHex(win)`): `minimized`, `minimizedSeq`, `maximized`, `snappedZone`, `savedBox` (`x,y,width,height`), `savedMonitorName`
    - **Do NOT unhide/unsuspend** minimized windows (`setHidden(false)` / `setSuspended(false)` / `backend().setMinimized(false)` MUST be skipped when preserving reload state). Still reset `ev*` listeners first, flush `GeomMemory`, clear snap preview, unhook XWayland drag, unregister IPC, remove titlebar decorations, and clear `fullscreenPolicy` request suppression cleanly.
  - On normal (non-reload) unload without marker (or when marker is stale `>= 60s`), preserve existing safe unhide behavior (`setHidden(false)`, `setSuspended(false)`, `backend().setMinimized(false)`, `Compat::damageWindowAndMonitor(win)`).
- **Init (`T003` `PLUGIN_INIT()`)**:
  - Check for the paired `.state.tsv` snapshot (and marker): if fresh (`< 60s`) and matching current `HYPRLAND_INSTANCE_SIGNATURE` + `getpid()`:
    - Restore `g_state.snapEnabled`, `g_state.titlebarEnabled`, `g_state.titlebarClasses`, `Titlebar::setTheme(mode)`, and `g_state.minimizeSeq` (`>= max(restored minimizedSeq)`).
    - Restore per-window `minimized`, `minimizedSeq`, `maximized`, `snappedZone`, `savedBox`, `savedMonitorName` for matching live windows (`Compat::windowAddrHex(win)`), re-syncing `Compat::syncClientMaximized(win, entry->maximized)` and `Titlebar::syncAll()`.
  - Always unlink both the snapshot file and marker file once consumed (or if stale/mismatched).
  - Emit `Compat::postSocket2Event("claritywm", "ready")` at the end of `PLUGIN_INIT()`.

### Contract 3: Socket2 Readiness Event Contract (`T003` emits -> `T004` consumes)
- Event: `claritywm>>ready`
  - Emitted in `T003` via `Compat::postSocket2Event("claritywm", "ready")` at the end of `PLUGIN_INIT()`.
  - Parsed in `T004` (`quickshell/DockState.qml` `onRawEvent`) as `name === "claritywm"` (triggering immediate `minRefreshTimer.restart()`, which clears backoff probing and drives `_clarityWmAvailable = true`).

---

## 3. Per-Task Design Details

### `T001`: Ensure Script, Systemd Units, Pacman Hook & `install.sh`
1. **Exit codes & `flock` scope (`T001-01`, `T001-02`)**:
   - Move `REBUILT`, `unload`, and `try_load_plugin` (and retry-rebuild) inside the `flock -w 60 9` critical section (or keep fd `9` open across build + unload + load) so concurrent runs never interleave `install` and `hyprctl plugin unload/load`.
   - On `flock` timeout, emit `CLARITY_WM_STATUS=lock-timeout` and exit `75` (never `exit 0`).
   - Immediately after `rebuild_plugin` fails (`BUILD_RC != 0`), do not fall through to live unload/load; emit `CLARITY_WM_STATUS=failed` and exit `$BUILD_RC`.
2. **Atomic `.so` staging & rollback (`T001-03`)**:
   - Stage newly built `.so` to a temp path (e.g. `$SO_PATH.new.$$`) instead of overwriting `$SO_PATH` before `unload`.
   - On live reload (`$RELOAD == true` or `$RELOAD_IF_REBUILT == true && $REBUILT == true`):
     1. Create reload marker (`$RELOAD_MARKER`) before `hyprctl plugin unload "$SO_PATH"`.
     2. If `clarity-wm` is loaded, run `hyprctl plugin unload "$SO_PATH"` and verify `clarity-wm` is absent from `hyprctl plugin list`. If `unload` fails, clean up staged `.so.new` and marker, leave running plugin untouched (do not overwrite `$SO_PATH`), emit `CLARITY_WM_STATUS=failed`, and exit `1`.
     3. Back up existing `$SO_PATH` to `$SO_PATH.bak` (if present), atomically `mv -f "$SO_PATH.new.$$" "$SO_PATH"`, and update `$STAMP_PATH`.
     4. Call `try_load_plugin`. If load fails, restore `$SO_PATH.bak` -> `$SO_PATH` (and invalidate/restore stamp as needed) and attempt fallback reload of `.bak`; if still failing, emit `CLARITY_WM_STATUS=failed` and exit `1`.
   - Keep `$HOME/.local/state/clarity/clarity-wm.loaded.sha256` updated whenever `clarity-wm.so` is successfully loaded/verified so `install.sh` never drifts.
3. **Pacman hook & per-user lock (`T001-04`)**:
   - In `scripts/clarity-wm-ensure.sh`, use `${XDG_RUNTIME_DIR}/clarity-wm-build.lock` when `XDG_RUNTIME_DIR` is non-empty, else `/tmp/clarity-wm-build-$(id -u).lock` to avoid `fs.protected_regular=1` EACCES collisions.
   - In `system/clarity-wm-rebuild.hook`, pass `XDG_RUNTIME_DIR="/run/user/$(id -u "$u")"` (when `/run/user/$uid` exists) when invoking `su -s /bin/sh "$u" -c ...`, and avoid passing `--force` if `--wait-pkg --rebuild-only` suffices (or keep `--rebuild-only` so stamp isn't prematurely bumped without allowing user `.service` to detect rebuild — specifically: let pacman hook run `--rebuild-only` without `--force`, OR only run if `clarity-wm-rebuild.path` isn't active; wait: if pacman hook runs `--rebuild-only` and writes `.stamp`, then when `clarity-wm-rebuild.service` runs `--wait-pkg --reload-if-rebuilt`, `want_stamp == have_stamp`, so `REBUILT=false`, UNLESS `clarity-wm-ensure.sh` detects `disk_so_sha256 != loaded_sha256` (`clarity-wm.loaded.sha256`) and triggers reload under `--reload-if-rebuilt`!).
   - **Crucial design invariant for `T001-04` + `T001-08`**: Under `--reload-if-rebuilt`, reload whenever `REBUILT=true` OR plugin is not answering `clarity ping` OR (`clarity-wm.loaded.sha256` exists/differs from `sha256sum "$SO_PATH"`, meaning an out-of-band `--rebuild-only` hook rebuilt `$SO_PATH` on disk while the old `.so` is still loaded in Hyprland!). That solves both pacman hook stamp-ahead-of-service suppression AND `install.sh` hash drift cleanly!
4. **Stamp, pkg manager wait, retry/alerting, trap, service, `install.sh` (`T001-05`..`T001-10`, `T002-08`)**:
   - `T001-05`: In `current_hypr_stamp()`, add `pkg-config --modversion aquamarine hyprutils hyprgraphics hyprcursor hyprlang` and `stat -c '%Y:%s' /usr/include/hyprland/src/plugins/PluginAPI.hpp` (if readable). In `system/clarity-wm-rebuild.path`, keep existing `PathChanged=` entries and add companion pkgconfig/header watch paths if helpful (systemd `.path` ignores missing paths).
   - `T001-06`: In `wait_for_pkg_manager()`, match `dnf|dnf5|rpm|pacman|yay|paru|apt|apt-get|dpkg|packagekitd|rpm-ostree|zypper` (also check `/var/lib/pacman/db.lck` and `/var/lib/rpm/.rpm.lock` if held open, or `pgrep -f` for python-wrapped `dnf` if needed).
   - `T001-07`: Track `RETRY_REBUILT=false` on the retry-rebuild branch; deduplicate `notify-send` alerts so a single failed invocation emits at most one critical notification; emit recovery notification if retry succeeds under `--reload-if-rebuilt`.
   - `T001-09`: Restore `RETURN` (or `EXIT`) cleanup trap in `rebuild_plugin` for `$build_dir` and staged `.so.new.$$` + reload marker; log attempt-2 race clearly; avoid redundant `current_hypr_stamp` call on attempt 1 when `$want_stamp` is already passed.
   - `T001-10`: In `system/clarity-wm-rebuild.service`, add `TimeoutStartSec=300` and in `scripts/clarity-wm-ensure.sh` verify the Hyprland IPC socket (`${XDG_RUNTIME_DIR:-/tmp}/hypr/$HYPRLAND_INSTANCE_SIGNATURE/.socket.sock`) exists (`-S`) before calling `hyprctl`.
   - `T001-08` & `T002-08` (`install.sh`):
     - In `activate_autostart_session()` (`install.sh:1414-1425`), run `dbus-update-activation-environment` and `systemctl --user import-environment` **before** `systemctl --user enable --now clarity-update-check.timer`.
     - In `ensure_wm_plugin_loaded()` (`install.sh:2250-2285`), delegate live load/reload to `clarity-wm-ensure.sh --reload` (or match `clarity ping` verification and update `clarity-wm.loaded.sha256` consistently; check `DRY_RUN=true` guard first).

### `T002`: Updater Takeover, Stale-Lib Detection, Concurrency Lock & Settings UI
1. **Parse `CLARITY_WM_STATUS=` (`T002-01`)**:
   - In `_post_system_upgrade_takeover()`, parse the final `CLARITY_WM_STATUS=<status>` line from `proc.stdout`:
     - `reloaded` -> note `"clarity-wm 已自动接管并热重载"` (warn=False)
     - `up-to-date` -> note `"clarity-wm 已校验运行正常"` (warn=False)
     - `relogin-required` -> warning note `"Hyprland 已更新，clarity-wm 已重编，注销并重新登录后生效"` (warn=True, restart/relogin hint)
     - `skipped` -> info/warning note `"未检测到活动 Hyprland 会话，已跳过 clarity-wm 热重载"` (warn=False if headless, note clearly)
     - `lock-timeout` -> warning note `"clarity-wm 正在编译锁定中（超时），请稍后重试或检查构建状态"` (warn=True)
     - `failed` or unexpected non-zero exit -> warning note `"clarity-wm 接管失败，请查看 clarity-wm-load.log"` (warn=True)
   - Return structured result (e.g., `(notes: list[str], has_warning: bool, restart_recommended: bool)` or populate `warning` / `restartRecommended` on the `upgrade` item dict alongside `detail`).
2. **UI timeout & batch warnings (`T002-02`, `T002-03`)**:
   - In `apps/clarity-settings/src/pages_updates.rs`:
     - Raise `TIMEOUT_ACTION_MS` from `600_000` to `1_800_000` (30 minutes, covering `1200s` system upgrade + `240s` takeover + status refresh).
     - In `upd_upgrade_all()`, collect warnings / `restartRecommended` / `detail` from `ok: true` entries (e.g., `warning` string or `restartRecommended == true` or `system-pkg`/`rpm-app`/`clarity-git` detail notes) and append them to the summary banner, choosing an alert tone (`"info"` / `"error"` or warning presentation) when any `ok: true` entry carries warnings/restart advice rather than showing an unqualified `"success"` banner that hides critical advice.
3. **Hardened `_quickshell_has_stale_libs()` + Hyprland check (`T002-04`)**:
   - Pass `-u`, `str(os.getuid())` to `pgrep`.
   - Check `/proc/<pid>/exe` (`os.readlink`) for `" (deleted)"` as well as `/proc/<pid>/maps`.
   - In `/proc/<pid>/maps`, match `.so` / `.so.` lines containing `(deleted)` against expanded markers: `"/libQt6"`, `"/qt6/plugins/"`, `"/qt6/qml/"`, `"/libwayland-"`, `"/libEGL"`, `"/libGL"`, `"/libgallium"`, `"/libgbm"`, `"/libdrm"`, `"/libxkbcommon"`, `"/libicu"`, `"/libstdc++"`, `"/quickshell"`.
   - Add a companion `_hyprland_has_stale_libs()` helper (checking `pgrep -u <uid> -x Hyprland` `/proc/<pid>/exe` + `/proc/<pid>/maps` with compositor/Mesa/Wayland markers) to surface a re-login hint when Hyprland itself still holds deleted binaries/libs.
4. **Upgrade adapter coverage (`T002-05`)**:
   - Invoke `_post_system_upgrade_takeover()` after successful `rpm-app` upgrades as well as `system-pkg`.
   - For `clarity-git`, check/surface `clarity-wm` status or restart note after `install.sh --update` succeeds (note `install.sh --update` already runs `ensure_wm_plugin_loaded`, so report status / stale-lib check cleanly without double-reloading unnecessarily).
5. **Service unit, concurrency lock, timeouts, quiet mode, notification dedupe (`T002-06`, `T002-07`, `T002-08`)**:
   - Remove dead `After=network-online.target` and `Wants=network-online.target` from `system/clarity-update-check.service` (and in `scripts/clarity-updater`, avoid incrementing `updater-fail-count` on pure offline/network-unreachable conditions if detectable, or keep failure counter sane).
   - Add an `fcntl.flock` lock helper (`get_state_dir() / "updater.lock"`) wrapping mutating commands (`check`, `upgrade`, `apply-staged`, `rollback`, `set-policy`, `init-config`): non-blocking under `check --quiet` (skip gracefully with exit `0` if already locked by interactive Settings), blocking with short wait or clear JSON error (`{"ok": false, "error": "..."}`) for interactive commands.
   - Catch `subprocess.TimeoutExpired` around `subprocess.run` in `rpm-app`, `system-pkg`, `flatpak`, and `clarity-git` adapters and return structured `{"ok": False, "action": "error", "detail": "..."}`.
   - Fix `cmd_check` line `2327` (`exit_code = 0 if (args.quiet or True) else 0`): suppress verbose full-payload stdout when `args.quiet` is passed without `args.json` (emitting only a concise single-line summary or nothing to journald), while preserving JSON output when `--json` is passed or `--quiet` is not set.
   - Deduplicate desktop notifications between `clarity-updater` and `clarity-wm-ensure.sh` (pass `--no-notify` or honor `CLARITY_NO_NOTIFY=1` if desired, or let `clarity-updater` avoid duplicating `clarity-wm-ensure.sh`'s own takeover/failure notification).

### `T003`: Native `clarity-wm` Hot-Reload Safety & `hyprland.lua`
1. **Reload marker & snapshot (`T003-F01`, `T003-F02`, `T003-F03`)**:
   - Helper functions in `main.cpp` (or `wm_core.cpp`): compute `reloadBasePath()` using Contract 2 (`XDG_RUNTIME_DIR` vs `/tmp/clarity-wm-reload-<uid>`), check `stat` mtime freshness (`< 60s`).
   - In `PLUGIN_EXIT()`:
     1. Reset all 9 global `ev*` listeners **first** (`T003-F06`) so no events fire during teardown.
     2. `GeomMemory::saveAllOpen(); Snap::clearPreview(); XWaylandDrag::uninstallHook(); IPCBridge::unregisterAll();`
     3. Check if reload marker exists and is fresh (`< 60s`). If so, serialize transient state to `reloadBasePath() + ".state.tsv"` (atomic temp + `rename`, `0600`) with `signature=<HYPRLAND_INSTANCE_SIGNATURE>`, `pid=<getpid()>`, `theme=<g_state.theme.mode>`, `snapEnabled`, `titlebarEnabled`, `titlebarClasses`, `minimizeSeq`, and one row per window (`addrHex`, `minimized`, `minimizedSeq`, `maximized`, `snappedZone`, `savedBox`, `savedMonitorName`).
     4. Call `Titlebar::removeAll()` (which also calls `onWindowUpdate` / `damageWindowAndMonitor` for each window whose decoration was removed — `T003-F06`).
     5. Iterate `g_state.windows`: if preserving reload state, do **NOT** call `setHidden(false)` / `setSuspended(false)` / `setMinimized(false)` on minimized windows; otherwise (normal unload) keep existing safe unhide + damage. Always clear `win->fullscreenPolicy().setRequestSuppression({})`.
   - In `PLUGIN_INIT()`:
     1. Perform ABI hash check **before** assigning `g_state.handle = handle;` (`T003-F09`).
     2. Read & unlink reload snapshot + marker if fresh (`< 60s`) and matching `HYPRLAND_INSTANCE_SIGNATURE` + `getpid()`. Apply global runtime prefs (`Titlebar::setTheme`, `snapEnabled`, `titlebarEnabled`, `titlebarClasses`, `minimizeSeq`).
     3. Seed `activeDragWindow` / `activeDragMode` from `g_layoutManager->dragController()` if a drag is currently active (`T003-F05`).
     4. Window attachment loop (`T003-F08`): iterate `ws->windows()`, guard with `if (!WM::isManagedWindow(win)) continue;`, call `WM::ensureEntry(win)` (which already calls `Titlebar::syncForWindow`), `WM::ensureWindowFloating(win)`, `GeomMemory::trackExisting(win)`, and apply any restored per-window state (`minimized`, `minimizedSeq`, `maximized`, `snappedZone`, `savedBox`, `savedMonitorName`, `Compat::syncClientMaximized`). Re-call `Titlebar::syncAll()` after restoring prefs/entries.
     5. Check `if (!XWaylandDrag::installHook())` and log a warning (`Compat::log` / `fprintf(stderr, ...)` or notification — `T003-F08`).
     6. Register IPC and emit `Compat::postSocket2Event("claritywm", "ready")` (`T003-F09`) at the very end of `PLUGIN_INIT()`.
2. **`hypr/hyprland.lua` (`T003-F04`, `T003-F07`)**:
   - Startup (`L58-71`): run `hyprpm reload -n` backgrounded or after `clarity-wm-ensure.sh`; invoke `clarity-wm-ensure.sh --wait-pkg` (without `--reload-if-rebuilt` at initial cold-boot or with default load, keeping startup fast); prepend timestamps (e.g. `date -Is`) to `clarity-wm-load.log` and trim/rotate if log exceeds a modest size cap (e.g. 256 KB).
   - Keybinds (`L548-605`): wrap plugin calls as `local ok = hl.plugin and hl.plugin.clarity and hl.plugin.clarity.<fn> and pcall(hl.plugin.clarity.<fn>)` and fall back to `hl.dispatch(hl.dsp.exec_cmd("hyprctl clarity ..."))` when `not ok`; for `minimize`, only dispatch `qs -c clarity-shell ipc call dock bounceClass ...` if `ok` (or `hyprctl clarity minimize` succeeded, e.g., `sh -c 'hyprctl clarity minimize >/dev/null && qs -c clarity-shell ipc call dock bounceClass ...'`); align `snap_direct_*` binds cleanly.

### `T004`: Quickshell Dock Fallback, Recovery, `ShellState` & `shell.qml` Theme Sync
1. **`DockState.qml` (`T004-F1`..`T004-F7`)**:
   - **`T004-F1`**: Guard `minimizeAll`, `restoreMinimized`, `restoreLastOnActiveWs`, and `restoreAllMinimized` with `if (!root._clarityWmAvailable) return false;` at entry (and in `restoreLastOnActiveWs`, also return `false` without dispatching when `best === null` — `T004-F7`).
   - **`T004-F1` & `T004-F6`**: Capture stderr on `hyprQueueProc` (`stderr: StdioCollector { id: hyprQueueErr }`) and check `onExited: function(code)` — when `code !== 0`, log warning (`console.warn(...)`), clear `_pendingMinimizeUntil` so UI isn't stuck thinking a window was just minimized, and trigger `minRefreshTimer.restart()` immediately.
   - **`T004-F2`**: When `!root._clarityWmAvailable`, drive a bounded backoff probe timer (`1000ms -> 2000ms -> 5000ms`, capped at `5000ms`) that runs `refreshMinimized()` independently of `LockState.locked` (stopping automatically once `root._clarityWmAvailable` returns `true`). Keep `claritywm` in `onRawEvent` triggering immediate `minRefreshTimer.restart()`.
   - **`T004-F3`**: In `_applyClarityWindows(code, text)`, check sequence/queue staleness (`_pollStartSeq !== _mutationSeq || hyprQueueProc.running || root._hyprQueue.length > 0`) **before** falling back to `fallbackPoll` on `code !== 0` (unless `code !== 0` due to plugin unload, wait: if `hyprQueueProc.running` is false and `code !== 0`, set `_clarityWmAvailable = false` and trigger `fallbackPoll.running = true`; if sequence changed while `minPoll` was in flight, clear `_minRefreshQueued = false` and restart `minRefreshTimer` without toggling `_clarityWmAvailable = false`!). Ensure `_minRefreshQueued` is drained/cleared on all early returns in both `_applyClarityWindows` and `_applyFallbackClients`.
   - **`T004-F5`**: In `_applyFallbackClients`, derive `active` from `Hyprland.activeToplevel` or `c.focusHistoryID === 0` (instead of hardcoding `false`), and verify fallback UI paths behave cleanly when `_clarityWmAvailable === false`.
   - **`T004-F7`**: Remove dead `_minimizedAddrs` property and all assignments to it; lowercase in `_normalizedAddress` (`s.toLowerCase()`).
2. **`Ipc.qml` (`T004-F7`, `T004-F8`)**:
   - Include `clarityWmAvailable: DockState._clarityWmAvailable` in `dock.dynamicState()`.
   - Reconcile `ShellState.toggleOnly("settings")` semantics (either document/guard that `settings` launches an external native window and check `settingsOpen` / existing window, or keep `Ipc.qml` `settings` handlers consistent with `ShellState.qml`).
3. **`ShellState.qml` (`T004-F4`, `T004-F8`)**:
   - On `updatesFile` `onLoadFailed(error)`: distinguish `FileNotFound` (only clear to `0` if file is genuinely absent, or keep prior cached state on transient read/atomic-rename error) and log unexpected errors via `console.warn`.
   - Add a 60s fallback `Timer` (`running: state._updatesStatusPath !== ""`, `repeat: true`) calling `updatesFile.reload()` so atomic `rename` swaps or files created after boot are always picked up.
   - Tighten integer parsing in `_parseUpdatesStatus`: validate `/^\d+$/` (or `typeof data.pendingCount === "number"` / strict regex) instead of permissive `parseInt("2abc", 10)`.
4. **`shell.qml` (`T004` cross-boundary)**:
   - Add a `Connections` on `DockState` (`on_ClarityWmAvailableChanged`) in `quickshell/shell.qml`: when `DockState._clarityWmAvailable` transitions `false -> true`, call `root.syncBarTheme()` so native titlebars re-sync `"light"`/`"warm"`/`"dark"` immediately after an external `clarity-wm` hot-reload.

---

## 4. Risks & Mitigations

| Risk | Impact | Mitigation | Enforced In |
| :--- | :--- | :--- | :--- |
| R-01: Concurrent `pacman` hook + systemd `.service` race on `/tmp` lock with `fs.protected_regular=1` | `EACCES` lock failure or suppressed reload | Pass `XDG_RUNTIME_DIR` in hook, use per-uid `/tmp` lock fallback, reload when `loaded.sha256` differs | `T001` |
| R-02: Stale reload marker/snapshot left after crash restores wrong window state | Incorrect minimized/maximized state on future launch | Key snapshot by `HYPRLAND_INSTANCE_SIGNATURE` + `getpid()`, enforce `< 60s` freshness TTL, always unlink on read | `T001`, `T003` |
| R-03: `clarity-settings` timeout shorter than `system-pkg` + takeover | User upgrade killed mid-transaction | Raise `TIMEOUT_ACTION_MS` to `1_800_000`, catch `TimeoutExpired` in Python, surface warnings on `ok: true` | `T002` |
| R-04: Quickshell fallback oscillation or missing `clarity-wm` after unlock/reload | Dock clicks appear dead or wipe minimized state | Gate actions on `_clarityWmAvailable`, emit `claritywm>>ready`, add `1s -> 2s -> 5s` probe not blocked by `LockState.locked` | `T003`, `T004` |
| R-05: Tier 3 deploys `.so` or restarts live session prematurely | Live compositor disruption before Tier 1 integration | Strict Tier 3 prohibition on touching `~/.local/`, `~/.config/`, `quickshell`, or `hyprctl plugin` | `T001`–`T004` |

---

## 5. Execution Strategy & Wave Graph

- **Wave 1 (Parallel, Disjoint `EDIT`)**: `T001`, `T002`, `T003`, `T004`
  - All 4 tasks depend solely on the pinned contracts in this `PLAN.md` (`Depends On: -`) and have zero overlapping `ownedPaths`.
- **Phase 3/4 (Tier 1 Verification & Live Deployment — outside Tier 3)**:
  - Tier 1 audits each task report, executes end-to-end build/deploy (`install.sh` / `clarity-wm` build), runs live `clarity-wm` hot-reload & Quickshell verification, and commits/pushes changes.
