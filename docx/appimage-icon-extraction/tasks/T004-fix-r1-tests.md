# T004: Expand Regression Tests (`R1-15`) in `tests/check.sh`

- **Mode**: `EDIT`
- **Author Model**: `Gemini Hydrogen (High)`
- **Executor Model**: `Gemini Helium (High)`
- **TypeName**: `self`
- **Workspace**: `inherit`
- **Depends On**: `T003`

## Goal
Expand regression test `6za.` in `/home/xthintain/gitRepo/clarity-shell/tests/check.sh` to cover all Round 1 remediation fixes (`R1-15`) plus `tempfile.tempdir` clearing and explicit skip logging.

## Context
- Workspace: `/home/xthintain/gitRepo/clarity-shell`
- Findings reference: `/home/xthintain/gitRepo/clarity-shell/docx/appimage-icon-extraction/runs/2027-01-01T02-51-00/review/round-1/FINDINGS.md`
- Relevant section in `/home/xthintain/gitRepo/clarity-shell/tests/check.sh`:
  - lines 2194-2505: test `6za.`
- Host tools verified available: `mksquashfs 4.6.1`, `unsquashfs 4.6.1`, `magick 7.1.2-36`, `bsdtar 3.8.7`, `7z 26.06`, `genisoimage` / `mkisofs`.

## Owned Paths (Strict Scope)
- Allowed to modify:
  - `/home/xthintain/gitRepo/clarity-shell/tests/check.sh`
- Forbidden / Non-goals:
  - Do not modify `scripts/clarity-desktop-helper`, `apps/clarity-settings`, `quickshell/`, `install.sh`, or `~/.local/bin/clarity-desktop-helper`.
  - Do not run `git commit`, `git push`, or alter remotes.

## Implementation Steps
Expand test `6za.` in `/home/xthintain/gitRepo/clarity-shell/tests/check.sh` (keeping `PYTHONDONTWRITEBYTECODE=1`) to test every Round 1 fix:
1. **ELF32 & Overlapping / Boundary-Straddling SquashFS Scans (`R1-10`)**:
   - Construct a synthetic ELF32 stub (`EI_CLASS = 1`) and assert `_elf_candidate_offsets()` returns exact ELF32 end offset and `find_squashfs_offset()` locates the superblock.
   - Test `_scan_squashfs_range()` with overlapping `b"hsqsh"` where `b"hsqs"` at `pos` is a decoy and `b"sqsh"` at `pos + 1` is a valid BE superblock.
   - Test boundary-straddling superblock starting at `end - 40` inside a file larger than `end`, asserting `_scan_squashfs_range(f, 0, end, file_size)` still finds it.
2. **`.desktop` `Icon=` Variants & Compact AppImage Non-Inversion (`R1-03`, `R1-04`)**:
   - Test `_collect_appimage_icon_targets()` and end-to-end AppImage `inspect` for:
     - Reverse-DNS `Icon=com.example.App`
     - Leading `./` (`Icon=./my-app`)
     - Relative path outside `usr/share/{icons,pixmaps}` (`Icon=resources/custom-icon.png`)
   - Test compact AppImage (`<= 160 MiB`) containing a valid `.DirIcon` PNG plus an embedded `<svg ...>` inside the ELF/SquashFS payload: assert `inspect` does NOT run raw carving and keeps `.DirIcon` as `selectedIcon` (no score inversion).
3. **XML-Comment SVG `.DirIcon`, Corrupt `.DirIcon` Rejection & `app.asar` Fallback, WebP/JPEG Dims (`R1-02`, `R1-05`)**:
   - Test `image_dims()` on extensionless `.DirIcon` starting with UTF-8 BOM + `<!-- license header -->` before `<svg viewBox="0 0 64 64">` -> `(64, 64, "svg")`.
   - Test `image_dims()` on corrupt non-image `.DirIcon` and corrupt `.svg` file -> `(0, 0, "unknown")` (never `(0, 0, "png")` or `(128, 128, "svg")`).
   - Build a synthetic AppImage with a corrupt `.DirIcon` (garbage bytes) + valid `resources/app.asar` -> assert `inspect` rejects corrupt `.DirIcon` and falls back to `extract_from_asar()`.
   - Test `image_dims()` on valid minimal WebP (`VP8L` or `VP8X`) and JPEG (`SOF0`) bytes -> exact `(w, h, "webp")` and `(w, h, "jpg")`.
4. **Corrupt ICO + DIB-After-Corrupt-Frame Conversion (`R1-11`, `R1-07`)**:
   - Build a 2-entry ICO where entry 0 is corrupt/truncated (invalid size/offset) and entry 1 is a valid 64x64 DIB -> assert `_select_best_ico_frame()` selects it and `convert_to_png_if_needed()` converts it cleanly via `magick` to a 64x64 PNG without scene-index drift.
   - Build an ICO with a corrupt non-DIB/non-PNG payload -> assert `_select_best_ico_frame()` rejects it (`None`).
5. **Type 1 ISO Listing Conflicts & Wildcard Guards (`R1-01`, `R1-12`, `R1-14`)**:
   - Unit-test `_parse_bsdtar_listing()` and `_parse_7z_slt_listing()` duplicate/conflicting regular-vs-symlink rejection (plus `_parse_squashfs_lls()` duplicate conflict rejection).
   - If `mkisofs` or `genisoimage` and `bsdtar` / `7z` are available, build a minimal ISO9660 Type 1 AppImage (`weird[1].png` + `.desktop` + `.DirIcon`) and test `_extract_appimage_iso()` extracts `weird[1].png` safely without glob expansion (and log explicitly if ISO tooling is absent).
6. **`app.asar` Unpacked Traversal Guard (`R1-08`)**:
   - Test `extract_from_asar()` with an entry having `"unpacked": true` and `../outside.png` (or symlink escape inside `app.asar.unpacked`) -> assert outside file is never read.
7. **Temp Cleanup & Cache Orphan Check (`R1-13`, `INFO`)**:
   - Inside the `TMPDIR` scoping block (L2470), clear `tempfile.tempdir = None` before and in `finally:` so `tempfile` honors `os.environ["TMPDIR"]`.
   - Assert zero leftover `clarity-appimage-*`, `clarity-img-conv-*`, `clarity-icon-conv-*` dirs in `scoped_tmp` after `inspect` (including failure paths) and `install`, and zero orphaned `adj-*`, `asar-raw-*`, `asar-conv-*`, `tar-conv-*` files inside `PREVIEW_CACHE`.
   - Log explicitly (`print("INFO: skipping ...")`) whenever optional external tools (`mksquashfs`/`unsquashfs`, `magick`/`convert`, `mkisofs`/`genisoimage`) are absent instead of silently skipping.

## Verification Gate
- `bash -n /home/xthintain/gitRepo/clarity-shell/tests/check.sh` -> expected: exit `0`
- `CLARITY_CHECK_HEADLESS=true /home/xthintain/gitRepo/clarity-shell/tests/check.sh` -> expected: exit `0`, `All checks passed.`

## Blocker Policy
If blocked by missing dependencies, permissions, ambiguity, or failures outside owned paths, stop and return `STATUS: BLOCKED` with exact error output.

## Required Return Format
- `STATUS`: `DONE` | `FAILED` | `BLOCKED`
- `CHANGED_FILES`: list of absolute paths (or `none`)
- `SUMMARY`: 1–3 bullets with `file:line` references
- `VERIFICATION`: command(s), exit code, pass/fail summary
- `RISKS_OR_NOTES`: out-of-scope observations (untouched)
