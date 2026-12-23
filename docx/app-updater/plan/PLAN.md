# Technical Plan: Clarity Shell Unified App Update Engine

## 1. Affected Files & Boundaries
- `scripts/clarity-updater` *(new, T001)*: Pure Python 3 stdlib CLI & background check engine (`check`, `status`, `upgrade`, `apply-staged`, `rollback`, `set-policy`, `init-config`, `config`).
- `system/clarity-update-check.service` *(new, T001)*: Oneshot systemd user unit executing `%h/.local/bin/clarity-updater check --quiet --auto-stage`.
- `system/clarity-update-check.timer` *(new, T001)*: Daily systemd user timer (`OnCalendar=daily`, `RandomizedDelaySec=1h`, `Persistent=true`).
- `scripts/clarity-desktop-helper` *(modified, T002)*: Optional version/source metadata on `install`/`list` plus `stage-archive`, `apply-staged`, and `rollback` subcommands reusing `_validate_tar_members` & `extract_archive_full`.
- `scripts/clarity-app-launch` *(modified, T002)*: `cmd_launch` hook applying `<installed_root>.staged` via `clarity-desktop-helper apply-staged` before spawning Clarity-managed apps.
- `install.sh` *(modified, T003)*: `deploy_updater()` in `step_deploy_helpers()` + enabling `clarity-update-check.timer` in `activate_autostart_session()`.
- `apps/clarity-settings/src/prefs.rs` *(modified, T004)*: `clarity_updater_path()` and `run_updater_json()`.
- `apps/clarity-settings/src/main.rs` *(modified, T004)*: Declare `mod pages_updates;`.
- `apps/clarity-settings/src/window.rs` *(modified, T004)*: Register `"updates"` in `NAV_GROUPS`, add `SettingsWindow` state fields, match `"updates"` in `select_page` and `run_page_refresher`.
- `apps/clarity-settings/src/pages_updates.rs` *(new, T004)*: Native GTK4/Libadwaita "软件更新" page using `spawn_async` and `run_updater_json`.
- `quickshell/ShellState.qml` *(modified, T005)*: Convert root from `QtObject` to `Item { width: 0; height: 0; ... }` (matching `KittyTheme.qml` / `PowerState.qml` / `LockState.qml`), add `pendingUpdatesCount` / `updatesCheckedAt` backed by `FileView` on `updates-status.json`.
- `quickshell/panels/ControlCenter.qml` *(modified, T005)*: Add `6x6` accent dot on Settings gear button + conditional compact update row when `ShellState.pendingUpdatesCount > 0`.
- `tests/check.sh` *(modified, T006)*: Syntax checks for new files + offline unit tests for version comparison, adapters, SHA256/HTTPS guards, stage/apply/rollback, launch auto-apply, policy enforcement, and `install.sh` `deploy_updater`.

---

## 2. Design Details & Contracts

### 2.1 XDG Paths & Environment Overrides (`clarity-updater`)
All paths resolve via XDG base directories with explicit test overrides:
- Config file: `CLARITY_UPDATER_CONFIG` or `${XDG_CONFIG_HOME:-~/.config}/clarity/updates.json`
- State dir: `CLARITY_UPDATER_STATE_DIR` or `${XDG_STATE_HOME:-~/.local/state}/clarity`
  - Status cache: `<state_dir>/updates-status.json`
  - Consecutive failure counter: `<state_dir>/updater-fail-count`
  - Notification dedupe fingerprint: `<state_dir>/updater-notified.json`
- Cache dir: `CLARITY_UPDATER_CACHE_DIR` or `${XDG_CACHE_HOME:-~/.cache}/clarity/updates`
- Helper binary: `CLARITY_DESKTOP_HELPER` or sibling `Path(__file__).with_name("clarity-desktop-helper")` -> `~/.local/bin/clarity-desktop-helper` -> `shutil.which("clarity-desktop-helper")`

