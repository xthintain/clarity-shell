# T003: Remediate Round 1 Audit Findings (`R1-01`..`R1-14`) in `clarity-desktop-helper`

- **Mode**: `EDIT`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `self`
- **Workspace**: `inherit`
- **Depends On**: `T001, T002`

## Goal
Remediate all 14 Round 1 audit findings (`R1-01` through `R1-14`) plus the `cmd_install()` `SameFileError` guard in `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper`.

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Findings reference: `/home/xthintain/gitRepo/clarity-shell/docx/appimage-icon-extraction/runs/2027-01-01T02-51-00/review/round-1/FINDINGS.md`
- Plan reference: `/home/xthintain/gitRepo/clarity-shell/docx/appimage-icon-extraction/plan/PLAN.md`
- Relevant sections in `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper`:
  - `L420-463`: `_BSDTAR_LIST_RE`, `_select_best_ico_frame()`
  - `L523-624`: `image_dims()`, `convert_to_png_if_needed()`
  - `L627-647`: `parse_desktop_file()`
  - `L757-813`: `_scan_squashfs_range()`, `find_squashfs_offset()`
  - `L837-1078`: `_parse_squashfs_lls()`, `_collect_appimage_icon_targets()`, `_run_unsquashfs_extract()`
  - `L1095-1384`: `_parse_bsdtar_listing()`, `_parse_7z_slt_listing()`, `_safe_extracted_file()`, `_emit_appimage_icons()`, `_extract_appimage_iso()`, `extract_from_appimage()`
  - `L1427-1443`, `L1515-1623`, `L2080-2090`: `extract_adjacent_icons()`, `extract_from_asar()`, `inspect_archive()`
  - `L2200-2223`: `inspect_binary()` Step 3 static binary carving
  - `L2958-2986`: `cmd_install()` icon installation
- Verified host CLI flags:
  - `bsdtar 3.8.7`: escapes tcsh-style globs with `re.sub(r"([*?\[\]\\{}])", r"\\\1", p)` when passed after `--`.
  - `7z 26.06`: supports `7z l -slt -- <resolved_path>` and `7z x -y -spd -scsUTF-8 -o<dir> -i@<listfile> -- <resolved_path>` (`-spd` disables wildcards, `-scsUTF-8` sets UTF-8 listfile charset, `--` stops switches & `@listfile` parsing).
  - `ImageMagick 7.1.2-36` (`magick`): supports `-limit memory 128MiB -limit map 256MiB -limit disk 256MiB -limit width 4096 -limit height 4096 -limit time 8 <kind>:input.<kind>[<idx>] -resize 256x256> png:output.png` with `cwd=tmp_conv`.

## Owned Paths (Strict Scope)
- Allowed to modify:
  - `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper`
- Forbidden / Non-goals:
  - Do not modify `tests/check.sh`, `apps/clarity-settings`, `quickshell/`, `install.sh`, or `~/.local/bin/clarity-desktop-helper`.
  - Do not run `git commit`, `git push`, or alter remotes.

## Implementation Steps
1. **Bounded Regular-File Reader & Bounded Listing Subprocess Helper (`R1-06`, `R1-09`, `R1-12`)**:
   - Add `_read_regular_file_bounded(path: Path, max_bytes: int, follow_symlinks: bool = False) -> bytes | None`:
     - Open with `os.O_RDONLY | getattr(os, "O_CLOEXEC", 0)` (plus `os.O_NOFOLLOW` when `not follow_symlinks`).
     - `os.fstat(fd)`: require `stat.S_ISREG(st.st_mode)` and `0 <= st.st_size <= max_bytes`.
     - Read up to `max_bytes + 1` bytes in a loop; return `None` if total length `> max_bytes`.
   - Add `_run_bounded_capture(cmd: list[str], timeout: float = 15.0, max_bytes: int = 16 * 1024 * 1024) -> tuple[int, str]`:
     - Launch `subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, env={**os.environ, "LC_ALL": "C"})`.
     - Stream `stdout` via `selectors.DefaultSelector` with wall-clock deadline (`timeout`) and byte cap (`max_bytes`); if timeout or `max_bytes` is exceeded, kill + reap process and return `(-1, "")`.
     - Decode captured bytes as UTF-8 (`errors="replace"`).
