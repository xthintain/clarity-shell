# T001: Implement `clarity-updater` Engine & Systemd User Timer

- **Mode**: `EDIT`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `self`
- **Workspace**: `inherit`
- **Depends On**: `-`

## Goal
Create the pure Python 3 stdlib `scripts/clarity-updater` CLI/daemon engine and its daily `system/clarity-update-check.{service,timer}` systemd user units.

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/app-updater/plan/PLAN.md`
- Relevant files:
  - `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper` (lines 671-705: Electron ASAR `package.json` header parsing; lines 1761-1995: `.desktop` `X-Clarity-*` fields; invoked via subprocess for `stage-archive`, `apply-staged`, `rollback`)
  - `/home/xthintain/gitRepo/clarity-shell/system/clarity-session.target` & `/home/xthintain/gitRepo/clarity-shell/system/clarity-wm-rebuild.service` (systemd user unit style conventions)

## Owned Paths (Strict Scope)
- Allowed to modify / create:
  - `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-updater`
  - `/home/xthintain/gitRepo/clarity-shell/system/clarity-update-check.service`
  - `/home/xthintain/gitRepo/clarity-shell/system/clarity-update-check.timer`
- Forbidden / Non-goals:
  - Do not modify `scripts/clarity-desktop-helper`, `scripts/clarity-app-launch`, `install.sh`, `tests/check.sh`, or any Rust/QML files.
  - Do not auto-upgrade system packages (`dnf5`/`dnf`/`pacman`), kernel, Qt, or Hyprland in `check`.
  - Do not use `shell=True`, external pip libraries, or naive `tar` extraction.
  - Do not run `git commit`, `git push`, or alter remotes.

## Implementation Steps
1. Create executable `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-updater` (`#!/usr/bin/env python3`, `chmod 755`):
   - **Paths & overrides** (see `PLAN.md` §2.1):
     - `CLARITY_UPDATER_CONFIG` or `${XDG_CONFIG_HOME:-~/.config}/clarity/updates.json`
     - `CLARITY_UPDATER_STATE_DIR` or `${XDG_STATE_HOME:-~/.local/state}/clarity` (`updates-status.json`, `updater-fail-count`, `updater-notified.json`)
     - `CLARITY_UPDATER_CACHE_DIR` or `${XDG_CACHE_HOME:-~/.cache}/clarity/updates`
     - `CLARITY_DESKTOP_HELPER` or sibling `clarity-desktop-helper` -> `~/.local/bin/clarity-desktop-helper` -> `shutil.which("clarity-desktop-helper")`
   - **Version comparison (`parse_version`, `compare_versions`)**:
     - Strip leading `v`/`V`, strip `+build` metadata (e.g., `1.19.0+65` -> `1.19.0`, `0.9.6+2026121510` -> `0.9.6`), strip trailing numeric RPM release `-\d+(?:\.[a-z0-9_]+)*$` (e.g., `2.6.0-1` -> `2.6.0`), and compare numeric segments + optional pre-release tags (`-rc1 < 1.0.0`).
   - **Installed version detectors**:
     - `antigravity-hub` / Electron dir: inspect `<install_root>/resources/app.asar` (`struct.unpack("<IIII", ...)` -> `files["package.json"]`) for `"version"`; fallback to `X-Clarity-Version` in `.desktop`. Never read `<install_root>/version` (which is Electron runtime version `44.9.1`).
     - RPM apps: `rpm -q --qf '%{VERSION}-%{RELEASE}\n' <rpm_name>` (argv list).
     - `desktop-helper` managed apps: `clarity-desktop-helper list` or `.desktop` `X-Clarity-Version`.
   - **Adapters** (all HTTP uses `urllib.request` with strict `https://` scheme check before request and on final redirected URL `resp.geturl()`):
     - `antigravity-hub`: GET `releases_url` (`https://antigravity-hub-auto-updater-974169037036.us-central1.run.app/releases`), sort/pick newest entry `{"version", "execution_id"}`, build tarball URL from `tarball_template` (`https://storage.googleapis.com/antigravity-public/antigravity-hub/{version}-{execution_id}/linux-x64/Antigravity.tar.gz`).
     - `github-release`: GET `https://api.github.com/repos/{repo}/releases/latest` (follows HTTP 301 e.g. `chen08209/FlClash` -> `concord-net/FlClash`), match `assets` by `asset_regex`, extract `sha256` from asset `digest` (`"sha256:<hex>"`) or companion `.sha256` asset if present.
     - `http-manifest`: GET HTTPS JSON `{version, url, sha256?}` (validate `url` is `https://`).
     - `system-pkg`: check `dnf5 check-upgrade --quiet` / `dnf check-upgrade --quiet` (exit code `100` = upgrades available, `0` = none) or `checkupdates` / `pacman -Qu`; return upgrade count and highlighted packages (e.g., `google-chrome-stable`) without modifying the system.
     - `flatpak`: if `flatpak` exists, run `flatpak remote-ls --updates --columns=application,version` (read-only).
     - `local-downloads`: scan `downloads_dir` (`~/Downloads`) for newer versioned archives/RPMs matching managed `slug` / `id`.
     - `clarity-git`: check `clarity_repo` (`git fetch --quiet` + `git rev-list --count HEAD..@{u}`); handle missing upstream/detached HEAD gracefully.
   - **Download & verification (`download_verified`)**:
     - Reject any non-`https://` URL.
     - Stream in 64 KiB chunks to `NamedTemporaryFile(dir=cache_dir, delete=False)` while computing SHA256 and enforcing `max_download_bytes` (default 512 MiB).
     - Verify SHA256 whenever expected hash is provided; unlink temp file on mismatch, size overflow, or network error.
   - **Subcommands** (all emit JSON matching `PLAN.md` §2.4):
     - `check [--json] [--quiet] [--auto-stage] [--only ID]`: runs enabled checks (`pin` skipped with `"pinned"`), merges live staged/backup info, atomically writes `<state_dir>/updates-status.json`. With `--auto-stage`, stages ONLY `user-app` entries whose `policy == "auto-stage"` via `clarity-desktop-helper stage-archive`. Tracks `updater-fail-count` and sends deduplicated normal-urgency `notify-send` only on newly discovered updates or at failure counts `3, 10, 17, ...`. Exits `0` in `--quiet` mode even on transient upstream failures.
     - `status`: reads `updates-status.json` (or synthesizes skeleton from `updates.json`) and refreshes live `.staged` / `.bak-*` / installed version state from disk without hitting network.
     - `upgrade <id|--all> [--yes]`: for `user-app` tarballs, downloads verified archive -> calls `clarity-desktop-helper stage-archive` -> calls `clarity-desktop-helper apply-staged` (stays staged cleanly if app is currently running, exit `0` with `action: "staged"`). For `rpm-app`, downloads verified RPM -> runs `pkexec dnf5 upgrade -y <rpm>` (or `dnf` / `pacman -U`). For `system`, runs `pkexec dnf5 upgrade -y` (or `dnf` / `pacman -Syu`). For `flatpak`, runs `flatpak update -y`. For `clarity-git`, runs `<clarity_repo>/install.sh --update` (if `--yes` or interactive).
     - `apply-staged <slug|--all>` and `rollback <id>`: delegate to `clarity-desktop-helper apply-staged` / `rollback` and refresh cached `updates-status.json` on success.
     - `set-policy <id> <check-only|auto-stage|pin>`: atomically updates `updates.json` (and refreshes status entry if cached).
     - `init-config [--merge]` & `config`: writes/merges auto-detected defaults (`antigravity`, `flclash`, `localsend`, `clash-verge`, `system`, `flatpak` if installed, `clarity-shell`) without clobbering existing user entries/policies.
