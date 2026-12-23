# T002: Extend `clarity-desktop-helper` & `clarity-app-launch` with Stage/Apply/Rollback

- **Mode**: `EDIT`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `self`
- **Workspace**: `inherit`
- **Depends On**: `-`

## Goal
Add `.desktop` version/update metadata plus atomic `stage-archive`, `apply-staged`, and `rollback` subcommands to `clarity-desktop-helper`, and hook `clarity-app-launch` to auto-apply pending staged updates before launching Clarity-managed apps.

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/app-updater/plan/PLAN.md`
- Relevant files:
  - `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper`:
    - lines 865-975 (`_validate_tar_members`)
    - lines 1006-1108 (`detect_tar_strip_prefix`, `select_archive_executables`)
    - lines 1135-1151 (`extract_archive_full`)
    - lines 1675-1682 (`refresh_desktop_caches`)
    - lines 1761-2041 (`cmd_install`, `cmd_list`, `cmd_remove` — note `$HOME` containment check at lines 2026-2029)
    - lines 2043-2100 (`main` argparse wiring)
  - `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-app-launch`:
    - lines 96-139 (`_parse_desktop_file`)
    - lines 514-542 (`cmd_launch`)
    - lines 711-737 (`main`)

## Owned Paths (Strict Scope)
- Allowed to modify:
  - `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper`
  - `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-app-launch`
- Forbidden / Non-goals:
  - Do not break existing `inspect`, `install`, `list`, `remove` JSON schemas or `tests/check.sh` checks (`6i`, `6l`, `6r`, `6u`).
  - Do not replace `_validate_tar_members` or `extract_archive_full` with shell `tar`.
  - Do not touch `scripts/clarity-updater`, `install.sh`, `tests/check.sh`, or UI files.
  - Do not run `git commit`, `git push`, or alter remotes.

## Implementation Steps
1. In `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper`:
   - Extend `install` parser & `cmd_install`:
     - Add optional flags `--app-version` (default `""`), `--update-kind` (default `""`), `--update-source` (default `""`).
     - When non-empty, write `X-Clarity-Version=...`, `X-Clarity-Update-Kind=...`, `X-Clarity-Update-Source=...` to the `.desktop` entry.
     - Include `"version"`, `"updateKind"`, `"updateSource"` in `cmd_install` result `"entry"` dict.
   - Extend `cmd_list`:
     - Expose `"version"`, `"updateKind"`, `"updateSource"`, plus `"hasStaged"` (`bool`), `"stagedVersion"` (`str`), and `"backups"` (`list[str]`) derived from `<installed_root>.staged.meta.json` and `<installed_root>.bak-*` on disk.
   - Add shared helpers:
     - `_is_managed_root_safe(root_p: Path) -> bool`: verifies `root_p` resolves inside `Path.home().resolve()` with `len(rel.parts) >= 2` (matching `cmd_remove` safety rule).
     - `_is_app_running(installed_root: Path, installed_binary: Path | None) -> bool`: iterates `/proc/[0-9]*/exe`, `os.path.realpath`, returns `True` if any live exe matches `installed_binary.resolve()` or lies inside `installed_root.resolve()`.
     - `_update_desktop_keys(desktop_path: Path, updates: dict[str, str]) -> None`: atomically (`tmp` + `os.replace`) updates/appends keys in `[Desktop Entry]` preserving existing lines and `0644` permissions.
   - Add subcommand `stage-archive --slug SLUG --archive PATH [--new-version V] [--archive-exec REL]`:
     - Reads `APPS_DIR / f"clarity-app-{slug}.desktop"`, requires `X-Clarity-Managed=true` and safe `X-Clarity-Installed-Root`.
     - Validates `archive` via `is_tar_archive`, `list_tar_members`, and `extract_archive_full` (reusing `_validate_tar_members`!).
     - Strips `detect_tar_strip_prefix(members)`, resolves executable (`--archive-exec`, or `installed_binary.relative_to(installed_root)` if applicable, or `select_archive_executables`), verifies `cand_bin` stays within `extract_root` and sets `+x`.
     - Moves `extract_root` to `<installed_root>.staged` (removing any stale `.staged` first) and atomically writes `<installed_root>.staged.meta.json` (`slug`, `newVersion`, `oldVersion`, `relExec`, `archivePath`, `stagedAt`).
     - Emits `{"ok": True, "slug": slug, "stagedPath": ..., "metaPath": ..., "newVersion": ..., "relExec": ...}`.
   - Add subcommand `apply-staged --slug SLUG`:
     - Validates `.desktop`, safe `installed_root`, and existence of `<installed_root>.staged`.
     - Checks `_is_app_running`; if running, emits `{"ok": False, "busy": True, "slug": slug, "error": "应用正在运行，已保留暂存更新待重启后生效"}` and exits `2`.
     - Moves `<installed_root>` -> `<installed_root>.bak-<old_ver_sanitized>` (or timestamp if empty/duplicate), prunes older `.bak-*` keeping at most 2 newest backups, moves `<installed_root>.staged` -> `<installed_root>`, removes `.staged.meta.json`, updates `X-Clarity-Version` (and `X-Clarity-Installed-Binary`/`Exec`/`TryExec` if `relExec` changed) in `.desktop`, calls `refresh_desktop_caches()`, emits `{"ok": True, "slug": slug, "applied": True, "oldVersion": ..., "newVersion": ..., "installedRoot": ..., "backupPath": ...}`.
   - Add subcommand `rollback --slug SLUG`:
     - Validates `.desktop`, safe `installed_root`, checks `_is_app_running` (exit `2`, `busy: True` if running), finds newest `<installed_root>.bak-*`, swaps atomically via temporary dir in `installed_root.parent`, updates `X-Clarity-Version` in `.desktop`, calls `refresh_desktop_caches()`, emits `{"ok": True, "slug": slug, "restoredFrom": ..., "version": ...}`.
2. In `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-app-launch`:
   - In `_parse_desktop_file`: also populate `"xClarityManaged": fields.get("X-Clarity-Managed", "").lower() == "true"`, `"xClaritySlug": fields.get("X-Clarity-Slug", "")`, `"xClarityInstalledRoot": fields.get("X-Clarity-Installed-Root", "")`.
   - In `cmd_launch`: before `argv, extra_env = parse_exec_command(entry)`:
     - If `entry.get("xClarityManaged")` and `entry.get("xClaritySlug")` and `entry.get("xClarityInstalledRoot")`:
       - If `Path(entry["xClarityInstalledRoot"] + ".staged").exists()`:
         - Locate `clarity-desktop-helper` (`CLARITY_DESKTOP_HELPER` env -> sibling `Path(__file__).with_name("clarity-desktop-helper")` -> `~/.local/bin/clarity-desktop-helper` -> `shutil.which("clarity-desktop-helper")`).
         - Run `[helper, "apply-staged", "--slug", entry["xClaritySlug"]]` with `timeout=10.0`, `check=False`, suppressing stdout/stderr.
         - If `returncode == 0`, re-parse `entry["path"]` via `_parse_desktop_file` so any updated `Exec`/`TryExec` is used before `_spawn_and_monitor`. Never block or fail launch if `apply-staged` returns non-zero (e.g., another instance running).

## Verification Gate
- `PYTHONDONTWRITEBYTECODE=1 python3 -m py_compile /home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper /home/xthintain/gitRepo/clarity-shell/scripts/clarity-app-launch` -> exit `0`
- Existing `tests/check.sh` subtests (`6i`, `6l`, `6r`, `6u`) pass without regression.

## Blocker Policy
If blocked by missing dependencies, permissions, ambiguity, or failures outside owned paths, stop and return `STATUS: BLOCKED` with exact error output.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: list of absolute paths
- `SUMMARY`: 1–3 bullets with `file:line` references
- `VERIFICATION`: command(s), exit code, pass/fail summary
- `RISKS_OR_NOTES`: out-of-scope observations (untouched)