2. **Harden `_safe_extracted_file()` & `parse_desktop_file()` (`R1-09`)**:
   - In `_safe_extracted_file(extracted_root: Path, rel_path: str)`: walk every path component from `extracted_root` down to `rel_path`, rejecting if any intermediate directory or leaf is a symlink (`cur.is_symlink()`), and verify `cand.is_file()` and `cand.resolve().relative_to(extracted_root.resolve())`.
   - Update `parse_desktop_file(path: Path)` to use `_read_regular_file_bounded(path, 256 * 1024, follow_symlinks=True)` (or `follow_symlinks=False`? Wait: `parse_desktop_file` is also called on system `/usr/share/applications/*.desktop` in `cmd_list`/`find_conflicts` which may be symlinks, so default `follow_symlinks=True` while `_safe_extracted_file` already guarantees no symlink components for AppImage!).
3. **Strict `image_dims()` & XML-Comment SVG Sniffing (`R1-02`, `R1-05`)**:
   - Validate PNG strictly: require `head.startswith(PNG_SIG)`, `len(head) >= 24`, `head[12:16] == b"IHDR"`, and `w > 0 and h > 0`.
   - Fix SVG sniffing:
     - Strip UTF-8 BOM safely via `head.removeprefix(b"\xef\xbb\xbf").lstrip(b" \t\r\n")`.
     - Strip leading XML prolog / comments / doctype (`<?xml ...?>`, `<!-- ... -->`, `<!DOCTYPE ...>`, whitespace) in a bounded prefix before checking `re.match(rb"^<svg[\s>]", stripped)` so extensionless SVG `.DirIcon` files starting with `<!-- ... -->` are detected.
     - Remove the blind `if ext == "svg":` fallback and remove `return (0, 0, ext or "png")`; return `(0, 0, "unknown")` whenever content does not match a valid image signature or has invalid dimensions.
   - Read bounded headers/files via `_read_regular_file_bounded(..., follow_symlinks=True)` in `image_dims()` (`65536` bytes for magic, up to `8 MiB` for ICO, `512 KiB` for SVG).
   - Ensure `_emit_appimage_icons()`, `extract_adjacent_icons()`, `extract_from_asar()`, `inspect_archive()`, and `cmd_install()` require `kind in ("svg", "png")` and (for `"png"`) `w > 0 and h > 0`, and use `_read_regular_file_bounded()` instead of unbounded `p.read_bytes()`.
4. **Pure-Python ICO Validation, DIB `BITMAPINFOHEADER` Repackaging, & Hardened `convert_to_png_if_needed()` (`R1-07`, `R1-11`)**:
   - Update `_select_best_ico_frame(data: bytes)`:
     - Keep PNG-in-ICO validation via `parse_png_at(..., min_dim=1, max_dim=2048, max_ratio=None)`.
     - For non-PNG frames, validate DIB `BITMAPINFOHEADER`: `len(frame) >= 40`, `bi_size = struct.unpack("<I", frame[0:4])[0] >= 40`, `bi_w, bi_h = struct.unpack("<ii", frame[4:12])` with `bi_w > 0 and bi_h != 0`, `bi_planes == 1`, `bi_bpp in (1, 4, 8, 16, 24, 32)`. Reject invalid non-PNG frames instead of falling through.
     - For a winning DIB frame, repackage it into a standalone 1-entry `.ico` payload (`b"\x00\x00\x01\x00\x01\x00"` + 16-byte `ICONDIRENTRY` with `offset=22` + `frame`) so `magick` always reads scene `[0]` without index drift!
   - Update `convert_to_png_if_needed(src: Path, out_dir: Path, stem: str)`:
     - Read `src` with `_read_regular_file_bounded(src, 8 * 1024 * 1024, follow_symlinks=True)` (so non-regular files and `> 8 MiB` files are rejected before staging).
     - Write validated input bytes (repackaged 1-entry `.ico` for DIB ICO, or bounded `src_bytes` for `.webp`/`.jpg`) to `tmp_conv / f"input.{kind}"`.
     - Run `magick` / `convert` with `cwd=str(tmp_conv)` and explicit relative coder args + `-limit` resource caps:
       `[magick, "-limit", "memory", "128MiB", "-limit", "map", "256MiB", "-limit", "disk", "256MiB", "-limit", "width", "4096", "-limit", "height", "4096", "-limit", "time", "8", f"{kind}:input.{kind}[0]", "-resize", "256x256>", "png:output.png"]`.
