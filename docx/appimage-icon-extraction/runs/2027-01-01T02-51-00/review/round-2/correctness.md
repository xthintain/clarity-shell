# Round 2 Audit — Correctness & Edge Cases

- **Auditor**: `Gemini Helium (High)` (`caa46cee-b01a-4e42-95a0-226b874068d4`)
- **Verdict**: `ISSUES_FOUND` (4 `LOW`)

```text
VERDICT: ISSUES_FOUND
LENS: Correctness & Edge Cases
PRIOR_FINDINGS_CHECK:
- R1-01: VERIFIED_FIXED
- R1-02: VERIFIED_FIXED
- R1-04: VERIFIED_FIXED
- R1-05: VERIFIED_FIXED
- R1-10: VERIFIED_FIXED
- R1-11: VERIFIED_FIXED

FINDINGS:
- TEMP_ID: 1 (LOW) scripts/clarity-desktop-helper:666 — _parse_webp_dims() rejects valid 25-29 byte VP8L WebP files due to top-level `len(head) < 30`.
- TEMP_ID: 2 (LOW) scripts/clarity-desktop-helper:600-608 — _strip_xml_prologue() terminates DOCTYPE early on `]`/`>` inside internal-subset comments or quoted strings.
- TEMP_ID: 3 (LOW) scripts/clarity-desktop-helper:743-745 — image_dims() returns `(128, 128, "jpg")` for malformed/short files starting with `\xff\xd8\xff`.
- TEMP_ID: 4 (LOW) tests/check.sh:2641-2643 — Type 1 ISO wildcard-guard test gives `.DirIcon` and `weird[1].png` identical bytes, masking failure to extract `weird[1].png`.

INFO_NOTES:
- scripts/clarity-desktop-helper:510: LC_ALL=C vs C.UTF-8 / -sccUTF-8 for non-ASCII filenames.
- scripts/clarity-desktop-helper:1699: extract_adjacent_icons() calls convert_to_png_if_needed on "unknown" instead of `raw_kind in ("ico", "webp", "jpg")`.
- scripts/clarity-desktop-helper:657-658: Repackaged DIB ICO payload includes 22-byte header.
```