### 2.2 Config Schema (`~/.config/clarity/updates.json`)
```json
{
  "version": 1,
  "clarity_repo": "/home/xthintain/gitRepo/clarity-shell",
  "downloads_dir": "~/Downloads",
  "max_download_bytes": 536870912,
  "apps": [
    {
      "id": "antigravity",
      "name": "Antigravity",
      "group": "user-app",
      "adapter": "antigravity-hub",
      "policy": "auto-stage",
      "slug": "antigravity",
      "install_root": "~/Applications/antigravity",
      "releases_url": "https://antigravity-hub-auto-updater-974169037036.us-central1.run.app/releases",
      "tarball_template": "https://storage.googleapis.com/antigravity-public/antigravity-hub/{version}-{execution_id}/linux-x64/Antigravity.tar.gz"
    },
    {
      "id": "flclash",
      "name": "FlClash",
      "group": "rpm-app",
      "adapter": "github-release",
      "policy": "check-only",
      "repo": "concord-net/FlClash",
      "asset_regex": "^FlClash-.*-linux-amd64\\.rpm$",
      "rpm_name": "FlClash"
    },
    {
      "id": "localsend",
      "name": "LocalSend",
      "group": "rpm-app",
      "adapter": "github-release",
      "policy": "check-only",
      "repo": "localsend/localsend",
      "asset_regex": "^LocalSend-.*-linux-x86-64\\.rpm$",
      "rpm_name": "localsend_app"
    },
    {
      "id": "clash-verge",
      "name": "Clash Verge",
      "group": "rpm-app",
      "adapter": "github-release",
      "policy": "check-only",
      "repo": "clash-verge-rev/clash-verge-rev",
      "asset_regex": "^Clash\\.Verge-.*-1\\.x86_64\\.rpm$",
      "rpm_name": "clash-verge"
    },
    {
      "id": "system",
      "name": "系统软件包",
      "group": "system",
      "adapter": "system-pkg",
      "policy": "check-only"
    },
    {
      "id": "clarity-shell",
      "name": "Clarity Shell",
      "group": "clarity",
      "adapter": "clarity-git",
      "policy": "check-only"
    }
  ]
}
```
- Valid `policy` values: `"check-only"` | `"auto-stage"` | `"pin"`.
- Valid `group` values: `"user-app"` | `"rpm-app"` | `"system"` | `"clarity"` (used by `pages_updates.rs` to group rows cleanly).
- `init-config [--merge]`:
  - Auto-detects installed components: `~/Applications/antigravity` (or managed `.desktop` entries with `X-Clarity-Update-Kind`), installed RPMs (`FlClash`, `localsend_app`, `clash-verge`), `dnf5`/`dnf`/`checkupdates`/`pacman`, `flatpak` (added with `id: "flatpak"`, `adapter: "flatpak"`, `group: "system"`, `policy: "check-only"` only if `flatpak` binary exists), and `clarity-shell` repo path (checking `clarity_repo`, `~/gitRepo/clarity-shell`, or `Path(__file__).resolve().parent.parent` if `.git` + `install.sh` exist).
  - With `--merge` (or when `updates.json` exists): preserves existing user-edited entries (matched by `id`), never overrides user `policy` (especially `"pin"`), and only appends newly detected missing entries.
  - Writes config atomically (`tempfile` in same dir + `os.replace`).

### 2.3 Version Comparison Contract (`parse_version` / `compare_versions`)
Normalize versions safely without external `packaging` module:
1. Strip leading `v` or `V` (e.g., `v0.9.7` -> `0.9.7`).
2. Strip packaging build/distro metadata:
   - Split on `+` and drop build metadata suffix (`1.19.0+65` -> `1.19.0`, `0.9.6+2026121510` -> `0.9.6`).
   - Strip trailing RPM release suffix `-\d+(\.[a-z0-9_]+)*$` when purely numeric release (`2.6.0-1` -> `2.6.0`, `1.19.0-65.fc45` -> `1.19.0`), while preserving semantic pre-release tags like `-rc1`, `-beta.2`, `-alpha1` before numeric comparison.