2. Create `/home/xthintain/gitRepo/clarity-shell/system/clarity-update-check.service`:
   - `[Unit]` `Description=Clarity Shell App Update Check`, `After=network-online.target`, `Wants=network-online.target`
   - `[Service]` `Type=oneshot`, `ExecStart=%h/.local/bin/clarity-updater check --quiet --auto-stage`, `Nice=10`, `IOSchedulingClass=idle`
3. Create `/home/xthintain/gitRepo/clarity-shell/system/clarity-update-check.timer`:
   - `[Unit]` `Description=Daily Clarity Shell App Update Check`
   - `[Timer]` `OnCalendar=daily`, `RandomizedDelaySec=1h`, `Persistent=true`
   - `[Install]` `WantedBy=timers.target`

## Verification Gate
- `PYTHONDONTWRITEBYTECODE=1 python3 -m py_compile /home/xthintain/gitRepo/clarity-shell/scripts/clarity-updater` -> exit `0`
- `test -x /home/xthintain/gitRepo/clarity-shell/scripts/clarity-updater` -> exit `0`
- `CLARITY_UPDATER_CONFIG=$(mktemp -d)/updates.json CLARITY_UPDATER_STATE_DIR=$(mktemp -d) PYTHONDONTWRITEBYTECODE=1 /home/xthintain/gitRepo/clarity-shell/scripts/clarity-updater init-config && /home/xthintain/gitRepo/clarity-shell/scripts/clarity-updater status` -> valid JSON with `"ok": true`
- `systemd-analyze verify` (if available on user units or syntax check) on `system/clarity-update-check.{service,timer}` -> no unit syntax errors

## Blocker Policy
If blocked by missing dependencies, permissions, ambiguity, or failures outside owned paths, stop and return `STATUS: BLOCKED` with exact error output.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: list of absolute paths
- `SUMMARY`: 1–3 bullets with `file:line` references
- `VERIFICATION`: command(s), exit code, pass/fail summary
- `RISKS_OR_NOTES`: out-of-scope observations (untouched)
