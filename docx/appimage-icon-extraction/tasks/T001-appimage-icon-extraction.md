# T001: Fix AppImage, `.DirIcon`, and `.ico` Icon & Metadata Extraction

- **Mode**: `EDIT`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `self`
- **Workspace**: `inherit`
- **Depends On**: `-`

## Goal
Fix AppImage offset detection, safe symlink-resolved targeted extraction, magic-based `image_dims()`, multi-frame `.ico`/raster conversion, and `cmd_install()` icon detection and temp-dir cleanup in `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper`.

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/appimage-icon-extraction/plan/PLAN.md`
- Relevant sections in `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper`:
  - lines 168-408: `score_icon`, `parse_png_at`, `carve_pngs`, `parse_svg_dims`, `carve_svgs`, `carve_icos`
  - lines 410-455: `image_dims()`, `convert_to_png_if_needed()`
  - lines 457-565: `parse_desktop_file()`, `extract_from_appimage()`
  - lines 567-632: `extract_adjacent_icons()`
  - lines 672-814: `extract_from_asar()`
  - lines 1154-1357: `inspect_archive()`
  - lines 1360-1472: `inspect_binary()`
  - lines 2127-2161: `cmd_install()` icon installation
- Verified host tooling:
  - `unsquashfs version 4.6.1` supports `-o <bytes>`, `-d ""`, `-lls`, `-f`, `-q`, `-n`, `-no-xattrs`, `-no-wildcards`, `-ef <extract_file>`
  - `ImageMagick 7.1.2-36` (`magick`) supports `input.ico[<idx>] -resize 256x256> out.png`
  - `bsdtar 3.8.7` / `7z 26.06` available for optional Type 1 ISO9660 AppImage fallback

## Owned Paths (Strict Scope)
- Allowed to modify:
  - `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper`
- Forbidden / Non-goals:
  - Do not modify `tests/check.sh`, `apps/clarity-settings`, `quickshell/`, `install.sh`, or `~/.local/bin/clarity-desktop-helper`.
  - Do not run `git commit`, `git push`, or alter remotes.

## Implementation Steps
1. **ELF + SquashFS 4.0 Superblock Offset Discovery**:
   - Add `_elf_candidate_offsets(path: Path) -> list[int]` parsing ELF32/ELF64 `e_shoff + e_shentsize * e_shnum` and max program-header `p_offset + p_filesz`.
   - Add `_is_valid_squashfs_superblock(sb: bytes, offset: int, file_size: int) -> bool` validating `hsqs`/`sqsh`, `s_major == 4`, `s_minor == 0`, power-of-two `block_size` in `[4096, 1048576]` matching `1 << block_log`, `inodes > 0`, `no_ids > 0`, `compression in (1..6)`, and `96 <= bytes_used <= file_size - offset`.
   - Add `find_squashfs_offset(path: Path) -> int | None` testing ELF candidate offsets first, then chunked 1 MiB scan (with 96-byte overlap, up to 16 MiB) validating every `b"hsqs"`/`b"sqsh"` hit.
2. **Safe Targeted AppImage Listing, Symlink Resolution & Extraction**:
   - Add `-lls` parser (`unsquashfs -o <offset> -d "" -lls <path>`) building `(regular_files, symlinks)` maps while rejecting `\0`/`\r`/`\n` and `..` segments.
   - Add in-memory symlink resolver `_resolve_appimage_target()` with 40-hop loop limit, AppDir-root-relative handling for leading `/` targets, and rejection of `..` escaping AppDir root.
   - Extract `.desktop` files (`*.desktop` at root and `usr/share/applications/*.desktop`) via `-f -q -n -no-xattrs -no-wildcards -d <target> -ef <ef_file>` and parse metadata (`Name`, `Icon`, `StartupWMClass`, `Comment`, `GenericName`, `Categories`, `Terminal`).
   - Rank & deduplicate resolved regular icon targets (`.DirIcon` bonus `520`, `.desktop` `Icon=<name>` bonus `480`, root icons bonus `420`, `usr/share/icons/**` & `usr/share/pixmaps/**` bonus `360`; skip `node_modules`, `.git`, `locales`, `resources/runtime`, files `< 32` B or `> 8 MiB`), extract top candidates with `-no-wildcards -ef`, validate `(p.resolve()).relative_to(extracted_root.resolve())`, convert non-PNG/SVG icons via `convert_to_png_if_needed()`, and emit candidates.
   - Add fallback: if zero icons extracted and `resources/app.asar` (`<= 120 MiB`) exists, extract it and invoke `extract_from_asar()`.
   - Add optional Type 1 ISO9660 fallback via `bsdtar`/`7z` when `find_squashfs_offset()` returns `None` and binary has `AI\x01` or `CD001`.
3. **Magic-Based `image_dims()` & Multi-Frame `.ico` / Raster Conversion**:
   - Update `image_dims()` to sniff content magic first (PNG IHDR, ICO directory best-frame dims, WebP, JPEG, SVG XML/`<svg`, then suffix fallback) so extensionless `.DirIcon` works for all formats.
   - Implement pure-Python `_select_best_ico_frame()` choosing highest resolution (tie-break: highest bpp, largest payload) and extracting embedded PNG frames directly without ImageMagick.
   - Update `convert_to_png_if_needed()` to use `image_dims()` kind, pure-Python PNG-in-ICO extraction, and clean temp `input.{kind}` staging with `[best_idx]` when invoking `magick`/`convert` for DIB `.ico`, `.webp`, and `.jpg`.
   - Update `extract_adjacent_icons()`, `extract_from_asar()`, and `inspect_archive()` to sniff `image_dims()` and convert any non-`("svg", "png")` icon (including extensionless `.DirIcon` and `.jpg`).
4. **Fix `cmd_install()` Icon Detection & Temp Leak**:
   - Replace `chosen_icon.suffix.lower()` with `_, _, kind = image_dims(chosen_icon)` and convert non-`("svg", "png")` icons inside a `try ... finally: shutil.rmtree(tmp_dir, ignore_errors=True)` block.

## Verification Gate
- `python3 -m py_compile /home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper` -> expected: exit `0`
- `python3 /home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper inspect /home/xthintain/Downloads/deepseek-harness-0.4.0-rc.2-linux-x86_64.AppImage` -> expected: exit `0`, `"ok": true`, `"name": "DeepSeek Harness"`, `"wmClass": "deepseek-harness"`, `"category": "Development"`, `"selectedIcon"` is extracted PNG (`"source": "appimage"`, `"width": 1024`, `"height": 1024`)

## Blocker Policy
If blocked by missing dependencies, permissions, ambiguity, or failures outside owned paths, stop and return `STATUS: BLOCKED` with exact error output.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: list of absolute paths (or `none`)
- `SUMMARY`: 1–3 bullets with `file:line` references
- `VERIFICATION`: command(s), exit code, pass/fail summary
- `RISKS_OR_NOTES`: out-of-scope observations (untouched)