3. Tokenize numeric segments and optional pre-release segments:
   - `1.19.0+65 < 1.19.1` (because base `1.19.0 < 1.19.1`)
   - `2.41.1 < 2.43.0`
   - `0.9.6+2026121510 < 0.9.7`
   - `2.6.0-1 == 2.6.0`
   - `1.0.0-rc1 < 1.0.0`

### 2.4 Status File & CLI Output Schemas
#### `updates-status.json` (written atomically on `check` and returned by `check` / `status`):
```json
{
  "ok": true,
  "checkedAt": "2026-12-23T07:34:00Z",
  "pendingCount": 2,
  "stagedCount": 1,
  "failedCount": 0,
  "items": [
    {
      "id": "antigravity",
      "name": "Antigravity",
      "group": "user-app",
      "adapter": "antigravity-hub",
      "policy": "auto-stage",
      "status": "staged",
      "currentVersion": "2.41.1",
      "latestVersion": "2.43.0",
      "stagedVersion": "2.43.0",
      "backups": ["/home/xthintain/Applications/antigravity.bak-2.41.1"],
      "canUpgrade": true,
      "canApplyStaged": true,
      "canRollback": true,
      "detail": "已暂存 2.43.0，下次启动生效",
      "downloadUrl": "https://storage.googleapis.com/...",
      "sha256": "",
      "error": ""
    }
  ]
}
```
- Allowed `item.status` values:
  - `"up-to-date"` (current >= latest)
  - `"update-available"` (latest > current, not staged)
  - `"staged"` (`<install_root>.staged` present with `.staged.meta.json`)
  - `"pinned"` (`policy == "pin"`)
  - `"error"` (adapter check failed)
  - `"not-installed"` (managed target absent)
- `pendingCount` = count of items where `status in ("update-available", "staged")` (or for `"system"` when package upgrades > 0, counts `"system"` as 1 item in `pendingCount` — keep item count consistent with UI badge!). Let's specify: `pendingCount` = number of entries in `items` with `status in ("update-available", "staged")`. (For `"system"`, `currentVersion` is `"242 个待更新"` / `"0"` or `detail` holds package count/highlights like `"242 个软件包可更新（含 google-chrome-stable 158.0 → 159.0）"` while `status` is `"update-available"`).
- `status` subcommand reads `~/.local/state/clarity/updates-status.json` (or builds skeleton from `updates.json` if never checked) AND refreshes live `stagedVersion` / `backups` / `currentVersion` from disk so `clarity-settings` sees immediately updated state after `apply-staged` or `rollback` without re-hitting the network!
- `upgrade <id|--all> [--yes]` JSON output:
  ```json
  {
    "ok": true,
    "results": [
      {
        "id": "antigravity",
        "action": "staged",
        "oldVersion": "2.41.1",
        "newVersion": "2.43.0",
        "ok": true,
        "detail": "已暂存 2.43.0（应用正在运行）"
      }
    ]
  }
  ```
- `apply-staged <slug|--all>` JSON output:
  `{"ok": true, "results": [...]}` (or single item `{ok, busy?, slug, oldVersion?, newVersion?, error?}`; exit `2` if `busy` and single slug, exit `0` if applied or `--all` reports per-item status).
- `rollback <id>` JSON output:
  `{"ok": true, "id": "antigravity", "restoredFrom": "...", "version": "2.41.1"}` (or `{"ok": false, "busy": true, "error": "..."}` with exit `2` if running).
- `set-policy <id> <check-only|auto-stage|pin>` JSON output:
  `{"ok": true, "id": "...", "policy": "..."}`.
- `config` / `init-config [--merge]` JSON output:
  `{"ok": true, "path": "...", "config": {...}}`.

### 2.5 Adapter & Security Invariants
1. **Antigravity version detection**:
   - Read `~/Applications/antigravity/resources/app.asar` header (`struct.unpack("<IIII", f.read(16))`, validate `p0 == 4`, `0 < json_len <= 32 MiB`, read `header_json["files"]["package.json"]` `offset`/`size`, seek to `8 + header_pickle_size + offset`, parse JSON `version`).
   - Fallback to `.desktop` `X-Clarity-Version` if `app.asar` is absent/unreadable; NEVER use `~/Applications/antigravity/version` (which is Electron `44.9.1`).