5. **Fix `_scan_squashfs_range()` Stride & Boundary Clamping (`R1-10`)**:
   - In `_scan_squashfs_range()`:
     - Clamp `read_len = min(_SQUASHFS_CHUNK_SIZE + 96, file_size - pos)` so superblocks starting in `[end - 95, end - 1]` are read in full, while keeping `search_limit = min(len(chunk) - 96, end - pos - 1)`.
     - Advance `scan = idx + 1` on false-positive magic hits so overlapping `b"hsqsh"` is not skipped.
6. **Harden Listing Parsers, `unsquashfs`, `_extract_appimage_iso()`, & `.desktop` `Icon=` Matching (`R1-01`, `R1-04`, `R1-06`, `R1-12`, `R1-14`)**:
   - In `_parse_squashfs_lls()`, `_parse_bsdtar_listing()`, and `_parse_7z_slt_listing()`: track `seen_conflicts: set[str]` so any duplicate/conflicting path (especially regular vs symlink or duplicate entries) is removed from both `regular_files` and `symlinks`.
   - Pass `str(path.resolve())` to `unsquashfs`, `bsdtar`, and `7z` (with `--` before archive path in `7z`), and use `_run_bounded_capture()` (`LC_ALL=C`, 16 MiB cap) for all three listing commands.
   - In `_extract_appimage_iso()`:
     - Escape glob metacharacters in `bsdtar` extraction (`re.sub(r"([*?\[\]\\{}])", r"\\\1", p)`).
     - Use `[sevenz, "x", "-y", "-spd", "-scsUTF-8", f"-o{extracted_root}", f"-i@{lf}", "--", str(path.resolve())]` for `7z` extraction.
   - In `_collect_appimage_icon_targets()`:
     - Normalize `desktop_icon` by stripping quotes, repeated `./`, and leading `/`.
     - Preserve dotted names like `com.example.App` (only strip suffix when `Path(desktop_icon_norm).suffix.lower() in _ICON_EXTS`).
     - When `desktop_icon_has_slash` is true, allow matching non-skipped relative paths anywhere inside the AppDir (e.g. `resources/custom-icon.png` or `resources/custom-icon` + `_ICON_EXTS`), not only root or `usr/share/{icons,pixmaps}`.
     - Also allow extensionless exact filename matches for `.desktop` `Icon=`.
7. **Gate Step 3 Carving in `inspect_binary()` (`R1-03`)**:
   - At `inspect_binary()` L2216, only run static carving for `kind_code == "appimage"` when `not ai_cands` (`if (kind_code in ("elf", "pe") or (kind_code == "appimage" and not ai_cands)) and st.st_size <= MAX_SCAN_BYTES:`).
8. **Harden `extract_from_asar()` Unpacked Entries & Eliminate `PREVIEW_CACHE` Orphans (`R1-08`, `R1-13`)**:
   - In `extract_from_asar()` `_read_entry()` for `"unpacked": true`: validate `rel_path` via `_sanitize_appimage_rel_path(rel_path)`, check no symlink components between `unpacked_root` and `up` (and `up.resolve().relative_to(unpacked_root.resolve())`), and read via `_read_regular_file_bounded(up, 4 * 1024 * 1024)`.
   - In `extract_adjacent_icons()`, `extract_from_asar()`, and `inspect_archive()`: stage/convert icons in a `TemporaryDirectory` (cleaned up in `finally:`) and write only the final accepted icon into `out_dir` (`PREVIEW_CACHE`), leaving zero `adj-*`, `asar-raw-*`, `asar-conv-*`, or `tar-conv-*` orphans.
9. **`cmd_install()` `SameFileError` Guard (`INFO`)**:
   - In `cmd_install()` L2973/L2979, guard `shutil.copy2(actual, icon_dst)` with `if actual.resolve() != icon_dst.resolve():`.

## Verification Gate
- `python3 -m py_compile /home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper` -> expected: exit `0`
- `python3 /home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper inspect /home/xthintain/Downloads/deepseek-harness-0.4.0-rc.2-linux-x86_64.AppImage` -> expected: exit `0`, `"ok": true`, `"name": "DeepSeek Harness"`, `"wmClass": "deepseek-harness"`, `"category": "Development"`, `"selectedIcon"` points to 1024x1024 PNG (`"source": "appimage"`)

## Blocker Policy
If blocked by missing dependencies, permissions, ambiguity, or failures outside owned paths, stop and return `STATUS: BLOCKED` with exact error output.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: list of absolute paths (or `none`)
- `SUMMARY`: 1–3 bullets with `file:line` references
- `VERIFICATION`: command(s), exit code, pass/fail summary
- `RISKS_OR_NOTES`: out-of-scope observations (untouched)
