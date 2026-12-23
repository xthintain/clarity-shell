# T003: Scripts & Installer Fixes

- **Mode**: `EDIT`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `self`
- **Workspace**: `inherit`
- **Depends On**: `-`

## Goal
Fix the 2 P0 security defects (`T003-01`, `T003-02`) and 4 P1 defects (`T003-07`, `T003-06`, `T003-03`, `T003-04`) across `scripts/clarity-desktop-helper`, `scripts/clarity-autostart-helper`, and `install.sh`.

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/logic-audit-fixes/plan/PLAN.md`
- Relevant files:
  - `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper` (lines 509-532: AppImage `--appimage-extract` fallback; lines 854-1104: `list_tar_members`, `extract_archive_subset`, `extract_archive_full`; lines 1751-1806: `cmd_install` archive/dir modes)
  - `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-autostart-helper` (lines 402-492: `cmd_add`)
  - `/home/xthintain/gitRepo/clarity-shell/install.sh` (lines 488-502: `preflight_platform`; lines 504-550: `arch_packages`, `fedora_packages`; lines 920-930: `check_versions`; lines 3034-3038: `main` step exit handling)

## Owned Paths (Strict Scope)
- Allowed to modify:
  - `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper`
  - `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-autostart-helper`
  - `/home/xthintain/gitRepo/clarity-shell/install.sh`
- Forbidden / Non-goals:
  - Do not modify `tests/check.sh` (handled by `T006` in Wave 2).
  - Do not modify unrelated P2/P3 findings (`clarity-keybinds-helper`, `pkg`, `hypr/hyprland.lua`, `install.sh` `--retry-failed`, etc.).
  - Do not run `git commit`, `git push`, or alter remotes.

## Implementation Steps
1. **`scripts/clarity-desktop-helper` & `install.sh` (`T003-01` P0 AppImage RCE removal)**:
   - In `clarity-desktop-helper` (`extract_from_appimage`, lines 509-532), completely remove the fallback block that copies the ELF binary, `chmod(0o755)`s it, and executes `[str(exec_copy), "--appimage-extract", ...]`.
   - Keep only the `unsquashfs` extraction path above line 509; if `unsquashfs` is missing (`not unsquashfs`), do not execute the untrusted binary (emit a clear warning/note if appropriate, e.g. `notes.append(...)` if `notes` exists, or simply leave `extracted_root = None` so metadata/icon fall back cleanly).
   - In `install.sh`, add `squashfs-tools` to both `arch_packages()` (lines 504-525) and `fedora_packages()` (lines 527-550).
2. **`scripts/clarity-desktop-helper` (`T003-02` P0 tar validation & safe Python `tarfile` extraction)**:
   - Replace `tar -tvf` regex parsing in `list_tar_members(archive_path)` (lines 854-901) with pure Python `tarfile.open(archive_path, "r:*")` (keep existing dict fields `{name, norm, mode, size, is_file, is_dir, is_exec, is_link, link_target}` so `detect_tar_strip_prefix`, `select_archive_executables`, and `inspect_archive` keep working identically on valid `.tar.gz` archives such as `tests/check.sh` test `6l`).
   - Add a helper `_validate_tar_members(tf: tarfile.TarFile, staging_dir: Path) -> tuple[bool, str]` (or check inside `list_tar_members` / `extract_archive_full` / `extract_archive_subset`):
     - Reject any member with empty `_normalize_tar_member(ti.name)`, control chars (`\n`/`\r`/`\0`) if unsafe, or failing `_is_safe_tar_path(ti.name)` / `_is_safe_tar_path(norm)`.
     - Reject non-standard member types (`not (ti.isfile() or ti.isdir() or ti.issym() or ti.islnk())` — i.e., reject FIFOs, char/block devices).
     - Reject hardlinks (`ti.islnk()`) unless `ti.linkname` is validated relative to archive root (no leading `/`, no `..`, and target is a known regular file), OR reject hardlinks outright if unsafe; for `extract_archive_full`, validating both hardlinks (resolved from `staging_dir` root) and symlinks (`ti.issym()`) is required.
     - For symlinks (`ti.issym()`): reject absolute `ti.linkname` (`/` or `\`); compute `link_parent = (staging_dir / norm).parent`; check that no ancestor component of `link_parent` is a symlink escaping `staging_dir`, AND that `(link_parent / ti.linkname).resolve()` stays within `staging_dir.resolve()`, AND re-check chained symlinks by resolving symlink targets iteratively in-memory against the archive's symlink map (reject cycles or escapes before extracting anything!).
   - In `extract_archive_subset(archive_path, member_names, dst_dir)` (lines 1032-1057): remove the `tar -xf` subprocess branch completely; extract ONLY validated regular files (`ti.isfile()`) via Python `tarfile` (using `filter="data"` when supported, writing safely inside `dst_dir`).
   - In `extract_archive_full(archive_path, members, staging_dir)` (lines 1060-1103): remove the `tar -xf` subprocess branch completely; open with `tarfile.open(archive_path, "r:*")`, run the full `TarInfo` validation over `tf.getmembers()` (including chained symlink/hardlink/special-file checks), and then extract via `tf.extractall(path=staging_dir, filter="data")` (with `tarfile.data_filter` on Python 3.12+; if an older Python lacks `filter=`, only call `extractall` after the strict `TarInfo` validation passes — never extract unvalidated members).
3. **`scripts/clarity-desktop-helper` (`T003-07` P1 `dst_bin` validation & `dir` overlap check)**:
   - In `cmd_install` `archive` mode (lines 1768-1789):
     - Inside the `try:` block using `staging_dir`, compute `extract_root` and validate `cand_bin = (extract_root / rel_exec).resolve()` (`cand_bin.relative_to(extract_root.resolve())` and `cand_bin.is_file()`) **BEFORE** `if dst_root.exists(): shutil.rmtree(dst_root)` and `shutil.move(str(extract_root), str(dst_root))`.
     - If validation fails, call `jprint({"ok": False, "error": ...}, 1)` so `finally:` cleans up `staging_dir` while leaving any existing `dst_root` untouched.
     - After `shutil.move`, compute `dst_bin = (dst_root / rel_exec).resolve()`.
   - In `cmd_install` `dir` mode (lines 1790-1800):
     - Let `dst_res = dst_root.resolve()` and `src_res = src_parent.resolve()`.
     - If `dst_res != src_res`: check if `dst_res in src_res.parents` or `src_res in dst_res.parents` (i.e. `dst_res.is_relative_to(src_res)` or `src_res.is_relative_to(dst_res)`). If so, abort with `jprint({"ok": False, "error": "目标安装目录与源目录存在包含关系，已拒绝覆盖"}, 1)` **BEFORE** `shutil.rmtree(dst_root)`.
4. **`scripts/clarity-autostart-helper` (`T003-06` P1 systemd unit injection & escaping)**:
   - In `cmd_add` (lines 402-492):
     - Reject (via `jprint({"ok": False, "error": ...}, 1)`) any control characters `\r`, `\n`, `\0` in `name`, `icon`, `comment`, `exec_cmd`, and each parsed `token`.
     - Add a helper `_escape_systemd_arg(token: str) -> str` implementing `systemd.syntax(7)` for `ExecStart=` arguments:
       1. Escape `\` -> `\\` and `"` -> `\"` (for double-quoted arguments or when quoting is needed).
       2. Escape systemd specifiers `%` -> `%%` and `$` -> `$$` (to prevent specifier/env expansion in paths/URLs/args).
       3. Wrap the token in `"..."` whenever it is empty or contains whitespace, quotes, backslashes, or shell/systemd metacharacters (` \t"'\\;$%&|<>()[]{}*?~!#`).
       (Plain safe tokens without those chars also have `%` -> `%%` and `$` -> `$$`.)
     - Apply `_escape_systemd_arg` to `tokens` when building `formatted_exec` (lines 451-453).
