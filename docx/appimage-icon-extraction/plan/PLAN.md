# Technical Plan: AppImage Icon & Metadata Extraction Fix

## 1. Affected Files & Boundaries
- `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper`:
  - `image_dims()` (lines 410-431) and new ICO/raster dimension helpers
  - `convert_to_png_if_needed()` (lines 434-454) and new pure-Python ICO best-frame extractor
  - `extract_from_appimage()` (lines 480-564) and new ELF/SquashFS offset, superblock validator, `-lls` listing parser, in-memory symlink resolver, and Type 1 ISO9660 fallback helpers
  - `extract_adjacent_icons()` (lines 567-631), `extract_from_asar()` (lines 672-814), `inspect_archive()` (lines 1154-1357): ensure callers benefit from magic-based `image_dims()` and `convert_to_png_if_needed()` (especially extensionless `.DirIcon` and `.jpg`/`.webp`/`.ico`)
  - `cmd_install()` (lines 2136-2160): sniff `image_dims(chosen_icon)` and clean up `clarity-icon-conv-*` temp directory
- `/home/xthintain/gitRepo/clarity-shell/tests/check.sh`:
  - Add new regression test block(s) after line 2192 (before final `if (( FAIL ))` summary) using `PYTHONDONTWRITEBYTECODE=1 python3 - "$ROOT/scripts/clarity-desktop-helper" "$UT_DIR/..."` matching existing `check.sh` conventions.

## 2. Design Details & Contracts

### 2.1 ELF End Offset & SquashFS 4.0 Superblock Validation
- `_elf_candidate_offsets(path: Path) -> list[int]`:
  - Read 64-byte ELF header; return `[]` unless `head[:4] == b"\x7fELF"`.
  - Determine class (`head[4]`: `1` = ELF32, `2` = ELF64) and endianness (`head[5]`: `1` = `<`, `2` = `>`).
  - ELF64 (`len >= 64`): unpack `e_phoff` (`Q` @ 32), `e_shoff` (`Q` @ 40), `e_phentsize` (`H` @ 54), `e_phnum` (`H` @ 56), `e_shentsize` (`H` @ 58), `e_shnum` (`H` @ 60).
  - ELF32 (`len >= 52`): unpack `e_phoff` (`I` @ 28), `e_shoff` (`I` @ 32), `e_phentsize` (`H` @ 42), `e_phnum` (`H` @ 44), `e_shentsize` (`H` @ 46), `e_shnum` (`H` @ 48).
  - Collect unique positive offsets in priority order:
    1. `e_shoff + e_shentsize * e_shnum` (when `e_shoff > 0 and e_shentsize > 0 and e_shnum > 0`)
    2. `max(p_offset + p_filesz)` across `min(e_phnum, 128)` program headers (ELF64 `p_offset` @ +8 `Q`, `p_filesz` @ +32 `Q`; ELF32 `p_offset` @ +4 `I`, `p_filesz` @ +16 `I`)
    3. `max(sh_end, ph_end)` if both exist.
- `_is_valid_squashfs_superblock(sb: bytes, offset: int, file_size: int) -> bool`:
  - Require `len(sb) >= 96` and `0 <= offset < file_size`.
  - Magic `sb[0:4]`: `b"hsqs"` -> `<`, `b"sqsh"` -> `>`, else `False`.
  - Unpack fields at standard SquashFS 4.0 offsets:
    - `inodes` (`I` @ 4) > `0`
    - `block_size` (`I` @ 12) in `[4096, 1048576]` and `(block_size & (block_size - 1)) == 0`
    - `compression` (`H` @ 20) in `(1, 2, 3, 4, 5, 6)`
    - `block_log` (`H` @ 22) satisfies `(1 << block_log) == block_size`
    - `no_ids` (`H` @ 26) > `0`
    - `s_major` (`H` @ 28) == `4` and `s_minor` (`H` @ 30) == `0`
    - `bytes_used` (`Q` @ 40) satisfies `96 <= bytes_used <= file_size - offset`