2. **GitHub Releases**:
   - `urllib.request.Request(url, headers={"Accept": "application/vnd.github+json", "User-Agent": "clarity-updater/1.0"})`; `urllib.request.urlopen` follows HTTP 301/302/307/308 redirects automatically (note: validate final `resp.geturl()` scheme is `https://`).
   - Match release `assets` by `asset_regex`. Extract `digest` if it starts with `"sha256:"`, or inspect companion `<asset_name>.sha256` / `sha256sums.txt` if present.
3. **Download Integrity**:
   - `urlparse(url).scheme == "https"` strictly enforced before connecting and after redirect.
   - Stream in 64 KiB chunks into `tempfile.NamedTemporaryFile(dir=cache_dir, delete=False)`, aborting and deleting if `total_bytes > max_download_bytes`.
   - Compute `hashlib.sha256` on stream; if expected `sha256` is non-empty and `actual.lower() != expected.lower()`, unlink temp file and fail with clear error.
4. **Tar Extraction**:
   - Never call `tar` subprocess or raw `tarfile.extractall`. Always invoke `clarity-desktop-helper stage-archive --slug <slug> --archive <tar_path> --new-version <ver>` via `subprocess.run(argv_list, ...)`.
5. **Subprocess & Background Timer Safety**:
   - All subprocess invocations use argv lists (`subprocess.run([...])`), never `shell=True`.
   - In `check --quiet --auto-stage`:
     - Only user-owned apps with `policy == "auto-stage"` may download & `stage-archive` (and if not running, optionally stay staged or apply? Spec: stage to `<root>.staged` so next launch or explicit click applies safely; never touch running app).
     - System RPMs (`dnf5`/`dnf`/`pacman`) and `rpm-app` entries NEVER download or invoke `pkexec` during background `check`.
     - Consecutive failure tracking in `updater-fail-count`: increment on check failure (`failedCount > 0`), reset to `0` on clean check; `notify-send` (`--urgency=normal`) only on `fail_count == 3` or `(fail_count > 3 and (fail_count - 3) % 7 == 0)`.
     - Update discovery notifications: compute fingerprint from sorted `[(id, latestVersion)]` of `"update-available"` / `"staged"` items; compare against `updater-notified.json`; send `notify-send` (`--urgency=normal`) only when new non-empty updates appear not yet in fingerprint.
     - `--quiet` exits `0` even on transient upstream errors so `clarity-update-check.service` does not enter `failed` state.

### 2.6 `clarity-desktop-helper` & `clarity-app-launch` Contracts (`T002`)
- `clarity-desktop-helper`:
  - `install`: accept optional `--app-version ""`, `--update-kind ""`, `--update-source ""`. Write `X-Clarity-Version=...`, `X-Clarity-Update-Kind=...`, `X-Clarity-Update-Source=...` when non-empty. Include `"version"`, `"updateKind"`, `"updateSource"` in `install` and `list` JSON entries, plus `"hasStaged"`, `"stagedVersion"`, `"backups"` in `list` entries.
  - `stage-archive --slug SLUG --archive PATH [--new-version V] [--archive-exec REL]`:
    - Validates `.desktop` (`APPS_DIR / f"clarity-app-{slug}.desktop"`), `X-Clarity-Managed=true`, `X-Clarity-Installed-Root` inside `$HOME` (with `len(rel.parts) >= 2`).
    - Validates and extracts archive using `list_tar_members` + `extract_archive_full` (which runs `_validate_tar_members`).
    - Determines `rel_exec` (explicit `--archive-exec`, or existing `X-Clarity-Installed-Binary` relative to `installed_root`, or `select_archive_executables`). Verifies `cand_bin` stays within `extract_root` and is a file; sets `+x`.
    - Moves `extract_root` atomically to `<installed_root>.staged` (replacing any prior `.staged`), writes `<installed_root>.staged.meta.json` atomically.
  - `apply-staged --slug SLUG`:
    - Checks running processes via `/proc/[0-9]*/exe` (`os.path.realpath`): if any live PID's exe equals `installed_binary` or resolves inside `installed_root.resolve()`, returns `{"ok": False, "busy": True, "slug": slug, "error": "..."}` with exit code `2`.
    - Otherwise moves `<installed_root>` -> `<installed_root>.bak-<old_ver_or_ts>`, prunes backups beyond newest 2 (`mtime` descending), moves `<installed_root>.staged` -> `<installed_root>`, removes `.staged.meta.json`, updates `X-Clarity-Version` (and `X-Clarity-Installed-Binary` / `Exec` / `TryExec` if `relExec` changed) atomically in `.desktop`, calls `refresh_desktop_caches()`.
  - `rollback --slug SLUG`:
    - Rejects with `busy: True`, exit `2` if running. Finds newest `<installed_root>.bak-*` inside `$HOME`, swaps atomically, updates `X-Clarity-Version` in `.desktop`, calls `refresh_desktop_caches()`.
