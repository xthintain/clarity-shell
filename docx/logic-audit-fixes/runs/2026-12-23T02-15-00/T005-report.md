# T005 Report — Native Rust / GTK4 Applications Fixes

- **Task**: `T005-native-rust-apps-fixes`
- **Executor Model**: `Gemini Helium (High)` (`TypeName: self`, `Workspace: inherit`)
- **Remediation Rounds**: `0`
- **STATUS**: `DONE`
- **CHANGED_FILES**:
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-settings/src/prefs.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-network/src/nmcli.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-network/src/window.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-files/src/actions.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-monitor/src/collector.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-monitor/src/proc_row.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-monitor/src/tree.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-monitor/src/procs.rs`
  - `/home/xthintain/gitRepo/clarity-shell/apps/clarity-monitor/src/window.rs`

## Summary
- `clarity-settings/src/prefs.rs` (`T004-01` P1): Added `read_settings_result_at` (distinguishing `NotFound` from IO/parse errors so corrupt JSON never wipes settings) and RAII `FileLockGuard` (`flock(LOCK_EX)`) across RMW, with 3 new unit tests.
- `clarity-network/src/{nmcli,window}.rs` (`T004-02` P1, `T004-03` P1): Added backslash-aware `split_nmcli_kv` for `con show`/`dev show` (preserving IPv6/MAC/secrets with `:` or `\`) and preserved loaded `802-11-wireless-security.key-mgmt` (preventing WPA3-SAE downgrade to `wpa-psk`).
- `clarity-files/src/actions.rs` (`T004-04` P1): Rejected empty/`.`/`..`/`/`/`\0` names and refused `fs::rename` when `fs::symlink_metadata(&dst).is_ok()`.
- `clarity-monitor/src/{collector,proc_row,tree,procs,window}.rs` (`T004-05` P1): Carried `starttime: Vec<u8>` in `ProcInfo` and validated live `/proc/<pid>/stat` `starttime` before `libc::kill` and `pkexec kill`.
- Verified with `cargo test --locked`: `110 passed; 0 failed`.
