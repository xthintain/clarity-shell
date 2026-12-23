# T006 Report — Automated Regression Tests

- **Task**: `T006-regression-tests`
- **Executor Model**: `Gemini Helium (High)` (`TypeName: self`, `Workspace: inherit`)
- **Remediation Rounds**: `0` (surfaced 2 genuine bugs in `T003`, resolved in `T003` Round 2)
- **STATUS**: `DONE`
- **CHANGED_FILES**:
  - `/home/xthintain/gitRepo/clarity-shell/tests/check.sh`

## Summary
- Added regression checks `6s`–`6w` in `tests/check.sh:1267-1589` covering `install.sh` `main()` failure exit code propagation (`T003-03`), `preflight_platform` `pacman -Si` non-zero warning (`T003-04`), `clarity-desktop-helper` tar security + harmless `.`/`./` root dir + `dst_bin` preservation + `dir` overlap rejection (`T003-02`, `T003-07`), `clarity-autostart-helper` newline rejection & `%`/`$` escaping (`T003-06`), and `ClipboardState.looksSensitive` JWT/Bearer/URL secret detection (`T001-05`).
- Verified end-to-end: `bash tests/check.sh` exited `0` (`All checks passed.`).