5. **`install.sh` (`T003-03` & `T003-04`)**:
   - Line 3035-3037 (`T003-03`): Replace:
     ```bash
     if ! run_step "$sid" "$fn" "$desc" "$step_idx" "$total_steps"; then
         exit $?
     fi
     ```
     with:
     ```bash
     local rc=0
     run_step "$sid" "$fn" "$desc" "$step_idx" "$total_steps" || rc=$?
     if (( rc != 0 )); then
         exit "$rc"
     fi
     ```
   - Line 492 (`T003-04`): Append `|| true` inside `$(...)`:
     `repo_ver="$(LC_ALL=C pacman -Si "$pkg" 2>/dev/null | awk -F': *' '/^Version/{print $2; exit}' || true)"`
   - Lines 925 & 928 (`check_versions`, `T003-04`): Append `|| true` inside `$(...)` for `Hyprland --version` and `qs --version` pipelines so a failing command falls through to the explicit `die` check on line 936 rather than aborting silently via `pipefail`.

## Verification Gate
- `bash -n /home/xthintain/gitRepo/clarity-shell/install.sh` -> expected: exit `0`.
- `PYTHONDONTWRITEBYTECODE=1 python3 -c "import ast, sys; [ast.parse(open(p).read(), p) for p in sys.argv[1:]]" /home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper /home/xthintain/gitRepo/clarity-shell/scripts/clarity-autostart-helper` -> expected: exit `0`.
- Run existing unit tests `6k` (`clarity-autostart-helper`) and `6l` (`clarity-desktop-helper`) logic or `bash /home/xthintain/gitRepo/clarity-shell/tests/check.sh` (at minimum verify `clarity-autostart-helper` & `clarity-desktop-helper` pass; full `tests/check.sh` runs in Wave 2 `T006`).

## Blocker Policy
If blocked by missing dependencies, ambiguity, or failures outside owned paths, stop and return `STATUS: BLOCKED` with exact error output.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: list of absolute paths (or `none`)
- `SUMMARY`: 1–3 bullets with `file:line` references
- `VERIFICATION`: command(s), exit code, pass/fail summary
- `RISKS_OR_NOTES`: out-of-scope observations (untouched)
