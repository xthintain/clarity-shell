# T002: Add AppImage, `.DirIcon`, and `.ico` Regression Tests

- **Mode**: `EDIT`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `self`
- **Workspace**: `inherit`
- **Depends On**: `T001`

## Goal
Add comprehensive regression tests in `/home/xthintain/gitRepo/clarity-shell/tests/check.sh` covering ELF decoy-`hsqs` offset discovery, SquashFS superblock validation, AppImage symlinked `.DirIcon` + `.desktop` `Icon=` extraction, symlink loop/escape guards, extensionless `.DirIcon` SVG/ICO handling, multi-frame `.ico` best-frame extraction, and `cmd_install()` `.ico` temp-dir cleanup.

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/appimage-icon-extraction/plan/PLAN.md`
- Relevant sections in `/home/xthintain/gitRepo/clarity-shell/tests/check.sh`:
  - lines 613-698 (`6i. clarity-desktop-helper` ELF test)
  - lines 818-919 (`6l. clarity-desktop-helper` tarball/`app.asar` test)
  - lines 1353-1521 (`6u. clarity-desktop-helper` security tests using `importlib.machinery.SourceFileLoader`)
  - lines 2175-2199 (tail of `tests/check.sh` where new unit test `6za.` or `6aa.` should be inserted before `if (( FAIL )); then`)

## Owned Paths (Strict Scope)
- Allowed to modify:
  - `/home/xthintain/gitRepo/clarity-shell/tests/check.sh`
- Forbidden / Non-goals:
  - Do not modify `scripts/clarity-desktop-helper`, `apps/clarity-settings`, `quickshell/`, `install.sh`, or `~/.local/bin/clarity-desktop-helper`.
  - Do not run `git commit`, `git push`, or alter remotes.

## Implementation Steps
1. Add a new test section in `/home/xthintain/gitRepo/clarity-shell/tests/check.sh` (right after test `6z.` before the final `echo` / `if (( FAIL ))` block), running `PYTHONDONTWRITEBYTECODE=1 python3 - "$ROOT/scripts/clarity-desktop-helper" "$UT_DIR/appimage-ico-ut" <<'PYEOF'`.
2. **Test Case 1 — ELF Decoy `hsqs` & SquashFS 4.0 Superblock Validation**:
   - Load `clarity-desktop-helper` via `importlib.machinery.SourceFileLoader` (with `sys.dont_write_bytecode = True`).
   - Construct a synthetic ELF64 binary with valid section/program headers whose runtime payload contains decoy `b"hsqs"` bytes + bogus fields, followed at `e_shoff + e_shentsize * e_shnum` by a valid SquashFS 4.0 superblock (or real `mksquashfs` payload when `mksquashfs`/`unsquashfs` are installed).
   - Assert `_is_valid_squashfs_superblock` rejects the decoy and `find_squashfs_offset` returns the exact real offset.
3. **Test Case 2 — AppImage Symlinked `.DirIcon`, `.desktop` `Icon=`, and `resources/app.asar` Fallback**:
   - Guard `mksquashfs` + `unsquashfs` availability (using `shutil.which`). When available (as in this environment):
     - Build a synthetic AppImage (ELF64 stub + `mksquashfs` SquashFS) containing:
       - `demo.desktop` (`Name=Demo App`, `Icon=demo-app`, `StartupWMClass=demo-app`, `Categories=Development;`)
       - `usr/share/icons/hicolor/512x512/apps/demo-app.png` (512x512 PNG)
       - `.DirIcon` -> symlink to `usr/share/icons/hicolor/512x512/apps/demo-app.png`
       - `resources/runtime/noise_32.png` (32x32 noise icon that must NOT outrank `.DirIcon` or pollute selection)
       - An icon path with brackets e.g. `weird[1].png` or similar edge case if applicable.
     - Run `clarity-desktop-helper inspect` and assert `"ok": True`, `"name": "Demo App"`, `"wmClass": "demo-app"`, `"category": "Development"`, `"selectedIcon"` is the extracted 512x512 PNG (`"source": "appimage"`, NOT `"generated"`).
     - Also build a second synthetic AppImage with no `.DirIcon`/root/`usr/share/icons` icons but with `resources/app.asar` containing `icon.png` + `package.json`, and assert `inspect` falls back to `extract_from_asar()` and extracts `icon.png`.
4. **Test Case 3 — Symlink Escape & Loop Guard**:
   - Unit-test the in-memory AppImage `-lls` parser and `_resolve_appimage_target()` against:
     - `..` escaping above AppDir root (`a/../../etc/passwd`) -> returns `None`.
     - Symlink cycle (`a -> b`, `b -> a`) -> returns `None` cleanly without hanging.
     - Valid chained relative and AppDir-root-leading-`/` symlinks -> resolves to regular file target.
5. **Test Case 4 — Extensionless `.DirIcon` (SVG & ICO) and Multi-Frame `.ico`**:
   - Test `image_dims()` on extensionless `.DirIcon` containing SVG XML (`<?xml ...><svg viewBox="0 0 64 64">...`) -> returns `(64, 64, "svg")`.
   - Test `image_dims()` and `convert_to_png_if_needed()` on a multi-frame `.ico` (frame 0 = 16x16 PNG, frame 1 = 256x256 PNG) and an extensionless `.DirIcon` containing that `.ico` -> selects the 256x256 frame (NOT 16x16 `[0]`) and outputs a 256x256 PNG.
   - If `magick` or `convert` is present, also test a multi-frame DIB/BMP `.ico` (16x16 frame 0 + 64x64 frame 1) with brackets in filename (`bad[name]`) -> converts frame 1 (64x64) to PNG cleanly.
6. **Test Case 5 — `cmd_install()` `.ico` + Temp-Dir Cleanup**:
   - Run `clarity-desktop-helper install` with `--icon-path` pointing to a multi-frame `.ico` (and verify with `TMPDIR` scoped to a sub-tempdir under `$UT_DIR/appimage-ico-ut/tmp`), asserting:
     - Installed icon in `hicolor/256x256/apps/<desktop_id>.png` is the 256x256 PNG frame.
     - Zero leftover `clarity-icon-conv-*` directories remain in `TMPDIR` after `install` finishes.

## Verification Gate
- `bash -n /home/xthintain/gitRepo/clarity-shell/tests/check.sh` -> expected: exit `0`
- `CLARITY_CHECK_HEADLESS=true /home/xthintain/gitRepo/clarity-shell/tests/check.sh` -> expected: exit `0`, all checks pass including the new AppImage/ICO regression suite

## Blocker Policy
If blocked by missing dependencies, permissions, ambiguity, or failures outside owned paths, stop and return `STATUS: BLOCKED` with exact error output.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: list of absolute paths (or `none`)
- `SUMMARY`: 1–3 bullets with `file:line` references
- `VERIFICATION`: command(s), exit code, pass/fail summary
- `RISKS_OR_NOTES`: out-of-scope observations (untouched)
