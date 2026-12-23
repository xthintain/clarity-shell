# T003 Report — Scripts & Installer Fixes

- **Task**: `T003-scripts-and-installer-fixes`
- **Executor Model**: `Gemini Helium (High)` (`TypeName: self`, `Workspace: inherit`)
- **Remediation Rounds**: `2` (Round 1 allowed harmless `.`/`./` root dir tar entries; Round 2 fixed `execute_step_attempt` Bash `errexit`-suppression and `list_tar_members` `.` skip caught by Wave 2 `T006`)
- **STATUS**: `DONE`
- **CHANGED_FILES**:
  - `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-desktop-helper`
  - `/home/xthintain/gitRepo/clarity-shell/scripts/clarity-autostart-helper`
  - `/home/xthintain/gitRepo/clarity-shell/install.sh`

## Summary
- `scripts/clarity-desktop-helper` (`T003-01` P0, `T003-02` P0, `T003-07` P1): Removed untrusted ELF `--appimage-extract` execution fallback; replaced regex `tar -tvf` + raw `tar -xf` with pure Python `tarfile` validation & `filter="data"` extraction (rejecting escaping/chained symlinks, cycles, special files, control chars, non-dir `.`/`./` while accepting harmless `.`/`./` root dirs); pre-validated `dst_bin` inside `staging_dir` before removing `dst_root`; rejected ancestor/descendant overlap in `dir` mode.
- `scripts/clarity-autostart-helper` (`T003-06` P1): Rejected `\r`/`\n`/`\0` in unit fields/tokens and escaped `\`, `"`, `%`→`%%`, `$`→`$$` per `systemd.syntax(7)` in `ExecStart=`.
- `install.sh` (`T003-01`, `T003-03` P1, `T003-04` P1): Added `squashfs-tools` to Arch/Fedora package lists; explicitly captured step exit status in `execute_step_attempt` and `main()` so failed steps never exit `0`; added `|| true` to `pacman -Si` / `Hyprland --version` / `qs --version` pipelines under `pipefail`.