- `clarity-app-launch`:
  - `_parse_desktop_file` records `xClarityManaged`, `xClaritySlug`, `xClarityInstalledRoot`.
  - `cmd_launch`: if `xClarityManaged` and `xClaritySlug` and `xClarityInstalledRoot` and `Path(f"{root}.staged").exists()`, runs `clarity-desktop-helper apply-staged --slug <slug>` (`timeout=10.0`, best-effort, non-fatal if busy/missing), and if applied (`rc == 0`), re-parses the `.desktop` file before `parse_exec_command(entry)` so updated `Exec`/`TryExec` takes effect immediately.

### 2.7 `clarity-settings` Updates Page (`T004`) & Quickshell Badge (`T005`)
- `T004` (`apps/clarity-settings`):
  - `prefs.rs`: add `clarity_updater_path() -> PathBuf` (`local_bin("clarity-updater")`) and `pub fn run_updater_json(args: &[String], timeout_ms: u64) -> Value`.
  - `window.rs`:
    - Add `("updates", "软件更新", "software-update-available-symbolic", "#0A84FF")` to `NAV_GROUPS` (right after `"autostart"` or in the main system group).
    - Add `SettingsWindow` fields (`upd_status_pill`, `upd_checked_lbl`, `upd_action_bar`, `upd_status_lbl`, `upd_list_box`, `upd_check_btn`, `upd_all_btn`, `upd_busy: Cell<bool>`, `upd_items: RefCell<Vec<Value>>`).
    - Wire `"updates" => self.build_updates_page()` in `select_page` and `"updates" => self.upd_refresh_status()` in `run_page_refresher`.
  - `pages_updates.rs`:
    - Top header card: last-checked timestamp, summary pill (`N 项可更新` / `全部已是最新`), **"检查更新"** (`check --json`) and **"全部更新"** (`upgrade --all --yes`) buttons.
    - Grouped cards (`user-app` / `rpm-app` / `system` / `clarity`): each row shows name, kind badge, `currentVersion → latestVersion`, status pill (`可更新` / `已暂存·重启生效` / `已是最新` / `已固定` / `检查失败`), policy `gtk::DropDown` (`["仅提醒", "自动暂存", "跳过"]` mapped to `["check-only", "auto-stage", "pin"]`), action button (`"立即应用"` if `canApplyStaged`, else `"更新"` if `canUpgrade`), and `"回滚"` button when `canRollback`.
    - All CLI calls run via `crate::async_util::spawn_async` (`run_updater_json` with `30_000` ms for `status`/`set-policy`, `90_000` ms for `check`, `600_000` ms for `upgrade`/`apply-staged`/`rollback`).
