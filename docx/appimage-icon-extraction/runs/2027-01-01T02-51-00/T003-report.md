# T003 Remediation Report (Round 1 Helper Fixes)

- **Task**: [T003-fix-r1-helper.md](../../tasks/T003-fix-r1-helper.md)
- **Executor Model**: `Gemini Helium (High)` (`0c73c75e-ba5e-4970-ad9d-4d5882fbec35`)
- **Status**: `DONE`
- **Fixed IDs**: `R1-01`..`R1-14`, `INFO (cmd_install SameFileError guard)`

## Changed Files
- `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper`

## Summary
- Added `_read_regular_file_prefix()` (`L431`), `_read_regular_file_bounded()` (`L466`, with `O_NONBLOCK` + optional `O_NOFOLLOW`), and `_run_bounded_capture()` (`L504`, `LC_ALL=C`, 16 MiB cap, `selectors` timeout). Hardened `_safe_extracted_file()` (`L1412`) and bounded `parse_desktop_file()` / `_emit_appimage_icons()` / `extract_adjacent_icons()` / `inspect_archive()`.
- Added `_strip_xml_prologue()` (`L584`), strict PNG `IHDR` length/tag/dims checks and `(0, 0, "unknown")` fallback in `image_dims()` (`L722`), DIB `BITMAPINFOHEADER` validation + 1-frame `.ico` repackaging in `_select_best_ico_frame()` (`L617`), and hardened `convert_to_png_if_needed()` (`L757`) with 8 MiB limit, `cwd=tmp_conv`, `-limit` flags, and explicit `{kind}:input.{kind}[0]` -> `png:output.png`.
- Fixed `_scan_squashfs_range()` (`L952`) boundary clamping and `scan = idx + 1`; added `_record_listing_entry()` (`L1032`) conflict rejection across `_parse_squashfs_lls()`, `_parse_bsdtar_listing()`, `_parse_7z_slt_listing()`; hardened `_extract_appimage_iso()` (`L1480`) and `extract_from_appimage()` (`L1579`) with `path.resolve()`, `_escape_bsdtar_glob()`, and `7z -spd -scsUTF-8 -i@... --`; fixed `.desktop` `Icon=` matching in `_collect_appimage_icon_targets()` (`L1187`).
- Gated Step 3 static carving in `inspect_binary()` (`L2474`) on `not ai_cands`; hardened `extract_from_asar()` (`L1767`) unpacked entry path/symlink/size checks; moved staging/conversion in `extract_adjacent_icons()` / `extract_from_asar()` / `inspect_archive()` to `TemporaryDirectory`; added `SameFileError` guard & `w,h > 0` checks in `cmd_install()` (`L3119`).

## Verification
- `python3 -m py_compile /home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper` -> exit `0`
- `python3 /home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper inspect /home/xthintain/Downloads/deepseek-harness-0.4.0-rc.2-linux-x86_64.AppImage` -> exit `0`, 1024×1024 PNG (`"source": "appimage"`), `DeepSeek Harness`
- Targeted Python suite for `R1-01`..`R1-14` + `SameFileError` -> exit `0` (`ALL_CHECKS_PASSED`).
