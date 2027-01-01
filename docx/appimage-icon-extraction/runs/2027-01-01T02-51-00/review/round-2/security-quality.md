# Round 2 Audit — Security, Reliability & Quality

- **Auditor**: `Gemini Helium (High)` (`a6acadb5-52fd-4873-b4fe-c968b2ca0d75`)
- **Verdict**: `ISSUES_FOUND` (1 `MEDIUM`, 3 `LOW`)

```text
VERDICT: ISSUES_FOUND
LENS: Security, Reliability & Quality
PRIOR_FINDINGS_CHECK:
- R1-01: VERIFIED_FIXED
- R1-02: VERIFIED_FIXED
- R1-06: VERIFIED_FIXED
- R1-07: VERIFIED_FIXED
- R1-08: VERIFIED_FIXED
- R1-09: VERIFIED_FIXED
- R1-11: VERIFIED_FIXED
- R1-14: VERIFIED_FIXED
- R1-15: VERIFIED_FIXED

FINDINGS:
- TEMP_ID: 1 (MEDIUM) scripts/clarity-desktop-helper:510,1497-1505,1526-1540 — `LC_ALL=C` causes `bsdtar -tvf` to octal-escape non-ASCII UTF-8 filenames, breaking extraction.
- TEMP_ID: 2 (LOW) scripts/clarity-desktop-helper:512,528-533,791,1307,1526,1544 — `_run_bounded_capture()` creates `DefaultSelector` outside `try:` and archive/image subprocesses omit `stdin=subprocess.DEVNULL`.
- TEMP_ID: 3 (LOW) scripts/clarity-desktop-helper:743-745,3256-3278 — `image_dims()` returns `(128, 128, "jpg")` on unparseable JPEG-magic files, allowing corrupt `--icon-path` entries in `.desktop`.
- TEMP_ID: 4 (LOW) tests/check.sh:2639-2683 — `Case 5` Type 1 ISO test duplicates `iso_bracket_png` into `.DirIcon` and never checks `iso_decoy_png` is excluded.
```