- `T005` (`quickshell`):
  - `ShellState.qml`: change root `QtObject` to `Item { id: state; width: 0; height: 0; ... }` + `import Quickshell.Io`, add:
    - `property int pendingUpdatesCount: 0`
    - `property string updatesCheckedAt: ""`
    - `readonly property string _updatesStatusPath` (`XDG_STATE_HOME` or `HOME + "/.local/state"` + `"/clarity/updates-status.json"`)
    - `FileView` with `watchChanges: true`, `printErrors: false`, `preload: true`, `onLoaded: state._parseUpdatesStatus(updatesFile.text())`, `onFileChanged: updatesFile.reload()`.
    - `_parseUpdatesStatus(raw)` inside `try { ... } catch (e) {}` setting `pendingUpdatesCount` and `updatesCheckedAt` safely (defaulting to `0` / `""` on missing/corrupt JSON).
  - `ControlCenter.qml`:
    - Inside the top-right Settings gear `Rectangle` (`ControlCenter.qml:76-97`), add a `6x6` `Rectangle` (`radius: 3`, `color: Theme.accent`, `visible: ShellState.pendingUpdatesCount > 0`) anchored top-right (`anchors { top: parent.top; right: parent.right; margins: 3 }`).
    - Below the header or just above the bottom action bar, add a compact `Rectangle` with `visible: ShellState.pendingUpdatesCount > 0` (`height: visible ? 34 : 0`, or direct `visible` inside `ColumnLayout`) showing `"有 " + ShellState.pendingUpdatesCount + " 项应用更新"` and clicking calls `ShellState.closeAll(); ShellState.launchNativeApp("clarity-settings", ["--page", "updates"]);`.

---

## 3. Risks & Mitigations
| Risk | Impact | Mitigation | Enforced In |
| :--- | :--- | :--- | :--- |
| R-01: `antigravity/version` reports Electron `44.9.1` instead of app `2.41.1` | False downgrade / perpetual update loop | Parse `resources/app.asar` `package.json` `version` via stdlib `struct` + `json`; fallback to `X-Clarity-Version` | T001 |
| R-02: Malicious/malformed tarball path traversal or symlink escape | Arbitrary file overwrite outside `installed_root` | Mandatory `clarity-desktop-helper stage-archive` reusing `_validate_tar_members` & `extract_archive_full` | T001, T002 |
| R-03: Overwriting live running Electron/ELF binary | Crash or corrupt mmap'd binary | Scan `/proc/*/exe` before `apply-staged`/`rollback`; stage to `.staged` and apply on next `clarity-app-launch` | T001, T002 |
| R-04: Background timer silently upgrades kernel/Qt/Hyprland or nags daily | System breakage or notification fatigue | Timer only checks + auto-stages `user-app` with `policy=auto-stage`; `notify-send` deduped by fingerprint & failure threshold (3, then +7) | T001 |
| R-05: `QtObject` in `ShellState.qml` cannot host child `FileView` | QML compile/load error breaking shell | Switch `ShellState.qml` root from `QtObject` to `Item { width: 0; height: 0 }` + `onFileChanged: reload()`, matching `KittyTheme.qml` / `PowerState.qml` | T005 |
| R-06: `install.sh` `shellcheck` failure or headless chroot `systemctl --user` failure | `install.sh` or `tests/check.sh` fails | Guard `systemctl --user` calls cleanly and verify `shellcheck -x install.sh` | T003, T006 |

---

## 4. Execution Strategy & Wave Graph
- **Wave 1 (Parallel `EDIT`, `Depends On: -`)**:
  - `T001-updater-engine` (`scripts/clarity-updater`, `system/clarity-update-check.service`, `system/clarity-update-check.timer`)
  - `T002-desktop-helper-and-launch-hook` (`scripts/clarity-desktop-helper`, `scripts/clarity-app-launch`)
  - `T003-installer-integration` (`install.sh`)
- **Wave 2 (Parallel `EDIT`, `Depends On: T001, T002, T003`)**:
  - `T004-settings-updates-page` (`apps/clarity-settings/src/pages_updates.rs`, `main.rs`, `window.rs`, `prefs.rs`)
  - `T005-quickshell-update-badge` (`quickshell/ShellState.qml`, `quickshell/panels/ControlCenter.qml`)
- **Wave 3 (`EDIT`, `Depends On: T004, T005`)**:
  - `T006-updater-tests` (`tests/check.sh`)