- `find_squashfs_offset(path: Path) -> int | None`:
  - Test every ELF candidate offset directly via `f.seek(off)` + `f.read(96)`.
  - If none match, perform chunked 1 MiB scan with 96-byte overlap across `[elf_start, min(file_size, 16 MiB)]` (and if `elf_start > 0` found nothing, fallback scan `[0, min(file_size, 16 MiB)]`), checking *all* occurrences of `b"hsqs"` and `b"sqsh"` (advancing `pos = idx + 4` on false positives) against `_is_valid_squashfs_superblock()`.

### 2.2 Safe Targeted AppImage Listing, Symlink Resolution & Extraction
Verified against `unsquashfs version 4.6.1`:
- Listing command:
  - `[unsquashfs, "-o", str(offset), "-d", "", "-lls", str(path)]` (`timeout=15`, `check=False`).
  - Line parser regex:
    `r"^([bcdlps\-][rwxstST\-]{9})\s+\S+\s+(?:\d+|\d+,\s*\d+)\s+\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2}(?::\d{2})?\s+(.*)$"`
  - Strip leading `/` from remainder; skip empty root entry `""`.
  - Reject any path with `\0`, `\r`, `\n`, or `..` segments.
  - For `mode[0] == "l"`: split remainder on `" -> "` (`rsplit(" -> ", 1)` or `split(" -> ", 1)` — use `split(" -> ", 1)`), store `symlinks[rel_path] = target_str`.
  - For `mode[0] == "-"`: store `regular_files[rel_path] = size`.
- In-memory symlink resolution (`_resolve_appimage_target(rel_path, regular_files, symlinks, max_links=40) -> str | None`):
  - Resolve path segments step-by-step from AppDir root.
  - When a prefix matches `symlinks[cur]`:
    - Increment `expansions`; if `expansions > max_links` return `None` (cycle/depth guard).
    - Reject control chars (`\0`, `\r`, `\n`) in target.
    - If target starts with `/`, treat it as AppDir-root-relative (`resolved = []`, strip leading `/`) — safe because resolution is strictly in-memory against `regular_files` and never accesses host FS.
    - Otherwise expand target segments relative to current directory; if `..` pops an empty `resolved` list, return `None` (AppDir-root escape rejected).
  - Return normalized `target_rel` only if `target_rel in regular_files`.
- Target selection & extraction:
  - Identify `.desktop` regular files (depth 0 `*.desktop`, plus `usr/share/applications/*.desktop`, size `<= 256 * 1024`).
  - Extract `.desktop` files first (or alongside known icons if few, or in two fast targeted `unsquashfs` calls so `.desktop` `Icon=<name>` guides icon extraction!). Two-pass (`desktop` first, then `icons`) is clean and ensures `Icon=<name>` is known before choosing top icon candidates:
    - Pass 1: extract up to 6 `.desktop` regular files via `unsquashfs -f -q -n -no-xattrs -no-wildcards -d <target> -ef <ef_file> <path>` (with `ef_file` listing exact regular paths, sanitized against `\r`/`\n`/`\0`). Parse `Name`, `Icon`, `StartupWMClass`, `Comment`, `GenericName`, `Categories`, `Terminal` (preferring depth-0 `.desktop` with `Name`, fallback `usr/share/applications/*.desktop`).
    - Candidate icon discovery (regular files or symlinks resolving to regular files `32 <= size <= 8 * 1024 * 1024`, skipping `node_modules`, `.git`, `locales`, `resources/runtime`):
      1. `.DirIcon` -> bonus `520` (`"AppImage 内置图标 (.DirIcon)"`).
      2. Matches for `.desktop` `Icon=<val>` (exact rel path if `/` in `<val>`, or filename/stem match in root, `usr/share/icons/**`, `usr/share/pixmaps/**`) -> bonus `480` + path size hint bonus.
      3. Root-level icons (`depth == 0` with image suffix `.svg`/`.png`/`.ico`/`.webp`/`.jpg`/`.jpeg`) -> bonus `420`.
      4. `usr/share/icons/**` and `usr/share/pixmaps/**` icons -> bonus `360` + path size hint / stem match bonus, minus `300` penalty for `tray`/`symbolic`/`spinner`/`loading`/`splash`.
    - Pass 2: extract deduplicated top ~16 resolved regular icon target paths using `unsquashfs -f -q -n -no-xattrs -no-wildcards -d <target> -ef <ef_file> <path>`.
    - Before reading any extracted file `p`, verify `p.resolve().relative_to(extracted_root.resolve())` and `p.is_file()` (and not symlink).
    - Pass each extracted file through `convert_to_png_if_needed()` if `image_dims()` kind is in `("ico", "webp", "jpg")`, then verify `kind in ("svg", "png")` and emit candidate with `dst = out_dir / f"appimage-{len(candidates)}-{digest}.{kind}"`.
  - Fallback `resources/app.asar`:
    - If `len(candidates) == 0` and `"resources/app.asar"` is in `regular_files` with `size <= 120 * 1024 * 1024`, extract `"resources/app.asar"` into `tmp_dir / "asar-extract"` and call `extract_from_asar(asar_path, slug, out_dir)` (merging any missing `meta` fields).
  - Optional Type 1 ISO9660 AppImage fallback:
    - If `find_squashfs_offset()` returns `None`, check for Type 1 AppImage (`AI\x01` in ELF header or ISO9660 `CD001` at `0x8001`/`0x8801`/`0x9001`). If `bsdtar` (or `7z`) is present, list entries, filter safe paths + symlinks safely, extract `.desktop` / `.DirIcon` / icons into `tmp_dir`, and process through the exact same icon conversion and `relative_to(extracted_root.resolve())` guard.

