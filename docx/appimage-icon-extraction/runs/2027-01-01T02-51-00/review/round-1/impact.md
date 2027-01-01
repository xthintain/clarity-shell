# Round 1 Audit — Impact & Related-Code

- **Auditor**: `Gemini Helium (High)` (`1d33f89a-98a6-4773-bac2-0623d7995750`)
- **Verdict**: `ISSUES_FOUND`

```text
VERDICT: ISSUES_FOUND
LENS: Impact & Related-Code
FILES_INSPECTED:
- /home/xthintain/gitRepo/clarity-shell/docx/appimage-icon-extraction/runs/2027-01-01T02-51-00/review/round-1/diff.patch
- /home/xthintain/gitRepo/clarity-shell/docx/appimage-icon-extraction/plan/SPEC.md
- /home/xthintain/gitRepo/clarity-shell/docx/appimage-icon-extraction/plan/PLAN.md
- /home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper
- /home/xthintain/gitRepo/clarity-shell/tests/check.sh
- /home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/pages_managers.rs
- /home/xthintain/gitRepo/clarity-shell/scripts/clarity-updater
- /home/xthintain/gitRepo/clarity-shell/scripts/clarity-app-launch
- /home/xthintain/gitRepo/clarity-shell/install.sh

FINDINGS:
- TEMP_ID: 1
  SEVERITY: MEDIUM
  LOCATION: /home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper:2215-2223
  TITLE: Step 3 static binary carving runs unconditionally for AppImages <= 160 MiB, causing score inversion and bypassing AppImage skip/penalty rules
  EVIDENCE: |
    `inspect_binary()` labels Step 3 `# 3. Static binary carving (ELF / PE / AppImage fallback)`,
    but guards it only with `if kind_code in ("elf", "pe", "appimage") and st.st_size <= MAX_SCAN_BYTES:`
    without checking whether `extract_from_appimage()` already found icons (`not ai_cands` / `not candidates`).
    (DeepSeek Harness did not hit this only because its file size is 411,680,540 bytes > 160 MiB.)
    For any compact Type 2 AppImage (or uncompressed SquashFS / Type 1 ISO9660 AppImage) <= 160 MiB:
    1. It reads the entire binary (up to 160 MiB) into RAM and writes `carved-png-*`/`carved-svg-*`/`carved-ico-*` into `out_dir`.
    2. It bypasses `_is_skipped_appimage_path()` (`node_modules`, `.git`, `locales`, `resources/runtime`) and the `-300` penalty for `tray`/`symbolic`/`spinner`/`loading`/`splash`.
    3. Verified empirically via `score_icon()`:
       - `score_icon(128, 128, "svg", source_bonus=200) == 1472`
       - `score_icon(1024, 1024, "png", source_bonus=520) == 1468` (`.DirIcon` 1024×1024 or 512×512 PNG!)
       - `score_icon(256, 256, "png", source_bonus=520) == 1404`
       - `score_icon(128, 128, "png", source_bonus=420) == 1272`
       - `score_icon(64, 64, "png", source_bonus=520) == 1204` vs `score_icon(512, 512, "png", source_bonus=260) == 1208`
       So a single carved 128×128 `<svg>` from the runtime or excluded assets literally outscores even a 1024×1024 `.DirIcon` PNG, and a carved 512×512 PNG outscores a 64×64 `.DirIcon` PNG.
  RECOMMENDED_FIX: Gate AppImage carving in `inspect_binary()` so Step 3 runs for `kind_code == "appimage"` only when `not ai_cands` (e.g., `if (kind_code in ("elf", "pe") or (kind_code == "appimage" and not ai_cands)) and st.st_size <= MAX_SCAN_BYTES:`).

- TEMP_ID: 2
  SEVERITY: LOW
  LOCATION: /home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper:1428
  TITLE: Leftover intermediate conversion files written to PREVIEW_CACHE (`out_dir`) in adjacent/asar/archive callers
  EVIDENCE: |
    Unlike `_emit_appimage_icons()` (line 1193), which converts into a cleaned-up `tmp_dir`, the other updated callers write intermediates directly into `out_dir` (`PREVIEW_CACHE/<hash>`) and then copy to a second final filename without removing the intermediate:
    - `extract_adjacent_icons()` (`scripts/clarity-desktop-helper:1428,1440-1442`): writes `adj-{i}-{digest}.png`, copies to `adjacent-{i}-{digest}.png`, leaves `adj-*.png` orphaned.
    - `extract_from_asar()` (`scripts/clarity-desktop-helper:1609-1622`): writes `asar-raw-{i}-{digest}{ext}` and `asar-conv-{i}-{digest}.png`, copies to `asar-{i}-{digest}.{kind}`, leaves both orphaned (even when rejected at line 1618 for `w < 24 or h < 24`).
    - `inspect_archive()` (`scripts/clarity-desktop-helper:2081,2087-2089`): writes `tar-conv-{i}-{digest}.png`, copies to `tar-{i}-{digest}.png`, leaves `tar-conv-*.png` orphaned.
    This pattern pre-existed for `.ico`/`.webp`, and this change expands it to `.jpg`/`.jpeg` and extensionless `.DirIcon` via `_ICON_EXTS` and magic-based `raw_kind` sniffing.
  RECOMMENDED_FIX: Convert into a temporary directory (or unlink intermediate `raw_path`/`actual` once copied to `dst`, as `_emit_appimage_icons()` already does).

- TEMP_ID: 3
  SEVERITY: LOW
  LOCATION: /home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper:1235-1242
  TITLE: `_extract_appimage_iso()` runs `bsdtar -tvf` without `LC_ALL=C`, making `_BSDTAR_LIST_RE` fragile to localized date formats
  EVIDENCE: |
    Empirically on this host (`zh_CN.UTF-8`), `bsdtar -tvf` emits localized dates (`-rw-r--r--  0 0      0           5 12月 31  1969 app.desktop`).
    `_BSDTAR_LIST_RE` (lines 423-425) requires `Month Day YearOrTime` (`\S+\s+\d+\s+[\d:]+`). While `zh_CN` happens to match `\S+ \d+ [\d:]+`, other common locales/formats fail to match (verified against `_BSDTAR_LIST_RE`):
    - `31 Dez  2019` (German day-before-month) -> FAIL
    - `1 Jan 2020` (day-before-month) -> FAIL
    - `2020年 1月 1日` / `12月 31日 2019` (Japanese / Chinese with 日) -> FAIL
    - `2026-01-01 12:34` (ISO date) -> FAIL
    When `bsdtar` outputs such a format, `_parse_bsdtar_listing()` returns empty `regular_files`, causing `_extract_appimage_iso()` to silently fall back to `7z` or return no icons/metadata.
  RECOMMENDED_FIX: Pass `env={**os.environ, "LC_ALL": "C"}` when invoking `bsdtar -tvf` (and optionally `unsquashfs -lls` for consistency).

INFO_NOTES:
- Scope / `ownedPaths`: `git status --short` confirms only `scripts/clarity-desktop-helper`, `tests/check.sh`, and `docx/appimage-icon-extraction/` were modified/added.
- Contract & caller compatibility verified across `apps/clarity-settings/src/pages_managers.rs`, `scripts/clarity-updater`, `scripts/clarity-app-launch`, `install.sh`, and existing tests.
- `tests/check.sh:2349`: Case 2a/2b skipped silently if `mksquashfs`/`unsquashfs` absent.
- `scripts/clarity-desktop-helper:549`: `lstrip` vs `removeprefix(b"\xef\xbb\xbf")`.
- `scripts/clarity-desktop-helper:1182-1196`: multiple reads of extracted icon file.
```
