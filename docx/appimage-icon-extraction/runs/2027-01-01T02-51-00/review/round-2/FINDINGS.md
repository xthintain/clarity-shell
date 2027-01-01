# Code Review Audit Findings — Round 2

- **Run ID**: `2027-01-01T02-51-00`
- **Round**: `2`
- **Diff Snapshot**: `./diff.patch` (plus `./delta.patch`)
- **Reviewers**:
  - `Round 2 Correctness & Edge Cases Auditor` (`caa46cee-b01a-4e42-95a0-226b874068d4`): `ISSUES_FOUND` (`./correctness.md`)
  - `Round 2 Impact & Related-Code Auditor` (`98001e6b-463e-4529-871d-8597adf289c0`): `PASS` (`./impact.md`)
  - `Round 2 Security, Reliability & Quality Auditor` (`a6acadb5-52fd-4873-b4fe-c968b2ca0d75`): `ISSUES_FOUND` (`./security-quality.md`)
- **Prior Round Verification**: All 15 Round 1 findings (`R1-01`..`R1-15`) + `INFO` items `VERIFIED_FIXED`.
- **Round Result**: `ISSUES_FOUND` (0 `CRITICAL`, 0 `HIGH`, 1 `MEDIUM`, 5 `LOW`, 0 `DISMISSED_FALSE_POSITIVE`, 0 `BLOCKED`)

## Triaged Findings
All 6 findings below were independently verified against actual source code by Tier 1.

| ID | Severity | Status | File:Line | Lens | Issue & Evidence | Remediation Target |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| R2-01 | `MEDIUM` | `OPEN` | `scripts/clarity-desktop-helper:510,1497-1505,1526-1557` | Security / Correctness | `LC_ALL=C` causes `bsdtar -tvf` to octal-escape non-ASCII UTF-8 filenames (`应用.png` -> `\345\272\224\347\224\250.png`), breaking extraction under `_escape_bsdtar_glob()`, and `bsdtar -xf` / `7z x` run under inherited locale instead of matching listing locale. Use `C.UTF-8` (falling back to `C` if unavailable) across `_run_bounded_capture()`, `bsdtar -xf`, and `7z` (plus `-sccUTF-8` on `7z l -slt`). | Round 2 Helper Fixer (Template D) |
| R2-02 | `LOW` | `OPEN` | `scripts/clarity-desktop-helper:512,528-533,791,1307,1526,1544` | Security / Reliability | `_run_bounded_capture()` creates `DefaultSelector` and calls `proc.stdout.fileno()` before `try:` (leaking `proc`/`stdout` on `OSError`), and non-interactive subprocesses (`_run_bounded_capture`, `convert_to_png_if_needed`, `_run_unsquashfs_extract`, `bsdtar -xf`, `7z x`) omit `stdin=subprocess.DEVNULL`. | Round 2 Helper Fixer (Template D) |
| R2-03 | `LOW` | `OPEN` | `scripts/clarity-desktop-helper:666` | Correctness | `_parse_webp_dims()` checks `len(head) < 30` at the top, making the `VP8L` `len(head) >= 25` check unreachable and rejecting valid 25-29 byte lossless WebP files. Change top guard to `len(head) < 25`. | Round 2 Helper Fixer (Template D) |
| R2-04 | `LOW` | `OPEN` | `scripts/clarity-desktop-helper:600-608` | Correctness | `_strip_xml_prologue()` uses naive `find(b"]")` / `find(b">")` inside `<!DOCTYPE ...>`, failing on internal subsets containing comments (`<!-- [note] -->`) or quoted strings (`<!ENTITY rb "]">`). Replace with quote/comment/bracket-depth scanner. | Round 2 Helper Fixer (Template D) |
| R2-05 | `LOW` | `OPEN` | `scripts/clarity-desktop-helper:688-719,743-745` | Correctness / Security | `image_dims()` returns `(128, 128, "jpg")` for any corrupt/truncated file starting with `\xff\xd8\xff` (e.g. `b"\xff\xd8\xffGARBAGE"`), allowing `cmd_install()` to write a corrupt path into `.desktop` `Icon=`. Return `(0, 0, "unknown")` on malformed/short JPEG streams; only keep `(128, 128, "jpg")` when a valid 64 KiB prefix truncated mid-marker stream before SOF. | Round 2 Helper Fixer (Template D) |
| R2-06 | `LOW` | `OPEN` | `tests/check.sh:2639-2685,2729-2732` | Quality / Correctness | `Case 5` gives `.DirIcon` and `weird[1].png` identical bytes (`iso_bracket_png`) and does not assert `weird1.png` decoy exclusion; also add regression tests for UTF-8 ISO filename (`应用.png`), unpadded 25-byte `VP8L`, `DOCTYPE` internal-subset comment/quote SVG, corrupt `\xff\xd8\xffGARBAGE` JPEG rejection, and `parse_svg_dims` without `viewBox`. | Round 2 Test Fixer (Template D) |
| R2-07 | `MEDIUM` | `OPEN` | `scripts/clarity-desktop-helper:297` | Correctness (discovered during R2 remediation) | `parse_svg_dims()` calls `hm.group(2)` on a single-group regex (`hm = re.search(r'\bheight\s*=\s*["\']\s*([\d.]+)', ...)`), raising uncaught `IndexError` for any SVG icon (including `.DirIcon`) that specifies `width`/`height` without `viewBox`. Fix `hm.group(2)` -> `hm.group(1)`. | Round 2 Helper Fixer (Template D) |

## Non-Blocking Notes (`INFO`)
- `scripts/clarity-desktop-helper:1699`: `extract_adjacent_icons()` can guard `raw_kind in ("ico", "webp", "jpg")` before calling `convert_to_png_if_needed()` (avoiding redundant read on `"unknown"`).
- `scripts/clarity-desktop-helper:1399`: `_parse_7z_slt_listing()` can check `"Symbolic Link" in fields` so empty-target symlink blocks aren't classified as regular files.
- `scripts/clarity-desktop-helper:2326`: `inspect_archive()` can pass `follow_symlinks=False` to `parse_desktop_file(dp)` for consistency.