### 2.3 Magic-Based `image_dims()`, Multi-Frame `.ico`, and `cmd_install()`
- `image_dims(path: Path) -> tuple[int, int, str]`:
  - Read prefix bytes (`head = f.read(4096)`).
  - 1. PNG: `head.startswith(PNG_SIG)` and `len(head) >= 24` -> `(w, h, "png")`.
  - 2. ICO: `head[:4] == b"\x00\x00\x01\x00"` -> inspect ICO directory (`_select_best_ico_frame(path.read_bytes())`) -> `(best_w, best_h, "ico")` (fallback `(128, 128, "ico")`).
  - 3. WebP: `head[:4] == b"RIFF" and head[8:12] == b"WEBP"` -> parse VP8X/VP8L/VP8 header dims if present, else `(128, 128, "webp")`.
  - 4. JPEG: `head[:3] == b"\xff\xd8\xff"` -> parse SOF marker dims if present within first 64 KiB, else `(128, 128, "jpg")`.
  - 5. SVG: strip UTF-8 BOM (`\xef\xbb\xbf`) and whitespace; if lowercased prefix starts with `<svg` or (`<?xml` / `<!doctype svg` and contains `<svg` followed by whitespace/`>`), read text (cap 512 KiB), call `parse_svg_dims(text)` -> `(w, h, "svg")`.
  - 6. Suffix fallback: `ext = path.suffix.lower().lstrip(".")`; if `ext == "svg"` read text & return `(w, h, "svg")`, else `(0, 0, ext or "png")`.
- `_select_best_ico_frame(data: bytes) -> tuple[int, int, int, bool, bytes] | None`:
  - Check `len(data) >= 22`, `data[:4] == b"\x00\x00\x01\x00"`, `count = struct.unpack("<H", data[4:6])[0]`, `1 <= count <= 64`, `len(data) >= 6 + count * 16`.
  - Iterate `i in range(count)`:
    - Unpack `<BBBBHHII`: `bw, bh, _cc, res, _planes, bpp, size, offset`.
    - Validate `size >= 16`, `offset >= 6 + count * 16`, `offset + size <= len(data)`.
    - `w = 256 if bw == 0 else bw`, `h = 256 if bh == 0 else bh`.
    - `frame = data[offset : offset + size]`.
    - `is_png = False`: if `frame.startswith(PNG_SIG)` and `len(frame) >= 33` and `frame[12:16] == b"IHDR"`: validate IHDR CRC and `b"IEND"` CRC (supporting `1 <= w <= 2048` so 16x16 PNG frames in ICO are also recognized cleanly), update `w, h` from IHDR, set `is_png = True`.
    - Rank tuple `(min(w, h), max(w, h), bpp, size)`; pick max.
