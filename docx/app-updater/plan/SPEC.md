# Specification: Clarity Shell Unified App Update Engine

## 1. Goal
Implement Clarity Shell's unified **App Update Engine** (Phase 1 + Phase 2 end-to-end): a pure Python 3 stdlib `clarity-updater` daemon/CLI and `systemd` user timer (`clarity-update-check.{service,timer}`), atomic `stage → apply-staged → rollback` lifecycle across `clarity-desktop-helper` and `clarity-app-launch`, installer deployment in `install.sh`, a native GTK4/Libadwaita "软件更新" page in `clarity-settings`, and a subtle update indicator in `ShellState.qml` / `ControlCenter.qml`.

## 2. Scope
### In Scope
- **Unified Update Engine (`scripts/clarity-updater`)**:
  - Subcommands: `check`, `status`, `upgrade`, `apply-staged`, `rollback`, `set-policy`, `init-config`, `config` with deterministic JSON output contracts.
  - Adapters:
    - `antigravity-hub`: queries `https://antigravity-hub-auto-updater-974169037036.us-central1.run.app/releases` -> tarball `https://storage.googleapis.com/antigravity-public/antigravity-hub/{version}-{execution_id}/linux-x64/Antigravity.tar.gz`; reads installed version from `resources/app.asar` `package.json` (falling back to `.desktop` `X-Clarity-Version`), explicitly NOT `antigravity/version` (Electron runtime version `44.9.1`).
    - `github-release`: queries GitHub Releases REST API following HTTP 301 redirects (e.g., `chen08209/FlClash` -> `concord-net/FlClash`), matches asset regex, extracts `sha256:` from API `digest` or companion `.sha256` asset, detects installed RPM/binary version.
    - `http-manifest`: generic HTTPS JSON endpoint `{version, url, sha256?}`.
    - `system-pkg`: read-only Fedora `dnf5 check-upgrade` / `dnf check-upgrade` or Arch `checkupdates` / `pacman -Qu` during check; interactive `pkexec` upgrade only on explicit user `upgrade`.
    - `flatpak`: `flatpak remote-ls --updates` / `flatpak update` when `flatpak` is present.
    - `local-downloads`: scans `~/Downloads` for newer versioned archives/RPMs matching managed slugs.
    - `clarity-git`: checks Clarity Shell git repo remote behind count; upgrades via `install.sh --update`.
  - Background systemd user units (`system/clarity-update-check.service`, `system/clarity-update-check.timer`) running daily (`RandomizedDelaySec=1h`, `Persistent=true`) with restrained, deduplicated `notify-send` notifications and exit `0` on transient upstream errors.
- **Stage / Apply / Rollback (`scripts/clarity-desktop-helper`, `scripts/clarity-app-launch`)**:
  - Optional `.desktop` metadata keys (`X-Clarity-Version`, `X-Clarity-Update-Kind`, `X-Clarity-Update-Source`) on `install` and exposed in `list`.
  - `stage-archive`, `apply-staged`, `rollback` subcommands reusing `_validate_tar_members` / `extract_archive_full` and `/proc/*/exe` running-process checks.
  - `clarity-app-launch launch` best-effort auto-apply of `<installed_root>.staged` before spawning Clarity-managed apps.
- **Installer (`install.sh`)**:
  - `deploy_updater()` wired into `step_deploy_helpers()` and `clarity-update-check.timer` enabled in `activate_autostart_session()` when `systemctl --user` is reachable.
- **Settings UI (`apps/clarity-settings`)**:
  - New `"updates"` ("软件更新") page in `pages_updates.rs`, registered in `main.rs`, `window.rs`, and `prefs.rs`.
- **Quickshell Badge (`quickshell/ShellState.qml`, `quickshell/panels/ControlCenter.qml`)**:
  - Reactive `FileView` on `~/.local/state/clarity/updates-status.json` updating `pendingUpdatesCount` and `updatesCheckedAt`.
  - Subtle `6x6` accent dot on the Control Center gear button and a compact clickable update row visible **only** when `pendingUpdatesCount > 0`.
- **Offline Verification (`tests/check.sh`)**:
  - Unit tests covering version comparison, adapter parsing, SHA256/HTTPS enforcement, `stage-archive -> apply-staged -> rollback`, `clarity-app-launch` auto-apply, policy enforcement (`pin`/`check-only`/`auto-stage`), and `install.sh` `deploy_updater`.

### Explicit Non-Goals
- Do NOT silently auto-upgrade system RPMs (`dnf5`/`dnf`/`pacman`), kernel, Qt, or Hyprland in the background timer.
- Do NOT modify existing `docx/` flat files, `docx/logic-audit/`, or `docx/logic-audit-fixes/`.
- Do NOT touch live `~/.local/bin/magpie*` or `gateway-client` inside Tier 2/3 tasks.
- Do NOT introduce third-party Python pip dependencies (Python 3 stdlib only).
- Do NOT execute untrusted downloaded binaries or use shell interpolation (`shell=True`).

## 3. Acceptance Scenarios & Convergence Gates
1. **Scenario 1 (Script & Unit Syntax)**: All shell scripts and Python helpers pass syntax and lint checks cleanly.
   - Verified by: `bash -n /home/xthintain/gitRepo/clarity-shell/install.sh /home/xthintain/gitRepo/clarity-shell/tests/check.sh` and `PYTHONDONTWRITEBYTECODE=1 python3 -c "import ast, pathlib; [ast.parse(pathlib.Path(p).read_text('utf-8')) for p in ['scripts/clarity-updater','scripts/clarity-desktop-helper','scripts/clarity-app-launch']]"` -> expected: exit `0`.
2. **Scenario 2 (Rust Settings Build & Tests)**: `clarity-settings` compiles cleanly in release mode and passes Cargo unit tests with `"updates"` page wired.
   - Verified by: `cargo test --locked --manifest-path /home/xthintain/gitRepo/clarity-shell/apps/Cargo.toml && cargo build --release --locked --manifest-path /home/xthintain/gitRepo/clarity-shell/apps/Cargo.toml` -> expected: exit `0`.
3. **Scenario 3 (Full Offline Test Suite)**: All existing checks (`6a`–`6w`, including `6l`, `6u`, `shellcheck`) plus new updater unit tests pass without network access.
   - Verified by: `PYTHONDONTWRITEBYTECODE=1 CLARITY_CHECK_HEADLESS=true bash /home/xthintain/gitRepo/clarity-shell/tests/check.sh` (and non-headless when inside Hyprland session) -> expected: exit `0` with `All checks passed.`.
4. **Scenario 4 (Security & Atomicity Invariants)**:
   - Tar extraction in `stage-archive` rejects `..`, absolute paths, escaping/chained symlinks, cycles, and special files via `_validate_tar_members`.
   - Remote downloads reject non-`https://` URLs, enforce streaming size caps, verify `sha256` digests when provided, and delete invalid temp files.
   - Live running user apps are staged to `<root>.staged` without clobbering, promoted atomically on next `clarity-app-launch` or explicit `apply-staged`, and can roll back to `.bak-*`.
