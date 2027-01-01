# Specification: AppImage Icon & Metadata Extraction Fix

## 1. Goal
Fix AppImage icon/logo and desktop metadata extraction (including Type 2 ELF+SquashFS offset detection, symlinked `.DirIcon`/`.desktop` `Icon=` resolution, extensionless `.DirIcon` magic sniffing, multi-frame `.ico` and raster conversion, and `cmd_install` temp cleanup) in `scripts/clarity-desktop-helper`, and add comprehensive regression tests in `tests/check.sh`.

## 2. Scope
### In Scope
- `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper`:
  - ELF32/ELF64 section/program-header end detection + SquashFS 4.0 superblock validation (`hsqs`/`sqsh`, `4:0`, block size/log, compression, `inodes`, `bytes_used`), eliminating false-positive `b"hsqs"` hits inside the ELF runtime binary.
  - Optional Type 1 ISO9660 AppImage fallback via `bsdtar`/`7z` when no SquashFS superblock is found.
  - Safe in-memory AppImage listing (`unsquashfs -o <offset> -d "" -lls`) and symlink resolution (cycle/depth limit, root-escape guard), followed by targeted `-no-wildcards -ef` extraction of regular files only (`.desktop`, `.DirIcon` target, `.desktop` `Icon=<name>` targets, root icons, `usr/share/icons/**`, `usr/share/pixmaps/**`, excluding `node_modules` / `resources/runtime`, plus `resources/app.asar` `<= 120 MiB` fallback when no icons are found).
  - Magic-byte sniffing in `image_dims()` (PNG, ICO, WebP, JPEG, SVG) so extensionless files like `.DirIcon` are accurately typed and sized.
  - Pure-Python best-frame `.ico` parser (selecting highest resolution, tie-broken by bpp and payload size, with direct PNG-in-ICO extraction) and clean temp-filename `magick`/`convert` conversion for DIB `.ico`, `.webp`, and `.jpg` icons.
  - Fix `cmd_install()` to sniff icon kind via `image_dims()` and clean up `clarity-icon-conv-*` temp directories.
- `/home/xthintain/gitRepo/clarity-shell/tests/check.sh`:
  - Automated regression tests covering ELF decoy-`hsqs` offset detection, SquashFS superblock validation, AppImage `.DirIcon` symlink + `.desktop` `Icon=` extraction (pure-Python + `mksquashfs` integration), symlink loop/escape rejection, extensionless `.DirIcon` SVG/ICO handling, multi-frame `.ico` best-frame selection, and `cmd_install` `.ico` + temp-dir cleanup.

### Explicit Non-Goals
- Do NOT modify `apps/clarity-settings` (Rust UI), `quickshell/`, `install.sh`, or any other production scripts.
- Do NOT modify or overwrite existing files in `/home/xthintain/gitRepo/clarity-shell/docx/` outside `/home/xthintain/gitRepo/clarity-shell/docx/appimage-icon-extraction/`.
- Do NOT modify `~/.local/bin/clarity-desktop-helper` in Tier 2 or Tier 3 tasks (Tier 1 handles deployment/final verification).

## 3. Acceptance Scenarios & Convergence Gates
1. **Scenario 1 (Python Syntax Check)**: `scripts/clarity-desktop-helper` compiles cleanly with no syntax errors.
   - Verified by: `python3 -m py_compile /home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper` -> expected: exit `0`.
2. **Scenario 2 (Real AppImage Inspection — DeepSeek Harness)**: Given `/home/xthintain/Downloads/deepseek-harness-0.4.0-rc.2-linux-x86_64.AppImage` (ELF static-pie runtime with decoy `hsqs` bytes at offset `194183` and real SquashFS 4.0 superblock at `944632`, symlinked `/.DirIcon -> usr/share/icons/hicolor/1024x1024/apps/deepseek-harness.png`, and `/deepseek-harness.desktop`), when inspected, it extracts the real 1024x1024 PNG icon and `.desktop` metadata instead of falling back to the generated monogram SVG.
   - Verified by: `python3 /home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper inspect /home/xthintain/Downloads/deepseek-harness-0.4.0-rc.2-linux-x86_64.AppImage` -> expected: exit `0`, JSON with `"ok": true`, `"name": "DeepSeek Harness"`, `"wmClass": "deepseek-harness"`, `"category": "Development"`, `"selectedIcon"` pointing to extracted PNG (`"source": "appimage"`, `"width": 1024`, `"height": 1024`, NOT `"generated"`).
3. **Scenario 3 (Regression Suite in `tests/check.sh`)**: All existing checks and newly added AppImage/ICO/extensionless-`.DirIcon` regression tests pass.
   - Verified by: `CLARITY_CHECK_HEADLESS=true /home/xthintain/gitRepo/clarity-shell/tests/check.sh` (note: `tests/check.sh:8,25` checks `== "true"` for headless skips; also confirm `CLARITY_CHECK_HEADLESS=1 /home/xthintain/gitRepo/clarity-shell/tests/check.sh` if desktop binaries are present) -> expected: exit `0`, `All checks passed.`