- `convert_to_png_if_needed(src: Path, out_dir: Path, stem: str) -> Path | None`:
  - Detect actual kind via `_, _, kind = image_dims(src)`.
  - If `kind in ("png", "svg")`: return `src`.
  - If `kind not in ("ico", "webp", "jpg")`: return `None`.
  - For `kind == "ico"`:
    - Try `_select_best_ico_frame(src.read_bytes())`.
    - If valid and `is_png`: write `frame_bytes` directly to `out_dir / f"{stem}.png"` and return it (pure-Python, works even without ImageMagick).
    - Set `frame_idx = best_idx if best is not None else 0`.
  - For DIB `.ico` or `.webp`/`.jpg`:
    - Find `magick = shutil.which("magick") or shutil.which("convert")`; return `None` if unavailable.
    - Stage `src` to a clean temp input `tmp_conv / f"input.{kind}"` (via `shutil.copy2`) so ImageMagick never misparses extensionless names or `[` / `]` / `:` characters in `src`, run `[magick, f"{clean_in}[{frame_idx}]", "-resize", "256x256>", str(dst)]`, and always clean up `tmp_conv` in `finally:`.
- Caller updates (`extract_adjacent_icons`, `extract_from_asar`, `inspect_archive`, `cmd_install`):
  - Replace suffix-only checks (`ext in (".ico", ".webp")`, `ext not in (".svg", ".png")`) with `image_dims()` kind sniffing + `convert_to_png_if_needed()` so extensionless `.DirIcon` and `.jpg` icons work everywhere.
  - In `cmd_install()`, wrap `tmp_dir = Path(tempfile.mkdtemp(prefix="clarity-icon-conv-"))` in `try ... finally: shutil.rmtree(tmp_dir, ignore_errors=True)`.

## 3. Risks & Mitigations
| Risk | Impact | Mitigation | Enforced In |
| :--- | :--- | :--- | :--- |
| R-01: False-positive `hsqs` inside ELF static-pie runtime (`194183`) | `unsquashfs` fails, AppImage falls back to monogram SVG | Test ELF `sh_end`/`ph_end` first and validate 96-byte SquashFS 4.0 superblock on every candidate offset | T001, T002 |
| R-02: Symlink loop or `..` traversal inside AppImage / Type 1 ISO | Hang or arbitrary host file read outside `tmp_dir` | In-memory resolution with 40-hop limit, `..` root-escape rejection, extract regular targets only, verify `.resolve().relative_to(extracted_root.resolve())` | T001, T002 |
| R-03: Glob metacharacters (`*`, `?`, `[1]`) or leading `-` in AppImage icon paths | `unsquashfs` fails or expands unintended files | Pass `-no-wildcards -ef <extract_file>` to `unsquashfs` and reject control chars/newlines | T001, T002 |
| R-04: Multi-frame `.ico` picking 16x16 frame `[0]` or failing on extensionless/bracketed filenames | Blurry 16x16 icon or ImageMagick parse failure | Pure-Python ICO best-frame selector + PNG-in-ICO direct extraction + clean `input.{kind}` staging for `magick` | T001, T002 |
| R-05: Unpacking massive `resources/app.asar` (e.g. 237 MiB) or `resources/runtime` PNGs | Slow `inspect` or wrong runtime icon chosen | Exclude `node_modules`/`resources/runtime` during listing; only extract `app.asar` (`<= 120 MiB`) when zero icons were found | T001 |
| R-06: `clarity-icon-conv-*` temp directory leak in `cmd_install()` | `/tmp` accumulation on `.ico`/`.webp` installs | `try ... finally: shutil.rmtree(tmp_dir, ignore_errors=True)` | T001, T002 |

## 4. Execution Strategy & Wave Graph
- Wave 1: `T001` — Implement all fixes in `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper`.
- Wave 2: `T002` (depends on `T001`) — Add comprehensive regression tests in `/home/xthintain/gitRepo/clarity-shell/tests/check.sh`.
- Both waves have strictly single-file, disjoint `ownedPaths`.
